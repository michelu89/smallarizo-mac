import Accelerate
import CoreGraphics
import Foundation

public struct LumaPlane: Sendable {
    public let width: Int
    public let height: Int
    public let values: [Float]
}

public enum QualityGuard {
    public static let defaultThreshold = 0.985
    public static let analysisMaxSide = 1024

    public static func analysisSize(width: Int, height: Int, maxSide: Int = analysisMaxSide) -> (width: Int, height: Int) {
        let longEdge = max(width, height)
        guard longEdge > maxSide else { return (max(width, 1), max(height, 1)) }
        let scale = Double(maxSide) / Double(longEdge)
        let scaledWidth: Int = Int((Double(width) * scale).rounded())
        let scaledHeight: Int = Int((Double(height) * scale).rounded())
        return (max(1, scaledWidth), max(1, scaledHeight))
    }

    public static func luma(of image: CGImage, width: Int, height: Int) -> LumaPlane? {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ),
            let data = context.data
        else { return nil }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var rgba = vImage_Buffer(
            data: data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: context.bytesPerRow)
        var gray = [UInt8](repeating: 0, count: width * height)
        var values = [Float](repeating: 0, count: width * height)
        let matrix: [Int16] = [1225, 2404, 467, 0]
        let preBias: [Int16] = [0, 0, 0, 0]
        let error = gray.withUnsafeMutableBytes { grayRaw -> vImage_Error in
            var planar = vImage_Buffer(
                data: grayRaw.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
            let multiplied = vImageMatrixMultiply_ARGB8888ToPlanar8(
                &rgba, &planar, matrix, 4096, preBias, 2048, vImage_Flags(kvImageNoFlags))
            guard multiplied == kvImageNoError else { return multiplied }
            return values.withUnsafeMutableBytes { floatRaw -> vImage_Error in
                var destination = vImage_Buffer(
                    data: floatRaw.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width),
                    rowBytes: width * MemoryLayout<Float>.stride
                )
                return vImageConvert_Planar8toPlanarF(&planar, &destination, 1, 0, vImage_Flags(kvImageNoFlags))
            }
        }
        guard error == kvImageNoError else { return nil }
        return LumaPlane(width: width, height: height, values: values)
    }

    public static func reference(for image: CGImage) -> LumaPlane? {
        let size = analysisSize(width: image.width, height: image.height)
        return luma(of: image, width: size.width, height: size.height)
    }

    public static func ssim(reference: LumaPlane, candidate: CGImage) -> Double? {
        guard let plane = luma(of: candidate, width: reference.width, height: reference.height) else { return nil }
        return ssim(reference, plane)
    }

    public static func ssim(_ a: CGImage, _ b: CGImage) -> Double? {
        guard let reference = reference(for: a) else { return nil }
        return ssim(reference: reference, candidate: b)
    }

    /// SSIM on luma, 11-tap Gaussian window (σ 1.5).
    public static func ssim(_ x: LumaPlane, _ y: LumaPlane) -> Double {
        precondition(x.width == y.width && x.height == y.height, "planes must have equal size")
        let count = x.width * x.height
        guard count > 0 else { return 1 }

        let c1: Float = 0.01 * 0.01
        let c2: Float = 0.03 * 0.03

        let xx = vDSP.multiply(x.values, x.values)
        let yy = vDSP.multiply(y.values, y.values)
        let xy = vDSP.multiply(x.values, y.values)

        let muX = blur(x.values, width: x.width, height: x.height)
        let muY = blur(y.values, width: x.width, height: x.height)
        let sXX = blur(xx, width: x.width, height: x.height)
        let sYY = blur(yy, width: x.width, height: x.height)
        let sXY = blur(xy, width: x.width, height: x.height)

        var sum: Double = 0
        for i in 0..<count {
            let mx = muX[i], my = muY[i]
            let mx2 = mx * mx, my2 = my * my, mxy = mx * my
            let varX = sXX[i] - mx2
            let varY = sYY[i] - my2
            let cov = sXY[i] - mxy
            let numerator = (2 * mxy + c1) * (2 * cov + c2)
            let denominator = (mx2 + my2 + c1) * (varX + varY + c2)
            sum += Double(numerator / denominator)
        }
        return sum / Double(count)
    }

    private static let gaussianKernel: [Float] = {
        let sigma: Float = 1.5
        let radius = 5
        var kernel = (-radius...radius).map { i -> Float in exp(-Float(i * i) / (2 * sigma * sigma)) }
        let total = kernel.reduce(0, +)
        kernel = kernel.map { $0 / total }
        return kernel
    }()

    private static func blur(_ input: [Float], width: Int, height: Int) -> [Float] {
        var output = [Float](repeating: 0, count: input.count)
        let kernel = gaussianKernel
        let rowBytes = width * MemoryLayout<Float>.stride
        input.withUnsafeBytes { inRaw in
            output.withUnsafeMutableBytes { outRaw in
                var source = vImage_Buffer(
                    data: UnsafeMutableRawPointer(mutating: inRaw.baseAddress), height: vImagePixelCount(height),
                    width: vImagePixelCount(width), rowBytes: rowBytes
                )
                var destination = vImage_Buffer(
                    data: outRaw.baseAddress, height: vImagePixelCount(height),
                    width: vImagePixelCount(width), rowBytes: rowBytes
                )
                _ = vImageSepConvolve_PlanarF(
                    &source, &destination, nil, 0, 0,
                    kernel, UInt32(kernel.count), kernel, UInt32(kernel.count),
                    0, 0, vImage_Flags(kvImageEdgeExtend)
                )
            }
        }
        return output
    }

    /// Binary search for the lowest quality that still reaches `threshold`.
    public static func lowestPassingQuality<Payload: Sendable>(
        lower: Double,
        upper: Double,
        iterations: Int,
        threshold: Double,
        evaluate: (Double) async throws -> (Payload, Double)
    ) async throws -> (quality: Double, payload: Payload, score: Double)? {
        try Task.checkCancellation()
        let top = try await evaluate(upper)
        guard top.1 >= threshold else { return nil }
        var best = (quality: upper, payload: top.0, score: top.1)
        var low = lower
        var high = upper
        for _ in 0..<iterations {
            try Task.checkCancellation()
            let mid = ((low + high) / 2 * 1000).rounded() / 1000
            let candidate = try await evaluate(mid)
            if candidate.1 >= threshold {
                best = (mid, candidate.0, candidate.1)
                high = mid
            } else {
                low = mid
            }
        }
        return best
    }
}

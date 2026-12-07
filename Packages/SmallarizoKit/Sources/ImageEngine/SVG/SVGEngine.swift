import AppKit
import CoreEngine
import CoreGraphics
import Foundation

public struct SVGEngine: CompressionEngine {
    public static let renderSide = 512
    public static let requiredSimilarity = 0.995

    public init() {}

    public func supports(_ kind: ImageKind) -> Bool { kind == .svg }

    public func compress(_ job: Job, progress: @escaping @Sendable (Double) -> Void) async throws -> CompressionOutput {
        progress(0.05)
        guard let original = try? Data(contentsOf: job.sourceURL) else { throw CompressionError.unreadable }
        let unchanged = CompressionOutput(
            data: original, kind: .svg, passThrough: .alreadyOptimal, missedTarget: job.byteBudget.map { original.count > $0 } ?? false)
        guard let minified = SVGMinifier.minify(original), minified.count < original.count else {
            progress(1)
            return unchanged
        }
        progress(0.5)
        guard let similarity = Self.similarity(original, minified), similarity >= Self.requiredSimilarity else {
            progress(1)
            return unchanged
        }
        progress(1)
        let missed = job.byteBudget.map { minified.count > $0 } ?? false
        return CompressionOutput(
            data: minified, kind: .svg, ssim: similarity, missedTarget: missed,
            level: similarity >= 0.9999 ? .lossless : .noVisibleDifference)
    }

    public static func similarity(_ a: Data, _ b: Data) -> Double? {
        guard let first = render(a), let second = render(b), first.width == second.width, first.height == second.height else {
            return nil
        }
        guard let ssim = QualityGuard.ssim(first, second), let difference = meanColorDifference(first, second) else { return nil }
        return difference <= 1.0 ? ssim : min(ssim, 0.9)
    }

    static func meanColorDifference(_ a: CGImage, _ b: CGImage) -> Double? {
        guard let left = RGBABitmap(a), let right = RGBABitmap(b), left.pixels.count == right.pixels.count, !left.pixels.isEmpty
        else { return nil }
        var total = 0
        for index in left.pixels.indices {
            total += abs(Int(left.pixels[index]) - Int(right.pixels[index]))
        }
        return Double(total) / Double(left.pixels.count)
    }

    public static func render(_ data: Data) -> CGImage? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = Double(renderSide) / max(image.size.width, image.size.height)
        let width = max(1, Int((image.size.width * scale).rounded()))
        let height = max(1, Int((image.size.height * scale).rounded()))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace.sRGBSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}

import CoreEngine
import CoreGraphics
import Foundation

public struct ImageAnalysis: Sendable, Hashable {
    public let hasAlpha: Bool
    public let isPhotoLike: Bool
    public let flatRatio: Double

    public static func analyze(_ image: CGImage, sampleSide: Int = 512) -> ImageAnalysis {
        let longEdge = max(image.width, image.height)
        let scale = min(1, Double(sampleSide) / Double(max(longEdge, 1)))
        let width = max(1, Int(Double(image.width) * scale))
        let height = max(1, Int(Double(image.height) * scale))
        let alphaInfo = image.alphaInfo
        let mayHaveAlpha = !(alphaInfo == .none || alphaInfo == .noneSkipFirst || alphaInfo == .noneSkipLast)

        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace.sRGBSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let raw = context.data
        else {
            return ImageAnalysis(hasAlpha: mayHaveAlpha, isPhotoLike: false, flatRatio: 1)
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = raw.bindMemory(to: UInt32.self, capacity: width * height)

        var hasAlpha = false
        var identical = 0
        var pairs = 0
        for y in 0..<height {
            let row = pixels + y * width
            for x in 0..<width {
                let value = row[x]
                if mayHaveAlpha && !hasAlpha && (value >> 24) & 0xFF != 0xFF {
                    hasAlpha = true
                }
                if x > 0 {
                    pairs += 1
                    if value == row[x - 1] { identical += 1 }
                }
            }
        }
        let flatRatio = pairs > 0 ? Double(identical) / Double(pairs) : 1
        return ImageAnalysis(hasAlpha: hasAlpha, isPhotoLike: flatRatio < 0.35, flatRatio: flatRatio)
    }
}

import CoreEngine
import CoreGraphics
import Foundation
import ImageIO

enum ImageCodec {
    struct Source {
        let source: CGImageSource
        let properties: [CFString: Any]
        let width: Int
        let height: Int
        let frameCount: Int
        var longEdge: Int { max(width, height) }
        var pixelCount: Int { width * height }
    }

    struct Decoded {
        let image: CGImage
        let properties: [CFString: Any]
        let originalLongEdge: Int
    }

    static func open(_ url: URL) throws -> Source {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetCount(source) > 0
        else { throw CompressionError.unreadable }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard width > 0, height > 0 else { throw CompressionError.unreadable }
        return Source(source: source, properties: properties, width: width, height: height, frameCount: CGImageSourceGetCount(source))
    }

    static func decode(_ source: Source, maxLongEdge: Int?) throws -> Decoded {
        try autoreleasepool { try decodeUnpooled(source, maxLongEdge: maxLongEdge) }
    }

    private static func decodeUnpooled(_ source: Source, maxLongEdge: Int?) throws -> Decoded {
        let target = min(source.longEdge, maxLongEdge ?? source.longEdge)
        let orientation = (source.properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if target >= source.longEdge && orientation == 1,
            let lazy = CGImageSourceCreateImageAtIndex(source.source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
            let image = materialize(lazy)
        {
            return Decoded(image: image, properties: source.properties, originalLongEdge: source.longEdge)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(target, 1),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source.source, 0, options as CFDictionary) else {
            throw CompressionError.unreadable
        }
        return Decoded(image: image, properties: source.properties, originalLongEdge: source.longEdge)
    }

    static func materialize(_ image: CGImage) -> CGImage? {
        let alpha = image.alphaInfo
        let hasAlpha = !(alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast)
        let space: CGColorSpace
        if let own = image.colorSpace, own.model == .rgb {
            space = own
        } else {
            space = CGColorSpace.sRGBSpace
        }
        guard
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: hasAlpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }

    static func decode(_ url: URL, maxLongEdge: Int?) throws -> Decoded {
        try decode(open(url), maxLongEdge: maxLongEdge)
    }

    static func decode(_ data: Data) -> CGImage? {
        autoreleasepool { decodeUnpooled(data) }
    }

    static func decodeForAnalysis(_ data: Data, maxSide: Int = QualityGuard.analysisMaxSide) -> CGImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: false,
                kCGImageSourceThumbnailMaxPixelSize: maxSide,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }

    private static func decodeUnpooled(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    static func render(_ image: CGImage, scale: Double, toSRGB: Bool, flattenAlpha: Bool, keepAlpha: Bool) -> CGImage? {
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let isRGB = image.colorSpace?.model == .rgb
        if width == image.width && height == image.height && !toSRGB && !flattenAlpha && isRGB && image.bitsPerComponent == 8 {
            return image
        }

        let srgb = CGColorSpace.sRGBSpace
        let colorSpace = (toSRGB || !isRGB) ? srgb : (image.colorSpace ?? srgb)
        let useAlpha = keepAlpha && !flattenAlpha
        let bitmapInfo = useAlpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: bitmapInfo
            )
        else { return nil }
        if !useAlpha {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    static func encode(_ image: CGImage, as kind: ImageKind, quality: Double?, properties: [CFString: Any]) throws -> Data {
        if kind == .webp {
            return try WebPCodec.encode(image, quality: quality ?? 0.8)
        }
        return try autoreleasepool { try encodeUnpooled(image, as: kind, quality: quality, properties: properties) }
    }

    private static func encodeUnpooled(_ image: CGImage, as kind: ImageKind, quality: Double?, properties: [CFString: Any]) throws -> Data {
        var options = properties
        if kind.isLossy, let quality {
            options[kCGImageDestinationLossyCompressionQuality] = kind == .avif ? min(quality, 0.98) : quality
        }
        if kind == .tiff {
            var tiff = options[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
            tiff[kCGImagePropertyTIFFCompression] = 5
            options[kCGImagePropertyTIFFDictionary] = tiff
        }
        guard let data = ImageWriter.data(image, typeIdentifier: kind.utType.identifier, options: options) else {
            throw CompressionError.encodingFailed
        }
        return data
    }

    static func encodeAsync(
        _ image: SendableImage, as kind: ImageKind, quality: Double?, properties: SendableProperties
    ) async throws -> Data {
        if kind == .webp {
            return try await WebPCodec.encodeAsync(image, quality: quality ?? 0.8)
        }
        return try encode(image.cgImage, as: kind, quality: quality, properties: properties.value)
    }

    static let avifWritable: Bool = {
        guard
            let context = CGContext(
                data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace.sRGBSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
            let image = context.makeImage()
        else { return false }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, ImageKind.avifType.identifier as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) && data.length > 0
    }()

    static func canEncode(_ kind: ImageKind) -> Bool {
        if kind == .webp { return WebPCodec.isAvailable }
        if kind == .pdf || kind == .svg { return false }
        if kind == .avif { return avifWritable }
        let identifiers = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return identifiers.contains(kind.utType.identifier)
    }
}

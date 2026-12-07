import CoreEngine
import Foundation
import ImageIO
import PDFKit

public enum ResultVerifier {
    public static func isValid(_ candidate: URL, kind: ImageKind, matching result: URL, source: URL) -> Bool {
        guard let size = byteCount(candidate), size > 0, size == byteCount(result) else { return false }
        switch kind {
        case .pdf: return isValidPDF(candidate, source: source)
        case .svg: return isValidSVG(candidate)
        default: return isValidImage(candidate, matching: result)
        }
    }

    static func byteCount(_ url: URL) -> Int? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }

    static func isValidImage(_ candidate: URL, matching result: URL) -> Bool {
        guard let size = pixelSize(candidate), size.width > 0, size.height > 0, size == pixelSize(result),
            let source = CGImageSourceCreateWithURL(candidate as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return false }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil
    }

    static func pixelSize(_ url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return CGSize(width: width, height: height)
    }

    static func isValidPDF(_ candidate: URL, source: URL) -> Bool {
        guard let document = PDFDocument(url: candidate), document.pageCount > 0 else { return false }
        guard let original = PDFDocument(url: source), original.pageCount > 0 else { return true }
        return document.pageCount == original.pageCount
    }

    static func isValidSVG(_ candidate: URL) -> Bool {
        guard let document = try? XMLDocument(contentsOf: candidate, options: []) else { return false }
        return document.rootElement()?.localName == "svg"
    }
}

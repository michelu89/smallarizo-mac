import CoreEngine
import CoreGraphics
import Foundation
import ImageIO
import PDFKit

public enum PDFMerger {
    public static let pageWidth: CGFloat = 595.28

    public struct Source: Sendable, Hashable {
        public let url: URL
        public let kind: ImageKind
        public let password: String?

        public init(url: URL, kind: ImageKind, password: String? = nil) {
            self.url = url
            self.kind = kind
            self.password = password
        }
    }

    public enum Note: String, Sendable, Hashable {
        case passwordRemoved
        case signatureInvalidated
        case animatedFirstFrameOnly
        case bookmarksDropped
    }

    public struct Result: Sendable {
        public let url: URL
        public let pageCount: Int
        public let notes: Set<Note>
    }

    public static func merge(_ sources: [Source], to output: URL) throws -> Result {
        let merged = PDFDocument()
        var notes: Set<Note> = []
        for source in sources {
            try Task.checkCancellation()
            if source.kind == .pdf {
                try appendPDF(source, to: merged, notes: &notes)
            } else {
                try appendImage(source, to: merged, notes: &notes)
            }
        }
        guard merged.pageCount > 0 else { throw CompressionError.unreadable }
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Task.checkCancellation()
        guard merged.write(to: output) else {
            try? FileManager.default.removeItem(at: output)
            throw CompressionError.encodingFailed
        }
        guard !Task.isCancelled else {
            try? FileManager.default.removeItem(at: output)
            throw CancellationError()
        }
        return Result(url: output, pageCount: merged.pageCount, notes: notes)
    }

    private static func appendPDF(_ source: Source, to merged: PDFDocument, notes: inout Set<Note>) throws {
        guard let document = PDFDocument(url: source.url) else { throw CompressionError.unreadable }
        if document.isLocked {
            guard let password = source.password, !password.isEmpty else { throw CompressionError.passwordRequired }
            guard document.unlock(withPassword: password) else { throw CompressionError.wrongPassword }
        }
        if document.isEncrypted { notes.insert(.passwordRemoved) }
        let raw = try? Data(contentsOf: source.url, options: .mappedIfSafe)
        let signed = raw.map(PDFPreflight.containsSignature) ?? false
        if signed { notes.insert(.signatureInvalidated) }
        if (document.outlineRoot?.numberOfChildren ?? 0) > 0 { notes.insert(.bookmarksDropped) }
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index)?.copy() as? PDFPage else { continue }
            if signed {
                for annotation in page.annotations where annotation.widgetFieldType == .signature {
                    page.removeAnnotation(annotation)
                }
            }
            merged.insert(page, at: merged.pageCount)
        }
    }

    private static func appendImage(_ source: Source, to merged: PDFDocument, notes: inout Set<Note>) throws {
        guard let imageSource = CGImageSourceCreateWithURL(source.url as CFURL, nil), CGImageSourceGetCount(imageSource) > 0 else {
            throw CompressionError.unreadable
        }
        if CGImageSourceGetCount(imageSource) > 1 { notes.insert(.animatedFirstFrameOnly) }
        let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any] ?? [:]
        let longEdge = max(properties[kCGImagePropertyPixelWidth] as? Int ?? 0, properties[kCGImagePropertyPixelHeight] as? Int ?? 0)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(longEdge, 1),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary), image.width > 0 else {
            throw CompressionError.unreadable
        }
        let page = imagePage(image)
        guard let document = PDFDocument(data: page), let pdfPage = document.page(at: 0) else { throw CompressionError.encodingFailed }
        merged.insert(pdfPage, at: merged.pageCount)
    }

    static func imagePage(_ image: CGImage) -> Data {
        let height = pageWidth * CGFloat(image.height) / CGFloat(image.width)
        var box = CGRect(x: 0, y: 0, width: pageWidth, height: height)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
            let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { return Data() }
        context.beginPDFPage(nil)
        context.interpolationQuality = .high
        context.draw(image, in: box)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}

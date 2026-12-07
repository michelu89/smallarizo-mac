import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct IntakeItem: Sendable, Hashable {
    public let url: URL
    public let kind: ImageKind
    public let byteCount: Int
    public let pixelCount: Int
    public let isReadable: Bool
    public let needsDownload: Bool

    public init(url: URL, kind: ImageKind, byteCount: Int, pixelCount: Int, isReadable: Bool = true, needsDownload: Bool = false) {
        self.url = url
        self.kind = kind
        self.byteCount = byteCount
        self.pixelCount = pixelCount
        self.isReadable = isReadable
        self.needsDownload = needsDownload
    }
}

public struct IntakeResult: Sendable, Hashable {
    public var items: [IntakeItem] = []
    public var skippedUnsupported = 0
    public var skippedNames: [String] = []
    public var duplicatesDropped = 0

    mutating func skip(_ url: URL) {
        skippedUnsupported += 1
        skippedNames.append(url.lastPathComponent)
    }

    public init(items: [IntakeItem] = [], skippedUnsupported: Int = 0, duplicatesDropped: Int = 0) {
        self.items = items
        self.skippedUnsupported = skippedUnsupported
        self.duplicatesDropped = duplicatesDropped
    }
}

public struct FileIntake: Sendable {
    private static let resourceKeys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .isHiddenKey, .isRegularFileKey, .contentTypeKey, .fileSizeKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .isSymbolicLinkKey,
    ]

    public init() {}

    public func resolve(_ urls: [URL]) -> IntakeResult {
        var result = IntakeResult()
        var seen = Set<String>()
        for url in urls where !Task.isCancelled {
            visit(url, isTopLevel: true, result: &result, seen: &seen)
        }
        return result
    }

    private func visit(_ url: URL, isTopLevel: Bool, result: inout IntakeResult, seen: inout Set<String>) {
        guard !Task.isCancelled else { return }
        if let real = CloudFiles.realURL(forPlaceholder: url) {
            visitPlaceholder(real, result: &result, seen: &seen)
            return
        }
        guard let values = try? url.resourceValues(forKeys: Self.resourceKeys) else {
            result.skip(url)
            return
        }
        if values.isSymbolicLink == true {
            let target = url.resolvingSymlinksInPath()
            guard target != url, let targetValues = try? target.resourceValues(forKeys: Self.resourceKeys),
                targetValues.isDirectory != true, targetValues.isSymbolicLink != true
            else { return }
            visit(target, isTopLevel: isTopLevel, result: &result, seen: &seen)
            return
        }
        if values.isHidden == true && !isTopLevel { return }
        if values.isDirectory == true {
            if values.isPackage == true { return }
            let children =
                (try? FileManager.default.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: Array(Self.resourceKeys),
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                )) ?? []
            for child in children.sorted(by: { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) {
                visit(child, isTopLevel: false, result: &result, seen: &seen)
            }
            return
        }
        guard values.isRegularFile == true else { return }

        let key = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard seen.insert(key).inserted else {
            result.duplicatesDropped += 1
            return
        }
        if CloudFiles.needsDownload(values) {
            guard let kind = values.contentType.flatMap(ImageKind.init) else {
                result.skip(url)
                return
            }
            result.items.append(IntakeItem(url: url, kind: kind, byteCount: values.fileSize ?? 0, pixelCount: 0, needsDownload: true))
            return
        }
        guard let item = Self.inspect(url, declaredType: values.contentType, size: values.fileSize) else {
            result.skip(url)
            return
        }
        result.items.append(item)
    }

    private func visitPlaceholder(_ url: URL, result: inout IntakeResult, seen: inout Set<String>) {
        let key = url.standardizedFileURL.path
        guard seen.insert(key).inserted else {
            result.duplicatesDropped += 1
            return
        }
        guard let type = UTType(filenameExtension: url.pathExtension), let kind = ImageKind(type) else {
            result.skip(url)
            return
        }
        result.items.append(IntakeItem(url: url, kind: kind, byteCount: 0, pixelCount: 0, needsDownload: true))
    }

    static func inspect(_ url: URL, declaredType: UTType?, size: Int?) -> IntakeItem? {
        guard let declaredType else { return nil }
        let byteCount = size ?? ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
        if declaredType.conforms(to: .pdf) {
            let readable = CGPDFDocument(url as CFURL) != nil
            return IntakeItem(url: url, kind: .pdf, byteCount: byteCount, pixelCount: 0, isReadable: readable)
        }
        if declaredType.conforms(to: .svg) {
            return IntakeItem(url: url, kind: .svg, byteCount: byteCount, pixelCount: 0)
        }
        guard declaredType.conforms(to: .image) else { return nil }
        let declaredKind = ImageKind(declaredType)
        let damaged = declaredKind.map { IntakeItem(url: url, kind: $0, byteCount: byteCount, pixelCount: 0, isReadable: false) }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            let sniffed = CGImageSourceGetType(source) as String?
        else { return damaged }
        guard let kind = ImageKind(typeIdentifier: sniffed) else {
            return nil
        }
        guard CGImageSourceGetCount(source) > 0 else { return damaged }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard width > 0, height > 0 else { return IntakeItem(url: url, kind: kind, byteCount: byteCount, pixelCount: 0, isReadable: false) }
        return IntakeItem(url: url, kind: kind, byteCount: byteCount, pixelCount: width * height)
    }
}

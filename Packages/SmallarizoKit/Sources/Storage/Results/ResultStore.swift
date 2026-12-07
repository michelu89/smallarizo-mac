import CoreEngine
import Foundation
import UniformTypeIdentifiers

public struct ResultStore: ResultStoring {
    public let root: URL

    public static var defaultRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Results", isDirectory: true)
    }

    public init(root: URL = ResultStore.defaultRoot) {
        self.root = root
    }

    public func store(_ data: Data, for sourceURL: URL, kind: ImageKind) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(Self.fileName(for: sourceURL, kind: kind), isDirectory: false)
        do {
            try data.write(to: destination, options: [.atomic])
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return destination
    }

    public static func fileName(for sourceURL: URL, kind: ImageKind) -> String {
        let base = sourceURL.deletingPathExtension().lastPathComponent
        let originalExtension = sourceURL.pathExtension
        if !originalExtension.isEmpty,
            let type = UTType(filenameExtension: originalExtension),
            ImageKind(type) == kind
        {
            return "\(base).\(originalExtension)"
        }
        return "\(base).\(kind.preferredFilenameExtension)"
    }
}

public extension ResultStore {
    @discardableResult
    func remove(_ result: URL) -> Bool {
        let folder = result.deletingLastPathComponent().standardizedFileURL
        let rootPath = root.standardizedFileURL.path
        guard folder.path.hasPrefix(rootPath + "/"), folder.path != rootPath else { return false }
        return (try? FileManager.default.removeItem(at: folder)) != nil
    }
}

public enum MailSizePolicy {
    public static let limit = 5_000_000

    public static func shouldOfferShrinking(totalBytes: Int, limit: Int = MailSizePolicy.limit) -> Bool {
        totalBytes > limit
    }
}

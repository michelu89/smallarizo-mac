import CoreEngine
import Foundation
import Synchronization

/// UserDefaults is thread-safe but not Sendable; guarded by `lock`.
public final class BookmarkStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String
    private let lock = Mutex(())

    public init(defaults: UserDefaults = .standard, key: String = "grantedFolderBookmarks") {
        self.defaults = defaults
        self.key = key
    }

    private var bookmarks: [Data] {
        get { defaults.array(forKey: key) as? [Data] ?? [] }
        set { defaults.set(newValue, forKey: key) }
    }

    public func folders() -> [URL] {
        lock.withLock { _ in resolveFolders() }
    }

    private func resolveFolders() -> [URL] {
        var kept: [Data] = []
        var urls: [URL] = []
        for data in bookmarks {
            var stale = false
            guard
                let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
            else {
                continue
            }
            if stale, let fresh = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            {
                kept.append(fresh)
            } else {
                kept.append(data)
            }
            urls.append(url)
        }
        bookmarks = kept
        return urls
    }

    public func add(_ folder: URL) throws {
        let data = try folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        lock.withLock { _ in bookmarks = bookmarks + [data] }
    }

    public func removeAll() {
        lock.withLock { _ in bookmarks = [] }
    }

    public func folder(containing file: URL) -> URL? {
        let path = file.standardizedFileURL.resolvingSymlinksInPath().path
        return folders().first { folder in
            let folderPath = folder.standardizedFileURL.resolvingSymlinksInPath().path
            return path == folderPath || path.hasPrefix(folderPath.hasSuffix("/") ? folderPath : folderPath + "/")
        }
    }
}

public enum OriginalWriter {
    public static var suffix: String { suffix(for: Bundle.main.preferredLocalizations.first) }
    public static let knownSuffixes = OutputName.knownSuffixes

    public static func suffix(for language: String?) -> String {
        language?.hasPrefix("de") == true ? "-klein" : "-small"
    }

    public static func siblingURL(for source: URL, kind: ImageKind, suffix: String = OriginalWriter.suffix) -> URL {
        uniqueURL(in: source.deletingLastPathComponent(), fileName: ResultStore.fileName(for: source, kind: kind), suffix: suffix)
    }

    static func uniqueURL(in folder: URL, fileName: String, suffix: String = "") -> URL {
        let base = (fileName as NSString).deletingPathExtension + suffix
        let ext = (fileName as NSString).pathExtension
        var candidate = folder.appendingPathComponent("\(base).\(ext)")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(counter).\(ext)")
            counter += 1
        }
        return candidate
    }
}

public enum DiskSpace {
    public static func availableBytes(at url: URL = FileManager.default.temporaryDirectory) -> Int64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }

    public static func hasRoom(forBatchOf bytes: Int, at url: URL = FileManager.default.temporaryDirectory) -> Bool {
        guard let available = availableBytes(at: url) else { return true }
        return available > Int64(Double(bytes) * 1.2) + 200_000_000
    }
}

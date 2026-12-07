import Foundation

public enum Cleanup {
    public static let defaultMaxAge: TimeInterval = 24 * 60 * 60

    @discardableResult
    public static func removeResults(
        in root: URL = ResultStore.defaultRoot,
        olderThan maxAge: TimeInterval = defaultMaxAge,
        now: Date = Date()
    ) -> Int {
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey]
        guard
            let entries = try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
            )
        else { return 0 }
        var removed = 0
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: Set(keys))
            let date = values?.creationDate ?? values?.contentModificationDate ?? now
            if now.timeIntervalSince(date) > maxAge, (try? FileManager.default.removeItem(at: entry)) != nil {
                removed += 1
            }
        }
        return removed
    }

    public static let defaultSizeCap: Int64 = 2_000_000_000

    @discardableResult
    public static func enforceSizeCap(
        in root: URL = ResultStore.defaultRoot, maxBytes: Int64 = defaultSizeCap, keeping kept: Set<URL> = []
    ) -> Int {
        let keptPaths = Set(kept.map { $0.standardizedFileURL.path })
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey]
        guard
            let entries = try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        else {
            return 0
        }
        var folders = entries.map { url -> (url: URL, date: Date, size: Int64) in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return (url, values?.creationDate ?? values?.contentModificationDate ?? .distantPast, size(of: url))
        }
        folders.sort { $0.date < $1.date }
        var total = folders.reduce(Int64(0)) { $0 + $1.size }
        var removed = 0
        for folder in folders where total > maxBytes && !keptPaths.contains(folder.url.standardizedFileURL.path) {
            if (try? FileManager.default.removeItem(at: folder.url)) != nil {
                total -= folder.size
                removed += 1
            }
        }
        return removed
    }

    static func size(of url: URL) -> Int64 {
        guard
            let enumerator = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
        else {
            return 0
        }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        if total == 0, let values = try? url.resourceValues(forKeys: [.fileSizeKey]) {
            total = Int64(values.fileSize ?? 0)
        }
        return total
    }

    @discardableResult
    public static func removeAllResults(in root: URL = ResultStore.defaultRoot) -> Int {
        removeResults(in: root, olderThan: -1, now: .distantFuture)
    }
}

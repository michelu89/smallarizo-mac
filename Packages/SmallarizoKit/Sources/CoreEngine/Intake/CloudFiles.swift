import Foundation

public enum CloudFiles {
    static func needsDownload(_ values: URLResourceValues) -> Bool {
        guard values.isUbiquitousItem == true else { return false }
        return values.ubiquitousItemDownloadingStatus != .current && values.ubiquitousItemDownloadingStatus != nil
    }

    public static func needsDownload(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]) else {
            return false
        }
        return needsDownload(values)
    }

    public static func realURL(forPlaceholder url: URL) -> URL? {
        let name = url.lastPathComponent
        guard name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > ".icloud".count + 1 else { return nil }
        let realName = String(name.dropFirst().dropLast(".icloud".count))
        return url.deletingLastPathComponent().appendingPathComponent(realName)
    }

    public static func ensureLocal(_ url: URL, timeout: Duration = .seconds(300)) async throws {
        guard needsDownload(url) || !FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)

        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await Task.detached(priority: .userInitiated) {
                    var coordinationError: NSError?
                    var readError: Error?
                    NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) {
                        readURL in
                        if !FileManager.default.isReadableFile(atPath: readURL.path) {
                            readError = CocoaError(.fileReadNoSuchFile)
                        }
                    }
                    if let error = coordinationError ?? readError { throw error }
                }.value
            }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw CocoaError(.fileReadUnknown)
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }
}

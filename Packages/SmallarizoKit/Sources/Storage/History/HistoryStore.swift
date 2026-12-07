import CoreEngine
import Foundation
import Synchronization

public struct HistoryEntry: Codable, Sendable, Hashable, Identifiable {
    public let id: UUID
    public let date: Date
    public let sourceName: String
    public let outputPath: String
    public let originalBytes: Int
    public let outputBytes: Int
    public let presetID: String

    public var outputURL: URL { URL(fileURLWithPath: outputPath) }

    public init(result: JobResult, goal: Goal, id: UUID? = nil, date: Date = Date()) {
        self.id = id ?? result.jobID
        self.date = date
        sourceName = result.sourceURL.lastPathComponent
        outputPath = result.outputURL.path
        originalBytes = result.originalBytes
        outputBytes = result.outputBytes
        presetID = goal.rawValue
    }
}

public final class HistoryStore: Sendable {
    public let fileURL: URL
    public let maxAge: TimeInterval
    private let lock = Mutex(())

    public static var defaultURL: URL {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("History.json")
    }

    public init(fileURL: URL = HistoryStore.defaultURL, maxAge: TimeInterval = Cleanup.defaultMaxAge) {
        self.fileURL = fileURL
        self.maxAge = maxAge
    }

    public func entries(now: Date = Date()) -> [HistoryEntry] {
        lock.withLock { _ in
            let all = load()
            let valid = all.filter { now.timeIntervalSince($0.date) <= maxAge && FileManager.default.fileExists(atPath: $0.outputPath) }
            if valid.count != all.count { save(valid) }
            return valid.sorted { $0.date > $1.date }
        }
    }

    public func add(_ new: [HistoryEntry]) {
        guard !new.isEmpty else { return }
        let ids = Set(new.map(\.id))
        lock.withLock { _ in save(load().filter { !ids.contains($0.id) } + new) }
    }

    public func remove(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let removed = Set(ids)
        lock.withLock { _ in save(load().filter { !removed.contains($0.id) }) }
    }

    public func removeAll() {
        lock.withLock { _ in save([]) }
    }

    private func load() -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([HistoryEntry].self, from: data)) ?? []
    }

    private func save(_ entries: [HistoryEntry]) {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: fileURL, options: .atomic)
        } catch {
            StorageLog.logger.error("history not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}

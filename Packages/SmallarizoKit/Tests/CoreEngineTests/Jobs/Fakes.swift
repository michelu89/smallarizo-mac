import CoreEngine
import Foundation
import Synchronization

final class FakeEngine: CompressionEngine {
    let kinds: Set<ImageKind>
    let delay: Duration
    private let counters = Mutex((current: 0, peak: 0))

    init(kinds: Set<ImageKind> = Set(ImageKind.allCases), delay: Duration = .milliseconds(20)) {
        self.kinds = kinds
        self.delay = delay
    }

    var peakConcurrency: Int { counters.withLock { $0.peak } }

    func supports(_ kind: ImageKind) -> Bool { kinds.contains(kind) }

    func compress(_ job: Job, progress: @escaping @Sendable (Double) -> Void) async throws -> CompressionOutput {
        counters.withLock { state in
            state.current += 1
            state.peak = max(state.peak, state.current)
        }
        defer { counters.withLock { $0.current -= 1 } }
        progress(0.5)
        try await Task.sleep(for: delay)
        try Task.checkCancellation()
        return CompressionOutput(data: Data(count: max(1, job.originalBytes / 2)), kind: job.kind)
    }
}

final class MemoryStore: ResultStoring {
    private let stored = Mutex<[URL: Data]>([:])

    var count: Int { stored.withLock { $0.count } }

    func store(_ data: Data, for sourceURL: URL, kind: ImageKind) throws -> URL {
        let url = URL(fileURLWithPath: "/memory/\(UUID().uuidString)/\(sourceURL.lastPathComponent)")
        stored.withLock { $0[url] = data }
        return url
    }
}

final class OrderLog: Sendable {
    private let log = Mutex<[String]>([])

    var entries: [String] { log.withLock { $0 } }

    func add(_ entry: String) { log.withLock { $0.append(entry) } }
}

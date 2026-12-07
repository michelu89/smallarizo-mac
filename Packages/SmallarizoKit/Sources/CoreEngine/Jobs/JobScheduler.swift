import Darwin
import Foundation

public actor JobScheduler {
    private let router: EngineRouter
    private let store: any ResultStoring
    public let maxConcurrency: Int
    public let memoryBudget: Int
    private let footprint: @Sendable () -> Int

    public static var defaultMemoryBudget: Int {
        let eighth = ProcessInfo.processInfo.physicalMemory / 8
        return Int(min(eighth, 500_000_000))
    }

    public init(
        router: EngineRouter,
        store: any ResultStoring,
        maxConcurrency: Int = ProcessInfo.processInfo.activeProcessorCount,
        memoryBudget: Int = JobScheduler.defaultMemoryBudget,
        footprint: @escaping @Sendable () -> Int = JobScheduler.currentFootprint
    ) {
        self.router = router
        self.store = store
        self.maxConcurrency = max(1, maxConcurrency)
        self.memoryBudget = max(1, memoryBudget)
        self.footprint = footprint
    }

    public static func currentFootprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    static func mayStart(cost: Int, estimatedInUse: Int, measuredInUse: Int, budget: Int) -> Bool {
        estimatedInUse + cost <= budget && measuredInUse + cost + cost / 2 <= budget
    }

    static let unknownPixelCount = 12_000_000

    public static func estimatedMemory(for job: Job) -> Int {
        let pixels = job.pixelCount > 0 ? min(job.pixelCount, maxDecodedPixels) : unknownPixelCount
        return pixels * 4 * 4
    }

    public static let maxDecodedPixels = 100_000_000

    public enum Lane: Sendable {
        case normal
        case background
    }

    private struct Waiter {
        let id: UUID
        let cost: Int
        let lane: Lane
        let continuation: CheckedContinuation<Void, Error>
    }

    private var running = 0
    private var memoryInUse = 0
    private var baseline = 0
    private var waiters: [Waiter] = []

    public var waitingCount: Int { waiters.count }

    public nonisolated func run(_ jobs: [Job], lane: Lane = .normal) -> AsyncStream<JobEvent> {
        let (stream, continuation) = AsyncStream<JobEvent>.makeStream(bufferingPolicy: .unbounded)
        let task = Task(priority: lane == .background ? .utility : nil) {
            await self.process(jobs, lane: lane, events: continuation)
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public func process(_ jobs: [Job], lane: Lane = .normal, events: AsyncStream<JobEvent>.Continuation) async {
        let router = self.router
        let store = self.store
        var startedCount = 0

        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for job in jobs {
                    let cost = Self.estimatedMemory(for: job)
                    try await acquire(cost: cost, lane: lane)
                    startedCount += 1
                    group.addTask {
                        do {
                            try await Self.execute(job, router: router, store: store, events: events)
                        } catch {
                            await self.release(cost)
                            throw error
                        }
                        await self.release(cost)
                    }
                }
                try await group.waitForAll()
            }
        } catch {
            for job in jobs.dropFirst(startedCount) {
                events.yield(.cancelled(job.id))
            }
        }
        events.yield(.batchFinished)
    }

    private func acquire(cost: Int, lane: Lane) async throws {
        try Task.checkCancellation()
        let ahead = waiters.contains { lane == .background || $0.lane == .normal }
        if !ahead && canStart(cost) {
            grant(cost)
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters.append(Waiter(id: id, cost: cost, lane: lane, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
        startWaiting()
    }

    private func canStart(_ cost: Int) -> Bool {
        if running == 0 { return true }
        return running < maxConcurrency
            && Self.mayStart(
                cost: cost, estimatedInUse: memoryInUse, measuredInUse: max(0, footprint() - baseline), budget: memoryBudget)
    }

    private func grant(_ cost: Int) {
        if running == 0 { baseline = footprint() }
        running += 1
        memoryInUse += cost
    }

    private func release(_ cost: Int) {
        running -= 1
        memoryInUse -= cost
        startWaiting()
    }

    private func startWaiting() {
        for lane in [Lane.normal, .background] {
            while let index = waiters.firstIndex(where: { $0.lane == lane }) {
                guard canStart(waiters[index].cost) else { return }
                let waiter = waiters.remove(at: index)
                grant(waiter.cost)
                waiter.continuation.resume()
            }
        }
    }

    private static func execute(
        _ job: Job,
        router: EngineRouter,
        store: any ResultStoring,
        events: AsyncStream<JobEvent>.Continuation
    ) async throws {
        var job = job
        do {
            try Task.checkCancellation()
            if job.needsDownload {
                events.yield(.downloading(job.id))
                do {
                    try await CloudFiles.ensureLocal(job.sourceURL)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw CompressionError.downloadFailed
                }
                job = job.refreshed()
            }
            events.yield(.started(job.id))
            guard job.isReadable else { throw CompressionError.unreadable }
            guard let engine = router.engine(for: job.kind) else { throw CompressionError.unsupported }
            let jobID = job.id
            var output = try await engine.compress(
                job,
                progress: { fraction in
                    events.yield(.progress(jobID, min(max(fraction, 0), 1)))
                },
                pages: { current, total in
                    events.yield(.pages(jobID, current: current, total: total))
                })
            try Task.checkCancellation()

            if output.data.count >= job.originalBytes && !output.isPassThrough {
                let original = try engine.passThroughData(for: job)
                output = CompressionOutput(
                    data: original, kind: job.kind, passThrough: .alreadyOptimal,
                    missedTarget: job.byteBudget.map { original.count > $0 } ?? false)
            }

            let url: URL
            do {
                url = try store.store(output.data, for: job.sourceURL, kind: output.kind)
            } catch {
                throw CompressionError.storageFailed
            }
            var alternative: ResultAlternative?
            if let better = output.alternative, better.data.count < job.originalBytes,
                let betterURL = try? store.store(better.data, for: job.sourceURL, kind: better.kind)
            {
                alternative = ResultAlternative(
                    outputURL: betterURL, outputKind: better.kind, outputBytes: better.data.count, level: better.level)
            }
            events.yield(
                .finished(
                    JobResult(
                        jobID: job.id,
                        sourceURL: job.sourceURL,
                        outputURL: url,
                        outputKind: output.kind,
                        originalBytes: job.originalBytes,
                        outputBytes: output.data.count,
                        passThrough: output.passThrough,
                        missedTarget: output.missedTarget,
                        notes: output.notes,
                        sourceKind: job.kind,
                        sourceLongEdge: job.kind.isImage ? ImageGeometry.longEdge(of: job.sourceURL) : nil,
                        outputLongEdge: output.kind.isImage ? ImageGeometry.longEdge(of: output.data) : nil,
                        level: output.level,
                        alternative: alternative,
                        budget: job.byteBudget
                    )))
        } catch is CancellationError {
            events.yield(.cancelled(job.id))
            throw CancellationError()
        } catch let error as CompressionError {
            events.yield(.failed(job.id, error))
        } catch {
            if Task.isCancelled {
                events.yield(.cancelled(job.id))
                throw CancellationError()
            }
            events.yield(.failed(job.id, .encodingFailed))
        }
    }
}

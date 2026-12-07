import CoreEngine
import Foundation
import ImageEngine
import Storage
import TestSupport
import Testing

@Suite("Job scheduler")
struct SchedulerTests {
    private func makeJobs(_ count: Int, pixels: Int = 1_000) -> [Job] {
        (0..<count).map {
            Job(sourceURL: URL(fileURLWithPath: "/tmp/\($0).jpg"), kind: .jpeg, originalBytes: 10_000, pixelCount: pixels, goal: .auto)
        }
    }

    @Test("Every job finishes and concurrency stays within the limit")
    func concurrencyLimit() async {
        let engine = FakeEngine()
        let store = MemoryStore()
        let scheduler = JobScheduler(router: EngineRouter(engines: [engine]), store: store, maxConcurrency: 3)
        var finished = 0
        var sawBatchEnd = false
        for await event in scheduler.run(makeJobs(12)) {
            if case .finished(let result) = event {
                finished += 1
                #expect(result.outputBytes <= result.originalBytes)
            }
            if case .batchFinished = event { sawBatchEnd = true }
        }
        #expect(finished == 12)
        #expect(sawBatchEnd)
        #expect(engine.peakConcurrency <= 3)
        #expect(engine.peakConcurrency >= 2)
        #expect(store.count == 12)
    }

    @Test("Memory budget serialises large jobs")
    func memoryBudget() async {
        let engine = FakeEngine()
        let jobs = makeJobs(4, pixels: 1_000_000)
        let cost = JobScheduler.estimatedMemory(for: jobs[0])
        let scheduler = JobScheduler(
            router: EngineRouter(engines: [engine]), store: MemoryStore(),
            maxConcurrency: 8, memoryBudget: cost + cost / 2
        )
        for await _ in scheduler.run(jobs) {}
        #expect(engine.peakConcurrency == 1)
    }

    @Test("Cancelling the consumer cancels remaining jobs")
    func cancellation() async {
        let engine = FakeEngine(delay: .seconds(5))
        let scheduler = JobScheduler(router: EngineRouter(engines: [engine]), store: MemoryStore(), maxConcurrency: 2)
        let stream = scheduler.run(makeJobs(6))
        let consumer = Task {
            var cancelled = 0
            var finished = 0
            for await event in stream {
                if case .cancelled = event { cancelled += 1 }
                if case .finished = event { finished += 1 }
            }
            return (cancelled, finished)
        }
        try? await Task.sleep(for: .milliseconds(150))
        consumer.cancel()
        let (_, finished) = await consumer.value
        #expect(finished == 0)
    }

    @Test("Parallel runs share one pool and never exceed its limit together")
    func sharedPool() async {
        let engine = FakeEngine(delay: .milliseconds(40))
        let scheduler = JobScheduler(router: EngineRouter(engines: [engine]), store: MemoryStore(), maxConcurrency: 2)
        async let first = finishedCount(scheduler.run(makeJobs(6)))
        async let second = finishedCount(scheduler.run(makeJobs(6)))
        let counts = await [first, second]
        #expect(counts == [6, 6])
        #expect(engine.peakConcurrency == 2)
    }

    @Test("Background work yields to a batch that is waiting")
    func backgroundYields() async {
        let engine = GatedEngine()
        let scheduler = JobScheduler(router: EngineRouter(engines: [engine]), store: MemoryStore(), maxConcurrency: 1)
        let background = Task { await finishedCount(scheduler.run(makeJobs(3), lane: .background)) }
        await waitUntil { engine.started.count == 1 }
        let batchJob = Job(
            sourceURL: URL(fileURLWithPath: "/tmp/batch.jpg"), kind: .jpeg, originalBytes: 10_000, pixelCount: 1_000, goal: .auto)
        let batch = Task { await finishedCount(scheduler.run([batchJob])) }
        await waitUntil { await scheduler.waitingCount == 2 }
        engine.open()
        #expect(await batch.value == 1)
        #expect(await background.value == 3)
        #expect(engine.started.prefix(2) == ["0.jpg", "batch.jpg"])
    }

    private func waitUntil(_ condition: () async -> Bool) async {
        for _ in 0..<2_000 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not reached")
    }

    @Test("A cancelled waiting run gives its place to the others")
    func cancelledWaiter() async {
        let engine = FakeEngine(delay: .milliseconds(80))
        let scheduler = JobScheduler(router: EngineRouter(engines: [engine]), store: MemoryStore(), maxConcurrency: 1)
        let blocker = Task { await finishedCount(scheduler.run(makeJobs(1))) }
        try? await Task.sleep(for: .milliseconds(20))
        let waiting = Task { await finishedCount(scheduler.run(makeJobs(3))) }
        try? await Task.sleep(for: .milliseconds(20))
        waiting.cancel()
        #expect(await waiting.value == 0)
        #expect(await blocker.value == 1)
        #expect(await finishedCount(scheduler.run(makeJobs(2))) == 2)
    }

    private func finishedCount(_ stream: AsyncStream<JobEvent>) async -> Int {
        var count = 0
        for await event in stream {
            if case .finished = event { count += 1 }
        }
        return count
    }

    @Test("Unsupported kinds fail without stopping the batch")
    func unsupported() async {
        let scheduler = JobScheduler(router: EngineRouter(engines: [FakeEngine(kinds: [.png])]), store: MemoryStore())
        var failures = 0
        for await event in scheduler.run(makeJobs(3)) {
            if case .failed(_, let error) = event {
                #expect(error == .unsupported)
                failures += 1
            }
        }
        #expect(failures == 3)
    }

    @Test("End to end with the image engine: results are never larger than the originals")
    func endToEnd() async throws {
        let folder = try TestImages.makeTemporaryFolder("Scheduler")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ResultStore(root: folder.appendingPathComponent("Results"))
        try TestImages.write(TestImages.photo(width: 800, height: 600), as: .jpeg, to: folder.appendingPathComponent("in/photo.jpg"))
        try TestImages.write(TestImages.graphic(width: 800, height: 600), as: .png, to: folder.appendingPathComponent("in/shot.png"))
        try TestImages.write(
            TestImages.photo(width: 200, height: 150), as: .jpeg, to: folder.appendingPathComponent("in/tiny.jpg"), quality: 0.3)

        let intake = FileIntake().resolve([folder.appendingPathComponent("in")])
        #expect(intake.items.count == 3)
        let scheduler = JobScheduler(router: EngineRouter(engines: [ImageEngine()]), store: store)
        var results: [JobResult] = []
        for await event in scheduler.run(Job.batch(from: intake.items, goal: .auto)) {
            if case .finished(let result) = event { results.append(result) }
            if case .failed(_, let error) = event { Issue.record("job failed: \(error)") }
        }
        #expect(results.count == 3)
        for result in results {
            let size = try FileManager.default.attributesOfItem(atPath: result.outputURL.path)[.size] as? Int
            #expect(size == result.outputBytes)
            #expect(result.outputBytes <= result.originalBytes)
            #expect(result.outputURL.path.hasPrefix(store.root.path))
        }
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("in/photo.jpg").path))
    }
}

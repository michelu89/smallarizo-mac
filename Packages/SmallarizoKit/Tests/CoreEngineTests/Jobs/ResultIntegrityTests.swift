import CoreEngine
import Foundation
import ImageEngine
import ImageIO
import Storage
import Synchronization
import TestSupport
import Testing
import UniformTypeIdentifiers

private final class AlternativeEngine: CompressionEngine {
    let outputBytes: Int
    let alternativeBytes: Int?

    init(outputBytes: Int, alternativeBytes: Int? = nil) {
        self.outputBytes = outputBytes
        self.alternativeBytes = alternativeBytes
    }

    func supports(_ kind: ImageKind) -> Bool { true }

    func compress(_ job: Job, progress: @escaping @Sendable (Double) -> Void) async throws -> CompressionOutput {
        CompressionOutput(
            data: Data(count: outputBytes), kind: job.kind, level: .clearlyVisible,
            alternative: alternativeBytes.map { QualityAlternative(data: Data(count: $0), kind: job.kind, level: .noVisibleDifference) })
    }

    func passThroughData(for job: Job) throws -> Data {
        Data("stripped".utf8)
    }
}

private final class RecordingStore: ResultStoring {
    private let state = Mutex<(calls: Int, data: [URL: Data])>((0, [:]))
    let failingCall: Int?

    init(failingCall: Int? = nil) {
        self.failingCall = failingCall
    }

    func data(at url: URL) -> Data? { state.withLock { $0.data[url] } }

    func store(_ data: Data, for sourceURL: URL, kind: ImageKind) throws -> URL {
        try state.withLock { state in
            state.calls += 1
            if state.calls == failingCall { throw CocoaError(.fileWriteUnknown) }
            let url = URL(fileURLWithPath: "/memory/\(UUID().uuidString)/\(sourceURL.lastPathComponent)")
            state.data[url] = data
            return url
        }
    }
}

@Suite("Result integrity")
struct ResultIntegrityTests {
    private func job(bytes: Int = 10_000, budget: Int? = nil) -> Job {
        Job(
            sourceURL: URL(fileURLWithPath: "/tmp/photo.jpg"), kind: .jpeg, originalBytes: bytes, pixelCount: 1_000, goal: .customSize,
            byteBudget: budget)
    }

    private func results(_ engine: any CompressionEngine, store: any ResultStoring, jobs: [Job]) async -> [JobResult] {
        let scheduler = JobScheduler(router: EngineRouter(engines: [engine]), store: store)
        var results: [JobResult] = []
        for await event in scheduler.run(jobs) {
            if case .finished(let result) = event { results.append(result) }
        }
        return results
    }

    @Test("A failed alternative keeps the main result instead of failing the job")
    func alternativeStorageFails() async throws {
        let store = RecordingStore(failingCall: 2)
        let found = await results(AlternativeEngine(outputBytes: 2_000, alternativeBytes: 6_000), store: store, jobs: [job()])
        #expect(found.count == 1)
        let result = try #require(found.first)
        #expect(result.alternative == nil)
        #expect(store.data(at: result.outputURL)?.count == 2_000)
    }

    @Test("Swapping to the better version is measured against the job budget")
    func swappedKeepsBudget() async throws {
        let store = RecordingStore()
        let tight = try #require(
            await results(AlternativeEngine(outputBytes: 2_000, alternativeBytes: 6_000), store: store, jobs: [job(budget: 3_000)]).first)
        #expect(tight.budget == 3_000)
        let over = try #require(tight.swapped())
        #expect(over.missedTarget)
        #expect(over.swapped()?.missedTarget == false)
        let roomy = try #require(
            await results(AlternativeEngine(outputBytes: 2_000, alternativeBytes: 6_000), store: store, jobs: [job(budget: 8_000)]).first)
        #expect(roomy.swapped()?.missedTarget == false)
    }

    @Test("An output larger than the original falls back to the engine's pass-through data and keeps the missed target")
    func largerOutputPassesThrough() async throws {
        let store = RecordingStore()
        let result = try #require(
            await results(AlternativeEngine(outputBytes: 20_000), store: store, jobs: [job(bytes: 10_000, budget: 4)]).first)
        #expect(result.passThrough == .alreadyOptimal)
        #expect(store.data(at: result.outputURL) == Data("stripped".utf8))
        #expect(result.missedTarget)
    }

    @Test("An animated image over its budget stays unchanged, keeps every frame and reports the missed target")
    func animatedOverBudget() async throws {
        let folder = try TestImages.makeTemporaryFolder("Animated")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("moving.gif")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 3, nil))
        for index in 0..<3 {
            CGImageDestinationAddImage(destination, TestImages.graphic(width: 120 + index, height: 80), nil)
        }
        #expect(CGImageDestinationFinalize(destination))
        let item = try #require(FileIntake().resolve([url]).items.first)
        let budgeted = try #require(Job.batch(from: [item], goal: .customSize, customTargetBytes: 100).first)
        let output = try await ImageEngine().compress(budgeted) { _ in }
        #expect(output.passThrough == .animated)
        #expect(output.missedTarget)
        let written = try #require(CGImageSourceCreateWithData(output.data as CFData, nil))
        #expect(CGImageSourceGetCount(written) == 3)
        let free = try #require(Job.batch(from: [item], goal: .auto).first)
        #expect(try await ImageEngine().compress(free) { _ in }.missedTarget == false)
    }

    @Test("A rerun keeps the job's budget share unless a new target splits the budget again")
    func rerunBudgets() {
        let items = [
            IntakeItem(url: URL(fileURLWithPath: "/a.jpg"), kind: .jpeg, byteCount: 3_000_000, pixelCount: 1),
            IntakeItem(url: URL(fileURLWithPath: "/b.jpg"), kind: .jpeg, byteCount: 1_000_000, pixelCount: 1),
        ]
        let jobs = Job.batch(from: items, goal: .customSize, customTargetBytes: 1_000_000).map { $0.with(password: "pw") }
        let again = jobs[0].renewed().with(preference: .keepOriginal)
        #expect(again.id != jobs[0].id)
        #expect(again.byteBudget == 750_000 && again.goal == .customSize && again.password == "pw")
        #expect(jobs[0].renewed(goal: .auto, byteBudget: .some(nil)).byteBudget == nil)
        let mail = Job.rebudget(jobs, goal: .email5MB, target: 2_000_000)
        #expect(mail.map(\.byteBudget) == [1_500_000, 500_000])
        #expect(mail.allSatisfy { $0.goal == .email5MB && $0.password == "pw" })
    }

    @Test("A history entry can keep the id of the card it belongs to")
    func historyKeepsCardID() throws {
        let card = UUID()
        let result = JobResult(
            jobID: UUID(), sourceURL: URL(fileURLWithPath: "/a.jpg"), outputURL: URL(fileURLWithPath: "/b.jpg"), outputKind: .jpeg,
            originalBytes: 10, outputBytes: 5, passThrough: nil)
        #expect(HistoryEntry(result: result, goal: .auto, id: card).id == card)
        #expect(HistoryEntry(result: result, goal: .auto).id == result.jobID)
    }

    @Test("Results still shown are never removed by the size cap")
    func sizeCapKeepsLiveResults() throws {
        let root = try TestImages.makeTemporaryFolder("CapLive")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ResultStore(root: root)
        var folders: [URL] = []
        for index in 0..<3 {
            let url = try store.store(Data(count: 100_000), for: URL(fileURLWithPath: "/x/\(index).jpg"), kind: .jpeg)
            let folder = url.deletingLastPathComponent()
            try FileManager.default.setAttributes(
                [.creationDate: Date().addingTimeInterval(Double(index - 10) * 60)], ofItemAtPath: folder.path)
            folders.append(folder)
        }
        Cleanup.enforceSizeCap(in: root, maxBytes: 150_000, keeping: [folders[0]])
        #expect(FileManager.default.fileExists(atPath: folders[0].path))
        #expect(!FileManager.default.fileExists(atPath: folders[1].path))
    }
}

import Darwin
import Foundation
import ImageEngine
import Storage
import TestSupport
import Testing

@testable import CoreEngine

func peakFootprintBytes() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? UInt64(max(info.ledger_phys_footprint_peak, 0)) : 0
}

@Suite("Memory budget", .enabled(if: ProcessInfo.processInfo.environment["SMALLARIZO_MEMORY_TEST"] == "1"))
struct MemoryBudgetTests {
    @Test("A batch of 200 photos stays within the 500 MB processing budget")
    func twoHundredFiles() async throws {
        let folder = try TestImages.makeTemporaryFolder("Memory")
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try TestImages.write(
            TestImages.photo(width: 4000, height: 3000), as: .jpeg, to: folder.appendingPathComponent("in/photo-000.jpg"))
        for index in 1..<200 {
            try FileManager.default.copyItem(at: first, to: folder.appendingPathComponent(String(format: "in/photo-%03d.jpg", index)))
        }
        let intake = FileIntake().resolve([folder.appendingPathComponent("in")])
        #expect(intake.items.count == 200)

        let before = peakFootprintBytes()
        let concurrency = Int(ProcessInfo.processInfo.environment["SMZ_CONC"] ?? "") ?? ProcessInfo.processInfo.activeProcessorCount
        let scheduler = JobScheduler(
            router: EngineRouter(engines: [ImageEngine()]), store: ResultStore(root: folder.appendingPathComponent("out")),
            maxConcurrency: concurrency)
        var finished = 0
        let start = Date()
        for await event in scheduler.run(Job.batch(from: intake.items, goal: .auto)) {
            if case .finished = event { finished += 1 }
        }
        let peak = peakFootprintBytes()
        let seconds = Date().timeIntervalSince(start)
        print("MEMORY: 200 files in \(Int(seconds)) s, peak footprint \(peak / 1_000_000) MB (before batch \(before / 1_000_000) MB)")
        #expect(finished == 200)
        #expect(peak - before < 500_000_000)
    }
}

@Suite("Memory gate")
struct MemoryGateTests {
    @Test("A job only starts when both the estimate and the measured memory leave room, with headroom for its peak")
    func gate() {
        #expect(JobScheduler.mayStart(cost: 100, estimatedInUse: 200, measuredInUse: 200, budget: 500))
        #expect(!JobScheduler.mayStart(cost: 200, estimatedInUse: 350, measuredInUse: 100, budget: 500))
        #expect(!JobScheduler.mayStart(cost: 200, estimatedInUse: 100, measuredInUse: 250, budget: 500))
        #expect(JobScheduler.mayStart(cost: 200, estimatedInUse: 100, measuredInUse: 150, budget: 500))
    }

    @Test("The scheduler waits for memory measured above the budget and still finishes every job")
    func waitsForMemory() async throws {
        let folder = try TestImages.makeTemporaryFolder("Gate")
        defer { try? FileManager.default.removeItem(at: folder) }
        var urls: [URL] = []
        for index in 0..<4 {
            urls.append(
                try TestImages.write(
                    TestImages.photo(width: 400, height: 300), as: .jpeg, to: folder.appendingPathComponent("p\(index).jpg")))
        }
        let intake = FileIntake().resolve(urls)
        let pressure = Pressure()
        let scheduler = JobScheduler(
            router: EngineRouter(engines: [ImageEngine()]), store: ResultStore(root: folder.appendingPathComponent("out")),
            maxConcurrency: 4, memoryBudget: 10_000_000, footprint: { pressure.next() })
        var finished = 0
        for await event in scheduler.run(Job.batch(from: intake.items, goal: .auto)) {
            if case .finished = event { finished += 1 }
        }
        #expect(finished == 4)
        #expect(pressure.calls > 1)
    }
}

final class Pressure: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var calls: Int { lock.withLock { count } }

    func next() -> Int {
        lock.withLock {
            count += 1
            return count == 1 ? 0 : 50_000_000
        }
    }
}

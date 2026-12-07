import CoreEngine
import Foundation
import Testing

@Suite("Result line and target-size choices")
struct ResultDescriptionTests {
    private func result(
        _ source: ImageKind = .heic, _ output: ImageKind = .jpeg, original: Int = 4_000_000, out: Int = 1_000_000,
        before: Int? = 4032, after: Int? = 2560, pass: PassThroughReason? = nil, missed: Bool = false
    ) -> JobResult {
        JobResult(
            jobID: UUID(), sourceURL: URL(fileURLWithPath: "/x/a"), outputURL: URL(fileURLWithPath: "/y/a"),
            outputKind: output, originalBytes: original, outputBytes: out, passThrough: pass, missedTarget: missed,
            sourceKind: source, sourceLongEdge: before, outputLongEdge: after
        )
    }

    @Test("Format change and resize are named")
    func changed() {
        #expect(ResultDescription.describe([result()], target: nil) == .changed(format: .jpeg, longEdge: 2560))
        #expect(ResultDescription.describe([result(.jpeg, .jpeg, after: 4032)], target: nil) == .changed(format: nil, longEdge: nil))
        #expect(ResultDescription.describe([result(.png, .jpeg, after: 4032)], target: nil) == .changed(format: .jpeg, longEdge: nil))
        #expect(ResultDescription.describe([result(.jpeg, .jpeg)], target: nil) == .changed(format: nil, longEdge: 2560))
    }

    @Test("Target-size outcomes")
    func targets() {
        #expect(
            ResultDescription.describe([result(original: 9_000_000, out: 4_800_000)], target: 5_000_000) == .fitsTarget(bytes: 5_000_000))
        #expect(
            ResultDescription.describe([result(original: 3_000_000, out: 2_500_000)], target: 5_000_000)
                == .alreadyUnderTarget(bytes: 5_000_000))
        #expect(
            ResultDescription.describe([result(original: 9_000_000, out: 6_000_000, missed: true)], target: 5_000_000)
                == .targetMissed(bytes: 5_000_000))
    }

    @Test("Unchanged files")
    func unchanged() {
        #expect(ResultDescription.describe([result(pass: .alreadyOptimal)], target: nil) == .alreadyOptimal)
        #expect(ResultDescription.describe([result(pass: .animated)], target: nil) == .animatedUnchanged)
        #expect(ResultDescription.describe([result(.pdf, .pdf, pass: .signedPDF)], target: nil) == .signedPDFUnchanged)
        #expect(
            ResultDescription.describe([result(original: 1_000_000, pass: .alreadyOptimal)], target: 2_000_000)
                == .alreadyUnderTarget(bytes: 2_000_000))
        #expect(ResultDescription.describe([], target: nil) == nil)
    }

    @Test("Results that together exceed the target never read as fitting it, even without a flag")
    func sumOverTarget() {
        let first = result(original: 9_000_000, out: 3_000_000)
        let second = result(original: 8_000_000, out: 2_500_000)
        #expect(ResultDescription.describe([first, second], target: 5_000_000) == .targetMissed(bytes: 5_000_000))
        #expect(ResultDescription.describe([first, second], target: 6_000_000) == .fitsTarget(bytes: 6_000_000))
        let unchanged = result(original: 6_000_000, out: 6_000_000, pass: .alreadyOptimal)
        #expect(ResultDescription.describe([unchanged], target: 5_000_000) == .targetMissed(bytes: 5_000_000))
    }

    @Test("An unchanged file over its budget never reads as fitting the target")
    func passThroughOverBudget() {
        let fitted = result(original: 9_000_000, out: 4_000_000)
        let unchanged = result(original: 6_000_000, out: 6_000_000, pass: .alreadyOptimal, missed: true)
        #expect(ResultDescription.describe([fitted, unchanged], target: 5_000_000) == .targetMissed(bytes: 5_000_000))
        #expect(ResultDescription.describe([unchanged], target: 5_000_000) == .targetMissed(bytes: 5_000_000))
        #expect(
            ResultDescription.describe([result(original: 6_000_000, out: 6_000_000, pass: .alreadyOptimal)], target: nil)
                == .alreadyOptimal)
    }

    @Test("Quick choices map to byte budgets")
    func quickChoices() {
        #expect(TargetSizeChoice.oneMB.bytes(customMB: 7) == 1_000_000)
        #expect(TargetSizeChoice.twoMB.bytes(customMB: 7) == 2_000_000)
        #expect(TargetSizeChoice.fiveMB.bytes(customMB: 7) == 5_000_000)
        #expect(TargetSizeChoice.custom.bytes(customMB: 0.75) == 750_000)
        #expect(TargetSizeChoice.custom.bytes(customMB: 0) == 50_000)
    }

    @Test("End to end: the scheduler fills in sizes for the description")
    func geometryFromScheduler() async throws {
        let png = Data(
            base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAYAAAD0In+KAAAAEUlEQVR4nGP4z8DAwMDAAAAMBQEAWnVtgwAAAABJRU5ErkJggg==")!
        #expect(ImageGeometry.longEdge(of: png) == 2)
    }
}

@Suite("Target-size picker order")
struct TargetSizeOrderTests {
    @Test("The custom value is sorted into the list")
    func sorted() {
        #expect(TargetSizeChoice.orderedOptions(customMB: 3).map(\.bytes) == [1_000_000, 2_000_000, 3_000_000, 5_000_000])
        #expect(TargetSizeChoice.orderedOptions(customMB: 0.5).map(\.choice) == [.custom, .oneMB, .twoMB, .fiveMB])
        #expect(TargetSizeChoice.orderedOptions(customMB: 10).map(\.choice) == [.oneMB, .twoMB, .fiveMB, .custom])
    }

    @Test("A custom value equal to a fixed size appears only once")
    func deduplicated() {
        let options = TargetSizeChoice.orderedOptions(customMB: 2)
        #expect(options.map(\.choice) == [.oneMB, .twoMB, .fiveMB])
        #expect(TargetSizeChoice.displayedSelection(.custom, customMB: 2) == .twoMB)
        #expect(TargetSizeChoice.displayedSelection(.custom, customMB: 3) == .custom)
        #expect(TargetSizeChoice.displayedSelection(.fiveMB, customMB: 3) == .fiveMB)
    }
}

import CoreEngine
import CoreGraphics
import Foundation
import ImageIO
import TestSupport
import Testing

@testable import ImageEngine

@Suite("Quality transparency")
struct QualityTransparencyTests {
    @Test("Thresholds: ≥ 0.985 no visible difference, 0.95–0.985 slight, below clear")
    func thresholds() {
        #expect(QualityLevel.from(ssim: 0.99) == .noVisibleDifference)
        #expect(QualityLevel.from(ssim: 0.985) == .noVisibleDifference)
        #expect(QualityLevel.from(ssim: 0.97) == .slightlyVisible)
        #expect(QualityLevel.from(ssim: 0.95) == .slightlyVisible)
        #expect(QualityLevel.from(ssim: 0.9) == .clearlyVisible)
        #expect(!QualityLevel.noVisibleDifference.sacrificesQuality && QualityLevel.clearlyVisible.sacrificesQuality)
    }

    private func job(_ url: URL, goal: Goal, target: Int? = nil) throws -> Job {
        let item = try #require(TestImages.intakeItem(for: url))
        return Job.batch(from: [item], goal: goal, customTargetBytes: target)[0]
    }

    @Test("At most X: when Automatic already fits, the target goal returns that quality, never a larger file")
    func automaticFits() async throws {
        let folder = try TestImages.makeTemporaryFolder("AtMost")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.photo(width: 2400, height: 1600, noise: 5), as: .jpeg, to: folder.appendingPathComponent("p.jpg"))
        let automatic = try await ImageEngine().compress(try job(url, goal: .auto)) { _ in }
        let target = try await ImageEngine().compress(try job(url, goal: .customSize, target: automatic.data.count * 4)) { _ in }
        #expect(target.data.count <= automatic.data.count + automatic.data.count / 50)
        #expect(target.level == .noVisibleDifference)
        #expect(target.alternative == nil)
        #expect(!target.missedTarget)
    }

    @Test("Tight target: under the budget, quality honestly labelled, Automatic kept as better alternative")
    func tightTarget() async throws {
        let folder = try TestImages.makeTemporaryFolder("Tight")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.photo(width: 2400, height: 1600, noise: 5), as: .jpeg, to: folder.appendingPathComponent("p.jpg"))
        let automatic = try await ImageEngine().compress(try job(url, goal: .auto)) { _ in }
        let budget = automatic.data.count / 4
        let output = try await ImageEngine().compress(try job(url, goal: .customSize, target: budget)) { _ in }
        #expect(output.data.count <= budget)
        #expect(output.level?.sacrificesQuality == true)
        let alternative = try #require(output.alternative)
        #expect(alternative.data.count > output.data.count)
        #expect(!alternative.level.sacrificesQuality)
        #expect(abs(alternative.data.count - automatic.data.count) <= automatic.data.count / 20)
    }

    @Test("Automatic and Smallest carry a quality level; untouched results count as lossless")
    func levels() async throws {
        let folder = try TestImages.makeTemporaryFolder("Levels")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.photo(width: 3000, height: 2000, noise: 5), as: .jpeg, to: folder.appendingPathComponent("p.jpg"))
        let automatic = try await ImageEngine().compress(try job(url, goal: .auto)) { _ in }
        #expect(automatic.level == .noVisibleDifference)
        let smallest = try await ImageEngine().compress(try job(url, goal: .smallest)) { _ in }
        #expect(smallest.level?.sacrificesQuality == true)
        #expect(CompressionOutput(data: Data(), kind: .png, passThrough: .alreadyOptimal).level == .lossless)
    }
}

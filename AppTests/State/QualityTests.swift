import CoreEngine
import Foundation
import Testing

@testable import Smallarizo

@Suite("Quality transparency in the panel", .serialized)
@MainActor
struct QualityTests {
    @Test("Tight target: the card shows the quality, offers the better version, swaps and swaps back; total follows")
    func swapTarget() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        state.settings.targetChoice = .custom
        state.settings.customTargetMB = 0.05
        let dir = try Fixtures.folder()
        let photo = try Fixtures.photo(in: dir, width: 2400, height: 1600, noise: 4)
        state.receiveDrop([photo], goal: .customSize)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.phase == .results && state.results.count == 1 })
        let item = try #require(state.items.first)
        let result = try #require(item.result)
        #expect(result.outputBytes <= 50_000)
        #expect(result.level?.sacrificesQuality == true)
        #expect(result.offersBetterQuality)
        let alternative = try #require(result.alternative)
        #expect(state.totalAfterSwap(for: item) == alternative.outputBytes)
        #expect(state.targetLimit(for: item) == 50_000)

        state.swapQuality(item.id)
        let swapped = try #require(state.items.first?.result)
        #expect(swapped.outputBytes == alternative.outputBytes)
        #expect(state.totalOutputBytes == alternative.outputBytes)
        #expect(swapped.level?.sacrificesQuality == false)
        #expect(state.swappedItems.contains(item.id))
        #expect(FileManager.default.fileExists(atPath: swapped.outputURL.path))

        state.swapQuality(item.id)
        #expect(state.items.first?.result?.outputBytes == result.outputBytes)
        #expect(!state.swappedItems.contains(item.id))
    }

    @Test("Generous target: Automatic already fits, so no quality is sacrificed and no button is offered")
    func generousTarget() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        state.settings.targetChoice = .fiveMB
        let dir = try Fixtures.folder()
        let photo = try Fixtures.photo(in: dir, width: 2400, height: 1600, noise: 4)
        state.receiveDrop([photo], goal: .customSize)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.phase == .results && state.results.count == 1 })
        let result = try #require(state.results.first)
        #expect(result.level == .noVisibleDifference)
        #expect(!result.offersBetterQuality)
    }

    @Test("Smallest: the better version is prepared in the background and can be taken with one click")
    func smallestBackground() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let photo = try Fixtures.photo(in: dir, width: 3000, height: 2000, noise: 4)
        state.receiveDrop([photo], goal: .smallest)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.phase == .results && state.results.count == 1 })
        #expect(state.results.first?.level?.sacrificesQuality == true)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.results.first?.offersBetterQuality == true })
        let before = try #require(state.results.first)
        let itemID = try #require(state.items.first?.id)
        state.swapQuality(itemID)
        #expect((state.results.first?.outputBytes ?? 0) > before.outputBytes)
    }
}

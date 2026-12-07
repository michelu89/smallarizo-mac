import AppKit
import CoreEngine
import Foundation
import ImageIO
import Storage
import Testing
import UniformTypeIdentifiers

@testable import Smallarizo

@Suite("Rerun and replace", .serialized)
@MainActor
struct RerunTests {
    private func savingState(into output: URL) throws -> AppState {
        let defaults = Fixtures.defaults()
        try BookmarkStore(defaults: defaults, key: "outputFolderBookmark").add(output)
        let state = Fixtures.makeState(defaults: defaults, removalDelay: .zero)
        state.saveOptions.load()
        state.settings.saveMode = .toFolder
        return state
    }

    private func tiff(in dir: URL, name: String) throws -> URL {
        let jpeg = try Fixtures.photo(in: dir, name: "src-\(name).jpg", width: 1600, height: 1200, noise: 4)
        let source = try #require(CGImageSourceCreateWithURL(jpeg as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let url = dir.appendingPathComponent(name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    private func files(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    private func settled(_ state: AppState) async -> Bool {
        await Fixtures.waitUntil(.seconds(60)) { !state.isProcessing && state.batchTasks.isEmpty }
    }

    @Test("Keep original format reruns with the same budget share and replaces the saved copy")
    func keepFormatReplaces() async throws {
        let dir = try Fixtures.folder()
        let output = try Fixtures.folder("Output")
        let state = try savingState(into: output)
        state.settings.targetChoice = .fiveMB
        let scan = try tiff(in: dir, name: "scan.tiff")
        let other = try tiff(in: dir, name: "other.tiff")
        state.receiveDrop([scan, other], goal: .customSize)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.results.count == 2 && state.items.allSatisfy { $0.saved != nil } })
        let before = try #require(state.items.first { $0.sourceURL == scan })
        let budget = try #require(before.job?.byteBudget)
        #expect(budget < 5_000_000)

        state.keepOriginalFormat(before.id)
        #expect(state.items.count == 2)
        #expect(await settled(state))
        let kept = try #require(state.items.first { $0.sourceURL == scan })
        #expect(kept.job?.byteBudget == budget)
        #expect(kept.job?.outputPreference == .keepOriginal)
        #expect(kept.historyKey == before.historyKey)
        #expect(await Fixtures.waitUntil { state.items.first { $0.sourceURL == scan }?.saved?.url.pathExtension == "tiff" })
        #expect(files(in: output).count == 2)

        state.undoKeepOriginal(kept.id)
        #expect(await Fixtures.waitUntil { state.items.first { $0.sourceURL == scan }?.saved?.url.pathExtension == "jpg" })
        #expect(files(in: output).count == 2)
    }

    @Test("Swapping the quality saves again over the same copy; savings and history count once per item")
    func swapResaves() async throws {
        let output = try Fixtures.folder("Output")
        let state = try savingState(into: output)
        state.settings.targetChoice = .custom
        state.settings.customTargetMB = 0.05
        let photo = try Fixtures.photo(in: try Fixtures.folder(), width: 2400, height: 1600, noise: 4)
        state.receiveDrop([photo], goal: .customSize)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.items.first?.saved != nil })
        let item = try #require(state.items.first)
        let first = try #require(item.result)
        let savedBefore = state.settings.lifetimeSavedBytes
        let alternative = try #require(first.alternative)

        state.swapQuality(item.id)
        #expect(
            await Fixtures.waitUntil {
                guard let saved = state.items.first?.saved?.url else { return false }
                let size = (try? saved.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
                return size == alternative.outputBytes
            })
        #expect(files(in: output).count == 1)
        #expect(state.items.first?.saved?.url == item.saved?.url)
        #expect(
            state.settings.lifetimeSavedBytes
                == savedBefore - Int64(first.originalBytes - first.outputBytes) + Int64(first.originalBytes - alternative.outputBytes))
        await state.prepareForTermination()
        #expect(state.historyStore.entries().filter { $0.id == item.historyKey }.count == 1)
        #expect(state.historyStore.entries().count == 1)
        #expect(state.historyStore.entries().first?.outputBytes == alternative.outputBytes)
    }

    @Test("A cancelled keep-format rerun brings the previous result back")
    func cancelledRerunRestores() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let scan = try tiff(in: try Fixtures.folder(), name: "scan.tiff")
        state.receiveDrop([scan], goal: .auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.results.count == 1 })
        let before = try #require(state.items.first)
        let result = try #require(before.result)
        state.keepOriginalFormat(before.id)
        state.cancel()
        #expect(await settled(state))
        #expect(state.items.count == 1)
        #expect(state.items.first?.result == result)
        #expect(state.formatUndo.isEmpty)
        #expect(FileManager.default.fileExists(atPath: result.outputURL.path))
    }

    @Test("Shrinking for mail keeps the cards and restores them when cancelled")
    func mailShrinkKeepsCards() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let urls = try (0..<2).map { try Fixtures.photo(in: dir, name: "m\($0).jpg", width: 3000, height: 2000, noise: 60) }
        state.receiveDrop(urls, goal: .auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.phase == .results && state.results.count == 2 })
        let before = state.results
        state.shrinkForMail()
        #expect(state.items.count == 2)
        #expect(state.items.allSatisfy { $0.job?.goal == .email5MB && $0.job?.byteBudget != nil })
        state.cancel()
        #expect(await settled(state))
        #expect(Set(state.results) == Set(before))
        #expect(state.followUp == nil)
        #expect(state.sessionBatch == SessionBatch(count: 1, goal: .auto, target: nil))
        #expect(state.resultDescription == ResultDescription.describe(state.results, target: nil))
    }

    @Test("Unlocking reruns the card in place with the password")
    func unlockInPlace() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let pdf = try Fixtures.encryptedPDF(in: dir, password: "secret")
        state.receiveDrop([pdf, try Fixtures.photo(in: dir)], goal: .auto)
        #expect(await Fixtures.waitUntil { state.items.contains { $0.needsPassword } && !state.isProcessing })
        let locked = try #require(state.items.firstIndex { $0.needsPassword })
        let historyKey = state.items[locked].historyKey
        state.unlock(state.items[locked].id, password: "secret")
        #expect(state.items[locked].job?.password == "secret")
        #expect(await settled(state))
        #expect(state.items[locked].result != nil)
        #expect(state.items[locked].historyKey == historyKey)
    }
}

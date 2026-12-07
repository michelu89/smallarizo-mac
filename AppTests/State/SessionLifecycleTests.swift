import AppKit
import CoreEngine
import Foundation
import Storage
import Testing

@testable import Smallarizo

@Suite("Session lifecycle", .serialized)
@MainActor
struct SessionLifecycleTests {
    private func finished(_ state: AppState, _ urls: [URL], goal: Goal = .auto) async {
        let before = state.results.count
        state.receiveDrop(urls, goal: goal)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.phase == .results && state.results.count == before + urls.count })
    }

    private func pastedImage(into state: AppState) async throws -> URL {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("SessionTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let photo = try Fixtures.photo(in: try Fixtures.folder(), name: "clip.png", width: 400, height: 300)
        pasteboard.clearContents()
        pasteboard.setData(try Data(contentsOf: photo), forType: .png)
        state.paste(from: pasteboard)
        #expect(await Fixtures.waitUntil(.seconds(5)) { !state.pendingURLs.isEmpty })
        return try #require(state.pendingURLs.first)
    }

    private func gone(_ url: URL) async -> Bool {
        await Fixtures.waitUntil(.seconds(5)) { !FileManager.default.fileExists(atPath: url.path) }
    }

    private final class Flag {
        var isSet = false
    }

    private func savesFinish(_ state: AppState) async -> Bool {
        let flag = Flag()
        let chain = state.saveChain
        Task {
            await chain?.value
            flag.isSet = true
        }
        return await Fixtures.waitUntil(.seconds(10)) { flag.isSet }
    }

    @Test("Cancelling a mail shrink forgets the mail; the next batch does not open one")
    func mailFollowUpIsNotSticky() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        var composed = 0
        state.mailOverride = { _, _ in
            composed += 1
            return .composed(appName: "Test")
        }
        await finished(state, [try Fixtures.photo(in: dir, name: "a.jpg", width: 3000, height: 2000)])
        state.shrinkForMail()
        state.cancel()
        #expect(state.followUp == nil && state.pendingFollowUp == nil)
        #expect(await Fixtures.waitUntil { !state.isProcessing })
        await finished(state, [try Fixtures.photo(in: dir, name: "b.jpg")])
        try await Task.sleep(for: .milliseconds(600))
        #expect(composed == 0)
    }

    @Test("Clearing empties the cards, the panel, the session state and the pasted copies")
    func deleteAllResults() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        state.send(.hotKey(hasItems: false))
        let pasted = try await pastedImage(into: state)
        state.choose(.auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.phase == .results && state.results.count == 1 })
        state.swappedItems.insert(UUID())
        state.clear()
        #expect(state.items.isEmpty && state.phase == .hidden)
        #expect(state.swappedItems.isEmpty && state.formatUndo.isEmpty && state.pastedSources.isEmpty)
        #expect(await gone(pasted))
    }

    @Test("Removing a card deletes its result, its alternative and its pasted copy")
    func removeCleansEverything() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        state.settings.targetChoice = .custom
        state.settings.customTargetMB = 0.05
        await finished(state, [try Fixtures.photo(in: try Fixtures.folder(), width: 2400, height: 1600, noise: 4)], goal: .customSize)
        let item = try #require(state.items.first)
        let result = try #require(item.result)
        let alternative = try #require(result.alternative)
        state.swapQuality(item.id)
        state.remove(item.id)
        #expect(state.swappedItems.isEmpty)
        #expect(await gone(result.outputURL))
        #expect(await gone(alternative.outputURL))

        state.send(.hotKey(hasItems: false))
        let pasted = try await pastedImage(into: state)
        state.choose(.auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.results.count == 1 })
        state.remove(try #require(state.items.first).id)
        #expect(await gone(pasted))
        #expect(state.pastedSources.isEmpty)
    }

    @Test("Cancel also stops the background work for the better version")
    func cancelStopsBetterQuality() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        await finished(state, [try Fixtures.photo(in: try Fixtures.folder(), width: 3000, height: 2000, noise: 4)], goal: .smallest)
        #expect(!state.betterQualityTasks.isEmpty)
        state.cancel()
        #expect(state.betterQualityTasks.isEmpty)
        try await Task.sleep(for: .seconds(3))
        #expect(state.results.first?.alternative == nil)
    }

    @Test("Leaving the goal choice deletes the pasted copy that was waiting")
    func goalChoiceCleansPaste() async throws {
        for leave in [{ (s: AppState) in s.cancelGoalChoice() }, { $0.hidePanel() }, { $0.send(.idleTimeout) }] {
            let state = Fixtures.makeState()
            state.send(.hotKey(hasItems: false))
            let pasted = try await pastedImage(into: state)
            #expect(state.phase == .choosingGoal)
            leave(state)
            #expect(state.pendingURLs.isEmpty)
            #expect(await gone(pasted))
        }
        let state = Fixtures.makeState()
        state.send(.hotKey(hasItems: false))
        let first = try await pastedImage(into: state)
        let chosen = try Fixtures.photo(in: try Fixtures.folder())
        state.askForGoal([chosen])
        #expect(state.phase == .choosingGoal && state.pendingURLs == [chosen])
        #expect(await gone(first))
        #expect(FileManager.default.fileExists(atPath: chosen.path))
    }

    @Test("A drag over the goal choice keeps the pasted copy")
    func dragKeepsPaste() async throws {
        let state = Fixtures.makeState()
        state.send(.hotKey(hasItems: false))
        let pasted = try await pastedImage(into: state)
        state.send(.dragBegan)
        state.send(.dragEndedWithoutDrop)
        #expect(state.phase == .choosingGoal)
        #expect(state.pendingURLs == [pasted])
        #expect(FileManager.default.fileExists(atPath: pasted.path))
    }

    @Test("Cancelling the goal choice returns to the open results")
    func goalCancelReturnsToResults() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        await finished(state, [try Fixtures.photo(in: dir)])
        state.askForGoal([try Fixtures.photo(in: dir, name: "next.jpg")])
        #expect(state.phase == .choosingGoal)
        state.cancelGoalChoice()
        #expect(state.phase == .results)
    }

    @Test("Screenshots during the goal choice wait and start afterwards")
    func screenshotsWait() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let chosen = try Fixtures.photo(in: dir)
        let shot = dir.appendingPathComponent("Screenshot.png")
        Fixtures.screenshotPNG(to: shot)
        state.askForGoal([chosen])
        state.handleScreenshots([shot])
        #expect(state.phase == .choosingGoal)
        #expect(state.pendingURLs == [chosen])
        state.choose(.auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.phase == .results && state.results.count == 2 })
    }

    @Test("Cancelling a merge in progress adds no card and leaves no file behind")
    func mergeCancel() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        await finished(state, [try Fixtures.photo(in: dir, name: "a.jpg"), try Fixtures.photo(in: dir, name: "b.jpg")])
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: AppState.inboxRoot.path)) ?? [])
        state.requestMerge()
        state.createMergedPDF()
        #expect(state.isMerging)
        state.cancelMerge()
        #expect(!state.isMerging && state.phase == .results)
        try await Task.sleep(for: .seconds(2))
        #expect(state.items.count == 2)
        let after = Set((try? FileManager.default.contentsOfDirectory(atPath: AppState.inboxRoot.path)) ?? [])
        #expect(after.subtracting(before).isEmpty)
    }

    @Test("A file whose card was cancelled can be dropped again")
    func redropAfterCancel() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let file = try Fixtures.photo(in: try Fixtures.folder(), width: 3000, height: 2000)
        state.receiveDrop([file], goal: .auto)
        state.cancel()
        #expect(await Fixtures.waitUntil { !state.isProcessing && state.batchTasks.isEmpty })
        state.receiveDrop([file], goal: .auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.results.count == 1 })
        #expect(state.items.count == 1)
    }

    @Test("A drop of files already shown does not count as a new batch")
    func duplicateDropKeepsBatch() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let file = try Fixtures.photo(in: try Fixtures.folder())
        await finished(state, [file])
        state.receiveDrop([file], goal: .smallest)
        #expect(await Fixtures.waitUntil { state.batchTasks.isEmpty && state.phase == .results })
        #expect(state.sessionBatchCount == 1)
        #expect(state.lastGoal == .auto)
    }

    @Test("Removed results waiting for their delay are deleted when the app quits")
    func deletionsRunOnQuit() async throws {
        let state = Fixtures.makeState(removalDelay: .seconds(60))
        await finished(state, [try Fixtures.photo(in: try Fixtures.folder())])
        let output = try #require(state.results.first?.outputURL)
        state.remove(try #require(state.items.first).id)
        #expect(FileManager.default.fileExists(atPath: output.path))
        await state.prepareForTermination()
        #expect(!FileManager.default.fileExists(atPath: output.path))
        #expect(!state.hasPendingDeletions)
    }

    @Test("“Then over” compares a swap with the limit of its own batch")
    func swapLimitPerBatch() {
        let state = Fixtures.makeState()
        func card(_ bytes: Int, alternative: Int?, goal: Goal, batch: BatchTag) -> FileItem {
            let id = UUID()
            let result = JobResult(
                jobID: id, sourceURL: URL(fileURLWithPath: "/x/\(id).jpg"), outputURL: URL(fileURLWithPath: "/y/\(id).jpg"),
                outputKind: .jpeg, originalBytes: bytes * 4, outputBytes: bytes, passThrough: nil, level: .clearlyVisible,
                alternative: alternative.map {
                    ResultAlternative(outputURL: URL(fileURLWithPath: "/z/\(id).jpg"), outputKind: .jpeg, outputBytes: $0, level: .lossless)
                })
            return FileItem(id: id, sourceURL: result.sourceURL, goal: goal, state: .finished(result), batch: batch)
        }
        let sized = BatchTag(target: 1_000_000)
        let first = card(400_000, alternative: 700_000, goal: .customSize, batch: sized)
        let other = card(3_000_000, alternative: nil, goal: .auto, batch: BatchTag())
        state.items = [other, first, card(200_000, alternative: nil, goal: .customSize, batch: sized)]
        #expect(state.targetLimit(for: first) == 1_000_000)
        #expect(state.totalAfterSwap(for: first) == 900_000)
        #expect(state.targetLimit(for: other) == nil)
    }

    @Test("The saved note names the place the copy was really saved to")
    func savedPlaceIsRemembered() {
        let saved = SavedCopy(url: URL(fileURLWithPath: "/Out/a-small.jpg"), mode: .toFolder)
        let item = FileItem(id: UUID(), sourceURL: URL(fileURLWithPath: "/In/a.jpg"), goal: .auto, state: .queued, saved: saved)
        #expect(item.savedURL == saved.url)
        #expect(item.saved?.mode == .toFolder)
    }

    @Test("A pasted original is not saved next to itself and never asks for the temporary folder; a chosen folder still works")
    func temporaryOriginals() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        state.settings.saveMode = .nextToOriginal
        state.send(.hotKey(hasItems: false))
        let pasted = try await pastedImage(into: state)
        #expect(AppState.isTemporaryOriginal(pasted))
        #expect(!AppState.isTemporaryOriginal(try Fixtures.photo(in: try Fixtures.folder())))
        state.choose(.auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.results.count == 1 && !state.isProcessing })
        #expect(await savesFinish(state))
        #expect(state.items.first?.saved == nil && state.notice == nil)
        let siblings = try FileManager.default.contentsOfDirectory(atPath: pasted.deletingLastPathComponent().path)
        #expect(siblings == [pasted.lastPathComponent])

        let defaults = Fixtures.defaults()
        let output = try Fixtures.folder("Output")
        try BookmarkStore(defaults: defaults, key: "outputFolderBookmark").add(output)
        let folderState = Fixtures.makeState(defaults: defaults, removalDelay: .zero)
        folderState.saveOptions.load()
        folderState.settings.saveMode = .toFolder
        folderState.send(.hotKey(hasItems: false))
        _ = try await pastedImage(into: folderState)
        folderState.choose(.auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { folderState.results.count == 1 && !folderState.isProcessing })
        #expect(await savesFinish(folderState))
        let saved = try #require(folderState.items.first?.saved)
        #expect(saved.url.deletingLastPathComponent().standardizedFileURL.path == output.standardizedFileURL.path)
    }

    @Test("The same file dropped twice at once is processed once")
    func doubleDropOnce() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let file = try Fixtures.photo(in: try Fixtures.folder())
        state.receiveDrop([file], goal: .auto)
        state.receiveDrop([file], goal: .auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.batchTasks.isEmpty && !state.isProcessing && !state.results.isEmpty })
        #expect(state.items.count == 1)
    }

    @Test("Removing a card removes its history entry at once; finishing the session keeps the history")
    func removeForgetsHistory() async throws {
        let state = Fixtures.makeState()
        let dir = try Fixtures.folder()
        await finished(state, [try Fixtures.photo(in: dir, name: "a.jpg"), try Fixtures.photo(in: dir, name: "b.jpg")])
        #expect(await Fixtures.waitUntil { state.history.count == 2 })
        let removed = try #require(state.items.first)
        state.remove(removed.id)
        #expect(await Fixtures.waitUntil { state.history.count == 1 })
        #expect(state.history.first?.id != removed.historyKey)
        state.finishSession()
        await state.historyChain?.value
        #expect(state.historyStore.entries().count == 1)
        state.clearHistory()
        #expect(state.history.isEmpty)
        await state.historyChain?.value
        #expect(state.historyStore.entries().isEmpty)
    }

    @Test("A batch that stops early releases its temporary copies")
    func earlyStopReleasesInbox() async throws {
        let state = Fixtures.makeState()
        let folder = AppState.newInboxFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let note = folder.appendingPathComponent("note.txt")
        try Data("x".utf8).write(to: note)
        state.receiveDrop([note], goal: .auto)
        #expect(await gone(folder))
        #expect(state.items.isEmpty)
    }

    @Test("Tests never write into the real history")
    func historyIsIsolated() {
        #expect(Fixtures.makeState().historyStore.fileURL != HistoryStore.defaultURL)
    }
}

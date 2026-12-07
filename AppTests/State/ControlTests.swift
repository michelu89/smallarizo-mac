import AppKit
import CoreEngine
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing

@testable import Smallarizo

@Suite("Controls", .serialized)
@MainActor
struct ControlTests {
    private func compressedState(files: Int = 1, goal: Goal = .auto) async throws -> (AppState, URL) {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let urls = try (0..<files).map { try Fixtures.photo(in: dir, name: "photo\($0).jpg") }
        state.receiveDrop(urls, goal: goal)
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == files })
        return (state, dir)
    }

    @Test("Automatic (drop) compresses and shows results")
    func automatisch() async throws {
        let (state, _) = try await compressedState()
        #expect(state.results.first.map { $0.outputBytes < $0.originalBytes } == true)
        #expect(state.resultDescription != nil)
    }

    @Test("Fit to size with the 1 MB quick choice lands under 1 MB")
    func targetSize() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        state.settings.targetChoice = .oneMB
        let dir = try Fixtures.folder()
        let big = try Fixtures.photo(in: dir, width: 3000, height: 2000)
        state.receiveDrop([big], goal: .customSize)
        #expect(await Fixtures.waitUntil { state.phase == .results })
        #expect(state.totalOutputBytes <= 1_000_000)
    }

    @Test("Smallest compresses")
    func smallest() async throws {
        let (state, _) = try await compressedState(goal: .smallest)
        #expect(state.totalOutputBytes < state.totalOriginalBytes)
    }

    @Test("Clicking a tile (open panel) runs the same path as a drop")
    func tileClick() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let file = try Fixtures.photo(in: dir)
        state.openPanelOverride = { [file] }
        state.chooseFiles(for: .auto)
        #expect(await Fixtures.waitUntil { state.phase == .results })
    }

    @Test("Copy puts the result file URLs on the pasteboard")
    func copy() async throws {
        let (state, _) = try await compressedState()
        let board = NSPasteboard(name: NSPasteboard.Name("ControlTests-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        state.copyResults(to: board)
        let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(urls == state.resultURLs)
    }

    @Test("Share without a visible panel reports a message instead of doing nothing")
    func shareWithoutAnchor() async throws {
        let (state, _) = try await compressedState()
        state.share()
        #expect(state.notice != nil)
    }

    @Test("E-Mail under 5 MB opens the default mail program and hides the panel")
    func mailUnderLimit() async throws {
        let (state, _) = try await compressedState()
        var routes: [MailRoute] = []
        state.mailOverride = { route, _ in
            routes.append(route); return .composed(appName: "Test")
        }
        state.mail()
        #expect(routes.count == 1)
        #expect(state.phase == .hidden)
    }

    @Test("E-Mail failure shows a message and keeps the results")
    func mailFailure() async throws {
        let (state, _) = try await compressedState()
        state.mailOverride = { _, _ in .failed(reason: "cancelled") }
        state.mail()
        #expect(state.notice != nil)
        #expect(state.phase == .results)
        #expect(!state.results.isEmpty)
    }

    @Test("Email over 5 MB offers shrinking; “Shrink to 5 MB for email” shrinks and then composes")
    func mailOverLimit() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let files = try (0..<4).map { try Fixtures.photo(in: dir, name: "large\($0).jpg", width: 4000, height: 3000, noise: 60) }
        state.receiveDrop(files, goal: .auto)
        #expect(await Fixtures.waitUntil(.seconds(90)) { state.phase == .results })
        try #require(state.totalOutputBytes > 5_000_000, "fixture must exceed 5 MB, is \(state.totalOutputBytes)")
        var composed = 0
        state.mailOverride = { _, _ in
            composed += 1; return .composed(appName: "Test")
        }
        state.mail()
        #expect(state.phase == .mailOffer)
        #expect(composed == 0)
        state.shrinkForMail()
        #expect(await Fixtures.waitUntil(.seconds(90)) { composed == 1 })
        #expect(state.totalOutputBytes <= 5_000_000)
    }

    @Test("“Attach as they are” composes right away")
    func mailAnyway() async throws {
        let (state, _) = try await compressedState()
        var composed = 0
        state.mailOverride = { _, _ in
            composed += 1; return .composed(appName: "Test")
        }
        state.send(.mailPressed(overLimit: true))
        state.composeMail()
        #expect(composed == 1)
    }

    @Test("X on a card removes it and deletes its temporary file; the last one hides the panel")
    func removeCard() async throws {
        let (state, _) = try await compressedState(files: 2)
        let first = try #require(state.items.first)
        let file = try #require(first.result?.outputURL)
        state.remove(first.id)
        #expect(state.items.count == 1)
        #expect(await Fixtures.waitUntil(.seconds(5)) { !FileManager.default.fileExists(atPath: file.path) })
        state.remove(try #require(state.items.first).id)
        #expect(state.phase == .hidden)
    }

    @Test("Done and the header X hide the panel")
    func done() async throws {
        let (state, _) = try await compressedState()
        state.hidePanel()
        #expect(state.phase == .hidden)
    }

    @Test("Cancel stops a batch; nothing stays running")
    func cancel() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let files = try (0..<6).map { try Fixtures.photo(in: dir, name: "c\($0).jpg", width: 3000, height: 2000) }
        state.receiveDrop(files, goal: .auto)
        #expect(await Fixtures.waitUntil { state.isProcessing })
        state.cancel()
        #expect(await Fixtures.waitUntil { !state.isProcessing })
        #expect(state.items.allSatisfy { $0.state.isTerminal })
        #expect(state.phase == .results)
    }

    @Test("Drag-out success hides the panel")
    func dragOut() async throws {
        let (state, _) = try await compressedState()
        state.dragOutEnded(success: true)
        #expect(state.phase == .hidden)
    }

    @Test("Password field: an encrypted PDF asks for the password and is processed after unlocking")
    func pdfPassword() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let pdf = try Fixtures.encryptedPDF(in: dir, password: "secret")
        state.receiveDrop([pdf], goal: .auto)
        #expect(await Fixtures.waitUntil { state.items.first?.needsPassword == true })
        state.unlock(try #require(state.items.first).id, password: "secret")
        #expect(await Fixtures.waitUntil { state.items.first?.state.isTerminal == true && state.items.first?.needsPassword == false })
    }

    @Test("Combine into one PDF: PDF + images in the chosen order become one new card; the single cards stay")
    func mergeIntoPDF() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let pdf = try Fixtures.encryptedPDF(in: dir, password: "secret")
        let photo = try Fixtures.photo(in: dir, name: "a.jpg")
        let photo2 = try Fixtures.photo(in: dir, name: "b.jpg", width: 800, height: 1200)
        state.receiveDrop([pdf], goal: .auto)
        #expect(await Fixtures.waitUntil { state.items.first?.needsPassword == true })
        #expect(!state.canMerge)
        let locked = try #require(state.items.first)
        state.unlock(locked.id, password: "secret")
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 1 })
        state.receiveDrop([photo, photo2], goal: .auto)
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 3 })
        #expect(state.canMerge)

        state.requestMerge()
        #expect(state.phase == .mergeSetup)
        #expect(state.mergeItems.map(\.name) == ["a.jpg", "b.jpg", "locked.pdf"])
        state.moveMergeItems(from: [2], to: 0)
        let last = try #require(state.mergeItems.last)
        state.moveMergeItem(last.id, by: -1)
        #expect(state.mergeItems.map(\.name) == ["locked.pdf", "b.jpg", "a.jpg"])
        #expect(state.mergeWarnings.encrypted == 1)

        state.createMergedPDF()
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 4 })
        let merged = try #require(state.items.first)
        #expect(merged.name.hasSuffix(".pdf"))
        let info = try #require(state.mergeInfos[merged.sourceURL])
        #expect(info.pageCount == 3 && info.sourceCount == 3)
        #expect(info.notes.contains(.passwordRemoved))
        let mergedResult = try #require(merged.result)
        let document = try #require(PDFDocument(url: mergedResult.outputURL))
        #expect(document.pageCount == 3 && !document.isEncrypted)
        let second = try #require(document.page(at: 1)?.bounds(for: .mediaBox))
        let third = try #require(document.page(at: 2)?.bounds(for: .mediaBox))
        #expect(second.height > second.width && third.width > third.height)

        state.finishSession()
        #expect(state.mergeInfos.isEmpty && state.items.isEmpty)
    }

    @Test("Combine into one PDF at a size: the merged card reaches the target or says it was not reachable")
    func mergeToSize() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        state.settings.targetChoice = .oneMB
        let dir = try Fixtures.folder()
        let urls = try (0..<3).map { try Fixtures.photo(in: dir, name: "g\($0).jpg", width: 3000, height: 2000, noise: 60) }
        state.receiveDrop(urls, goal: .auto)
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 3 })
        state.requestMerge()
        state.mergeFitsSize = true
        state.createMergedPDF()
        #expect(await Fixtures.waitUntil(.seconds(120)) { state.phase == .results && state.results.count == 4 })
        let merged = try #require(state.items.first?.result)
        #expect(merged.outputBytes <= 1_000_000 || merged.missedTarget)
        #expect(state.mergeInfos[merged.sourceURL]?.target == 1_000_000)
    }

    @Test("A second drop is added on top of the open results instead of replacing them")
    func appendOrder() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let first = try Fixtures.photo(in: dir, name: "erstes.jpg")
        let second = try Fixtures.photo(in: dir, name: "zweites.jpg")
        state.receiveDrop([first], goal: .auto)
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 1 })
        state.receiveDrop([second], goal: .smallest)
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 2 })
        #expect(state.items.map(\.sourceURL.lastPathComponent) == ["zweites.jpg", "erstes.jpg"])
        #expect(state.items.map(\.goal) == [.smallest, .auto])
        let third = try Fixtures.photo(in: dir, name: "drittes.jpg")
        state.openPanelOverride = { [third] }
        state.chooseFilesThenGoal()
        state.choose(.auto)
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 3 })
        #expect(state.items.first?.sourceURL.lastPathComponent == "drittes.jpg")
        state.finishSession()
        #expect(state.items.isEmpty)
        #expect(state.phase == .hidden)
        state.receiveDrop([first], goal: .auto)
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 1 })
    }

    @Test("The e-mail 5 MB check counts all cards of the session")
    func combinedMailLimit() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        var routes = 0
        state.mailOverride = { _, _ in
            routes += 1; return .composed(appName: "Test")
        }
        for index in 0..<8 {
            let file = try Fixtures.photo(in: dir, name: "teil\(index).jpg", width: 1600, height: 1200, noise: 60)
            state.receiveDrop([file], goal: .auto)
            #expect(await Fixtures.waitUntil(.seconds(90)) { state.phase == .results && state.results.count == index + 1 })
        }
        let perFile = state.results.map(\.outputBytes)
        try #require(perFile.allSatisfy { $0 < 5_000_000 } && state.totalOutputBytes > 5_000_000, "fixture: \(perFile)")
        state.mail()
        #expect(state.phase == .mailOffer)
        #expect(routes == 0)
    }

    @Test("X on a finished card works while another card is still being processed")
    func removeWhileProcessing() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        state.receiveDrop([try Fixtures.photo(in: dir, name: "small.jpg", width: 800, height: 600)], goal: .auto)
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 1 })
        let finished = try #require(state.items.first)
        let big = try (0..<4).map { try Fixtures.photo(in: dir, name: "large\($0).jpg", width: 4000, height: 3000) }
        state.receiveDrop(big, goal: .auto)
        #expect(await Fixtures.waitUntil { state.isProcessing })
        state.remove(finished.id)
        #expect(!state.items.contains { $0.id == finished.id })
        #expect(state.isProcessing)
        #expect(await Fixtures.waitUntil(.seconds(90)) { !state.isProcessing })
        #expect(state.results.count == 4)
        #expect(await Fixtures.waitUntil { state.phase == .results })
    }

    @Test("Choose files… → goal choice → result; Cancel in the goal choice returns to the results")
    func chooseFiles() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let file = try Fixtures.photo(in: dir)
        state.openPanelOverride = { [file] }
        state.chooseFilesThenGoal()
        #expect(state.phase == .choosingGoal)
        #expect(state.pendingURLs == [file])
        state.choose(.auto)
        #expect(await Fixtures.waitUntil { state.phase == .results })

        state.chooseFilesThenGoal()
        state.cancelGoalChoice()
        #expect(state.phase == .results)
        #expect(state.pendingURLs.isEmpty)

        state.hidePanel()
        state.chooseFilesThenGoal()
        state.cancelGoalChoice()
        #expect(state.phase == .hidden)

        state.openPanelOverride = { nil }
        state.chooseFilesThenGoal()
        #expect(state.phase == .hidden)
    }

    @Test("Share from the menu-bar window shows the results in the panel")
    func menuShare() async throws {
        let (state, _) = try await compressedState()
        state.hidePanel()
        state.shareFromMenu()
        #expect(state.phase == .results)
    }

    @Test("Entfernen in the menu-bar window removes everything")
    func menuRemove() async throws {
        let (state, _) = try await compressedState(files: 2)
        state.removeAll()
        #expect(state.items.isEmpty)
        #expect(state.phase == .hidden)
    }

    @Test("Verlauf is filled after a batch")
    func history() async throws {
        let (state, _) = try await compressedState()
        state.reloadHistory()
        #expect(await Fixtures.waitUntil(.seconds(5)) { !state.history.isEmpty })
    }

    @Test(
        "Live: the Apple Mail compose service always reports an outcome",
        .enabled(if: ProcessInfo.processInfo.environment["SMALLARIZO_LIVE_MAIL"] == "1"))
    func liveMail() async throws {
        let dir = try Fixtures.folder()
        let file = try Fixtures.photo(in: dir, width: 200, height: 150)
        let composer = MailComposer()
        var outcome: MailOutcome?
        composer.compose([file], recipient: nil, route: .appleMailCompose, sourceWindow: nil, timeout: .seconds(8)) { outcome = $0 }
        #expect(await Fixtures.waitUntil(.seconds(12)) { outcome != nil })
        print("LIVE MAIL OUTCOME: \(String(describing: outcome))")
    }
}

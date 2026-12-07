import AppKit
import DropKit
import Foundation
import SwiftUI
import Testing

@testable import Smallarizo

@Suite("Paste with ⌘V", .serialized)
@MainActor
struct PasteTests {
    private func board() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("PasteTests-\(UUID().uuidString)"))
    }

    private func openState() -> AppState {
        let state = Fixtures.makeState(removalDelay: .zero)
        state.send(.hotKey(hasItems: false))
        return state
    }

    @Test("Image data becomes “Pasted image …”, goes through the goal choice and highlights Copy")
    func imageData() async throws {
        let state = openState()
        let dir = try Fixtures.folder()
        let photo = try Fixtures.photo(in: dir, name: "quelle.png")
        let pasteboard = board()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(try Data(contentsOf: photo), forType: .png)
        state.paste(from: pasteboard)
        #expect(await Fixtures.waitUntil(.seconds(5)) { state.phase == .choosingGoal })
        let url = try #require(state.pendingURLs.first)
        #expect(["Eingefügtes Bild", "Pasted image"].contains { url.lastPathComponent.hasPrefix($0) } && url.pathExtension == "png")
        state.choose(.auto)
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 1 })
        #expect(state.hasPastedResults)
        state.finishSession()
        #expect(!state.hasPastedResults)
    }

    @Test("Copied files are taken like a drop")
    func fileURL() throws {
        let state = openState()
        let dir = try Fixtures.folder()
        let photo = try Fixtures.photo(in: dir)
        let pasteboard = board()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([photo as NSURL])
        state.paste(from: pasteboard)
        #expect(state.pendingURLs == [photo])
    }

    @Test("Text only: a hint, nothing else happens; a closed panel ignores ⌘V")
    func nothingToPaste() {
        let state = openState()
        let pasteboard = board()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("Hello", forType: .string)
        state.paste(from: pasteboard)
        #expect(state.notice != nil)
        #expect(state.phase == .dropZone)
        let closed = Fixtures.makeState()
        closed.paste(from: pasteboard)
        #expect(closed.notice == nil && closed.phase == .hidden)
    }

    @Test("⌘V in the panel calls the paste action; other keys do not")
    func keyEquivalent() throws {
        let panel = FloatingPanel(rootView: EmptyView())
        var pastes = 0
        panel.onPaste = { pastes += 1 }
        func key(_ characters: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: panel.windowNumber,
                    context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 9))
        }
        #expect(panel.performKeyEquivalent(with: try key("v", .command)))
        #expect(!panel.performKeyEquivalent(with: try key("v", [.command, .shift])))
        #expect(!panel.performKeyEquivalent(with: try key("c", .command)))
        panel.paste(nil)
        #expect(pastes == 2)
    }
}

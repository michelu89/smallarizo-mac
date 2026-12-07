import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Storage
import Testing

@testable import Smallarizo

@Suite("Finder service, Open with, screenshots", .serialized)
@MainActor
struct ExternalEntryTests {
    @Test("The Finder service hands the selection to the goal choice (same path as Choose files…)")
    func service() throws {
        let state = Fixtures.makeState()
        let dir = try Fixtures.folder()
        let file = dir.appendingPathComponent("a.png")
        Fixtures.screenshotPNG(to: file)
        let board = NSPasteboard(name: NSPasteboard.Name("Service-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([file as NSURL])
        let provider = ServiceProvider()
        provider.state = state
        var error: NSString?
        provider.shrinkFiles(board, userData: nil, error: &error)
        #expect(error == nil)
        #expect(state.phase == .choosingGoal)
        #expect(state.pendingURLs == [file])

        let empty = NSPasteboard(name: NSPasteboard.Name("Service-\(UUID().uuidString)"))
        defer { empty.releaseGlobally() }
        empty.clearContents()
        let other = Fixtures.makeState()
        provider.state = other
        provider.shrinkFiles(empty, userData: nil, error: &error)
        #expect(error != nil)
        #expect(other.phase == .hidden)
    }

    @Test("Open With uses the same goal choice")
    func openWith() throws {
        let state = Fixtures.makeState()
        let dir = try Fixtures.folder()
        let file = dir.appendingPathComponent("b.png")
        Fixtures.screenshotPNG(to: file)
        state.receiveExternal([file, URL(string: "https://example.invalid/x.png")!])
        #expect(state.phase == .choosingGoal)
        #expect(state.pendingURLs == [file])
    }

    @Test("The app is never the default for images or PDFs")
    func notDefaultHandler() {
        for type in ["public.jpeg", "public.png", "com.adobe.pdf"] {
            let app = NSWorkspace.shared.urlForApplication(toOpen: .init(type)!)
            #expect(app?.lastPathComponent != "Smallarizo.app")
        }
    }

    @Test("A new screenshot in the watched folder is compressed and offered; older files are not")
    func watcherOffersNewScreenshots() async throws {
        let defaults = Fixtures.defaults()
        let state = Fixtures.makeState(defaults: defaults)
        let dir = try Fixtures.folder()
        Fixtures.screenshotPNG(to: dir.appendingPathComponent("schon da.png"))
        try BookmarkStoreProbe.add(dir, defaults: defaults)
        state.settings.autoScreenshots = true
        let watcher = ScreenshotWatcher(state: state, defaults: defaults)
        state.screenshotWatcher = watcher
        watcher.resumeIfEnabled()
        #expect(watcher.isWatching)

        let temp = dir.appendingPathComponent(".neu.png")
        Fixtures.screenshotPNG(to: temp)
        try FileManager.default.moveItem(at: temp, to: dir.appendingPathComponent("Bildschirmfoto neu.png"))
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 1 })
        #expect(state.results.first?.sourceURL.lastPathComponent == "Bildschirmfoto neu.png")
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Bildschirmfoto neu.png").path))
        watcher.disable(note: nil)
    }

    @Test("A burst of screenshots becomes one batch")
    func burst() async throws {
        let defaults = Fixtures.defaults()
        let state = Fixtures.makeState(defaults: defaults)
        let dir = try Fixtures.folder()
        try BookmarkStoreProbe.add(dir, defaults: defaults)
        state.settings.autoScreenshots = true
        let watcher = ScreenshotWatcher(state: state, defaults: defaults)
        watcher.resumeIfEnabled()
        for index in 0..<3 {
            Fixtures.screenshotPNG(to: dir.appendingPathComponent("Serie \(index).png"))
            try await Task.sleep(for: .milliseconds(300))
        }
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 3 })
        #expect(state.batchNumber == 1)
        watcher.disable(note: nil)
    }

    @Test("A screenshot still being written is checked again instead of being missed")
    func slowScreenshot() async throws {
        let defaults = Fixtures.defaults()
        let state = Fixtures.makeState(defaults: defaults)
        let dir = try Fixtures.folder()
        try BookmarkStoreProbe.add(dir, defaults: defaults)
        state.settings.autoScreenshots = true
        let watcher = ScreenshotWatcher(state: state, defaults: defaults)
        watcher.resumeIfEnabled()
        let finished = dir.appendingPathComponent(".fertig.png")
        Fixtures.screenshotPNG(to: finished)
        let target = dir.appendingPathComponent("Langsam.png")
        #expect(FileManager.default.createFile(atPath: target.path, contents: nil))
        try await Task.sleep(for: .milliseconds(1500))
        let handle = try FileHandle(forWritingTo: target)
        try handle.write(contentsOf: try Data(contentsOf: finished))
        try handle.close()
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 1 })
        watcher.disable(note: nil)
    }

    @Test("A moved or deleted folder switches the setting off with a note")
    func staleFolder() async throws {
        let defaults = Fixtures.defaults()
        let state = Fixtures.makeState(defaults: defaults)
        let dir = try Fixtures.folder()
        try BookmarkStoreProbe.add(dir, defaults: defaults)
        state.settings.autoScreenshots = true
        let watcher = ScreenshotWatcher(state: state, defaults: defaults)
        watcher.resumeIfEnabled()
        #expect(watcher.isWatching)
        try FileManager.default.removeItem(at: dir)
        #expect(await Fixtures.waitUntil(.seconds(5)) { !state.settings.autoScreenshots })
        #expect(state.notice != nil)
        #expect(!watcher.isWatching)

        state.settings.autoScreenshots = true
        state.notice = nil
        let relaunched = ScreenshotWatcher(state: state, defaults: defaults)
        relaunched.resumeIfEnabled()
        #expect(!relaunched.isWatching)
        #expect(!state.settings.autoScreenshots)
        #expect(state.notice != nil)
    }
}

enum BookmarkStoreProbe {
    static func add(_ folder: URL, defaults: UserDefaults) throws {
        try BookmarkStore(defaults: defaults, key: "screenshotFolderBookmark").add(folder)
    }
}

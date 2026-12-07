import AppKit
import DropKit
import Foundation
import SwiftUI
import Testing

@testable import Smallarizo

@Suite("Edge handle and panel position")
@MainActor
struct PanelPositionTests {
    @Test("Position and handle switch are stored and restored; defaults are right and on")
    func persistence() {
        let defaults = Fixtures.defaults()
        let first = AppSettings(defaults: defaults)
        #expect(first.panelPosition == .right)
        #expect(first.showsEdgeHandle)
        first.panelPosition = .bottomLeft
        first.showsEdgeHandle = false
        let second = AppSettings(defaults: defaults)
        #expect(second.panelPosition == .bottomLeft)
        #expect(!second.showsEdgeHandle)
        #expect(first.screenMode == .followMouse)
        first.screenMode = .main
        #expect(AppSettings(defaults: defaults).screenMode == .main)
    }

    @Test("Clicking the handle opens the panel and clicking again closes it; the handle stays visible")
    func handleToggle() {
        let state = Fixtures.makeState()
        let controller = PanelController(state: state)
        state.panelController = controller
        #expect(PanelController.showsHandle(enabled: true))
        #expect(!PanelController.showsHandle(enabled: false))
        controller.toggleFromHandle()
        #expect(state.phase == .dropZone)
        #expect(controller.isPinnedOpen)
        controller.toggleFromHandle()
        #expect(state.phase == .hidden)
        #expect(!controller.isPinnedOpen)
    }

    @Test("Changing the position through the app state updates the settings")
    func stateBinding() {
        let state = Fixtures.makeState()
        state.panelPosition = .top
        state.showsEdgeHandle = false
        #expect(state.settings.panelPosition == .top)
        #expect(!state.settings.showsEdgeHandle)
    }

    @Test("The glass panel aligns to the chosen edge and keeps a small gap to the screen edge")
    func layout() {
        #expect(PanelRootView.alignment(for: .bottomLeft) == .bottomLeading)
        #expect(PanelRootView.alignment(for: .right) == .trailing)
        #expect(PanelRootView.alignment(for: .top) == .top)
        let insets = PanelRootView.insets(for: .left)
        #expect(insets.leading == PanelRootView.screenGap && insets.trailing == PanelRootView.shadowRoom)
    }

    @Test("All eight positions appear in the picker grid exactly once")
    func grid() {
        let all = PanelPosition.grid.flatMap { $0 }.compactMap { $0 }
        #expect(Set(all) == Set(PanelPosition.allCases) && all.count == 8)
    }

    @Test("Real panel survives rapid state, position and size changes without a layout loop")
    func stress() async throws {
        let state = Fixtures.makeState()
        let controller = PanelController(state: state)
        state.panelController = controller
        let dir = try Fixtures.folder()
        let photo = try Fixtures.photo(in: dir)
        for round in 0..<3 {
            for position in PanelPosition.allCases {
                state.panelPosition = position
                state.send(.dragBegan)
                try await Task.sleep(for: .milliseconds(30))
                state.send(.dragEndedWithoutDrop)
                state.send(.dragBegan)
                try await Task.sleep(for: .milliseconds(30))
            }
            state.receiveDrop([photo], goal: .auto)
            #expect(await Fixtures.waitUntil { state.phase == .results })
            state.send(.dragBeganWithResults)
            try await Task.sleep(for: .milliseconds(50))
            state.send(.dragEndedWithoutDrop)
            state.showsEdgeHandle = round % 2 == 0
            state.finishSession()
            try await Task.sleep(for: .milliseconds(100))
        }
        for position in PanelPosition.allCases {
            state.panelPosition = position
            controller.toggleFromHandle()
            try await Task.sleep(for: .milliseconds(30))
            controller.toggleFromHandle()
        }
        state.panelPosition = .right
        state.showsEdgeHandle = true
        #expect(!state.isPanelPresented)
    }

    @Test("Done keeps the cards during the slide-out; dropping the same file right away still works")
    func finishThenRedrop() async throws {
        let state = Fixtures.makeState()
        let controller = PanelController(state: state)
        state.panelController = controller
        let dir = try Fixtures.folder()
        let photo = try Fixtures.photo(in: dir)
        state.receiveDrop([photo], goal: .auto)
        #expect(await Fixtures.waitUntil { state.phase == .results })
        state.finishSession()
        #expect(state.phase == .hidden)
        #expect(state.shownPhase == .results)
        #expect(state.items.count == 1)
        state.receiveDrop([photo], goal: .auto)
        #expect(await Fixtures.waitUntil { state.phase == .results && state.results.count == 1 })
        try await Task.sleep(for: .milliseconds(700))
        #expect(state.items.count == 1)
        state.finishSession()
        #expect(await Fixtures.waitUntil(.seconds(3)) { state.items.isEmpty })
    }

    @Test("Transitions animate inside a fixed window: no window resize between open and close")
    func noWindowResize() async throws {
        let state = Fixtures.makeState()
        let controller = PanelController(state: state)
        state.panelController = controller
        let dir = try Fixtures.folder()
        let photo = try Fixtures.photo(in: dir)
        controller.toggleFromHandle()
        try await Task.sleep(for: .milliseconds(300))
        let frame = controller.window.frame
        var resizes = 0
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification, object: controller.window, queue: nil
        ) { _ in MainActor.assumeIsolated { resizes += 1 } }
        defer { NotificationCenter.default.removeObserver(observer) }
        state.receiveDrop([photo], goal: .auto)
        #expect(await Fixtures.waitUntil { state.phase == .results })
        state.send(.dragBeganWithResults)
        try await Task.sleep(for: .milliseconds(350))
        state.send(.dragEndedWithoutDrop)
        state.requestMerge()
        state.cancelMerge()
        try await Task.sleep(for: .milliseconds(350))
        #expect(resizes == 0)
        #expect(controller.window.frame == frame)
        controller.toggleFromHandle()
    }

    @Test("The handle moves to the screen where the panel opened; main mode keeps both on the first screen")
    func handleFollowsPanel() async throws {
        let state = Fixtures.makeState()
        let controller = PanelController(state: state)
        state.panelController = controller
        controller.toggleFromHandle()
        try await Task.sleep(for: .milliseconds(200))
        let screen = try #require(controller.activeScreen)
        #expect(screen.visibleFrame.insetBy(dx: -1, dy: -1).contains(controller.window.frame))
        controller.toggleFromHandle()
        state.screenMode = .main
        #expect(controller.activeScreen == NSScreen.screens.first)
        state.screenMode = .followMouse
    }

    @Test("The very first show starts from the same window frame as every later one, for all positions")
    func firstShowLikeLater() async throws {
        for position in PanelPosition.allCases {
            let state = Fixtures.makeState()
            state.settings.panelPosition = position
            state.settings.screenMode = .main
            let controller = PanelController(state: state)
            state.panelController = controller
            let screen = try #require(controller.activeScreen)
            let expected = PanelPlacement.canvasFrame(for: position, width: 340, in: screen.visibleFrame)
            #expect(controller.window.frame == expected, "\(position) before first show")
            controller.toggleFromHandle()
            #expect(controller.window.frame == expected, "\(position) first show")
            controller.toggleFromHandle()
            try await Task.sleep(for: .milliseconds(500))
            controller.toggleFromHandle()
            #expect(controller.window.frame == expected, "\(position) second show")
            controller.toggleFromHandle()
        }
    }

    @Test("Settings → position changes (Oben and all others) with the panel open or closed never loop or crash")
    func settingsPositionChanges() async throws {
        let state = Fixtures.makeState()
        let controller = PanelController(state: state)
        state.panelController = controller
        for round in 0..<2 {
            for position in PanelPosition.allCases + [.top, .bottom, .top] {
                state.panelPosition = position
                try await Task.sleep(for: .milliseconds(40))
                let screen = try #require(controller.activeScreen)
                #expect(controller.window.frame == PanelPlacement.canvasFrame(for: position, width: 340, in: screen.visibleFrame))
            }
            controller.toggleFromHandle()
            for position in [PanelPosition.top, .right, .top, .bottomLeft, .top] {
                state.panelPosition = position
                state.showsEdgeHandle.toggle()
                try await Task.sleep(for: .milliseconds(60))
            }
            controller.toggleFromHandle()
            state.showsEdgeHandle = round == 0
            try await Task.sleep(for: .milliseconds(500))
        }
        state.panelPosition = .right
        state.showsEdgeHandle = true
    }
}

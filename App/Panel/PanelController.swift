import AppKit
import CoreEngine
import DropKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SizeSink {
    var handler: ((CGSize) -> Void)?
}

@MainActor
final class PanelController {
    static let idleTimeout: Duration = .seconds(120)

    private let state: AppState
    private let panel: FloatingPanel
    private let handle: HandlePanel
    private var screenObserver: NSObjectProtocol?
    private let monitor = DragMonitor()
    private var dropCountAtDragStart = 0
    private var idleTask: Task<Void, Never>?
    private var orderOutTask: Task<Void, Never>?
    private(set) var isPinnedOpen = false
    private(set) var activeScreenFrame: NSRect?
    private var pointerMonitors: [Any] = []

    init(state: AppState) {
        self.state = state
        let sizeSink = SizeSink()
        panel = FloatingPanel(rootView: PanelRootView(sizeSink: sizeSink).environment(state).environment(\.locale, Formatting.locale))
        sizeSink.handler = { [weak panel] size in panel?.fit(contentSize: size) }
        handle = HandlePanel(rootView: EdgeHandleView().environment(state))
        handle.onClick = { [weak self] in self?.toggleFromHandle() }
        panel.onPaste = { [weak state] in state?.paste() }
        panel.position = state.settings.panelPosition

        monitor.supportedTypes = Self.supportedTypes
        monitor.onUnsupportedDrag = { [weak state] in state?.flashUnsupportedDrag() }
        monitor.onFileDragBegan = { [weak self] in self?.fileDragBegan() }
        monitor.onDragEnded = { [weak self] in self?.fileDragEnded() }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutChanged() }
        }
        panel.place(on: activeScreen)
        panel.contentView?.layoutSubtreeIfNeeded()
        updateHandle()
    }

    static let supportedTypes: [UTType] = [
        .jpeg, .png, .heic, .heif, .webP, .pdf, .tiff, .bmp, .gif, .svg, ImageKind.avifType, ImageKind.jxlType,
    ]

    static func showsHandle(enabled: Bool) -> Bool { enabled }

    var activeScreen: NSScreen? {
        let screens = NSScreen.screens
        if let frame = activeScreenFrame, let match = screens.first(where: { $0.frame == frame }) { return match }
        return screens.first ?? NSScreen.main
    }

    func screenModeChanged() {
        activeScreenFrame = state.settings.screenMode == .main ? NSScreen.screens.first?.frame : activeScreenFrame
        layoutChanged()
    }

    func layoutChanged() {
        panel.position = state.settings.panelPosition
        if let frame = activeScreenFrame, !NSScreen.screens.contains(where: { $0.frame == frame }) { activeScreenFrame = nil }
        panel.place(on: activeScreen)
        updateHandle()
    }

    private func updateHandle() {
        guard Self.showsHandle(enabled: state.settings.showsEdgeHandle) else {
            handle.orderOut(nil)
            return
        }
        handle.place(state.settings.panelPosition, on: activeScreen)
        handle.orderFrontRegardless()
    }

    var window: NSWindow { panel }
    var contentView: NSView? { panel.contentView }

    func setMonitoring(enabled: Bool) {
        if enabled { monitor.start() } else { monitor.stop() }
        Log.panel.info("drag monitor \(enabled ? "on" : "off", privacy: .public)")
    }

    func sync(visible: Bool, wasVisible: Bool) {
        if visible {
            orderOutTask?.cancel()
            orderOutTask = nil
            if !panel.isVisible {
                prepareForShow()
                panel.orderFrontRegardless()
                startPointerTracking()
            }
            if Self.showsHandle(enabled: state.settings.showsEdgeHandle) { handle.orderFrontRegardless() }
        } else if wasVisible {
            isPinnedOpen = false
            idleTask?.cancel()
            orderOutTask?.cancel()
            orderOutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard let self, !Task.isCancelled, !self.state.isPanelPresented else { return }
                self.stopPointerTracking()
                self.panel.orderOut(nil)
                self.updateHandle()
            }
        }
    }

    private func startPointerTracking() {
        guard pointerMonitors.isEmpty else { return }
        panel.updateMousePassThrough()
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: events,
            handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.panel.updateMousePassThrough() }
            })
        {
            pointerMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: events,
            handler: { [weak self] event in
                MainActor.assumeIsolated { self?.panel.updateMousePassThrough() }
                return event
            })
        {
            pointerMonitors.append(local)
        }
    }

    private func stopPointerTracking() {
        for monitor in pointerMonitors { NSEvent.removeMonitor(monitor) }
        pointerMonitors = []
    }

    func prepareForShow() {
        guard !panel.isVisible else { return }
        let screen = PanelPlacement.screen(for: state.settings.screenMode) ?? activeScreen
        activeScreenFrame = screen?.frame
        panel.position = state.settings.panelPosition
        panel.place(on: screen)
        panel.contentView?.layoutSubtreeIfNeeded()
        updateHandle()
    }

    func toggleFromHandle() {
        state.send(.hotKey(hasItems: !state.items.isEmpty))
        isPinnedOpen = state.isPanelPresented
        if isPinnedOpen {
            idleTask?.cancel()
            panel.makeKey()
        }
    }

    func toggleAtCursor() {
        state.send(.hotKey(hasItems: !state.items.isEmpty))
    }

    func resultShown(timeout: Duration = PanelController.idleTimeout) {
        idleTask?.cancel()
        guard !isPinnedOpen else { return }
        idleTask = Task { @MainActor [weak self] in
            var idle: Duration = .zero
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled, self.state.isPanelPresented else { return }
                if NSMouseInRect(NSEvent.mouseLocation, self.panel.visibleContentFrame, false) || self.state.isProcessing {
                    idle = .zero
                } else {
                    idle += .seconds(2)
                }
                if idle >= timeout {
                    Log.panel.info("idle timeout")
                    self.state.send(.idleTimeout)
                    return
                }
            }
        }
    }

    func dragOutStarted() {
        monitor.isSuppressed = true
    }

    func dragOutEnded() {
        monitor.isSuppressed = false
        monitor.reset()
    }

    func dropReceived() {
        monitor.reset()
    }

    private func fileDragBegan() {
        dropCountAtDragStart = state.dropCount
        idleTask?.cancel()
        Log.panel.info("file drag began")
        state.dragStarted(with: Self.draggedTypes())
        state.send(state.items.isEmpty ? .dragBegan : .dragBeganWithResults)
    }

    static func draggedTypes() -> [UTType] {
        let urls = NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.compactMap { url in
            (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? UTType(filenameExtension: url.pathExtension)
        }
    }

    private func fileDragEnded() {
        state.dragFinished()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self else { return }
            guard self.state.dropCount == self.dropCountAtDragStart else { return }
            Log.panel.info("file drag ended without drop")
            self.state.send(.dragEndedWithoutDrop)
            if self.state.phase == .results { self.resultShown() }
        }
    }
}

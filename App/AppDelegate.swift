import AppKit
import Storage

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var panelController: PanelController?
    private let hotKeys = GlobalHotKey()
    private let serviceProvider = ServiceProvider()
    private var screenshotWatcher: ScreenshotWatcher?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let inbox = AppState.inboxRoot
        let legacyInbox = AppState.legacyInboxRoot
        Task.detached(priority: .utility) {
            Cleanup.removeResults()
            Cleanup.removeResults(in: inbox)
            Cleanup.removeResults(in: legacyInbox)
            Cleanup.enforceSizeCap()
        }
        let controller = PanelController(state: state)
        panelController = controller
        state.panelController = controller
        controller.setMonitoring(enabled: state.autoShowPanel)

        hotKeys.onPress = { [weak controller] in controller?.toggleAtCursor() }
        applyHotKey()

        serviceProvider.state = state
        NSApp.servicesProvider = serviceProvider
        NSUpdateDynamicServices()

        let watcher = ScreenshotWatcher(state: state)
        screenshotWatcher = watcher
        state.screenshotWatcher = watcher
        watcher.resumeIfEnabled()

        state.saveOptions.load()
        state.reloadHistory()
        AppStateBridge.shared = state
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { [state] in
            await state.prepareForTermination()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Log.menu.info("open with: \(urls.count) items")
        state.receiveExternal(urls)
    }

    func applyHotKey() {
        hotKeys.register(state.settings.hotKey)
    }
}

@MainActor
enum AppStateBridge {
    static weak var shared: AppState?
}

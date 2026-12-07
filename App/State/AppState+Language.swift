import AppKit

extension AppState {
    func restartApp() {
        if !items.isEmpty {
            let alert = NSAlert()
            alert.messageText = String(localized: "Restart Smallarizo?")
            alert.informativeText = String(localized: "Open results will be closed. They stay in the history for 24 hours.")
            alert.addButton(withTitle: String(localized: "Restart"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    func openLanguageSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
}

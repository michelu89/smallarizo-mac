import AppKit
import Foundation

enum MailRoute: Equatable {
    case appleMailCompose
    case openWith(appURL: URL, name: String)
    case sharePicker

    static let appleMailBundleID = "com.apple.mail"

    static func decide(defaultMailApp: (url: URL, bundleID: String?, name: String)?, composeAvailable: Bool) -> MailRoute {
        guard let app = defaultMailApp else {
            return composeAvailable ? .appleMailCompose : .sharePicker
        }
        if app.bundleID == appleMailBundleID {
            return composeAvailable ? .appleMailCompose : .openWith(appURL: app.url, name: app.name)
        }
        return .openWith(appURL: app.url, name: app.name)
    }

    static func defaultMailApp() -> (url: URL, bundleID: String?, name: String)? {
        guard let mailto = URL(string: "mailto:"),
            let url = NSWorkspace.shared.urlForApplication(toOpen: mailto)
        else { return nil }
        let bundle = Bundle(url: url)
        let name =
            (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return (url, bundle?.bundleIdentifier, name)
    }
}

enum MailOutcome: Equatable {
    case composed(appName: String)
    case failed(reason: String)
}

@MainActor
final class MailComposer: NSObject, NSSharingServiceDelegate {
    private var completion: ((MailOutcome) -> Void)?
    private var timeoutTask: Task<Void, Never>?
    private weak var sourceWindow: NSWindow?

    func compose(
        _ urls: [URL], recipient: String?, route: MailRoute, sourceWindow: NSWindow?, timeout: Duration = .seconds(8),
        completion: @escaping (MailOutcome) -> Void
    ) {
        finish(nil)
        self.completion = completion
        self.sourceWindow = sourceWindow
        Log.sharing.info("mail route \(String(describing: route), privacy: .public) with \(urls.count) files")
        switch route {
        case .appleMailCompose:
            guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: urls) else {
                finish(.failed(reason: "unavailable"))
                return
            }
            if let recipient { service.recipients = [recipient] }
            service.delegate = self
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                Log.sharing.error("mail compose timed out")
                self?.finish(.failed(reason: "timeout"))
            }
            NSApp.activate()
            service.perform(withItems: urls)
        case .openWith(let appURL, let name):
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: configuration) { [weak self] _, error in
                Task { @MainActor in
                    if let error {
                        Log.sharing.error("open with mail app failed: \(error.localizedDescription, privacy: .public)")
                        self?.finish(.failed(reason: error.localizedDescription))
                    } else {
                        self?.finish(.composed(appName: name))
                    }
                }
            }
        case .sharePicker:
            finish(.failed(reason: "no mail app"))
        }
    }

    private func finish(_ outcome: MailOutcome?) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let completion else { return }
        self.completion = nil
        if let outcome {
            Log.sharing.info("mail outcome \(String(describing: outcome), privacy: .public)")
            completion(outcome)
        }
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        finish(.composed(appName: "Mail"))
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        Log.sharing.error("mail compose failed: \(error.localizedDescription, privacy: .public)")
        finish(.failed(reason: error.localizedDescription))
    }

    func sharingService(
        _ sharingService: NSSharingService, sourceWindowForShareItems items: [Any],
        sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>
    ) -> NSWindow? {
        sourceWindow
    }
}

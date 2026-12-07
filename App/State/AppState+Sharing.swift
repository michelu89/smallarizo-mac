import AppKit
import Storage

extension AppState {
    func copyResults(to pasteboard: NSPasteboard = .general) {
        let urls = resultURLs
        guard !urls.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(urls.map { $0 as NSURL })
        Log.sharing.info("copied \(urls.count) files")
    }

    func share() {
        let urls = resultURLs
        guard !urls.isEmpty else { return }
        let picker = NSSharingServicePicker(items: urls)
        picker.delegate = sharingDelegate
        if let anchor = shareAnchor, let window = anchor.window, window.isVisible {
            Log.sharing.info("share picker anchored to result")
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        } else if let view = panelController?.contentView, view.window?.isVisible == true {
            Log.sharing.info("share picker anchored to panel")
            picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        } else {
            Log.sharing.error("share picker without anchor")
            notice = "Sharing is not possible right now – please drag the result out."
        }
    }

    func shareFromMenu() {
        send(.showResults)
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            share()
        }
    }

    func mail() {
        guard !resultURLs.isEmpty else { return }
        if MailSizePolicy.shouldOfferShrinking(totalBytes: totalOutputBytes) {
            send(.mailPressed(overLimit: true))
            return
        }
        composeMail()
    }

    func composeMail() {
        send(.mailOfferDismissed)
        let urls = resultURLs
        guard !urls.isEmpty else { return }
        let route = MailRoute.decide(
            defaultMailApp: MailRoute.defaultMailApp(),
            composeAvailable: NSSharingService(named: .composeEmail)?.canPerform(withItems: urls) ?? false
        )
        let handle: (MailOutcome) -> Void = { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .composed:
                self.notice = nil
                self.send(.mailCompleted)
            case .failed:
                self.notice =
                    "A new email could not be opened – choose your mail app in the share menu or drag the files into an email."
                self.share()
            }
        }
        #if DEBUG
        if let override = mailOverride {
            handle(override(route, urls))
            return
        }
        #endif
        mailComposer.compose(
            urls, recipient: settings.trimmedRecipient, route: route, sourceWindow: panelController?.window, completion: handle)
    }

    func runFollowUp() {
        guard let action = followUp, !results.isEmpty, !isProcessing else { return }
        followUp = nil
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            switch action {
            case .mail: composeMail()
            }
        }
    }

    func dragOutStarted() { panelController?.dragOutStarted() }

    func dragOutEnded(success: Bool) {
        panelController?.dragOutEnded()
        Log.sharing.info("drag out ended, success: \(success)")
        if success { send(.dragOutSucceeded) }
    }

    func revealInFinder() {
        let urls = items.compactMap { $0.savedURL ?? $0.result?.outputURL }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
        Log.sharing.info("revealed \(urls.count) files in Finder")
    }
}

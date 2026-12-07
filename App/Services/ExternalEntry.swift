import AppKit
import Foundation

@MainActor
final class ServiceProvider: NSObject {
    weak var state: AppState?

    @objc func shrinkFiles(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = Self.fileURLs(from: pasteboard)
        Log.menu.info("service received \(urls.count) items")
        guard !urls.isEmpty, let state else {
            error.pointee = String(localized: "No images or PDFs selected.") as NSString
            return
        }
        state.receiveExternal(urls)
    }

    nonisolated static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}

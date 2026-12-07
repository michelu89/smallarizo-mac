import AppKit
import DropKit

extension AppState {
    var canPaste: Bool {
        [.dropZone, .results, .addingMore].contains(panel.phase) && !isProcessing
    }

    var hasPastedResults: Bool {
        results.contains { pastedSources.contains($0.sourceURL) }
    }

    func paste(from pasteboard: NSPasteboard = .general) {
        guard canPaste else { return }
        guard DropReader.canRead(pasteboard) else {
            notice = "The clipboard contains no image and no file."
            return
        }
        let folder = Self.newInboxFolder()
        let (urls, promises) = DropReader.references(pasteboard)
        Log.jobs.info("paste: \(urls.count) items, \(promises.count) promises")
        if urls.isEmpty && promises.isEmpty {
            let payloads = DropReader.imagePayloads(pasteboard)
            Task { [weak self] in
                let file = await Background.run { DropReader.write(payloads, into: folder) }
                guard let self else {
                    AppState.removeFolders([folder])
                    return
                }
                self.acceptPasted(file.map { [$0] } ?? [], folder: folder)
            }
            return
        }
        if !promises.isEmpty {
            Task { [weak self] in
                let received = await DropReader.receive(promises, into: folder)
                guard let self else {
                    AppState.removeFolders([folder])
                    return
                }
                self.acceptPasted(urls + received, folder: folder)
            }
            return
        }
        acceptPasted(urls, folder: folder)
    }

    private func acceptPasted(_ urls: [URL], folder: URL) {
        if !urls.contains(where: { $0.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL }) {
            Self.removeFolders([folder])
        }
        guard !urls.isEmpty else {
            notice = "The clipboard contains no image and no file."
            return
        }
        notice = nil
        pastedSources.formUnion(urls)
        askForGoal(urls)
    }
}

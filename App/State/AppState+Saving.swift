import CoreEngine
import Foundation

extension AppState {
    func applySaveMode(to result: JobResult, historyID: UUID) async {
        let mode = settings.saveMode
        let previous = items.first { $0.historyKey == historyID }?.saved
        guard mode != .temporaryOnly else { return }
        guard mode != .nextToOriginal || !Self.isTemporaryOriginal(result.sourceURL) else { return }
        guard result.passThrough == nil else {
            if let previous {
                await saveOptions.remove(previous)
                setSaved(nil, for: historyID)
            }
            return
        }
        switch await saveOptions.apply(mode, to: result, replacing: previous) {
        case .skipped:
            break
        case .saved(let saved):
            setSaved(SavedCopy(url: saved, mode: mode), for: historyID)
            screenshotWatcher?.noteOwnOutput(saved)
        case .failed(let message):
            notice = message
        }
    }

    private func setSaved(_ copy: SavedCopy?, for historyID: UUID) {
        for index in items.indices where items[index].historyKey == historyID {
            items[index].saved = copy
        }
    }
}

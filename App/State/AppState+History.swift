import Foundation
import Storage

extension AppState {
    func reloadHistory() {
        let store = historyStore
        Task {
            let entries = await Background.run { store.entries() }
            self.history = entries
        }
    }

    func clearHistory() {
        history = []
        chainHistory(reloading: false) { $0.removeAll() }
    }

    func forgetHistory(_ ids: [UUID]) {
        guard !ids.isEmpty else { return }
        chainHistory(reloading: true) { $0.remove(ids) }
    }

    private func chainHistory(reloading: Bool, _ work: @escaping @Sendable (HistoryStore) -> Void) {
        let store = historyStore
        let previous = historyChain
        historyChain = Task {
            await previous?.value
            await Background.run { work(store) }
            if reloading { self.reloadHistory() }
        }
    }
}

import CoreEngine
import Storage
import SwiftUI

extension AppState {
    func rerun(
        _ replacements: [(job: Job, previous: FileItem)], batch: BatchTag? = nil, keepsReplaced: Bool = false,
        restoring summary: SessionBatch? = nil
    ) {
        var placed: [(job: Job, previous: FileItem)] = []
        for (job, previous) in replacements {
            guard let index = items.firstIndex(where: { $0.id == previous.id }) else { continue }
            items[index] = FileItem(
                id: job.id, sourceURL: job.sourceURL, goal: job.goal, state: .queued, thumbnail: previous.thumbnail, saved: previous.saved,
                batch: batch ?? previous.batch, job: job, historyID: previous.historyKey)
            placed.append((job, previous))
        }
        guard !placed.isEmpty else { return }
        let jobs = placed.map(\.job)
        let replaced = Dictionary(uniqueKeysWithValues: placed.map { ($0.job.id, $0.previous) })
        track { state in
            await state.runJobs(jobs, replacing: replaced, keepsReplaced: keepsReplaced, restoring: summary)
        }
    }

    func runJobs(
        _ jobs: [Job], replacing replaced: [UUID: FileItem], keepsReplaced: Bool = false, restoring summary: SessionBatch? = nil
    ) async {
        let byID = Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0) })
        var finished = 0
        for await event in scheduler.run(jobs) {
            apply(event)
            guard case .finished(let result) = event, let job = byID[result.jobID] else { continue }
            finished += 1
            prepareBetterQuality(for: result, job: job)
            adopt(result, goal: job.goal, replacing: replaced[result.jobID], keepsReplaced: keepsReplaced)
        }
        for index in items.indices where !items[index].state.isTerminal && byID[items[index].id] != nil {
            items[index].state = .cancelled
        }
        var restoredAny = false
        for (jobID, previous) in replaced where previous.result != nil {
            guard let index = items.firstIndex(where: { $0.id == jobID }), items[index].result == nil else { continue }
            var restored = previous
            restored.saved = items[index].saved
            withAnimation(Design.Motion.standard) { items[index] = restored }
            if keepsReplaced { formatUndo[previous.sourceURL] = nil }
            restoredAny = true
        }
        if restoredAny, let summary { sessionBatch = summary }
        if Task.isCancelled {
            releaseInboxCopies(items.filter { byID[$0.id] != nil && $0.result == nil }.map(\.sourceURL))
        }
        let live = liveResultFolders
        Task.detached(priority: .utility) { Cleanup.enforceSizeCap(keeping: live) }
        Log.jobs.info("batch finished: \(finished) results")
    }

    private func adopt(_ result: JobResult, goal: Goal, replacing previous: FileItem?, keepsReplaced: Bool) {
        guard let item = items.first(where: { $0.id == result.jobID }) else { return }
        makeChosen(result, previous: previous?.result, historyID: item.historyKey, goal: goal)
        guard let previous, let replaced = previous.result, !keepsReplaced else { return }
        swappedItems.remove(previous.id)
        discardOutputs(of: replaced)
    }

    func makeChosen(_ result: JobResult, previous: JobResult?, historyID: UUID, goal: Goal) {
        settings.addSavings(Self.saving(of: result) - (previous.map(Self.saving) ?? 0))
        recordHistory(result, goal: goal, id: historyID)
        enqueueSave(result, historyID: historyID)
    }

    func discardOutputs(of result: JobResult) {
        deleteLater(result.outputURL)
        if let alternative = result.alternative { deleteLater(alternative.outputURL) }
    }

    static func saving(of result: JobResult) -> Int {
        max(0, result.originalBytes - result.outputBytes)
    }

    private func recordHistory(_ result: JobResult, goal: Goal, id: UUID) {
        let entry = HistoryEntry(result: result, goal: goal, id: id)
        let store = historyStore
        let previous = historyChain
        historyChain = Task {
            await previous?.value
            await Background.run { store.add([entry]) }
            self.reloadHistory()
        }
    }

    private func enqueueSave(_ result: JobResult, historyID: UUID) {
        let previous = saveChain
        saveChain = Task {
            await previous?.value
            await self.applySaveMode(to: result, historyID: historyID)
        }
    }

    func unlock(_ itemID: UUID, password: String) {
        guard let item = items.first(where: { $0.id == itemID }), let job = item.job else { return }
        sessionPasswords[item.sourceURL] = password
        rerun([(job.with(password: password), item)])
    }

    func keepOriginalFormat(_ itemID: UUID) {
        guard let item = items.first(where: { $0.id == itemID }), let job = item.job else { return }
        formatUndo[item.sourceURL] = item
        rerun([(job.renewed().with(preference: .keepOriginal), item)], keepsReplaced: true)
    }

    func undoKeepOriginal(_ itemID: UUID) {
        guard let index = items.firstIndex(where: { $0.id == itemID }), var previous = formatUndo[items[index].sourceURL] else { return }
        let current = items[index]
        betterQualityTasks.removeValue(forKey: current.id)?.cancel()
        previous.saved = current.saved
        withAnimation(Design.Motion.standard) {
            items[index] = previous
        }
        formatUndo[current.sourceURL] = nil
        swappedItems.remove(current.id)
        if let result = current.result { discardOutputs(of: result) }
        if let result = previous.result {
            makeChosen(result, previous: current.result, historyID: previous.historyKey, goal: previous.goal)
        }
    }

    func swapQuality(_ itemID: UUID) {
        guard let index = items.firstIndex(where: { $0.id == itemID }), let current = items[index].result,
            let swapped = current.swapped()
        else { return }
        withAnimation(Design.Motion.standard) {
            items[index].state = .finished(swapped)
            if swappedItems.contains(itemID) { swappedItems.remove(itemID) } else { swappedItems.insert(itemID) }
        }
        makeChosen(swapped, previous: current, historyID: items[index].historyKey, goal: items[index].goal)
        Log.jobs.info("quality swapped")
    }

    func shrinkForMail() {
        let shown = items.filter { $0.result != nil && $0.job != nil }
        guard !shown.isEmpty else {
            send(.mailOfferDismissed)
            return
        }
        cancel()
        let before = sessionBatch
        let target = Goal.email5MB.targetBytes
        let jobs = Job.rebudget(shown.compactMap(\.job), goal: .email5MB, target: target)
        for item in shown {
            if let undone = formatUndo.removeValue(forKey: item.sourceURL)?.result { discardOutputs(of: undone) }
        }
        sessionBatch = SessionBatch(count: 1, goal: .email5MB, target: target)
        followUp = .mail
        send(.goalChosen)
        rerun(Array(zip(jobs, shown)).map { (job: $0, previous: $1) }, batch: BatchTag(target: target), restoring: before)
    }
}

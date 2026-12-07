import CoreEngine
import ImageEngine
import SwiftUI

extension AppState {
    func canKeepOriginalFormat(_ result: JobResult) -> Bool {
        result.passThrough == nil && result.outputKind != result.sourceKind && result.sourceKind.isRaster
            && ImageEngine.canWrite(result.sourceKind) && result.sourceKind != .bmp && result.sourceKind != .gif
    }

    func totalAfterSwap(for item: FileItem) -> Int? {
        guard let result = item.result, let alternative = result.alternative else { return nil }
        let batchTotal = items.filter { $0.batch.id == item.batch.id }.compactMap(\.result).reduce(0) { $0 + $1.outputBytes }
        return batchTotal - result.outputBytes + alternative.outputBytes
    }

    func targetLimit(for item: FileItem) -> Int? {
        if let merge = mergeInfos[item.sourceURL] { return merge.target }
        guard item.goal == .customSize || item.goal.targetBytes != nil else { return nil }
        return item.batch.target
    }

    func prepareBetterQuality(for result: JobResult, job: Job) {
        guard job.goal == .smallest, result.alternative == nil, result.level?.sacrificesQuality == true else { return }
        let resultID = result.jobID
        let scheduler = scheduler
        let better = job.renewed(goal: .auto, byteBudget: .some(nil))
        betterQualityTasks[resultID] = Task(priority: .utility) { [weak self] in
            for await event in scheduler.run([better], lane: .background) {
                guard case .finished(let better) = event else { continue }
                guard let self, !Task.isCancelled, better.passThrough == nil, better.outputBytes > result.outputBytes,
                    let level = better.level,
                    self.attach(
                        ResultAlternative(
                            outputURL: better.outputURL, outputKind: better.outputKind, outputBytes: better.outputBytes, level: level),
                        to: resultID)
                else {
                    self?.deleteLater(better.outputURL)
                    continue
                }
            }
            self?.betterQualityTasks[resultID] = nil
        }
    }

    private func attach(_ alternative: ResultAlternative, to resultID: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.result?.jobID == resultID }), let current = items[index].result,
            current.alternative == nil
        else { return false }
        withAnimation(Design.Motion.standard) { items[index].state = .finished(current.with(alternative: alternative)) }
        return true
    }
}

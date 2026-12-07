import CoreEngine
import PDFEngine
import SwiftUI

extension AppState {
    var mergeCandidates: [FileItem] { items.filter { $0.result != nil } }
    var canMerge: Bool { !isProcessing && mergeCandidates.count >= 2 }
    var mergeItems: [FileItem] { mergeOrder.compactMap { id in items.first { $0.id == id && $0.result != nil } } }

    func requestMerge() {
        guard canMerge else { return }
        mergeOrder = mergeCandidates.map(\.id)
        send(.mergeRequested)
    }

    func moveMergeItems(from offsets: IndexSet, to destination: Int) {
        mergeOrder.move(fromOffsets: offsets, toOffset: destination)
    }

    func moveMergeItem(_ id: UUID, by delta: Int) {
        guard let index = mergeOrder.firstIndex(of: id) else { return }
        let target = index + delta
        guard mergeOrder.indices.contains(target) else { return }
        withAnimation(Design.Motion.standard) { mergeOrder.swapAt(index, target) }
    }

    func cancelMerge() {
        mergeTask?.cancel()
        mergeTask = nil
        isMerging = false
        send(.mergeCancelled)
    }

    var mergeWarnings: MergeWarnings { MergeWarnings(mergeItems.compactMap(\.result)) }

    func createMergedPDF() {
        let sources: [PDFMerger.Source] = mergeItems.compactMap { item in
            guard let result = item.result else { return nil }
            return .init(url: result.sourceURL, kind: result.sourceKind, password: sessionPasswords[result.sourceURL])
        }
        guard sources.count >= 2, !isMerging else { return }
        let output = Self.newInboxFolder().appendingPathComponent(String(localized: "Combined") + ".pdf")
        let goal: Goal = mergeFitsSize ? .customSize : .auto
        let target = mergeFitsSize ? settings.targetBytes : nil
        let folder = output.deletingLastPathComponent()
        isMerging = true
        Log.jobs.info("merge: \(sources.count) sources")
        mergeTask = Task { [weak self] in
            do {
                let merged = try await Background.run { try PDFMerger.merge(sources, to: output) }
                guard let self, !Task.isCancelled, self.phase == .mergeSetup else {
                    Self.removeFolders([folder])
                    return
                }
                self.mergeTask = nil
                self.isMerging = false
                self.mergeInfos[merged.url] = MergeInfo(
                    pageCount: merged.pageCount, sourceCount: sources.count, notes: merged.notes, target: target)
                self.send(.goalChosen)
                self.start([merged.url], goal: goal)
            } catch {
                Self.removeFolders([folder])
                guard let self, !Task.isCancelled else { return }
                self.mergeTask = nil
                self.isMerging = false
                Log.jobs.error("merge failed: \(String(describing: error), privacy: .public)")
                self.notice = (error as? CompressionError)?.message ?? "The files could not be combined."
            }
        }
    }

    static func nameList(_ names: [String], limit: Int = 3) -> String {
        let shown = names.prefix(limit).joined(separator: ", ")
        return names.count > limit ? shown + " …" : shown
    }
}

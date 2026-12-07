import AppKit
import CoreEngine
import Foundation
import PDFEngine

struct FileItem: Identifiable {
    let id: UUID
    let sourceURL: URL
    let goal: Goal
    var state: JobState
    var thumbnail: NSImage?
    var pages: (current: Int, total: Int)?
    var saved: SavedCopy?
    var batch = BatchTag()
    var job: Job?
    var historyID: UUID?

    var name: String { sourceURL.lastPathComponent }
    var savedURL: URL? { saved?.url }
    var historyKey: UUID { historyID ?? id }

    var needsPassword: Bool {
        if case .failed(let error) = state { return error == .passwordRequired || error == .wrongPassword }
        return false
    }

    var result: JobResult? {
        if case .finished(let result) = state { return result }
        return nil
    }

    var isActiveOrFinished: Bool {
        switch state {
        case .failed, .cancelled: false
        default: true
        }
    }
}

struct BatchTag: Equatable {
    var id = UUID()
    var target: Int?
}

struct SessionBatch: Equatable {
    var count = 0
    var goal: Goal?
    var target: Int?
}

struct SavedCopy: Equatable {
    let url: URL
    let mode: SaveMode
}

enum FollowUp {
    case mail
}

@MainActor
final class SharingDelegate: NSObject, @preconcurrency NSSharingServicePickerDelegate {
    private let onChosen: @MainActor () -> Void

    init(onChosen: @escaping @MainActor () -> Void) {
        self.onChosen = onChosen
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        guard service != nil else { return }
        onChosen()
    }
}

enum SaveMode: String, CaseIterable, Identifiable {
    case temporaryOnly, nextToOriginal, toFolder
    var id: String { rawValue }

    static func stored(_ raw: String?) -> SaveMode {
        raw == "replaceOriginal" ? .nextToOriginal : raw.flatMap(SaveMode.init(rawValue:)) ?? .temporaryOnly
    }
}

struct MergeInfo: Equatable {
    let pageCount: Int
    let sourceCount: Int
    let notes: Set<PDFMerger.Note>
    let target: Int?
}

struct MergeWarnings: Equatable {
    var signed = 0
    var encrypted = 0
    var animated = 0

    init(_ results: [JobResult]) {
        for result in results {
            if result.passThrough == .signedPDF { signed += 1 }
            if result.notes.contains(.stillEncrypted) { encrypted += 1 }
            if result.passThrough == .animated { animated += 1 }
        }
    }

    var isEmpty: Bool { signed == 0 && encrypted == 0 && animated == 0 }
}

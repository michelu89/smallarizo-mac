import CoreEngine
import Foundation

public enum SafeSaveError: Error, Equatable, Sendable {
    case resultInvalid
    case writeFailed
}

public extension OriginalWriter {
    static func saveNextToOriginal(_ result: URL, source: URL, kind: ImageKind) throws -> URL {
        let folder = source.deletingLastPathComponent()
        return try save(result, in: folder, kind: kind, source: source) { siblingURL(for: source, kind: kind) }
    }

    static func saveToFolder(_ result: URL, folder: URL, source: URL, kind: ImageKind) throws -> URL {
        try save(result, in: folder, kind: kind, source: source) {
            uniqueURL(in: folder, fileName: ResultStore.fileName(for: source, kind: kind))
        }
    }

    static func replace(_ existing: URL, with result: URL, source: URL, kind: ImageKind) throws -> URL {
        guard existing.standardizedFileURL.path != source.standardizedFileURL.path else { throw SafeSaveError.writeFailed }
        let staged = try stage(result, in: existing.deletingLastPathComponent(), kind: kind, source: source)
        defer { try? FileManager.default.removeItem(at: staged) }
        do {
            return try FileManager.default.replaceItemAt(existing, withItemAt: staged) ?? existing
        } catch {
            throw SafeSaveError.writeFailed
        }
    }

    private static func save(_ result: URL, in folder: URL, kind: ImageKind, source: URL, destination: () -> URL) throws -> URL {
        let staged = try stage(result, in: folder, kind: kind, source: source)
        defer { try? FileManager.default.removeItem(at: staged) }
        for _ in 0..<5 {
            let target = destination()
            guard target.standardizedFileURL.path != source.standardizedFileURL.path else { throw SafeSaveError.writeFailed }
            do {
                try FileManager.default.moveItem(at: staged, to: target)
                return target
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch {
                throw SafeSaveError.writeFailed
            }
        }
        throw SafeSaveError.writeFailed
    }

    private static func stage(_ result: URL, in folder: URL, kind: ImageKind, source: URL) throws -> URL {
        let ext = result.pathExtension
        let staged = folder.appendingPathComponent(".smallarizo-\(UUID().uuidString)" + (ext.isEmpty ? "" : ".\(ext)"))
        do {
            try FileManager.default.copyItem(at: result, to: staged)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw SafeSaveError.writeFailed
        }
        guard ResultVerifier.isValid(staged, kind: kind, matching: result, source: source) else {
            try? FileManager.default.removeItem(at: staged)
            throw SafeSaveError.resultInvalid
        }
        return staged
    }
}

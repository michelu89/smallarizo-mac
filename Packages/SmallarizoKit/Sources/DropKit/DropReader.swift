import AppKit
import ImageIO
import Synchronization
import UniformTypeIdentifiers

@MainActor
public enum DropReader {
    static let imageDataTypes: [NSPasteboard.PasteboardType] = [
        .png, NSPasteboard.PasteboardType(UTType.jpeg.identifier), NSPasteboard.PasteboardType(UTType.heic.identifier), .tiff,
    ]

    public static var acceptedTypes: [NSPasteboard.PasteboardType] {
        [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) } + imageDataTypes
    }

    public nonisolated static func shouldShowDropZone(
        fileTypes: [UTType?], promiseTypes: [String], promiseCount: Int, hasImageData: Bool, supported: [UTType]
    ) -> Bool {
        func isSupported(_ type: UTType?) -> Bool {
            guard let type else { return false }
            return type.conforms(to: .folder) || type.conforms(to: .directory) || supported.contains { type.conforms(to: $0) }
        }
        if fileTypes.contains(where: isSupported) { return true }
        if promiseCount > 0 {
            if promiseTypes.isEmpty { return true }
            return promiseTypes.contains { isSupported(UTType($0)) }
        }
        return fileTypes.isEmpty && hasImageData
    }

    public enum DragVerdict: Equatable, Sendable {
        case show
        case hide
        case checkFolders([URL])
    }

    public static func verdict(_ pasteboard: NSPasteboard, supported: [UTType]) -> DragVerdict {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let fileTypes: [UTType?] = urls.map { url in
            (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType ?? UTType(filenameExtension: url.pathExtension)
        }
        let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver] ?? []
        let hasImageData = pasteboard.types?.contains { imageDataTypes.contains($0) } ?? false
        return verdict(
            fileURLs: urls, fileTypes: fileTypes, promiseTypes: promises.flatMap(\.fileTypes), promiseCount: promises.count,
            hasImageData: hasImageData, supported: supported)
    }

    public nonisolated static func verdict(
        fileURLs: [URL], fileTypes: [UTType?], promiseTypes: [String], promiseCount: Int, hasImageData: Bool, supported: [UTType]
    ) -> DragVerdict {
        func isFolder(_ type: UTType?) -> Bool {
            guard let type else { return false }
            return (type.conforms(to: .folder) || type.conforms(to: .directory)) && !type.conforms(to: .package)
        }
        let fileOnly = fileTypes.map { isFolder($0) ? nil : $0 }
        if shouldShowDropZone(
            fileTypes: fileOnly.compactMap { $0 }.isEmpty ? [] : fileOnly, promiseTypes: promiseTypes, promiseCount: promiseCount,
            hasImageData: hasImageData && fileTypes.isEmpty, supported: supported)
        {
            return .show
        }
        let folders = zip(fileURLs, fileTypes).filter { isFolder($0.1) }.map(\.0)
        return folders.isEmpty ? .hide : .checkFolders(folders)
    }

    public nonisolated static func folderContainsSupported(_ folders: [URL], supported: [UTType], limit: Int = 2000) -> Bool {
        var visited = 0
        for folder in folders {
            guard
                let enumerator = FileManager.default.enumerator(
                    at: folder, includingPropertiesForKeys: [.contentTypeKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }
            for case let url as URL in enumerator {
                visited += 1
                if visited > limit { return false }
                let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey])
                guard values?.isRegularFile == true, let type = values?.contentType else { continue }
                if supported.contains(where: { type.conforms(to: $0) }) { return true }
            }
        }
        return false
    }

    public static func containsSupportedFiles(_ pasteboard: NSPasteboard, supported: [UTType]) -> Bool {
        switch verdict(pasteboard, supported: supported) {
        case .show: true
        case .hide: false
        case .checkFolders(let folders): folderContainsSupported(folders, supported: supported)
        }
    }

    public static func canRead(_ pasteboard: NSPasteboard) -> Bool {
        guard let types = pasteboard.types else { return false }
        return types.contains { acceptedTypes.contains($0) }
    }

    public struct ImagePayload: Sendable {
        let data: Data
        let type: String
    }

    public static func references(_ pasteboard: NSPasteboard) -> (urls: [URL], promises: [NSFilePromiseReceiver]) {
        let objects =
            pasteboard.readObjects(forClasses: [NSURL.self, NSFilePromiseReceiver.self], options: [.urlReadingFileURLsOnly: true]) ?? []
        return (objects.compactMap { ($0 as? NSURL) as URL? }, objects.compactMap { $0 as? NSFilePromiseReceiver })
    }

    public static func imagePayloads(_ pasteboard: NSPasteboard) -> [ImagePayload] {
        imageDataTypes.compactMap { type in
            guard let data = pasteboard.data(forType: type), !data.isEmpty else { return nil }
            return ImagePayload(data: data, type: type.rawValue)
        }
    }

    public static func readImmediately(_ pasteboard: NSPasteboard, into folder: URL) -> (urls: [URL], promises: [NSFilePromiseReceiver]) {
        let (urls, promises) = references(pasteboard)
        if !urls.isEmpty || !promises.isEmpty { return (urls, promises) }
        if let file = write(imagePayloads(pasteboard), into: folder) { return ([file], []) }
        return ([], [])
    }

    public static func read(_ pasteboard: NSPasteboard, into folder: URL) async -> [URL] {
        let (urls, promises) = readImmediately(pasteboard, into: folder)
        guard !promises.isEmpty else { return urls }
        return urls + (await receive(promises, into: folder))
    }

    public static func receive(_ promises: [NSFilePromiseReceiver], into folder: URL, timeout: Duration = .seconds(120)) async -> [URL] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let expected = promises.reduce(0) { $0 + max($1.fileNames.count, 1) }
        let collector = PromiseCollector(expected: expected)
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue) { url, error in
                collector.add(error == nil ? url : nil)
            }
        }
        return await collector.wait(timeout: timeout)
    }

    public static func writeImageData(from pasteboard: NSPasteboard, into folder: URL) -> URL? {
        write(imagePayloads(pasteboard), into: folder)
    }

    public nonisolated static func write(_ payloads: [ImagePayload], into folder: URL) -> URL? {
        for payload in payloads {
            var data = payload.data
            var ext = "png"
            switch NSPasteboard.PasteboardType(payload.type) {
            case .png: ext = "png"
            case .tiff:
                guard let png = convertToPNG(payload.data) else { continue }
                data = png
            default:
                ext = UTType(payload.type)?.preferredFilenameExtension ?? "img"
            }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let stamp = Self.timestamp()
                let name = String(localized: "Pasted image \(stamp.day) at \(stamp.time)", bundle: .module)
                let url = folder.appendingPathComponent("\(name).\(ext)")
                try data.write(to: url, options: .atomic)
                return url
            } catch {
                continue
            }
        }
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: folder)
        }
        return nil
    }

    nonisolated static func convertToPNG(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    nonisolated static func timestamp(_ date: Date = Date()) -> (day: String, time: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        formatter.dateFormat = "HH.mm.ss"
        return (day, formatter.string(from: date))
    }
}

final class PromiseCollector: Sendable {
    private struct State {
        var urls: [URL] = []
        var received = 0
        var continuation: CheckedContinuation<[URL], Never>?
        var finished = false
    }

    private let state = Mutex(State())
    private let expected: Int

    init(expected: Int) { self.expected = expected }

    func add(_ url: URL?) {
        let done = state.withLock { state in
            if let url { state.urls.append(url) }
            state.received += 1
            return state.received >= expected
        }
        if done { finish() }
    }

    func wait(timeout: Duration) async -> [URL] {
        await withCheckedContinuation { continuation in
            let ready: [URL]? = state.withLock { state in
                if state.received >= expected || state.finished {
                    state.finished = true
                    return state.urls
                }
                state.continuation = continuation
                return nil
            }
            if let ready {
                continuation.resume(returning: ready)
                return
            }
            Task {
                try? await Task.sleep(for: timeout)
                self.finish()
            }
        }
    }

    private func finish() {
        let pending: (CheckedContinuation<[URL], Never>, [URL])? = state.withLock { state in
            guard !state.finished, let continuation = state.continuation else { return nil }
            state.finished = true
            state.continuation = nil
            return (continuation, state.urls)
        }
        if let (continuation, urls) = pending { continuation.resume(returning: urls) }
    }
}

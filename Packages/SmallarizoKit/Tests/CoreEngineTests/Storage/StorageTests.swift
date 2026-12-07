import CoreEngine
import Foundation
import Storage
import TestSupport
import Testing

@Suite("Result store and cleanup")
struct StorageTests {
    @Test func fileNames() {
        #expect(ResultStore.fileName(for: URL(fileURLWithPath: "/x/IMG_1.HEIC"), kind: .jpeg) == "IMG_1.jpg")
        #expect(ResultStore.fileName(for: URL(fileURLWithPath: "/x/Photo.JPG"), kind: .jpeg) == "Photo.JPG")
        #expect(ResultStore.fileName(for: URL(fileURLWithPath: "/x/shot.png"), kind: .jpeg) == "shot.jpg")
        #expect(ResultStore.fileName(for: URL(fileURLWithPath: "/x/a.b.jpeg"), kind: .jpeg) == "a.b.jpeg")
        #expect(ResultStore.fileName(for: URL(fileURLWithPath: "/x/noext"), kind: .png) == "noext.png")
    }

    @Test("Writes into a fresh UUID folder")
    func writes() throws {
        let root = try TestImages.makeTemporaryFolder("Store")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ResultStore(root: root)
        let first = try store.store(Data([1, 2, 3]), for: URL(fileURLWithPath: "/x/a.png"), kind: .png)
        let second = try store.store(Data([4]), for: URL(fileURLWithPath: "/y/a.png"), kind: .png)
        #expect(first != second)
        #expect(first.lastPathComponent == "a.png")
        #expect(UUID(uuidString: first.deletingLastPathComponent().lastPathComponent) != nil)
        #expect(try Data(contentsOf: first) == Data([1, 2, 3]))
    }

    @Test("Cleanup removes results older than 24 hours only")
    func cleanup() throws {
        let root = try TestImages.makeTemporaryFolder("Cleanup")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ResultStore(root: root)
        let old = try store.store(Data([1]), for: URL(fileURLWithPath: "/x/old.jpg"), kind: .jpeg).deletingLastPathComponent()
        let fresh = try store.store(Data([2]), for: URL(fileURLWithPath: "/x/new.jpg"), kind: .jpeg).deletingLastPathComponent()
        let past = Date().addingTimeInterval(-25 * 60 * 60)
        try FileManager.default.setAttributes([.creationDate: past, .modificationDate: past], ofItemAtPath: old.path)

        #expect(Cleanup.removeResults(in: root) == 1)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path))
        #expect(Cleanup.removeAllResults(in: root) == 1)
    }
}

@Suite("Save options, history and limits")
struct SaveOptionTests {
    @Test("Sibling names get the -klein suffix and never overwrite")
    func siblingNames() throws {
        let folder = try TestImages.makeTemporaryFolder("Sibling")
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Photo.HEIC")
        #expect(OriginalWriter.siblingURL(for: source, kind: .jpeg, suffix: "-klein").lastPathComponent == "Photo-klein.jpg")
        try Data([1]).write(to: folder.appendingPathComponent("Photo-klein.jpg"))
        #expect(OriginalWriter.siblingURL(for: source, kind: .jpeg, suffix: "-klein").lastPathComponent == "Photo-klein 2.jpg")
        #expect(OriginalWriter.suffix(for: "de") == "-klein" && OriginalWriter.suffix(for: "en") == "-small")
    }

    @Test("Save next to original copies the result and keeps the original")
    func saveNext() throws {
        let folder = try TestImages.makeTemporaryFolder("SaveNext")
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("a.png")
        try Data([1, 2, 3]).write(to: source)
        let result = try TestImages.write(
            TestImages.graphic(width: 40, height: 30), as: .png, to: folder.appendingPathComponent("out/result.png"))
        let saved = try OriginalWriter.saveNextToOriginal(result, source: source, kind: .png)
        #expect(saved.lastPathComponent == "a\(OriginalWriter.suffix).png")
        #expect(try Data(contentsOf: saved) == Data(contentsOf: result))
        #expect(try Data(contentsOf: source) == Data([1, 2, 3]))
    }

    @Test("History keeps 24 hours and drops missing files")
    func history() throws {
        let folder = try TestImages.makeTemporaryFolder("History")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(fileURL: folder.appendingPathComponent("h.json"))
        let output = folder.appendingPathComponent("out.jpg")
        try Data([1]).write(to: output)
        func result(_ out: URL) -> JobResult {
            JobResult(
                jobID: UUID(), sourceURL: URL(fileURLWithPath: "/x/in.jpg"), outputURL: out, outputKind: .jpeg, originalBytes: 10,
                outputBytes: 5, passThrough: nil)
        }
        store.add([
            HistoryEntry(result: result(output), goal: .auto),
            HistoryEntry(result: result(output), goal: .auto, date: Date().addingTimeInterval(-25 * 3600)),
            HistoryEntry(result: result(folder.appendingPathComponent("gone.jpg")), goal: .auto),
        ])
        #expect(store.entries().count == 1)
        #expect(HistoryStore(fileURL: store.fileURL).entries().count == 1)
    }

    @Test("History entries can be removed by id; the others stay")
    func historyRemove() throws {
        let folder = try TestImages.makeTemporaryFolder("HistoryRemove")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(fileURL: folder.appendingPathComponent("h.json"))
        let output = folder.appendingPathComponent("out.jpg")
        try Data([1]).write(to: output)
        let entries = (0..<3).map { _ in
            HistoryEntry(
                result: JobResult(
                    jobID: UUID(), sourceURL: URL(fileURLWithPath: "/x/in.jpg"), outputURL: output, outputKind: .jpeg, originalBytes: 10,
                    outputBytes: 5, passThrough: nil), goal: .auto)
        }
        store.add(entries)
        store.remove([entries[1].id])
        #expect(Set(store.entries().map(\.id)) == [entries[0].id, entries[2].id])
    }

    @Test("Results are capped by total size, oldest first")
    func sizeCap() throws {
        let root = try TestImages.makeTemporaryFolder("Cap")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ResultStore(root: root)
        var folders: [URL] = []
        for index in 0..<3 {
            let url = try store.store(Data(count: 100_000), for: URL(fileURLWithPath: "/x/\(index).jpg"), kind: .jpeg)
            let folder = url.deletingLastPathComponent()
            let date = Date().addingTimeInterval(Double(index - 10) * 60)
            try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: folder.path)
            folders.append(folder)
        }
        #expect(Cleanup.enforceSizeCap(in: root, maxBytes: 250_000) >= 1)
        #expect(!FileManager.default.fileExists(atPath: folders[0].path))
        #expect(FileManager.default.fileExists(atPath: folders[2].path))
    }

    @Test("Custom target size splits the user's budget")
    func customTarget() {
        let items = [IntakeItem(url: URL(fileURLWithPath: "/a.jpg"), kind: .jpeg, byteCount: 4_000_000, pixelCount: 1)]
        #expect(Job.batch(from: items, goal: .customSize, customTargetBytes: 1_000_000).first?.byteBudget == 1_000_000)
        #expect(Job.batch(from: items, goal: .customSize).first?.byteBudget == nil)
    }

    @Test("Disk space is available for a small batch")
    func diskSpace() {
        #expect(DiskSpace.availableBytes() != nil)
        #expect(DiskSpace.hasRoom(forBatchOf: 1_000))
    }
}

@Suite("Removing results and the e-mail size rule")
struct RemovalTests {
    @Test("Removing a result deletes its temporary file and folder")
    func removeDeletesTempFile() throws {
        let root = try TestImages.makeTemporaryFolder("Remove")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ResultStore(root: root)
        let url = try store.store(Data([1, 2]), for: URL(fileURLWithPath: "/x/a.jpg"), kind: .jpeg)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(store.remove(url))
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
        let outside = root.deletingLastPathComponent().appendingPathComponent("keep.txt")
        try Data([1]).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        #expect(!store.remove(outside))
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test("E-mail: shrinking is offered only above 5 MB")
    func mailRule() {
        #expect(!MailSizePolicy.shouldOfferShrinking(totalBytes: 4_900_000))
        #expect(!MailSizePolicy.shouldOfferShrinking(totalBytes: 5_000_000))
        #expect(MailSizePolicy.shouldOfferShrinking(totalBytes: 5_000_001))
        #expect(MailSizePolicy.shouldOfferShrinking(totalBytes: 12_300_000))
    }
}

@Suite("Save to folder")
struct SaveToFolderTests {
    @Test("Results go into the chosen folder with the original name and never overwrite")
    func saveToFolder() throws {
        let root = try TestImages.makeTemporaryFolder("SaveFolder")
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("Output", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let result = try TestImages.write(TestImages.photo(width: 40, height: 30), as: .jpeg, to: root.appendingPathComponent("r.jpg"))
        let source = URL(fileURLWithPath: "/x/Holiday.HEIC")
        let first = try OriginalWriter.saveToFolder(result, folder: target, source: source, kind: .jpeg)
        let second = try OriginalWriter.saveToFolder(result, folder: target, source: source, kind: .jpeg)
        #expect(first.lastPathComponent == "Holiday.jpg")
        #expect(second.lastPathComponent == "Holiday 2.jpg")
        #expect(try Data(contentsOf: second) == Data(contentsOf: result))
    }
}

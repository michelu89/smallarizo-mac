import CoreEngine
import Foundation
import ImageIO
import TestSupport
import Testing

@Suite("File intake")
struct FileIntakeTests {
    @Test("Symlinked folders are not followed, so a link loop neither hangs nor duplicates")
    func symlinkLoop() throws {
        let root = try TestImages.makeTemporaryFolder("FileIntakeLink")
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = try TestImages.write(TestImages.photo(width: 64, height: 48), as: .jpeg, to: root.appendingPathComponent("a.jpg"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("loop"), withDestinationURL: root)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("sub/up"), withDestinationURL: root)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("sub/link.jpg"), withDestinationURL: photo)

        let result = FileIntake().resolve([root])
        #expect(result.items.count == 1)
        #expect(result.items.first?.url.lastPathComponent == "a.jpg")
        #expect(FileIntake().resolve([root.appendingPathComponent("loop")]).items.isEmpty)
    }

    @Test("A cancelled intake stops and returns what it has")
    func cancelled() async throws {
        let root = try TestImages.makeTemporaryFolder("FileIntakeCancel")
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<5 {
            try TestImages.write(TestImages.photo(width: 32, height: 32), as: .jpeg, to: root.appendingPathComponent("\(index).jpg"))
        }
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return FileIntake().resolve([root])
        }
        task.cancel()
        #expect(await task.value.items.isEmpty)
        #expect(FileIntake().resolve([root]).items.count == 5)
    }

    @Test("Resolves nested folders, skips hidden files, packages and unsupported types, drops duplicates")
    func nestedFolder() throws {
        let root = try TestImages.makeTemporaryFolder("FileIntake")
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = TestImages.photo(width: 64, height: 48)
        let graphic = TestImages.graphic(width: 80, height: 60)

        let a = try TestImages.write(photo, as: .jpeg, to: root.appendingPathComponent("a.jpg"))
        try TestImages.write(graphic, as: .png, to: root.appendingPathComponent("sub/b.png"))
        try TestImages.write(photo, as: .heic, to: root.appendingPathComponent("sub/deeper/c.heic"))
        try TestImages.write(graphic, as: .png, to: root.appendingPathComponent("sub/mislabeled.jpg"))
        try TestImages.write(photo, as: .jpeg, to: root.appendingPathComponent(".hidden.jpg"))
        try TestImages.write(photo, as: .jpeg, to: root.appendingPathComponent("sub/.secret/d.jpg"))
        try TestImages.write(photo, as: .jpeg, to: root.appendingPathComponent("Fake.app/Contents/e.jpg"))
        try Data("hello".utf8).write(to: root.appendingPathComponent("notes.txt"))
        let tiff = NSMutableData()
        let destination = CGImageDestinationCreateWithData(tiff, "public.tiff" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, photo, nil)
        CGImageDestinationFinalize(destination)
        try (tiff as Data).write(to: root.appendingPathComponent("sub/scan.tiff"))

        let result = FileIntake().resolve([root, a])
        let names = Set(result.items.map(\.url.lastPathComponent))

        #expect(names == ["a.jpg", "b.png", "c.heic", "mislabeled.jpg", "scan.tiff"])
        #expect(result.items.first { $0.url.lastPathComponent == "scan.tiff" }?.kind == .tiff)
        #expect(result.items.first { $0.url.lastPathComponent == "mislabeled.jpg" }?.kind == .png)
        #expect(result.items.first { $0.url.lastPathComponent == "c.heic" }?.kind == .heic)
        #expect(result.duplicatesDropped == 1)
        #expect(result.skippedUnsupported == 1)
        #expect(result.skippedNames == ["notes.txt"])
        #expect(result.items.allSatisfy { $0.byteCount > 0 && $0.pixelCount > 0 })
        #expect(result.items.first { $0.url.lastPathComponent == "a.jpg" }?.pixelCount == 64 * 48)
    }

    @Test("Hidden files are accepted when dropped directly, not when found in folders")
    func topLevelHidden() throws {
        let root = try TestImages.makeTemporaryFolder("FileIntake")
        defer { try? FileManager.default.removeItem(at: root) }
        let hidden = try TestImages.write(TestImages.photo(width: 32, height: 32), as: .png, to: root.appendingPathComponent(".x.png"))
        #expect(FileIntake().resolve([hidden]).items.count == 1)
        #expect(FileIntake().resolve([root]).items.isEmpty)
    }
}

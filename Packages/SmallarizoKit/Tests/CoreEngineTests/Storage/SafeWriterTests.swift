import CoreEngine
import Foundation
import Storage
import TestSupport
import Testing

@Suite("Safe saving")
struct SafeWriterTests {
    let root: URL
    let outFolder: URL

    init() throws {
        root = try TestImages.makeTemporaryFolder("SafeWriter")
        outFolder = root.appendingPathComponent("Results", isDirectory: true)
        try FileManager.default.createDirectory(at: outFolder, withIntermediateDirectories: true)
    }

    func photo(_ name: String, in folder: URL? = nil) throws -> URL {
        try TestImages.write(TestImages.photo(width: 64, height: 48), as: .jpeg, to: (folder ?? root).appendingPathComponent(name))
    }

    func leftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".smallarizo-") }
    }

    func contents() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
    }

    @Test("Replacing a saved copy keeps its name, verifies the new data and never touches the original")
    func replaceKeepsName() throws {
        let source = try photo("holiday.jpg")
        let first = try OriginalWriter.saveNextToOriginal(try photo("one.jpg", in: outFolder), source: source, kind: .jpeg)
        let better = try TestImages.write(
            TestImages.photo(width: 96, height: 72), as: .jpeg, to: outFolder.appendingPathComponent("two.jpg"))
        let original = try Data(contentsOf: source)
        let replaced = try OriginalWriter.replace(first, with: better, source: source, kind: .jpeg)
        #expect(replaced.lastPathComponent == first.lastPathComponent)
        #expect(try Data(contentsOf: replaced) == Data(contentsOf: better))
        #expect(try Data(contentsOf: source) == original)
        #expect(try leftovers().isEmpty)
        #expect(throws: SafeSaveError.writeFailed) { try OriginalWriter.replace(source, with: better, source: source, kind: .jpeg) }
        #expect(try Data(contentsOf: source) == original)
    }

    @Test("A damaged result is not saved and leaves nothing behind")
    func damagedResult() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try photo("a.jpg")
        let original = try Data(contentsOf: source)
        let result = outFolder.appendingPathComponent("a.jpg")
        try Data((0..<4000).map { UInt8($0 % 251) }).write(to: result)
        let before = try contents()
        #expect(throws: SafeSaveError.resultInvalid) { try OriginalWriter.saveNextToOriginal(result, source: source, kind: .jpeg) }
        #expect(throws: SafeSaveError.resultInvalid) {
            try OriginalWriter.saveToFolder(result, folder: root, source: source, kind: .jpeg)
        }
        #expect(try contents() == before)
        #expect(try Data(contentsOf: source) == original)
    }

    @Test("An empty result is not saved")
    func emptyResult() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try photo("b.jpg")
        let result = outFolder.appendingPathComponent("b.jpg")
        try Data().write(to: result)
        let before = try contents()
        #expect(throws: SafeSaveError.resultInvalid) { try OriginalWriter.saveNextToOriginal(result, source: source, kind: .jpeg) }
        #expect(try contents() == before)
    }

    @Test("A PDF whose page count differs from the original is not saved")
    func pdfPageCount() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("doc.pdf")
        try TestPDFs.write(to: source, pages: 3, imagePixels: 200)
        let result = outFolder.appendingPathComponent("doc.pdf")
        try TestPDFs.write(to: result, pages: 2, imagePixels: 200)
        let before = try contents()
        #expect(throws: SafeSaveError.resultInvalid) { try OriginalWriter.saveNextToOriginal(result, source: source, kind: .pdf) }
        #expect(try contents() == before)
        let matching = outFolder.appendingPathComponent("ok.pdf")
        try TestPDFs.write(to: matching, pages: 3, imagePixels: 100)
        let saved = try OriginalWriter.saveNextToOriginal(matching, source: source, kind: .pdf)
        #expect(saved.lastPathComponent == "doc\(OriginalWriter.suffix).pdf")
    }

    @Test("Existing files are never overwritten; a free name is chosen instead")
    func neverOverwrites() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try photo("f.jpg")
        let existing = root.appendingPathComponent("f\(OriginalWriter.suffix).jpg")
        try Data("mine".utf8).write(to: existing)
        let good = try photo("f.jpg", in: outFolder)
        let saved = try OriginalWriter.saveNextToOriginal(good, source: source, kind: .jpeg)
        #expect(saved.lastPathComponent == "f\(OriginalWriter.suffix) 2.jpg")
        #expect(try Data(contentsOf: saved) == Data(contentsOf: good))
        #expect(try Data(contentsOf: existing) == Data("mine".utf8))
        let inFolder = try OriginalWriter.saveToFolder(good, folder: root, source: source, kind: .jpeg)
        #expect(inFolder.lastPathComponent == "f 2.jpg")
        #expect(try leftovers().isEmpty)
    }

    @Test("If the folder cannot be written, nothing is left behind")
    func unwritableFolder() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try photo("g.jpg")
        let locked = root.appendingPathComponent("Locked", isDirectory: true)
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let good = try photo("g.jpg", in: outFolder)
        #expect(throws: SafeSaveError.writeFailed) { try OriginalWriter.saveToFolder(good, folder: locked, source: source, kind: .jpeg) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: locked.path).isEmpty)
    }

    @Test("SVG results must be well-formed SVG")
    func svg() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let good = root.appendingPathComponent("g.svg")
        try Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1 1"/>"#.utf8).write(to: good)
        let bad = root.appendingPathComponent("h.svg")
        try Data("<svg><g></svg>".utf8).write(to: bad)
        #expect(ResultVerifier.isValid(good, kind: .svg, matching: good, source: good))
        #expect(!ResultVerifier.isValid(bad, kind: .svg, matching: bad, source: bad))
    }
}

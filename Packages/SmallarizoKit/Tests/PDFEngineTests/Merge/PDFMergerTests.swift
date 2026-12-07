import CoreEngine
import Foundation
import PDFKit
import TestSupport
import Testing

@testable import PDFEngine

@Suite("Merging into one PDF")
struct PDFMergerTests {
    @Test("PDFs and images become one PDF in the given order; all text is kept")
    func mixedOrder() throws {
        let folder = try TestImages.makeTemporaryFolder("Merge")
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("a.pdf")
        try TestPDFs.write(to: first, pages: 2, imagePixels: 600)
        let photo = try TestImages.write(
            TestImages.photo(width: 1200, height: 800), as: .jpeg, to: folder.appendingPathComponent("quer.jpg"),
            properties: TestImages.gpsProperties)
        let second = folder.appendingPathComponent("b.pdf")
        try TestPDFs.write(to: second, pages: 3, imagePixels: 600)
        let result = try PDFMerger.merge(
            [
                .init(url: first, kind: .pdf), .init(url: photo, kind: .jpeg), .init(url: second, kind: .pdf),
            ], to: folder.appendingPathComponent("out/Combined.pdf"))

        #expect(result.pageCount == 6)
        let merged = try #require(PDFDocument(url: result.url))
        #expect(merged.pageCount == 6)
        #expect(merged.page(at: 0)?.string?.contains("Seite 1, Zeile 1") == true)
        #expect(merged.page(at: 1)?.string?.contains("Seite 2, Zeile 1") == true)
        let photoPageText = merged.page(at: 2)?.string ?? ""
        #expect(photoPageText.isEmpty)
        #expect(merged.page(at: 5)?.string?.contains("Seite 3, Zeile 1") == true)
        let text = merged.string ?? ""
        for source in [first, second] {
            for line in (PDFDocument(url: source)?.string ?? "").split(separator: "\n") {
                #expect(text.contains(line))
            }
        }
        let bounds = try #require(merged.page(at: 2)?.bounds(for: .mediaBox))
        #expect(abs(bounds.width - PDFMerger.pageWidth) < 0.5)
        #expect(abs(bounds.height - PDFMerger.pageWidth * 800 / 1200) < 0.5)
        #expect(result.notes.isEmpty)
        let raw = try Data(contentsOf: result.url)
        #expect(raw.range(of: Data("GPS".utf8)) == nil)
    }

    @Test("A cancelled merge stops with a cancellation and leaves no output behind")
    func cancelled() async throws {
        let folder = try TestImages.makeTemporaryFolder("MergeCancel")
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("a.pdf")
        try TestPDFs.write(to: first, pages: 2, imagePixels: 300)
        let second = folder.appendingPathComponent("b.pdf")
        try TestPDFs.write(to: second, pages: 2, imagePixels: 300)
        let output = folder.appendingPathComponent("out/Combined.pdf")
        let task = Task {
            while !Task.isCancelled { await Task.yield() }
            return try PDFMerger.merge([.init(url: first, kind: .pdf), .init(url: second, kind: .pdf)], to: output)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test("EXIF orientation is applied: a rotated photo becomes a portrait page")
    func orientation() throws {
        let folder = try TestImages.makeTemporaryFolder("MergeRot")
        defer { try? FileManager.default.removeItem(at: folder) }
        let rotated = try TestImages.write(
            TestImages.photo(width: 600, height: 400), as: .jpeg, to: folder.appendingPathComponent("r.jpg"),
            properties: [kCGImagePropertyOrientation: 6])
        let other = try TestImages.write(TestImages.photo(width: 300, height: 300), as: .png, to: folder.appendingPathComponent("q.png"))
        let result = try PDFMerger.merge(
            [.init(url: rotated, kind: .jpeg), .init(url: other, kind: .png)], to: folder.appendingPathComponent("o.pdf"))
        let bounds = try #require(PDFDocument(url: result.url)?.page(at: 0)?.bounds(for: .mediaBox))
        #expect(bounds.height > bounds.width)
        #expect(abs(bounds.height - PDFMerger.pageWidth * 600 / 400) < 0.5)
    }

    @Test("Encrypted PDFs need their password; the result has none and says so")
    func encrypted() throws {
        let folder = try TestImages.makeTemporaryFolder("MergeLock")
        defer { try? FileManager.default.removeItem(at: folder) }
        let locked = folder.appendingPathComponent("locked.pdf")
        try TestPDFs.write(to: locked, pages: 1, imagePixels: 300, userPassword: "secret")
        let open = folder.appendingPathComponent("offen.pdf")
        try TestPDFs.write(to: open, pages: 1, imagePixels: 300)
        #expect(throws: CompressionError.passwordRequired) {
            try PDFMerger.merge([.init(url: locked, kind: .pdf), .init(url: open, kind: .pdf)], to: folder.appendingPathComponent("x.pdf"))
        }
        #expect(throws: CompressionError.wrongPassword) {
            try PDFMerger.merge(
                [.init(url: locked, kind: .pdf, password: "wrong"), .init(url: open, kind: .pdf)],
                to: folder.appendingPathComponent("x.pdf"))
        }
        let result = try PDFMerger.merge(
            [.init(url: locked, kind: .pdf, password: "secret"), .init(url: open, kind: .pdf)], to: folder.appendingPathComponent("y.pdf"))
        #expect(result.notes.contains(.passwordRemoved))
        let merged = try #require(PDFDocument(url: result.url))
        #expect(!merged.isEncrypted && merged.pageCount == 2)
    }

    @Test("Signed and animated sources are noted")
    func notes() throws {
        let folder = try TestImages.makeTemporaryFolder("MergeNotes")
        defer { try? FileManager.default.removeItem(at: folder) }
        let signed = folder.appendingPathComponent("signiert.pdf")
        try TestPDFs.writeSigned(to: signed)
        let animated = folder.appendingPathComponent("anim.png")
        try TestImages.writeAnimatedPNG(to: animated)
        let result = try PDFMerger.merge(
            [.init(url: signed, kind: .pdf), .init(url: animated, kind: .png)], to: folder.appendingPathComponent("n.pdf"))
        #expect(result.notes == [.signatureInvalidated, .animatedFirstFrameOnly])
        #expect(result.pageCount == 2)
        let preflight = try PDFPreflight.inspect(result.url, password: nil)
        #expect(!preflight.isSigned)
    }

    @Test("Merged result goes through the PDF engine: target reached or honestly missed", .enabled(if: PDFEngine.isAvailable))
    func compressMerged() async throws {
        let folder = try TestImages.makeTemporaryFolder("MergeTarget")
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = folder.appendingPathComponent("report.pdf")
        try TestPDFs.write(to: pdf, pages: 2, imagePixels: 2400)
        let photos = try (0..<3).map {
            try TestImages.write(
                TestImages.photo(width: 3000, height: 2000, seed: UInt64($0 + 3)), as: .jpeg,
                to: folder.appendingPathComponent("p\($0).jpg"))
        }
        let merged = try PDFMerger.merge(
            [.init(url: pdf, kind: .pdf)] + photos.map { .init(url: $0, kind: .jpeg) },
            to: folder.appendingPathComponent("m.pdf"))
        let item = try #require(FileIntake().resolve([merged.url]).items.first)
        let reachable = Job.batch(from: [item], goal: .customSize, customTargetBytes: 1_000_000)[0]
        let output = try await PDFEngine().compress(reachable) { _ in }
        #expect(output.data.count <= 1_000_000)
        #expect(!output.missedTarget)
        #expect(PDFDocument(data: output.data)?.pageCount == 5)
        let impossible = Job.batch(from: [item], goal: .customSize, customTargetBytes: 50_000)[0]
        let missed = try await PDFEngine().compress(impossible) { _ in }
        #expect(missed.missedTarget == (missed.data.count > 50_000), "size \(missed.data.count)")
        let tiny = Job.batch(from: [item], goal: .customSize, customTargetBytes: 2_000)[0]
        #expect(try await PDFEngine().compress(tiny) { _ in }.missedTarget)
    }
}

@Suite("PDF quality transparency")
struct PDFQualityTests {
    @Test("Levels follow the image settings: Automatic = no visible difference")
    func levels() {
        let automatic = PDFEngine.settings(for: .auto)
        #expect(PDFEngine.level(dpi: automatic.dpi, quality: automatic.quality) == .noVisibleDifference)
        #expect(PDFEngine.level(dpi: 120, quality: 0.65) == .slightlyVisible)
        let smallest = PDFEngine.settings(for: .smallest)
        #expect(PDFEngine.level(dpi: smallest.dpi, quality: smallest.quality) == .clearlyVisible)
    }

    @Test("At most X for PDFs: never larger than Automatic; a tight target offers Automatic back", .enabled(if: PDFEngine.isAvailable))
    func atMost() async throws {
        let folder = try TestImages.makeTemporaryFolder("PDFAtMost")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("r.pdf")
        try TestPDFs.write(to: url, pages: 2, imagePixels: 2400)
        let item = try #require(FileIntake().resolve([url]).items.first)
        let automatic = try await PDFEngine().compress(Job.batch(from: [item], goal: .auto)[0]) { _ in }
        let generous = try await PDFEngine().compress(
            Job.batch(from: [item], goal: .customSize, customTargetBytes: automatic.data.count * 3)[0]
        ) { _ in }
        #expect(abs(generous.data.count - automatic.data.count) <= max(automatic.data.count / 100, 64))
        #expect(generous.level == .noVisibleDifference && generous.alternative == nil)
        let tight = try await PDFEngine().compress(
            Job.batch(from: [item], goal: .customSize, customTargetBytes: automatic.data.count / 3)[0]
        ) { _ in }
        #expect(tight.level?.sacrificesQuality == true)
        let alternative = try #require(tight.alternative)
        #expect(alternative.level == .noVisibleDifference && alternative.data.count > tight.data.count)
    }
}

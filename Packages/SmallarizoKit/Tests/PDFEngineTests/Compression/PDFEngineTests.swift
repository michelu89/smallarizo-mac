import CoreEngine
import Foundation
import PDFKit
import TestSupport
import Testing

@testable import PDFEngine

@Suite("PDF preflight")
struct PDFPreflightTests {
    @Test("Signed PDFs are recognised and passed through untouched")
    func signed() async throws {
        let folder = try TestImages.makeTemporaryFolder("Signed")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("signed.pdf")
        try TestPDFs.writeSigned(to: url)
        #expect(try PDFPreflight.inspect(url, password: nil).isSigned)
        let item = try #require(FileIntake().resolve([url]).items.first)
        let output = try await PDFEngine().compress(Job.batch(from: [item], goal: .auto)[0]) { _ in }
        #expect(output.passThrough == .signedPDF)
        #expect(output.data == (try Data(contentsOf: url)))
    }

    @Test("Encrypted PDFs need the password; a wrong one is reported")
    func password() throws {
        let folder = try TestImages.makeTemporaryFolder("Locked")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("locked.pdf")
        try TestPDFs.write(to: url, pages: 1, imagePixels: 600, userPassword: "secret", ownerPassword: "owner")
        #expect(throws: CompressionError.passwordRequired) { try PDFPreflight.inspect(url, password: nil) }
        #expect(throws: CompressionError.wrongPassword) { try PDFPreflight.inspect(url, password: "wrong") }
        let ok = try PDFPreflight.inspect(url, password: "secret")
        #expect(ok.isEncrypted && !ok.isSigned && ok.pageCount == 1)
    }

    @Test("PDFs are taken in by FileIntake")
    func intake() throws {
        let folder = try TestImages.makeTemporaryFolder("PDFIntake")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("a.pdf")
        try TestPDFs.write(to: url, pages: 1, imagePixels: 300)
        let item = try #require(FileIntake().resolve([url]).items.first)
        #expect(item.kind == .pdf && item.isReadable)
    }
}

@Suite("PDF compression", .enabled(if: PDFEngine.isAvailable))
struct PDFCompressionTests {
    private func job(_ url: URL, _ goal: Goal, password: String? = nil, target: Int? = nil) throws -> Job {
        let item = try #require(FileIntake().resolve([url]).items.first)
        let job = Job.batch(from: [item], goal: goal, customTargetBytes: target)[0]
        return password.map { job.with(password: $0) } ?? job
    }

    @Test("Text is identical before and after; the file is clearly smaller")
    func textPreserved() async throws {
        let folder = try TestImages.makeTemporaryFolder("PDFText")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("report.pdf")
        try TestPDFs.write(to: url, pages: 3, imagePixels: 2400)
        let job = try job(url, .auto)
        let pages = PageCounter()
        let output = try await PDFEngine().compress(job, progress: { _ in }, pages: { current, total in pages.record(current, total) })
        #expect(!output.isPassThrough)
        #expect(Double(output.data.count) < 0.6 * Double(job.originalBytes), "\(output.data.count) of \(job.originalBytes)")
        let before = try #require(PDFDocument(url: url)?.string)
        let after = try #require(PDFDocument(data: output.data)?.string)
        #expect(before == after)
        #expect(PDFDocument(data: output.data)?.pageCount == 3)
        #expect(pages.last == 3 && pages.total == 3)
    }

    @Test("An encrypted PDF stays encrypted and opens with the same password")
    func encryptionPreserved() async throws {
        let folder = try TestImages.makeTemporaryFolder("PDFCrypt")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("locked.pdf")
        try TestPDFs.write(to: url, pages: 1, imagePixels: 2400, userPassword: "secret", ownerPassword: "owner")
        let output = try await PDFEngine().compress(try job(url, .auto, password: "secret")) { _ in }
        #expect(output.data.count < (try Data(contentsOf: url)).count)
        let document = try #require(PDFDocument(data: output.data))
        #expect(document.isEncrypted && document.isLocked)
        #expect(!document.unlock(withPassword: "wrong"))
        #expect(document.unlock(withPassword: "secret"))
        #expect(output.notes.contains(.stillEncrypted))
    }

    @Test("A reachable target size is met")
    func targetReached() async throws {
        let folder = try TestImages.makeTemporaryFolder("PDFTarget")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("large.pdf")
        try TestPDFs.write(to: url, pages: 4, imagePixels: 3000)
        let original = try Data(contentsOf: url).count
        let target = original / 6
        let output = try await PDFEngine().compress(try job(url, .customSize, target: target)) { _ in }
        #expect(output.data.count <= target)
        #expect(!output.missedTarget)
    }

    @Test("An unreachable target is reported honestly with the smallest version")
    func targetMissed() async throws {
        let folder = try TestImages.makeTemporaryFolder("PDFMiss")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("text.pdf")
        try TestPDFs.write(to: url, pages: 4, imagePixels: 1500)
        let output = try await PDFEngine().compress(try job(url, .customSize, target: 2_000)) { _ in }
        #expect(output.missedTarget)
        #expect(output.data.count > 2_000)
        #expect(PDFDocument(data: output.data)?.pageCount == 4)
    }

    @Test("Duplicate images are merged")
    func duplicates() async throws {
        let folder = try TestImages.makeTemporaryFolder("PDFDup")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("dup.pdf")
        try TestPDFs.write(to: url, pages: 2, imagePixels: 1800, duplicateImage: true)
        let output = try await PDFEngine().compress(try job(url, .auto)) { _ in }
        #expect(output.data.count < (try Data(contentsOf: url)).count)
        #expect(PDFDocument(data: output.data)?.string == PDFDocument(url: url)?.string)
    }
}

final class PageCounter: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var last = 0
    private(set) var total = 0
    func record(_ current: Int, _ total: Int) {
        lock.lock(); defer { lock.unlock() }
        last = current
        self.total = total
    }
}

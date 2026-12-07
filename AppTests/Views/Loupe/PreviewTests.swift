import AppKit
import Foundation
import Testing

@testable import Smallarizo

@Suite("Free before/after preview", .serialized)
@MainActor
struct PreviewTests {
    @Test("Preview and loupe with zoom open for everyone")
    func freePreview() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        state.receiveDrop([try Fixtures.photo(in: dir)], goal: .auto)
        #expect(await Fixtures.waitUntil { state.phase == .results })
        let result = try #require(state.results.first)
        let before = NSApp.windows.count
        state.openPreview(for: result)
        #expect(NSApp.windows.count > before)
        NSApp.windows.filter { $0.title.contains(result.outputURL.lastPathComponent) }.forEach { $0.close() }
        let beforeLoupe = NSApp.windows.count
        state.openComparison(for: result)
        #expect(NSApp.windows.count > beforeLoupe)
        NSApp.windows.filter { $0.title.contains(result.outputURL.lastPathComponent) }.forEach { $0.close() }
    }

    @Test("PDFs show their first page in the preview")
    func pdfFirstPage() throws {
        let dir = try Fixtures.folder()
        let pdf = try Fixtures.encryptedPDF(in: dir, password: "")
        let image = try #require(LoupeView.previewImage(pdf))
        #expect(image.size.width > 0)
        let photo = try Fixtures.photo(in: dir)
        #expect(LoupeView.previewImage(photo) != nil)
    }
}

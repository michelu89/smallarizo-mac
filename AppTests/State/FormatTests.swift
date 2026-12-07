import AppKit
import CoreEngine
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Smallarizo

@Suite("Formats in the panel", .serialized)
@MainActor
struct FormatTests {
    private func tiff(in dir: URL, name: String = "scan.tiff") throws -> URL {
        let jpeg = try Fixtures.photo(in: dir, name: "src-\(name).jpg", width: 1600, height: 1200, noise: 4)
        let source = try #require(CGImageSourceCreateWithURL(jpeg as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let url = dir.appendingPathComponent(name)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    @Test("TIFF becomes JPEG with a visible label; “Keep original format” gives TIFF back and can be undone")
    func keepOriginal() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let url = try tiff(in: dir)
        state.receiveDrop([url], goal: .auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.phase == .results && state.results.count == 1 })
        let converted = try #require(state.results.first)
        #expect(converted.sourceKind == .tiff && converted.outputKind == .jpeg)
        #expect(state.canKeepOriginalFormat(converted))
        let itemID = try #require(state.items.first?.id)
        state.keepOriginalFormat(itemID)
        #expect(
            await Fixtures.waitUntil(.seconds(60)) {
                state.results.first?.sourceKind == .tiff && !state.isProcessing && state.results.count == 1
            })
        let kept = try #require(state.results.first)
        #expect(kept.outputKind == .tiff || kept.passThrough == .alreadyOptimal)
        #expect(state.formatUndo[url] != nil)
        let keptID = try #require(state.items.first?.id)
        state.undoKeepOriginal(keptID)
        #expect(state.results.first?.outputKind == .jpeg)
    }

    @Test("WebP preference: WebP or the smaller JPEG with a visible note")
    func webpPreference() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        state.settings.outputPreference = .webp
        let dir = try Fixtures.folder()
        state.receiveDrop([try Fixtures.photo(in: dir, width: 1600, height: 1200, noise: 4)], goal: .auto)
        #expect(await Fixtures.waitUntil(.seconds(60)) { state.phase == .results && state.results.count == 1 })
        let result = try #require(state.results.first)
        #expect(result.outputKind == .webp || result.notes.contains(.webpWouldBeLarger))
    }

    @Test("SVG is cleaned up and stays SVG; unsupported files are named")
    func svgAndSkipped() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        let dir = try Fixtures.folder()
        let svg = dir.appendingPathComponent("logo.svg")
        try Data(
            """
            <?xml version="1.0"?>
            <!-- Editor -->
            <svg xmlns="http://www.w3.org/2000/svg" xmlns:inkscape="http://www.inkscape.org/namespaces/inkscape" viewBox="0 0 100 100">
              <metadata>x</metadata>
              <rect x="10.000000001" y="10.000000001" width="80.000000001" height="80.000000001" fill="#3A7BFD" inkscape:label="a"/>
            </svg>
            """.utf8
        ).write(to: svg)
        let psd = dir.appendingPathComponent("ebenen.psd")
        try Data("8BPS".utf8).write(to: psd)
        state.receiveDrop([svg, psd], goal: .auto)
        #expect(await Fixtures.waitUntil(.seconds(30)) { state.phase == .results && state.results.count == 1 })
        let result = try #require(state.results.first)
        #expect(result.outputKind == .svg && result.passThrough == nil && result.outputBytes < result.originalBytes)
        #expect(state.skippedNames == ["ebenen.psd"])
        #expect(state.resultDescription == .vectorCleaned)
    }

    @Test("Drag hint and unsupported signal")
    func hints() async throws {
        #expect(AppState.conversionHint(for: [.tiff], preference: .automatic) != nil)
        #expect(AppState.conversionHint(for: [.jpeg], preference: .automatic) == nil)
        #expect(AppState.conversionHint(for: [.jpeg], preference: .webp) != nil)
        #expect(AppState.conversionHint(for: [.tiff], preference: .keepOriginal) == nil)
        let state = Fixtures.makeState()
        state.flashUnsupportedDrag()
        #expect(state.rejectsDrag)
        #expect(await Fixtures.waitUntil(.seconds(3)) { !state.rejectsDrag })
    }

    @Test("Output preference is stored")
    func preferenceStored() {
        let defaults = Fixtures.defaults()
        let settings = AppSettings(defaults: defaults)
        #expect(settings.outputPreference == .automatic)
        settings.outputPreference = .keepOriginal
        #expect(AppSettings(defaults: defaults).outputPreference == .keepOriginal)
    }

    @Test("Each output format has a one-line explanation and three examples; animated GIFs always stay")
    func settingsExplanations() {
        for preference in OutputPreference.allCases {
            #expect(!String(localized: preference.caption).isEmpty)
            #expect(preference.examples.count == 3)
            #expect(String(localized: preference.examples[2].1) == String(localized: "stays GIF"))
        }
        #expect(String(localized: OutputPreference.keepOriginal.examples[0].1) == "TIFF")
    }
}

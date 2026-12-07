import CoreEngine
import CoreGraphics
import Foundation
import ImageIO
import TestSupport
import Testing

@testable import ImageEngine

@Suite("New input formats and output preferences")
struct NewFormatsTests {
    private func compress(_ url: URL, goal: Goal = .auto, preference: OutputPreference = .automatic) async throws -> CompressionOutput {
        let item = try #require(FileIntake().resolve([url]).items.first)
        let job = Job.batch(from: [item], goal: goal, preference: preference)[0]
        return try await ImageEngine().compress(job) { _ in }
    }

    @Test("TIFF and BMP photos become JPEG, much smaller")
    func photos() async throws {
        let folder = try TestImages.makeTemporaryFolder("Formats")
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = TestImages.photo(width: 1600, height: 1200, noise: 5)
        for kind in [ImageKind.tiff, .bmp] {
            let url = try TestImages.write(photo, as: kind, to: folder.appendingPathComponent("p.\(kind.preferredFilenameExtension)"))
            let output = try await compress(url)
            #expect(output.kind == .jpeg, "\(kind)")
            #expect(output.passThrough == nil)
            #expect(output.data.count * 5 < (try Data(contentsOf: url)).count, "\(kind)")
        }
    }

    @Test("Transparency is never lost: graphics with alpha become PNG; a still GIF becomes PNG")
    func transparency() async throws {
        let folder = try TestImages.makeTemporaryFolder("Alpha")
        defer { try? FileManager.default.removeItem(at: folder) }
        let logo = TestImages.graphic(width: 800, height: 600, alpha: true)
        let tiff = try TestImages.write(logo, as: .tiff, to: folder.appendingPathComponent("logo.tiff"))
        let output = try await compress(tiff)
        #expect(output.kind == .png)
        let decoded = try #require(TestImages.image(from: output.data))
        #expect(decoded.alphaInfo != .none && decoded.alphaInfo != .noneSkipLast)
        let gif = try TestImages.write(TestImages.graphic(width: 400, height: 300), as: .gif, to: folder.appendingPathComponent("s.gif"))
        #expect(try await compress(gif).kind == .png)
    }

    @Test("AVIF is read; the result is JPEG or the original when that is already smaller", .enabled(if: ImageCodec.canEncode(.avif)))
    func avif() async throws {
        let folder = try TestImages.makeTemporaryFolder("AVIF")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.photo(width: 1200, height: 900, noise: 5), as: .avif, to: folder.appendingPathComponent("p.avif"), quality: 0.95)
        let item = try #require(FileIntake().resolve([url]).items.first)
        #expect(item.kind == .avif)
        let output = try await compress(url)
        #expect(output.kind == .jpeg || output.passThrough == .alreadyOptimal)
    }

    @Test("Multi-page TIFFs and animated GIFs stay unchanged")
    func untouched() async throws {
        let folder = try TestImages.makeTemporaryFolder("Multi")
        defer { try? FileManager.default.removeItem(at: folder) }
        for kind in [ImageKind.tiff, .gif] {
            let url = folder.appendingPathComponent("multi.\(kind.preferredFilenameExtension)")
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, kind.utType.identifier as CFString, 2, nil))
            CGImageDestinationAddImage(destination, TestImages.graphic(width: 200, height: 200), nil)
            CGImageDestinationAddImage(destination, TestImages.photo(width: 200, height: 200), nil)
            #expect(CGImageDestinationFinalize(destination))
            let output = try await compress(url)
            #expect(output.passThrough == (kind == .tiff ? .multiPage : .animated))
        }
    }

    @Test("Keep original format: TIFF stays TIFF (lossless LZW), PNG photo stays PNG")
    func keepOriginal() async throws {
        let folder = try TestImages.makeTemporaryFolder("Keep")
        defer { try? FileManager.default.removeItem(at: folder) }
        let tiff = try TestImages.write(
            TestImages.graphic(width: 1200, height: 900), as: .tiff, to: folder.appendingPathComponent("g.tiff"))
        let kept = try await compress(tiff, preference: .keepOriginal)
        #expect(kept.kind == .tiff || kept.passThrough == .alreadyOptimal)
        let png = try TestImages.write(
            TestImages.photo(width: 1200, height: 900, noise: 5), as: .png, to: folder.appendingPathComponent("p.png"))
        #expect(try await compress(png).kind == .jpeg)
        let pngKept = try await compress(png, preference: .keepOriginal)
        #expect(pngKept.kind == .png || pngKept.passThrough == .alreadyOptimal)
    }

    @Test(
        "WebP preference: WebP where it is smaller, otherwise the smaller regular file with a note; e-mail stays JPEG",
        .enabled(if: ImageCodec.canEncode(.webp)))
    func webpPreference() async throws {
        let folder = try TestImages.makeTemporaryFolder("WebP")
        defer { try? FileManager.default.removeItem(at: folder) }
        let shot = try TestImages.write(
            TestImages.uiScreenshot(width: 1440, height: 900), as: .png, to: folder.appendingPathComponent("s.png"))
        let webp = try await compress(shot, preference: .webp)
        #expect(webp.kind == .webp)
        #expect(webp.data.count < (try await compress(shot)).data.count)

        let noisy = try TestImages.write(
            TestImages.photo(width: 1600, height: 1200, noise: 8), as: .jpeg, to: folder.appendingPathComponent("n.jpg"))
        let automatic = try await compress(noisy)
        let preferred = try await compress(noisy, preference: .webp)
        #expect(preferred.data.count <= automatic.data.count || preferred.kind == .webp)
        if preferred.kind == .jpeg { #expect(preferred.notes.contains(.webpWouldBeLarger)) }
        #expect(try await compress(noisy, goal: .email5MB, preference: .webp).kind == .jpeg)
    }
}

@Suite("SVG clean-up")
struct SVGTests {
    static let editorExport = """
        <?xml version="1.0" encoding="UTF-8" standalone="no"?>
        <!-- Created with Inkscape (http://www.inkscape.org/) -->
        <svg xmlns="http://www.w3.org/2000/svg" xmlns:inkscape="http://www.inkscape.org/namespaces/inkscape"
             xmlns:sodipodi="http://sodipodi.sourceforge.net/DTD/sodipodi-0.dtd" width="200" height="200" viewBox="0 0 200 200"
             inkscape:version="1.3" sodipodi:docname="logo.svg">
          <sodipodi:namedview id="namedview1" pagecolor="#ffffff" inkscape:zoom="1.2345678"/>
          <metadata><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#"><rdf:Description/></rdf:RDF></metadata>
          <defs id="defs1">
            <linearGradient id="g1" x1="0.000000" y1="0.000000" x2="200.000000" y2="200.000000" gradientUnits="userSpaceOnUse">
              <stop offset="0.000000" stop-color="#3A7BFD"/>
              <stop offset="1.000000" stop-color="#6B3FE0"/>
            </linearGradient>
          </defs>
          <g inkscape:label="Ebene 1" inkscape:groupmode="layer" id="layer1">
            <!-- Hintergrund -->
            <rect x="10.000000001" y="10.000000001" width="180.00000002" height="180.00000002" rx="40.123456789" fill="url(#g1)"/>
            <path d="M 60.123456789,50.987654321 L 140.111111111,50.222222222 L 140.333333333,150.444444444 L 60.555555555,150.666666666 Z"
                  fill="#ffffff" stroke="#1a1050" stroke-width="2.000000000"/>
            <circle cx="100.000000001" cy="100.000000001" r="20.123456789" fill="#6B3FE0" opacity="0.500000000"/>
            <text x="100" y="190" font-size="12">  Smallarizo  </text>
          </g>
        </svg>
        """

    @Test("Editor data, comments and long numbers go; the drawing stays the same")
    func editorExport() throws {
        let original = Data(Self.editorExport.utf8)
        let minified = try #require(SVGMinifier.minify(original))
        let text = String(decoding: minified, as: UTF8.self)
        #expect(minified.count * 10 < original.count * 7)
        #expect(!text.contains("inkscape") && !text.contains("sodipodi") && !text.contains("<!--") && !text.contains("metadata"))
        #expect(text.contains("id=\"g1\"") && text.contains("url(#g1)"))
        #expect(text.contains("  Smallarizo  "))
        let similarity = try #require(SVGEngine.similarity(original, minified))
        #expect(similarity >= SVGEngine.requiredSimilarity)
    }

    @Test("Numbers are shortened to a safe precision; arc paths stay untouched")
    func numbers() throws {
        #expect(SVGMinifier.shorten("M 60.123456789,50.987654321 L 0.5 -0.25", decimals: 2) == "M 60.12,50.99 L .5 -.25")
        let arc = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 100 100\"><path d=\"M10 10 a25 25 0 01 50.123456 50\"/></svg>"
        let minified = try #require(SVGMinifier.minify(Data(arc.utf8)))
        #expect(String(decoding: minified, as: UTF8.self).contains("a25 25 0 01 50.123456 50"))
    }

    @Test("The engine keeps the original when nothing can be saved safely")
    func keepsOriginal() async throws {
        let folder = try TestImages.makeTemporaryFolder("SVG")
        defer { try? FileManager.default.removeItem(at: folder) }
        let tight = folder.appendingPathComponent("tight.svg")
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 1 1\"><rect width=\"1\" height=\"1\"/></svg>".utf8).write(
            to: tight)
        let item = try #require(FileIntake().resolve([tight]).items.first)
        #expect(item.kind == .svg)
        let output = try await SVGEngine().compress(Job.batch(from: [item], goal: .auto)[0]) { _ in }
        #expect(output.passThrough == .alreadyOptimal)
        #expect(!output.missedTarget)
        let budgeted = try await SVGEngine().compress(
            Job.batch(from: [item], goal: .customSize, customTargetBytes: item.byteCount - 1)[0]) { _ in }
        #expect(budgeted.passThrough == .alreadyOptimal && budgeted.missedTarget)
        let export = folder.appendingPathComponent("export.svg")
        try Data(Self.editorExport.utf8).write(to: export)
        let exportItem = try #require(FileIntake().resolve([export]).items.first)
        let cleaned = try await SVGEngine().compress(Job.batch(from: [exportItem], goal: .auto)[0]) { _ in }
        #expect(cleaned.passThrough == nil && cleaned.kind == .svg && cleaned.data.count < exportItem.byteCount)
    }

    @Test("Inkscape export with a scaling matrix and relative paths stays pixel-identical")
    func scaledRelativePaths() throws {
        var paths = ""
        for i in 0..<20 {
            let x = 10.123456 + Double(i) * 3.987654
            paths +=
                "<path d=\"m \(x),950.362183 c 1.234567,2.345678 3.456789,-1.234567 5.678901,0.987654 l 2.111111,4.222222 z\" style=\"fill:#6b3fe0\"/>"
        }
        let svg = """
            <svg xmlns="http://www.w3.org/2000/svg" xmlns:inkscape="http://www.inkscape.org/namespaces/inkscape" width="100" height="145">
              <g inkscape:label="Layer 1" transform="translate(0,-907.36218)">
                <g transform="matrix(2.7478422,0,0,2.7478422,70.700738,-1605.1298)">\(paths)</g>
              </g>
            </svg>
            """
        let original = Data(svg.utf8)
        let minified = try #require(SVGMinifier.minify(original))
        let text = String(decoding: minified, as: UTF8.self)
        #expect(text.contains("matrix(2.7478422,0,0,2.7478422,70.700738,-1605.1298)"))
        #expect(minified.count < original.count)
        #expect(try #require(SVGEngine.similarity(original, minified)) >= SVGEngine.requiredSimilarity)
    }
}

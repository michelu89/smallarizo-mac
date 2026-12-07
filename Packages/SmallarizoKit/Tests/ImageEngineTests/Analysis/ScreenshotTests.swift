import CoreEngine
import CoreGraphics
import Foundation
import ImageIO
import TestSupport
import Testing

@testable import ImageEngine

@Suite("Screenshots and palette PNG")
struct ScreenshotTests {
    let engine = ImageEngine()

    private func compress(_ url: URL, _ goal: Goal) async throws -> (Job, CompressionOutput) {
        let item = try #require(TestImages.intakeItem(for: url))
        let job = Job.batch(from: [item], goal: goal)[0]
        return (job, try await engine.compress(job) { _ in })
    }

    private func writeScreenshot(_ folder: URL, name: String = "Bildschirmfoto.png", photoInset: Bool = false) throws -> URL {
        try TestImages.write(
            TestImages.uiScreenshot(photoInset: photoInset), as: .png, to: folder.appendingPathComponent(name),
            properties: TestImages.retinaScreenshotProperties
        )
    }

    @Test("Screenshot metadata and display sizes are recognised")
    func detection() {
        let retina = ScreenshotClassifier.screenshotTraits(
            properties: TestImages.retinaScreenshotProperties, width: 2880, height: 1800, kind: .png)
        #expect(retina.isScreenshot && retina.isRetina)
        let bySize = ScreenshotClassifier.screenshotTraits(properties: [:], width: 1920, height: 1080, kind: .png)
        #expect(bySize.isScreenshot && !bySize.isRetina)
        let photo = ScreenshotClassifier.screenshotTraits(properties: [:], width: 4000, height: 3000, kind: .jpeg)
        #expect(!photo.isScreenshot)
    }

    @Test("Classifier: UI/text versus photo-like")
    func classification() {
        #expect(ScreenshotClassifier.classify(TestImages.uiScreenshot()).0 == .uiText)
        #expect(ScreenshotClassifier.classify(TestImages.graphic(width: 800, height: 600)).0 == .uiText)
        #expect(ScreenshotClassifier.classify(TestImages.photo(width: 1200, height: 800)).0 == .photoLike)
    }

    @Test("Routing for screenshots and transparency")
    func routing() {
        let ui = ImageTraits(hasAlpha: false, content: .uiText, isScreenshot: true, isRetina: true)
        #expect(EngineRouter.plan(for: .png, goal: .auto, traits: ui) == OutputPlan(kind: .png, palettize: true, downscaleRetina: false))
        #expect(EngineRouter.plan(for: .png, goal: .email5MB, traits: ui).downscaleRetina == false)
        #expect(EngineRouter.plan(for: .png, goal: .messenger, traits: ui).downscaleRetina)
        #expect(EngineRouter.plan(for: .png, goal: .smallest, traits: ui).downscaleRetina)
        let photoShot = ImageTraits(hasAlpha: false, content: .photoLike, isScreenshot: true, isRetina: true)
        #expect(EngineRouter.plan(for: .png, goal: .auto, traits: photoShot).kind == .jpeg)
        let alpha = ImageTraits(hasAlpha: true, content: .photoLike)
        #expect(
            EngineRouter.plan(for: .png, goal: .auto, traits: alpha) == OutputPlan(kind: .png, palettize: true, downscaleRetina: false))
    }

    @Test("A 2x UI screenshot of several MB gets clearly smaller with sharp text")
    func uiScreenshotShrinks() async throws {
        let folder = try TestImages.makeTemporaryFolder("Shot")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try writeScreenshot(folder)
        let (job, output) = try await compress(url, .auto)
        #expect(job.originalBytes > 1_000_000, "fixture should be a few MB, is \(job.originalBytes)")
        #expect(output.kind == .png)
        #expect(Double(output.data.count) < 0.6 * Double(job.originalBytes), "\(output.data.count) of \(job.originalBytes)")

        let original = try #require(TestImages.image(from: try Data(contentsOf: url)))
        let result = try #require(TestImages.image(from: output.data))
        #expect(result.width == original.width)
        let crop = CGRect(x: 600, y: 300, width: 900, height: 500)
        let a = try #require(original.cropping(to: crop)), b = try #require(result.cropping(to: crop))
        #expect(try #require(QualityGuard.ssim(a, b)) >= 0.98)
        #expect((TestImages.properties(of: output.data)[kCGImagePropertyDPIWidth] as? NSNumber)?.intValue == 144)
    }

    @Test("Messenger scales a Retina screenshot to 1x")
    func retinaDownscale() async throws {
        let folder = try TestImages.makeTemporaryFolder("Retina")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try writeScreenshot(folder)
        let image = try #require(TestImages.image(from: try await compress(url, .messenger).1.data))
        #expect(image.width == 1440 && image.height == 900)
        let keep = try #require(TestImages.image(from: try await compress(url, .email5MB).1.data))
        #expect(keep.width == 2880)
    }

    @Test("Portal < 2 MB is reached for a large screenshot")
    func portalTarget() async throws {
        let folder = try TestImages.makeTemporaryFolder("Portal")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.uiScreenshot(width: 5120, height: 2880, photoInset: true), as: .png,
            to: folder.appendingPathComponent("big.png"), properties: TestImages.retinaScreenshotProperties
        )
        let (job, output) = try await compress(url, .portal2MB)
        #expect(job.originalBytes > 2_000_000, "fixture must exceed 2 MB, is \(job.originalBytes)")
        #expect(output.data.count <= 2_000_000)
    }

    @Test("Palette PNG round-trips colours and alpha")
    func paletteRoundTrip() throws {
        var pixels = [UInt8](repeating: 0, count: 64 * 32 * 4)
        for y in 0..<32 {
            for x in 0..<64 {
                let i = (y * 64 + x) * 4
                pixels[i] = UInt8(x * 4); pixels[i + 1] = UInt8(y * 8); pixels[i + 2] = 200
                pixels[i + 3] = x < 8 ? 0 : (x < 16 ? 128 : 255)
            }
        }
        for i in stride(from: 0, to: pixels.count, by: 4) { pixels[i] &= 0xC0; pixels[i + 1] &= 0xC0 }
        let bitmap = RGBABitmap(width: 64, height: 32, pixels: pixels)
        let quantized = PaletteQuantizer.quantize(bitmap)
        #expect(quantized.isExact)
        let data = try IndexedPNG.encode(quantized)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let back = try #require(RGBABitmap(decoded))
        for y in 0..<32 {
            for x in 0..<64 {
                let i = (y * 64 + x) * 4
                #expect(back.pixels[i + 3] == pixels[i + 3], "alpha at \(x),\(y)")
                if pixels[i + 3] == 255 {
                    #expect(back.pixels[i] == pixels[i] && back.pixels[i + 1] == pixels[i + 1] && back.pixels[i + 2] == pixels[i + 2])
                }
            }
        }
    }

    @Test("Many-colour images are reduced to ≤ 256 colours; alpha images stay PNG with alpha")
    func quantisedAlpha() async throws {
        let image = TestImages.photo(width: 300, height: 300, alpha: true, noise: 4)
        let bitmap = try #require(RGBABitmap(image))
        let quantized = PaletteQuantizer.quantize(bitmap)
        #expect(!quantized.isExact)
        #expect(quantized.palette.count <= 256)
        let data = try IndexedPNG.encode(quantized)
        let decoded = try #require(TestImages.image(from: data))
        let back = try #require(RGBABitmap(decoded))
        #expect(back.hasTransparency)
        #expect(back.pixels[3] == 0)

        let folder = try TestImages.makeTemporaryFolder("Alpha")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.graphic(width: 900, height: 600, alpha: true), as: .png, to: folder.appendingPathComponent("alpha.png"))
        let (job, output) = try await compress(url, .auto)
        #expect(output.kind == .png)
        #expect(output.data.count < job.originalBytes)
        let outputImage = try #require(TestImages.image(from: output.data))
        #expect(try #require(RGBABitmap(outputImage)).hasTransparency)
    }

    @Test("Gradients are not palettised when the palette looks worse")
    func gradientGuard() throws {
        let gradient = TestImages.photo(width: 600, height: 400, noise: 0)
        let reference = try #require(QualityGuard.reference(for: gradient))
        let candidate = PNGEncoder.paletteCandidate(gradient, dpi: nil, reference: reference, threshold: 0.9999)
        #expect(candidate == nil)
    }
}

@Suite("Edge cases")
struct EdgeCaseTests {
    let engine = ImageEngine()

    @Test("Animated images are passed through untouched")
    func animated() async throws {
        let folder = try TestImages.makeTemporaryFolder("Animated")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("anim.png")
        try TestImages.writeAnimatedPNG(to: url)
        let item = try #require(TestImages.intakeItem(for: url))
        let output = try await engine.compress(Job.batch(from: [item], goal: .auto)[0]) { _ in }
        #expect(output.passThrough == .animated)
        #expect(output.data == (try Data(contentsOf: url)))
    }

    @Test("Damaged files become failed jobs instead of crashing")
    func damaged() async throws {
        let folder = try TestImages.makeTemporaryFolder("Damaged")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("kaputt.jpg")
        try Data((0..<4000).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: url)
        let intake = FileIntake().resolve([url])
        let item = try #require(intake.items.first)
        #expect(!item.isReadable)
        let scheduler = JobScheduler(router: EngineRouter(engines: [engine]), store: MemoryResultStore())
        var failure: CompressionError?
        for await event in scheduler.run(Job.batch(from: intake.items, goal: .auto)) {
            if case .failed(_, let error) = event { failure = error }
        }
        #expect(failure == .unreadable)
    }

    @Test("Very large images are decoded through the thumbnail path within the pixel cap")
    func largeImageCap() async throws {
        let folder = try TestImages.makeTemporaryFolder("Large")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(TestImages.photo(width: 2000, height: 1500), as: .jpeg, to: folder.appendingPathComponent("big.jpg"))
        let capped = ImageEngine(maxDecodePixels: 1_000_000)
        let item = try #require(TestImages.intakeItem(for: url))
        let output = try await capped.compress(Job.batch(from: [item], goal: .auto)[0]) { _ in }
        let image = try #require(TestImages.image(from: output.data))
        #expect(image.width * image.height <= 1_000_000)
        #expect(image.width > 1000)
    }

    @Test("16-bit PNGs are handled and written as 8-bit")
    func sixteenBit() async throws {
        let folder = try TestImages.makeTemporaryFolder("Sixteen")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.sixteenBit(width: 800, height: 600), as: .png, to: folder.appendingPathComponent("deep.png"))
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect((CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])?[kCGImagePropertyDepth] as? Int == 16)
        let item = try #require(TestImages.intakeItem(for: url))
        let output = try await engine.compress(Job.batch(from: [item], goal: .auto)[0]) { _ in }
        #expect(output.data.count < item.byteCount)
        let decoded = try #require(TestImages.image(from: output.data))
        #expect(decoded.bitsPerComponent == 8)
    }

    @Test("Local files need no iCloud download; legacy placeholders map to the real name")
    func cloudFiles() async throws {
        let folder = try TestImages.makeTemporaryFolder("Cloud")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(TestImages.photo(width: 50, height: 50), as: .jpeg, to: folder.appendingPathComponent("a.jpg"))
        #expect(!CloudFiles.needsDownload(url))
        try await CloudFiles.ensureLocal(url)
        #expect(
            CloudFiles.realURL(forPlaceholder: folder.appendingPathComponent(".Holiday.heic.icloud"))?.lastPathComponent == "Holiday.heic")
        #expect(CloudFiles.realURL(forPlaceholder: url) == nil)
        let placeholder = folder.appendingPathComponent(".Holiday.heic.icloud")
        try Data([0]).write(to: placeholder)
        let intake = FileIntake().resolve([placeholder])
        #expect(intake.items.first?.needsDownload == true)
        #expect(intake.items.first?.kind == .heic)
    }
}

final class MemoryResultStore: ResultStoring {
    func store(_ data: Data, for sourceURL: URL, kind: ImageKind) throws -> URL {
        URL(fileURLWithPath: "/memory/\(UUID().uuidString)/\(sourceURL.lastPathComponent)")
    }
}

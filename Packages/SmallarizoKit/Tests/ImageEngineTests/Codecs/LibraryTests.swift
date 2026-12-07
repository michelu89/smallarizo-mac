import CoreEngine
import CoreGraphics
import Foundation
import ImageIO
import TestSupport
import Testing

@testable import ImageEngine

@Suite("WebP and oxipng", .enabled(if: WebPCodec.isAvailable && OxiPNG.isAvailable))
struct LibraryTests {
    let engine = ImageEngine()

    private func compress(_ url: URL, _ goal: Goal) async throws -> (Job, CompressionOutput) {
        let item = try #require(TestImages.intakeItem(for: url))
        let job = Job.batch(from: [item], goal: goal)[0]
        return (job, try await engine.compress(job) { _ in })
    }

    @Test("WebP round trip through libwebp and ImageIO")
    func webpRoundTrip() throws {
        let image = TestImages.photo(width: 640, height: 480)
        let data = try WebPCodec.encode(image, quality: 0.9)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "org.webmproject.webp")
        let decoded = try #require(TestImages.image(from: data))
        #expect(decoded.width == 640 && decoded.height == 480)
        #expect(try #require(QualityGuard.ssim(image, decoded)) > 0.97)

        let lossless = try WebPCodec.encode(TestImages.graphic(width: 200, height: 100, alpha: true), quality: 1, lossless: true)
        let losslessImage = try #require(TestImages.image(from: lossless))
        let back = try #require(RGBABitmap(losslessImage))
        #expect(back.hasTransparency)
    }

    @Test("WebP stays WebP for Automatic, becomes JPEG for sharing goals")
    func webpRouting() async throws {
        let folder = try TestImages.makeTemporaryFolder("WebP")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("photo.webp")
        try WebPCodec.encode(TestImages.photo(width: 1600, height: 1200), quality: 1).write(to: url)
        let auto = try await compress(url, .auto)
        #expect(auto.1.kind == .webp || auto.1.isPassThrough)
        #expect(auto.1.data.count <= auto.0.originalBytes)
        let messenger = try await compress(url, .messenger).1
        #expect(messenger.kind == .jpeg)
    }

    @Test("WebP takes part in the target-size search")
    func webpTarget() async throws {
        let folder = try TestImages.makeTemporaryFolder("WebPTarget")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("big.webp")
        try WebPCodec.encode(TestImages.photo(width: 4000, height: 3000, noise: 40), quality: 1).write(to: url)
        let item = try #require(TestImages.intakeItem(for: url))
        let job = Job.batch(from: [item], goal: .customSize, customTargetBytes: 400_000)[0]
        #expect(job.originalBytes > 400_000)
        let output = try await engine.compress(job) { _ in }
        #expect(output.kind == .webp)
        #expect(output.data.count <= 400_000)
    }

    @Test("oxipng never makes a PNG larger and keeps the pixels")
    func oxipngNeverEnlarges() throws {
        for image in [TestImages.graphic(width: 800, height: 600), TestImages.photo(width: 300, height: 200, alpha: true)] {
            let png = TestImages.encode(image, as: .png)
            let optimised = OxiPNG.optimize(png)
            #expect(optimised.count <= png.count)
            let imageA = try #require(TestImages.image(from: png))
            let imageB = try #require(TestImages.image(from: optimised))
            let a = try #require(RGBABitmap(imageA))
            let b = try #require(RGBABitmap(imageB))
            #expect(a.pixels == b.pixels)
        }
        let junk = Data([1, 2, 3, 4])
        #expect(OxiPNG.optimize(junk) == junk)
    }

    @Test("PNG output gets the oxipng pass")
    func pngPass() async throws {
        let folder = try TestImages.makeTemporaryFolder("Oxi")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(TestImages.graphic(width: 1200, height: 800), as: .png, to: folder.appendingPathComponent("g.png"))
        let output = try await compress(url, .auto).1
        #expect(output.kind == .png)
        #expect(OxiPNG.optimize(output.data).count == output.data.count)
    }
}

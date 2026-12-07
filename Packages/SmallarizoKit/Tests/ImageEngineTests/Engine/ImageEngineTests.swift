import CoreEngine
import CoreGraphics
import Foundation
import ImageEngine
import ImageIO
import TestSupport
import Testing

@Suite("Image engine")
struct ImageEngineTests {
    let engine = ImageEngine()

    private func job(_ url: URL, _ goal: Goal) throws -> Job {
        let item = try #require(TestImages.intakeItem(for: url))
        return Job.batch(from: [item], goal: goal)[0]
    }

    private func compress(_ url: URL, _ goal: Goal) async throws -> (Job, CompressionOutput) {
        let job = try job(url, goal)
        return (job, try await engine.compress(job) { _ in })
    }

    @Test("Results are never larger than the original", arguments: Goal.allCases)
    func neverLarger(goal: Goal) async throws {
        let folder = try TestImages.makeTemporaryFolder("NeverLarger")
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = [
            try TestImages.write(TestImages.photo(width: 900, height: 600), as: .jpeg, to: folder.appendingPathComponent("photo.jpg")),
            try TestImages.write(
                TestImages.photo(width: 300, height: 200), as: .jpeg, to: folder.appendingPathComponent("small.jpg"), quality: 0.25),
            try TestImages.write(TestImages.graphic(width: 900, height: 600), as: .png, to: folder.appendingPathComponent("shot.png")),
            try TestImages.write(
                TestImages.photo(width: 600, height: 600, alpha: true), as: .png, to: folder.appendingPathComponent("alpha.png")),
            try TestImages.write(
                TestImages.photo(width: 900, height: 600), as: .heic, to: folder.appendingPathComponent("photo.heic"), quality: 0.6),
        ]
        for file in files {
            let (job, output) = try await compress(file, goal)
            #expect(output.data.count <= job.originalBytes, "\(file.lastPathComponent) grew with \(goal)")
            #expect(TestImages.image(from: output.data) != nil)
        }
    }

    @Test("A file that is already optimal is passed through")
    func alreadyOptimal() async throws {
        let folder = try TestImages.makeTemporaryFolder("Optimal")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.photo(width: 240, height: 160), as: .jpeg, to: folder.appendingPathComponent("tiny.jpg"), quality: 0.2)
        let (job, output) = try await compress(url, .auto)
        #expect(output.isPassThrough)
        #expect(output.data.count <= job.originalBytes)
    }

    @Test("Auto keeps luma SSIM at or above 0.985", arguments: [ImageKind.jpeg, .heic])
    func autoSSIM(kind: ImageKind) async throws {
        let folder = try TestImages.makeTemporaryFolder("SSIM")
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = TestImages.photo(width: 1600, height: 1200)
        let url = try TestImages.write(original, as: kind, to: folder.appendingPathComponent("photo.\(kind.preferredFilenameExtension)"))
        let (job, output) = try await compress(url, .auto)
        #expect(!output.isPassThrough)
        #expect(output.kind == kind)
        #expect(output.data.count < job.originalBytes)

        let decodedOriginal = try #require(TestImages.image(from: try Data(contentsOf: url)))
        let decodedOutput = try #require(TestImages.image(from: output.data))
        let ssim = try #require(QualityGuard.ssim(decodedOriginal, decodedOutput))
        #expect(ssim >= 0.985)
        #expect((output.quality ?? 1) < 0.95)
    }

    @Test("SSIM is 1 for identical images and drops for distorted ones")
    func ssimSanity() throws {
        let a = TestImages.photo(width: 400, height: 300)
        let b = TestImages.photo(width: 400, height: 300, noise: 90, seed: 42)
        #expect(try #require(QualityGuard.ssim(a, a)) > 0.9999)
        #expect(try #require(QualityGuard.ssim(a, b)) < 0.9)
    }

    @Test("GPS and serial numbers are removed", arguments: [Goal.auto, .messenger, .email5MB])
    func gpsRemoved(goal: Goal) async throws {
        let folder = try TestImages.makeTemporaryFolder("GPS")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.photo(width: 1200, height: 800), as: .jpeg,
            to: folder.appendingPathComponent("gps.jpg"), properties: TestImages.gpsProperties
        )
        let input = TestImages.properties(of: try Data(contentsOf: url))
        #expect(input[kCGImagePropertyGPSDictionary] != nil, "fixture must contain GPS")

        let (_, output) = try await compress(url, goal)
        let properties = TestImages.properties(of: output.data)
        #expect(properties[kCGImagePropertyGPSDictionary] == nil)
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        #expect(exif[kCGImagePropertyExifBodySerialNumber] == nil)
        #expect(exif[kCGImagePropertyExifLensSerialNumber] == nil)
        #expect(exif[kCGImagePropertyExifDateTimeOriginal] as? String == "2026:11:13 12:00:00")
    }

    @Test("GPS is removed even when the original is passed through")
    func gpsRemovedOnPassThrough() async throws {
        let folder = try TestImages.makeTemporaryFolder("GPSPass")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.photo(width: 240, height: 160), as: .jpeg,
            to: folder.appendingPathComponent("tiny.jpg"), quality: 0.2, properties: TestImages.gpsProperties
        )
        let (_, output) = try await compress(url, .auto)
        #expect(output.isPassThrough)
        #expect(TestImages.properties(of: output.data)[kCGImagePropertyGPSDictionary] == nil)
    }

    @Test("Target-size goals land at or under the target", arguments: [Goal.email5MB, .portal2MB])
    func targetSize(goal: Goal) async throws {
        let folder = try TestImages.makeTemporaryFolder("Target")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.photo(width: 4000, height: 3000, noise: 40), as: .jpeg, to: folder.appendingPathComponent("big.jpg")
        )
        let (job, output) = try await compress(url, goal)
        let target = try #require(goal.targetBytes)
        #expect(job.originalBytes > target, "fixture must exceed the target")
        #expect(output.data.count <= target)
        #expect(Double(output.data.count) >= 0.5 * Double(target))
    }

    @Test("A batch fits the e-mail budget in total")
    func batchBudget() async throws {
        let folder = try TestImages.makeTemporaryFolder("Batch")
        defer { try? FileManager.default.removeItem(at: folder) }
        var items: [IntakeItem] = []
        for index in 0..<3 {
            let url = try TestImages.write(
                TestImages.photo(width: 3000, height: 2000, noise: 40, seed: UInt64(index + 7)), as: .jpeg,
                to: folder.appendingPathComponent("p\(index).jpg")
            )
            items.append(try #require(TestImages.intakeItem(for: url)))
        }
        #expect(items.reduce(0) { $0 + $1.byteCount } > 5_000_000)
        var total = 0
        for job in Job.batch(from: items, goal: .email5MB) {
            total += try await engine.compress(job) { _ in }.data.count
        }
        #expect(total <= 5_000_000)
    }

    @Test("PNG routing in the engine")
    func pngRouting() async throws {
        let folder = try TestImages.makeTemporaryFolder("PNG")
        defer { try? FileManager.default.removeItem(at: folder) }
        let photoPNG = try TestImages.write(
            TestImages.photo(width: 800, height: 600), as: .png, to: folder.appendingPathComponent("photo.png"))
        let alphaPNG = try TestImages.write(
            TestImages.photo(width: 600, height: 600, alpha: true), as: .png, to: folder.appendingPathComponent("alpha.png"))
        let shotPNG = try TestImages.write(
            TestImages.graphic(width: 800, height: 600), as: .png, to: folder.appendingPathComponent("shot.png"))

        #expect(try await compress(photoPNG, .auto).1.kind == .jpeg)
        let alpha = try await compress(alphaPNG, .auto).1
        #expect(alpha.kind == .png)
        #expect(try await compress(shotPNG, .messenger).1.kind == .png)
    }

    @Test("HEIC becomes JPEG for messenger")
    func heicToJPEG() async throws {
        let folder = try TestImages.makeTemporaryFolder("HEIC")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(TestImages.photo(width: 1200, height: 900), as: .heic, to: folder.appendingPathComponent("p.heic"))
        let output = try await compress(url, .messenger).1
        #expect(output.kind == .jpeg)
        let source = try #require(CGImageSourceCreateWithData(output.data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.jpeg")
    }

    @Test("Messenger caps the long edge at 2560 px")
    func messengerCap() async throws {
        let folder = try TestImages.makeTemporaryFolder("Cap")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(TestImages.photo(width: 4000, height: 3000), as: .jpeg, to: folder.appendingPathComponent("big.jpg"))
        let image = try #require(TestImages.image(from: try await compress(url, .messenger).1.data))
        #expect(max(image.width, image.height) == 2560)
        #expect(min(image.width, image.height) == 1920)
    }

    @Test("EXIF orientation is baked into the pixels")
    func orientation() async throws {
        let folder = try TestImages.makeTemporaryFolder("Orientation")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(
            TestImages.photo(width: 600, height: 400), as: .jpeg, to: folder.appendingPathComponent("rotated.jpg"),
            properties: [kCGImagePropertyOrientation: 6]
        )
        let output = try await compress(url, .auto).1
        let image = try #require(TestImages.image(from: output.data))
        #expect(image.width == 400 && image.height == 600)
        let orientation = TestImages.properties(of: output.data)[kCGImagePropertyOrientation] as? Int
        #expect(orientation == nil || orientation == 1)
    }

    @Test("Analysis separates photos from graphics and detects transparency")
    func analysis() {
        #expect(ImageAnalysis.analyze(TestImages.photo(width: 800, height: 600)).isPhotoLike)
        #expect(!ImageAnalysis.analyze(TestImages.graphic(width: 800, height: 600)).isPhotoLike)
        #expect(ImageAnalysis.analyze(TestImages.photo(width: 300, height: 300, alpha: true)).hasAlpha)
        #expect(!ImageAnalysis.analyze(TestImages.photo(width: 300, height: 300)).hasAlpha)
    }

    @Test("Cancellation stops a running compression")
    func cancellation() async throws {
        let folder = try TestImages.makeTemporaryFolder("Cancel")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try TestImages.write(TestImages.photo(width: 3000, height: 2000), as: .jpeg, to: folder.appendingPathComponent("p.jpg"))
        let job = try job(url, .auto)
        let task = Task { try await engine.compress(job) { _ in } }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

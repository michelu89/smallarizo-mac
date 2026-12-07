import CoreEngine
import CoreGraphics
import Foundation
import ImageIO

public struct ImageEngine: CompressionEngine {
    static let guardQualityRange = 0.30...0.95
    static let guardIterations = 6

    public let maxDecodePixels: Int

    public init(maxDecodePixels: Int = JobScheduler.maxDecodedPixels) {
        self.maxDecodePixels = max(maxDecodePixels, 1)
    }

    public static func canWrite(_ kind: ImageKind) -> Bool { ImageCodec.canEncode(kind) }

    public func supports(_ kind: ImageKind) -> Bool {
        kind.isRaster && (kind != .heic || ImageCodec.canEncode(.heic))
    }

    public func compress(_ job: Job, progress: @escaping @Sendable (Double) -> Void) async throws -> CompressionOutput {
        guard job.outputPreference == .webp else { return try await compressPlanned(job, progress: progress) }
        let webp = try await compressPlanned(job) { progress($0 * 0.5) }
        let regular = try await compressPlanned(job.with(preference: .automatic)) { progress(0.5 + $0 * 0.5) }
        guard webp.kind == .webp, regular.kind != .webp, regular.passThrough == nil, regular.data.count < webp.data.count else {
            return webp
        }
        return CompressionOutput(
            data: regular.data, kind: regular.kind, passThrough: regular.passThrough, quality: regular.quality, ssim: regular.ssim,
            missedTarget: regular.missedTarget, notes: regular.notes.union([.webpWouldBeLarger]), level: regular.level,
            alternative: regular.alternative)
    }

    private func compressPlanned(_ job: Job, progress: @escaping @Sendable (Double) -> Void) async throws -> CompressionOutput {
        progress(0.02)
        let source = try ImageCodec.open(job.sourceURL)

        if source.frameCount > 1 {
            let data = try passThroughData(for: job)
            progress(1)
            return CompressionOutput(
                data: data, kind: job.kind, passThrough: job.kind == .tiff ? .multiPage : .animated,
                missedTarget: Self.misses(job, bytes: data.count))
        }

        let decoded = try ImageCodec.decode(source, maxLongEdge: decodeCap(for: source, goal: job.goal))
        try Task.checkCancellation()
        progress(0.08)

        let traits = Self.traits(of: decoded.image, source: source, kind: job.kind)
        let plan = EngineRouter.plan(
            for: job.kind, goal: job.goal, traits: traits, preference: job.outputPreference, canEncode: ImageCodec.canEncode)
        guard ImageCodec.canEncode(plan.kind) else { return try Self.passThrough(job) }
        if plan.kind == job.kind && (job.kind == .bmp || job.kind == .gif) { return try Self.passThrough(job) }

        let working =
            plan.downscaleRetina
            ? Self.halvedForRetina(decoded.image, sourceLongEdge: source.longEdge, keepAlpha: traits.hasAlpha)
            : decoded.image

        let flatten = plan.kind == .jpeg && traits.hasAlpha
        guard
            let base = ImageCodec.render(
                working, scale: 1, toSRGB: job.goal.convertsToSRGB, flattenAlpha: flatten, keepAlpha: traits.hasAlpha
            )
        else { throw CompressionError.encodingFailed }

        let finalLongEdge = max(base.width, base.height)
        let settings = Self.encodeSettings(
            plan: plan, decodedProperties: decoded.properties, resizeFactor: Double(finalLongEdge) / Double(source.longEdge))
        let wasResized = finalLongEdge < source.longEdge
        progress(0.15)

        if let budget = job.byteBudget, budget < job.originalBytes {
            return try await atMost(
                budget: budget, job: job, base: base, reference: working, settings: settings, plan: plan, wasResized: wasResized,
                progress: progress)
        }
        let candidate = try await guardedEncode(
            base: base, reference: working, settings: settings,
            threshold: job.goal.minimumSSIM, allowFallback: wasResized
        ) { fraction in progress(0.15 + 0.80 * fraction) }
        try Task.checkCancellation()

        var finalData = candidate?.data
        if plan.kind == .png, let png = finalData, OxiPNG.isAvailable {
            finalData = await OxiPNG.optimizeAsync(png)
        }
        progress(1)
        if let candidate, let finalData, finalData.count < job.originalBytes {
            return CompressionOutput(
                data: finalData, kind: plan.kind, quality: candidate.quality, ssim: candidate.ssim,
                level: Self.level(candidate, kind: plan.kind, resized: wasResized))
        }
        return try Self.passThrough(job)
    }

    private func decodeCap(for source: ImageCodec.Source, goal: Goal) -> Int {
        var cap = goal.maxLongEdge ?? source.longEdge
        if source.pixelCount > maxDecodePixels {
            let factor = (Double(maxDecodePixels) / Double(source.pixelCount)).squareRoot()
            cap = min(cap, max(1, Int(Double(source.longEdge) * factor)))
        }
        return cap
    }

    private static func traits(of image: CGImage, source: ImageCodec.Source, kind: ImageKind) -> ImageTraits {
        let screenshot = ScreenshotClassifier.screenshotTraits(
            properties: source.properties, width: source.width, height: source.height, kind: kind
        )
        return autoreleasepool {
            ImageTraits(
                hasAlpha: ImageAnalysis.analyze(image).hasAlpha,
                content: ScreenshotClassifier.classify(image).0,
                isScreenshot: screenshot.isScreenshot,
                isRetina: screenshot.isRetina
            )
        }
    }

    private static func halvedForRetina(_ image: CGImage, sourceLongEdge: Int, keepAlpha: Bool) -> CGImage {
        let target = sourceLongEdge / 2
        let current = max(image.width, image.height)
        guard current > target,
            let scaled = ImageCodec.render(
                image, scale: Double(target) / Double(current), toSRGB: false, flattenAlpha: false, keepAlpha: keepAlpha
            )
        else { return image }
        return scaled
    }

    private static func encodeSettings(plan: OutputPlan, decodedProperties: [CFString: Any], resizeFactor: Double) -> EncodeSettings {
        var properties = MetadataSanitizer.sanitizedProperties(from: decodedProperties)
        let sourceDPI = (decodedProperties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue
        if let sourceDPI {
            properties[kCGImagePropertyDPIWidth] = sourceDPI * resizeFactor
            properties[kCGImagePropertyDPIHeight] = sourceDPI * resizeFactor
        }
        return EncodeSettings(
            kind: plan.kind, palettize: plan.palettize, properties: SendableProperties(properties),
            dpi: sourceDPI.map { $0 * resizeFactor }
        )
    }

    private func atMost(
        budget: Int, job: Job, base: CGImage, reference: CGImage, settings: EncodeSettings, plan: OutputPlan, wasResized: Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> CompressionOutput {
        let best = try await guardedEncode(
            base: base, reference: reference, settings: settings, threshold: QualityGuard.defaultThreshold, allowFallback: wasResized
        ) { fraction in progress(0.15 + 0.35 * fraction) }
        var bestData = best?.data
        if plan.kind == .png, let png = bestData, OxiPNG.isAvailable {
            bestData = await OxiPNG.optimizeAsync(png)
        }
        try Task.checkCancellation()
        if let best, let bestData, bestData.count <= budget {
            progress(1)
            guard bestData.count < job.originalBytes else { return try Self.passThrough(job) }
            return CompressionOutput(
                data: bestData, kind: plan.kind, quality: best.quality, ssim: best.ssim,
                level: Self.level(best, kind: plan.kind, resized: wasResized))
        }

        let found = try await TargetSizeSearch.run(
            image: SendableImage(base), settings: settings, budget: budget, qualityCap: best?.quality
        ) { fraction in progress(0.50 + 0.45 * fraction) }
        try Task.checkCancellation()
        guard let found else { return try Self.passThrough(job) }
        var data = found.data
        if plan.kind == .png, OxiPNG.isAvailable {
            data = await OxiPNG.optimizeAsync(data)
        }
        let ssim = autoreleasepool {
            QualityGuard.reference(for: reference).flatMap { plane in
                ImageCodec.decode(data).flatMap { QualityGuard.ssim(reference: plane, candidate: $0) }
            }
        }
        progress(1)
        guard data.count < job.originalBytes else { return try Self.passThrough(job) }
        let measured = Candidate(data: data, quality: found.quality, ssim: ssim, scale: found.scale)
        let level = Self.level(measured, kind: plan.kind, resized: wasResized || found.scale < 1)
        var alternative: QualityAlternative?
        if let best, let bestData, bestData.count < job.originalBytes, bestData.count > data.count {
            alternative = QualityAlternative(
                data: bestData, kind: plan.kind, level: Self.level(best, kind: plan.kind, resized: wasResized) ?? .noVisibleDifference)
        }
        return CompressionOutput(
            data: data, kind: plan.kind, quality: found.quality, ssim: ssim, missedTarget: data.count > budget,
            level: level, alternative: alternative)
    }

    static func level(_ candidate: Candidate, kind: ImageKind, resized: Bool) -> QualityLevel? {
        guard let ssim = candidate.ssim else { return resized ? .slightlyVisible : nil }
        if !kind.isLossy && ssim >= 1 && !resized { return .lossless }
        let measured = QualityLevel.from(ssim: ssim)
        if resized && measured == .noVisibleDifference { return .slightlyVisible }
        return measured
    }

    static func passThrough(_ job: Job) throws -> CompressionOutput {
        let data = try strippedOrOriginal(job)
        return CompressionOutput(data: data, kind: job.kind, passThrough: .alreadyOptimal, missedTarget: misses(job, bytes: data.count))
    }

    public func passThroughData(for job: Job) throws -> Data {
        try Self.strippedOrOriginal(job)
    }

    static func strippedOrOriginal(_ job: Job) throws -> Data {
        if let stripped = MetadataSanitizer.losslessStrip(job.sourceURL, kind: job.kind), stripped.count <= job.originalBytes {
            return stripped
        }
        guard let original = try? Data(contentsOf: job.sourceURL) else { throw CompressionError.unreadable }
        return original
    }

    static func misses(_ job: Job, bytes: Int) -> Bool {
        job.byteBudget.map { bytes > $0 } ?? false
    }

    func guardedEncode(
        base: CGImage,
        reference: CGImage,
        settings: EncodeSettings,
        threshold: Double,
        allowFallback: Bool,
        progress: @Sendable (Double) -> Void
    ) async throws -> Candidate? {
        guard let plane = autoreleasepool(invoking: { QualityGuard.reference(for: reference) }) else {
            throw CompressionError.encodingFailed
        }
        let kind = settings.kind
        let properties = settings.properties.value

        guard kind.isLossy else {
            progress(0.3)
            let candidate =
                kind == .png
                ? try PNGEncoder.best(base, settings: settings, reference: plane, threshold: threshold)
                : Candidate(
                    data: try ImageCodec.encode(base, as: kind, quality: nil, properties: properties), quality: nil, ssim: 1, scale: 1)
            progress(1)
            return candidate
        }

        let total = Double(Self.guardIterations + 1)
        var step = 0.0
        let found = try await QualityGuard.lowestPassingQuality(
            lower: Self.guardQualityRange.lowerBound,
            upper: Self.guardQualityRange.upperBound,
            iterations: Self.guardIterations,
            threshold: threshold
        ) { quality -> (Data, Double) in
            let data: Data
            if kind == .webp {
                data = try await ImageCodec.encodeAsync(SendableImage(base), as: kind, quality: quality, properties: settings.properties)
            } else {
                data = try autoreleasepool { try ImageCodec.encode(base, as: kind, quality: quality, properties: properties) }
            }
            let score = autoreleasepool { ImageCodec.decode(data).flatMap { QualityGuard.ssim(reference: plane, candidate: $0) } ?? 0 }
            step += 1
            progress(step / total)
            return (data, score)
        }
        if let found {
            return Candidate(data: found.payload, quality: found.quality, ssim: found.score, scale: 1)
        }
        guard allowFallback else { return nil }
        let quality = Self.guardQualityRange.upperBound
        let data = try ImageCodec.encode(base, as: kind, quality: quality, properties: properties)
        return Candidate(data: data, quality: quality, ssim: nil, scale: 1)
    }
}

struct EncodeSettings: Sendable {
    let kind: ImageKind
    let palettize: Bool
    let properties: SendableProperties
    let dpi: Double?
}

struct Candidate: Sendable {
    let data: Data
    let quality: Double?
    let ssim: Double?
    let scale: Double
}

enum PNGEncoder {
    static func best(_ image: CGImage, settings: EncodeSettings, reference: LumaPlane?, threshold: Double) throws -> Candidate {
        let lossless = try ImageCodec.encode(image, as: .png, quality: nil, properties: settings.properties.value)
        var best = Candidate(data: lossless, quality: nil, ssim: 1, scale: 1)
        guard settings.palettize, let palette = paletteCandidate(image, dpi: settings.dpi, reference: reference, threshold: threshold)
        else {
            return best
        }
        if palette.data.count < best.data.count { best = palette }
        return best
    }

    static func paletteCandidate(_ image: CGImage, dpi: Double?, reference: LumaPlane?, threshold: Double) -> Candidate? {
        guard let bitmap = RGBABitmap(image) else { return nil }
        let quantized = PaletteQuantizer.quantize(bitmap)
        guard let data = try? IndexedPNG.encode(quantized, dpi: dpi) else { return nil }
        if quantized.isExact { return Candidate(data: data, quality: nil, ssim: 1, scale: 1) }
        guard let plane = reference ?? QualityGuard.reference(for: image),
            let decoded = ImageCodec.decode(data),
            let score = QualityGuard.ssim(reference: plane, candidate: decoded),
            score >= threshold
        else { return nil }
        return Candidate(data: data, quality: nil, ssim: score, scale: 1)
    }
}

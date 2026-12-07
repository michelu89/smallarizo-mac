import CoreEngine
import CoreGraphics
import Foundation

enum TargetSizeSearch {
    static let qualityRange = 0.40...0.92
    static let probeQuality = 0.75
    static let maxScaleRetries = 4
    static let acceptLowerBound = 0.90
    static let paletteThreshold = 0.95

    /// Probe encode for the scale, four qualities in parallel, then refine; shrink 15 % and retry if nothing fits.
    static func run(
        image: SendableImage,
        settings: EncodeSettings,
        budget: Int,
        qualityCap: Double? = nil,
        progress: @Sendable (Double) -> Void
    ) async throws -> Candidate? {
        let kind = settings.kind
        if !kind.isLossy {
            return try pngSearch(image: image, settings: settings, budget: budget, progress: progress)
        }
        let props = settings.properties
        let probe = try await ImageCodec.encodeAsync(
            image, as: kind, quality: min(probeQuality, qualityCap ?? probeQuality), properties: props)
        var scale = min(1, (Double(budget) / Double(probe.count)).squareRoot() * 1.05)
        var smallest: Candidate?
        let totalSteps = Double(maxScaleRetries + 1)

        for attempt in 0...maxScaleRetries {
            try Task.checkCancellation()
            progress(Double(attempt) / totalSteps)
            guard let scaled = ImageCodec.render(image.cgImage, scale: scale, toSRGB: false, flattenAlpha: false, keepAlpha: kind == .webp)
            else {
                throw CompressionError.encodingFailed
            }
            let working = SendableImage(scaled)

            let low = qualityRange.lowerBound
            let high = max(low, min(qualityRange.upperBound, qualityCap ?? qualityRange.upperBound))
            let round1 = (0..<4).map { low + (high - low) * Double($0) / 3 }
            var results = try await encodeParallel(working, kind: kind, properties: props, qualities: round1, scale: scale)
            if let lowest = results.min(by: { $0.data.count < $1.data.count }),
                smallest.map({ lowest.data.count < $0.data.count }) ?? true
            {
                smallest = lowest
            }
            guard var best = bestFitting(results, budget: budget) else {
                scale *= 0.85
                continue
            }
            if Double(best.data.count) >= acceptLowerBound * Double(budget) || best.quality == high {
                return best
            }

            try Task.checkCancellation()
            progress((Double(attempt) + 0.5) / totalSteps)
            let lowerQ = best.quality ?? low
            let upperQ = round1.first { $0 > lowerQ } ?? high
            let round2 = (1...4).map { lowerQ + (upperQ - lowerQ) * Double($0) / 5 }
            results = try await encodeParallel(working, kind: kind, properties: props, qualities: round2, scale: scale)
            if let refined = bestFitting(results, budget: budget), refined.data.count > best.data.count {
                best = refined
            }
            return best
        }
        return smallest
    }

    static func pngSearch(
        image: SendableImage, settings: EncodeSettings, budget: Int, progress: @Sendable (Double) -> Void
    ) throws -> Candidate? {
        var scale = 1.0
        var smallest: Candidate?
        let attempts = maxScaleRetries + 2
        for attempt in 0..<attempts {
            try Task.checkCancellation()
            progress(Double(attempt) / Double(attempts))
            guard let scaled = ImageCodec.render(image.cgImage, scale: scale, toSRGB: false, flattenAlpha: false, keepAlpha: true) else {
                throw CompressionError.encodingFailed
            }
            let scaledSettings = EncodeSettings(
                kind: .png, palettize: settings.palettize, properties: settings.properties, dpi: settings.dpi.map { $0 * scale }
            )
            let encoded =
                settings.kind == .png
                ? try PNGEncoder.best(scaled, settings: scaledSettings, reference: nil, threshold: paletteThreshold)
                : Candidate(
                    data: try ImageCodec.encode(scaled, as: settings.kind, quality: nil, properties: settings.properties.value),
                    quality: nil, ssim: 1, scale: scale)
            let candidate = Candidate(data: encoded.data, quality: nil, ssim: encoded.ssim, scale: scale)
            if candidate.data.count <= budget { return candidate }
            if smallest.map({ candidate.data.count < $0.data.count }) ?? true { smallest = candidate }
            scale *= min(0.85, (Double(budget) / Double(candidate.data.count)).squareRoot() * 0.97)
        }
        return smallest
    }

    private static func bestFitting(_ candidates: [Candidate], budget: Int) -> Candidate? {
        candidates.filter { $0.data.count <= budget }.max { $0.data.count < $1.data.count }
    }

    private static func encodeParallel(
        _ image: SendableImage,
        kind: ImageKind,
        properties: SendableProperties,
        qualities: [Double],
        scale: Double
    ) async throws -> [Candidate] {
        try await withThrowingTaskGroup(of: Candidate.self) { group in
            for quality in qualities {
                group.addTask {
                    try Task.checkCancellation()
                    let data = try await ImageCodec.encodeAsync(image, as: kind, quality: quality, properties: properties)
                    return Candidate(data: data, quality: quality, ssim: nil, scale: scale)
                }
            }
            var all: [Candidate] = []
            for try await candidate in group { all.append(candidate) }
            return all.sorted { ($0.quality ?? 0) < ($1.quality ?? 0) }
        }
    }
}

import Accelerate
import CoreEngine
import CoreGraphics
import Foundation
import ImageEngine
import ImageIO

#if canImport(CBridges)
import CBridges
#endif

public struct PDFEngine: CompressionEngine {
    public init() {}

    public static var isAvailable: Bool {
        #if canImport(CBridges)
        true
        #else
        false
        #endif
    }

    public func supports(_ kind: ImageKind) -> Bool { kind == .pdf }

    public static func settings(for goal: Goal) -> (dpi: Double, quality: Double) {
        switch goal {
        case .auto: (150, 0.75)
        case .email5MB: (150, 0.7)
        case .portal2MB: (120, 0.65)
        case .messenger: (120, 0.7)
        case .smallest: (96, 0.55)
        case .customSize: (150, 0.7)
        }
    }

    public func compress(_ job: Job, progress: @escaping @Sendable (Double) -> Void) async throws -> CompressionOutput {
        try await compress(job, progress: progress, pages: { _, _ in })
    }

    public func compress(
        _ job: Job,
        progress: @escaping @Sendable (Double) -> Void,
        pages: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> CompressionOutput {
        progress(0.02)
        let preflight = try await BlockingWork.run { try PDFPreflight.inspect(job.sourceURL, password: job.password) }
        var notes: Set<ResultNote> = []
        if preflight.isPDFA { notes.insert(.pdfA) }
        if preflight.isEncrypted { notes.insert(.stillEncrypted) }

        if preflight.isSigned {
            return try passThrough(job, reason: .signedPDF, notes: notes)
        }
        guard Self.isAvailable else { return try passThrough(job, reason: .alreadyOptimal, notes: notes) }

        let usesBudget = job.byteBudget != nil || job.goal.targetBytes != nil || job.goal == .customSize
        let base = usesBudget ? Self.settings(for: .auto) : Self.settings(for: job.goal)
        if let budget = job.byteBudget, budget < job.originalBytes {
            let search = try await targetSearch(job, budget: budget, goal: base, progress: progress, pages: pages)
            try Task.checkCancellation()
            progress(1)
            guard search.data.count < job.originalBytes else { return try passThrough(job, reason: .alreadyOptimal, notes: notes) }
            var alternative: QualityAlternative?
            if let best = search.best, best.count > search.data.count, best.count < job.originalBytes {
                alternative = QualityAlternative(data: best, kind: .pdf, level: Self.level(dpi: base.dpi, quality: base.quality))
            }
            return CompressionOutput(
                data: search.data, kind: .pdf, missedTarget: search.missed, notes: notes,
                level: Self.level(dpi: search.dpi, quality: search.quality), alternative: alternative)
        }
        let data = try await Self.optimize(
            job.sourceURL, password: job.password, dpi: base.dpi, quality: base.quality, progress: progress, pages: pages)
        try Task.checkCancellation()
        progress(1)
        guard data.count < job.originalBytes else { return try passThrough(job, reason: .alreadyOptimal, notes: notes) }
        return CompressionOutput(data: data, kind: .pdf, notes: notes, level: Self.level(dpi: base.dpi, quality: base.quality))
    }

    public static func level(dpi: Double, quality: Double) -> QualityLevel {
        let reference = settings(for: .auto)
        if dpi >= reference.dpi && quality >= reference.quality { return .noVisibleDifference }
        if dpi >= 110 && quality >= 0.6 { return .slightlyVisible }
        return .clearlyVisible
    }

    private func passThrough(_ job: Job, reason: PassThroughReason, notes: Set<ResultNote>) throws -> CompressionOutput {
        guard let original = try? Data(contentsOf: job.sourceURL) else { throw CompressionError.unreadable }
        return CompressionOutput(
            data: original, kind: .pdf, passThrough: reason, missedTarget: job.byteBudget.map { original.count > $0 } ?? false,
            notes: notes)
    }

    private struct SearchResult {
        let data: Data
        let missed: Bool
        let dpi: Double
        let quality: Double
        let best: Data?
    }

    private func targetSearch(
        _ job: Job, budget: Int, goal: (dpi: Double, quality: Double),
        progress: @escaping @Sendable (Double) -> Void, pages: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> SearchResult {
        let dpis = [goal.dpi, 120, 96, 72, 60, 50].filter { $0 <= goal.dpi }
        var smallest: (data: Data, dpi: Double, quality: Double)?
        var best: Data?
        for (step, dpi) in dpis.enumerated() {
            try Task.checkCancellation()
            let base = Double(step) / Double(dpis.count)
            for quality in [goal.quality, 0.5, 0.4] where quality <= goal.quality {
                let data = try await Self.optimize(
                    job.sourceURL, password: job.password, dpi: dpi, quality: quality,
                    progress: { fraction in
                        progress(base + fraction / Double(dpis.count))
                    }, pages: pages)
                if best == nil { best = data }
                if data.count <= budget { return SearchResult(data: data, missed: false, dpi: dpi, quality: quality, best: best) }
                if smallest.map({ data.count < $0.data.count }) ?? true { smallest = (data, dpi, quality) }
            }
        }
        guard let smallest else { throw CompressionError.encodingFailed }
        return SearchResult(data: smallest.data, missed: true, dpi: smallest.dpi, quality: smallest.quality, best: best)
    }

    static func optimize(
        _ url: URL, password: String?, dpi: Double, quality: Double,
        progress: @escaping @Sendable (Double) -> Void, pages: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> Data {
        #if canImport(CBridges)
        try await BlockingWork.run {
            try QPDFSession(url: url, password: password).optimize(dpi: dpi, quality: quality, progress: progress, pages: pages)
        }
        #else
        throw CompressionError.unsupported
        #endif
    }
}

#if canImport(CBridges)
final class QPDFSession {
    private let handle: OpaquePointer

    init(url: URL, password: String?) throws {
        var needsPassword: Int32 = 0
        var error = [CChar](repeating: 0, count: 512)
        let opened = url.withUnsafeFileSystemRepresentation { path -> OpaquePointer? in
            guard let path else { return nil }
            return smz_pdf_open(path, password, &needsPassword, &error, error.count)
        }
        guard let opened else {
            throw needsPassword != 0
                ? (password == nil ? CompressionError.passwordRequired : CompressionError.wrongPassword) : CompressionError.unreadable
        }
        handle = opened
    }

    deinit { smz_pdf_close(handle) }

    private final class PageReporter {
        let report: @Sendable (Int, Int) -> Void
        init(_ report: @escaping @Sendable (Int, Int) -> Void) { self.report = report }
    }

    func optimize(
        dpi: Double, quality: Double, progress: @Sendable (Double) -> Void, pages: @escaping @Sendable (Int, Int) -> Void
    ) throws -> Data {
        let reporter = PageReporter(pages)
        let context = Unmanaged.passUnretained(reporter).toOpaque()
        let count = smz_pdf_scan(
            handle,
            { context, page, total in
                guard let context else { return }
                Unmanaged<PageReporter>.fromOpaque(context).takeUnretainedValue().report(Int(page), Int(total))
            }, context)
        withExtendedLifetime(reporter) {}
        progress(0.3)

        for index in 0..<count {
            progress(0.3 + 0.6 * Double(index) / Double(max(count, 1)))
            var info = smz_pdf_image_info()
            guard smz_pdf_image_info_at(handle, index, &info) == 0, info.keep_untouched == 0 else { continue }
            try process(index: index, info: info, dpi: dpi, quality: quality)
        }
        smz_pdf_merge_duplicate_images(handle)

        let output = FileManager.default.temporaryDirectory.appendingPathComponent("smz-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: output) }
        var error = [CChar](repeating: 0, count: 512)
        let status = output.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return smz_pdf_write(handle, path, &error, error.count)
        }
        guard status == 0 else { throw CompressionError.encodingFailed }
        return try Data(contentsOf: output)
    }

    private func process(index: Int32, info: smz_pdf_image_info, dpi: Double, quality: Double) throws {
        let width = Int(info.width), height = Int(info.height), components = Int(info.components)
        let scale = info.effective_dpi > dpi * 1.15 ? dpi / info.effective_dpi : 1
        let newWidth = max(1, Int((Double(width) * scale).rounded()))
        let newHeight = max(1, Int((Double(height) * scale).rounded()))
        let resized = newWidth < width

        if !resized && info.is_jpeg != 0 { return }
        if !resized && info.encoded_length < 50_000 { return }

        guard var pixels = samples(index: index, smask: false), pixels.count >= width * height * components else { return }

        if components == 4 {
            guard resized else { return }
            pixels = PixelScaler.scale(pixels, width: width, height: height, components: 4, to: newWidth, newHeight)
            pixels.withUnsafeBufferPointer {
                _ = smz_pdf_replace_with_raw(handle, index, $0.baseAddress, $0.count, Int32(newWidth), Int32(newHeight))
            }
        } else {
            if resized {
                pixels = PixelScaler.scale(pixels, width: width, height: height, components: components, to: newWidth, newHeight)
            }
            var outComponents = components
            if components == 3, PixelScaler.isGreyscale(pixels) {
                pixels = PixelScaler.toGrey(pixels)
                outComponents = 1
            }
            guard let image = PixelScaler.makeImage(pixels, width: newWidth, height: newHeight, components: outComponents) else { return }
            if !resized {
                guard ScreenshotClassifier.classify(image).0 == .photoLike else { return }
            }
            guard let jpeg = PixelScaler.jpeg(image, quality: quality),
                !(!resized && jpeg.count >= Int(info.encoded_length))
            else { return }
            jpeg.withUnsafeBytes { raw in
                _ = smz_pdf_replace_with_jpeg(
                    handle, index, raw.bindMemory(to: UInt8.self).baseAddress, raw.count,
                    Int32(newWidth), Int32(newHeight), Int32(outComponents))
            }
        }

        if info.has_smask != 0, resized, var mask = samples(index: index, smask: true) {
            let mw = Int(info.smask_width), mh = Int(info.smask_height)
            guard mask.count >= mw * mh, mw > 0, mh > 0 else { return }
            let tw: Int = max(1, Int((Double(mw) * scale).rounded()))
            let th: Int = max(1, Int((Double(mh) * scale).rounded()))
            mask = PixelScaler.scale(mask, width: mw, height: mh, components: 1, to: tw, th)
            mask.withUnsafeBufferPointer { _ = smz_pdf_replace_smask(handle, index, $0.baseAddress, $0.count, Int32(tw), Int32(th)) }
        }
    }

    private func samples(index: Int32, smask: Bool) -> [UInt8]? {
        var data: UnsafeMutablePointer<UInt8>?
        var length = 0
        let status = smask ? smz_pdf_smask_pixels(handle, index, &data, &length) : smz_pdf_image_pixels(handle, index, &data, &length)
        guard status == 0, let data else { return nil }
        defer { smz_pdf_free(data) }
        return Array(UnsafeBufferPointer(start: data, count: length))
    }
}
#endif

enum PixelScaler {
    static func scale(_ pixels: [UInt8], width: Int, height: Int, components: Int, to newWidth: Int, _ newHeight: Int) -> [UInt8] {
        switch components {
        case 1:
            return scalePlanar(pixels, width: width, height: height, to: newWidth, newHeight)
        case 4:
            return scaleFour(pixels, width: width, height: height, to: newWidth, newHeight)
        default:
            var rgba = [UInt8](repeating: 255, count: width * height * 4)
            for i in 0..<(width * height) {
                rgba[i * 4] = pixels[i * 3]; rgba[i * 4 + 1] = pixels[i * 3 + 1]; rgba[i * 4 + 2] = pixels[i * 3 + 2]
            }
            let scaled = scaleFour(rgba, width: width, height: height, to: newWidth, newHeight)
            var rgb = [UInt8](repeating: 0, count: newWidth * newHeight * 3)
            for i in 0..<(newWidth * newHeight) {
                rgb[i * 3] = scaled[i * 4]; rgb[i * 3 + 1] = scaled[i * 4 + 1]; rgb[i * 3 + 2] = scaled[i * 4 + 2]
            }
            return rgb
        }
    }

    private static func scalePlanar(_ pixels: [UInt8], width: Int, height: Int, to w: Int, _ h: Int) -> [UInt8] {
        var source = pixels
        var output = [UInt8](repeating: 0, count: w * h)
        source.withUnsafeMutableBytes { src in
            output.withUnsafeMutableBytes { dst in
                var s = vImage_Buffer(
                    data: src.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                var d = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
                _ = vImageScale_Planar8(&s, &d, nil, vImage_Flags(kvImageHighQualityResampling))
            }
        }
        return output
    }

    private static func scaleFour(_ pixels: [UInt8], width: Int, height: Int, to w: Int, _ h: Int) -> [UInt8] {
        var source = pixels
        var output = [UInt8](repeating: 0, count: w * h * 4)
        source.withUnsafeMutableBytes { src in
            output.withUnsafeMutableBytes { dst in
                var s = vImage_Buffer(
                    data: src.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
                var d = vImage_Buffer(data: dst.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
                _ = vImageScale_ARGB8888(&s, &d, nil, vImage_Flags(kvImageHighQualityResampling))
            }
        }
        return output
    }

    static func isGreyscale(_ rgb: [UInt8], tolerance: Int = 3) -> Bool {
        var i = 0
        while i + 2 < rgb.count {
            let r = Int(rgb[i]), g = Int(rgb[i + 1]), b = Int(rgb[i + 2])
            if abs(r - g) > tolerance || abs(g - b) > tolerance { return false }
            i += 3
        }
        return true
    }

    static func toGrey(_ rgb: [UInt8]) -> [UInt8] {
        let count = rgb.count / 3
        var grey = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            let r: Int = Int(rgb[i * 3])
            let g: Int = Int(rgb[i * 3 + 1])
            let b: Int = Int(rgb[i * 3 + 2])
            let sum: Int = r * 299 + g * 587 + b * 114
            grey[i] = UInt8(sum / 1000)
        }
        return grey
    }

    static func makeImage(_ pixels: [UInt8], width: Int, height: Int, components: Int) -> CGImage? {
        let space = components == 1 ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8 * components, bytesPerRow: width * components,
            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        ImageWriter.jpeg(image, quality: quality)
    }
}

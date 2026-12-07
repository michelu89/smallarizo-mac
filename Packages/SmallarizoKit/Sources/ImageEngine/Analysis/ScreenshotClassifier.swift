import Accelerate
import CoreEngine
import CoreGraphics
import Foundation
import ImageIO

public enum ScreenshotClassifier {
    public struct Metrics: Sendable, Hashable {
        public let uniqueColors: Int
        public let histogramPeak: Double
        public let flatRatio: Double
        public let hardEdgeShare: Double
    }

    public static let sampleSide = 256

    static let displayLongEdges: Set<Int> = [
        1280, 1366, 1440, 1470, 1512, 1536, 1600, 1680, 1710, 1728, 1792, 1800, 1920, 2048, 2160, 2224, 2266,
        2360, 2388, 2420, 2436, 2532, 2556, 2560, 2622, 2688, 2732, 2778, 2796, 2868, 2880, 2940, 3024, 3360,
        3420, 3440, 3456, 3840, 4096, 4480, 5120, 6016,
    ]

    static let displayRatios: [Double] = [16.0 / 10, 16.0 / 9, 3.0 / 2, 4.0 / 3, 1.538, 1.54, 1.556, 2.165, 2.17, 2.333, 2.37, 1.433]

    /// EXIF comment, or PNG at 144 dpi or a typical display size.
    public static func screenshotTraits(
        properties: [CFString: Any], width: Int, height: Int, kind: ImageKind
    ) -> (isScreenshot: Bool, isRetina: Bool) {
        let dpi = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 0
        let isRetinaDPI = abs(dpi - 144) < 0.5
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let comment = (exif[kCGImagePropertyExifUserComment] as? String) ?? ""
        let saysScreenshot =
            comment.localizedCaseInsensitiveContains("screenshot")
            || comment.localizedCaseInsensitiveContains("bildschirmfoto")

        let longEdge = max(width, height), shortEdge = max(min(width, height), 1)
        let ratio = Double(longEdge) / Double(shortEdge)
        let ratioMatches = displayRatios.contains { abs($0 - ratio) / $0 < 0.006 }
        let sizeMatches = ratioMatches && displayLongEdges.contains(longEdge)

        let isScreenshot = saysScreenshot || (kind == .png && (isRetinaDPI || sizeMatches))
        return (isScreenshot, isScreenshot && isRetinaDPI)
    }

    /// Flat-area share, color count, dominant color and hard edges on a 256 px sample.
    public static func classify(_ image: CGImage) -> (ContentClass, Metrics) {
        let longEdge = max(image.width, image.height)
        let scale = min(1, Double(sampleSide) / Double(max(longEdge, 1)))
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        guard let sample = RGBABitmap(image, width: w, height: h, interpolate: false) else {
            return (.photoLike, Metrics(uniqueColors: 0, histogramPeak: 0, flatRatio: 0, hardEdgeShare: 0))
        }
        let metrics = measure(sample)
        return (decide(metrics), metrics)
    }

    static func decide(_ m: Metrics) -> ContentClass {
        guard m.flatRatio >= 0.45 else { return .photoLike }
        if m.uniqueColors <= 4096 || m.histogramPeak >= 0.5 || m.hardEdgeShare >= 0.3 { return .uiText }
        return .photoLike
    }

    static func measure(_ bitmap: RGBABitmap) -> Metrics {
        let w = bitmap.width, h = bitmap.height
        var pixels = bitmap.pixels

        var h0 = [vImagePixelCount](repeating: 0, count: 256)
        var h1 = h0, h2 = h0, h3 = h0
        let error: vImage_Error = pixels.withUnsafeMutableBytes { raw in
            var buffer = vImage_Buffer(data: raw.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
            return h0.withUnsafeMutableBufferPointer { p0 in
                h1.withUnsafeMutableBufferPointer { p1 in
                    h2.withUnsafeMutableBufferPointer { p2 in
                        h3.withUnsafeMutableBufferPointer { p3 in
                            var table: [UnsafeMutablePointer<vImagePixelCount>?] = [
                                p0.baseAddress, p1.baseAddress, p2.baseAddress, p3.baseAddress,
                            ]
                            return table.withUnsafeMutableBufferPointer {
                                vImageHistogramCalculation_ARGB8888(&buffer, $0.baseAddress!, vImage_Flags(kvImageNoFlags))
                            }
                        }
                    }
                }
            }
        }
        var peak = 0.0
        if error == kvImageNoError {
            let total = Double(w * h)
            var sum = 0.0
            for histogram in [h0, h1, h2] {
                let top: vImagePixelCount = histogram.sorted(by: >).prefix(8).reduce(0, +)
                sum += Double(top) / total
            }
            peak = sum / 3
        }

        var colors = Set<UInt32>()
        var identical = 0, pairs = 0, edges = 0, hardEdges = 0
        pixels.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt32.self)
            func luma(_ v: UInt32) -> Int {
                let r: Int = Int(v & 0xFF)
                let g: Int = Int((v >> 8) & 0xFF)
                let b: Int = Int((v >> 16) & 0xFF)
                let sum: Int = r * 299 + g * 587 + b * 114
                return sum / 1000
            }
            for y in 0..<h {
                for x in 0..<w {
                    let v = p[y * w + x]
                    if colors.count <= 65_536 { colors.insert(v) }
                    let right: UInt32? = x + 1 < w ? p[y * w + x + 1] : nil
                    let below: UInt32? = y + 1 < h ? p[(y + 1) * w + x] : nil
                    for n in [right, below] {
                        guard let n else { continue }
                        pairs += 1
                        if n == v { identical += 1; continue }
                        let step = abs(luma(n) - luma(v))
                        if step > 8 { edges += 1 }
                        if step > 64 { hardEdges += 1 }
                    }
                }
            }
        }
        return Metrics(
            uniqueColors: colors.count,
            histogramPeak: peak,
            flatRatio: pairs > 0 ? Double(identical) / Double(pairs) : 1,
            hardEdgeShare: edges > 0 ? Double(hardEdges) / Double(edges) : 0
        )
    }
}

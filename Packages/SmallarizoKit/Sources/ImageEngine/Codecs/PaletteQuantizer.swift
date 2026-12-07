import Foundation

public struct PaletteImage: Sendable {
    public let width: Int
    public let height: Int
    public let palette: [UInt32]
    public let indices: [UInt8]
    public let isExact: Bool

    public func makeBitmap() -> RGBABitmap {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: UInt32.self)
            indices.withUnsafeBufferPointer { idx in
                for i in 0..<idx.count { out[i] = palette[Int(idx[i])] }
            }
        }
        return RGBABitmap(width: width, height: height, pixels: pixels)
    }
}

public enum PaletteQuantizer {
    public struct Options: Sendable {
        public var maxColors: Int
        public var refine: Bool
        public var dither: Bool

        public init(maxColors: Int = 256, refine: Bool = true, dither: Bool = true) {
            self.maxColors = min(max(maxColors, 2), 256)
            self.refine = refine
            self.dither = dither
        }
    }

    /// Median cut, then k-means refinement; Floyd–Steinberg dither.
    public static func quantize(_ bitmap: RGBABitmap, options: Options = Options()) -> PaletteImage {
        let count = bitmap.width * bitmap.height
        return bitmap.pixels.withUnsafeBytes { raw in
            let pixels = raw.bindMemory(to: UInt32.self)
            if let exact = exactPalette(pixels, width: bitmap.width, height: bitmap.height, maxColors: options.maxColors) {
                return exact
            }
            var palette = medianCut(pixels, maxColors: options.maxColors)
            if options.refine { palette = kMeans(pixels, palette: palette, iterations: 3) }
            let indices = map(pixels, count: count, width: bitmap.width, palette: palette, dither: options.dither)
            return compact(PaletteImage(width: bitmap.width, height: bitmap.height, palette: palette, indices: indices, isExact: false))
        }
    }

    @inline(__always) static func normalized(_ value: UInt32) -> UInt32 {
        value >> 24 == 0 ? 0 : value
    }

    static func exactPalette(_ pixels: UnsafeBufferPointer<UInt32>, width: Int, height: Int, maxColors: Int) -> PaletteImage? {
        var lookup: [UInt32: UInt8] = [:]
        var palette: [UInt32] = []
        var indices = [UInt8](repeating: 0, count: pixels.count)
        var lastColor: UInt32 = 0
        var lastIndex: UInt8 = 0
        var hasLast = false
        let ok = indices.withUnsafeMutableBufferPointer { out -> Bool in
            for i in 0..<pixels.count {
                let color = normalized(pixels[i])
                if hasLast && color == lastColor {
                    out[i] = lastIndex
                    continue
                }
                let index: UInt8
                if let known = lookup[color] {
                    index = known
                } else {
                    guard palette.count < maxColors else { return false }
                    index = UInt8(palette.count)
                    lookup[color] = index
                    palette.append(color)
                }
                out[i] = index
                lastColor = color
                lastIndex = index
                hasLast = true
            }
            return true
        }
        guard ok else { return nil }
        return PaletteImage(width: width, height: height, palette: palette, indices: indices, isExact: true)
    }

    struct Entry {
        var r: Float, g: Float, b: Float, a: Float
        var weight: Float

        subscript(channel: Int) -> Float {
            switch channel {
            case 0: r
            case 1: g
            case 2: b
            default: a
            }
        }
    }

    @inline(__always) static func binKey(_ v: UInt32) -> Int {
        let r = Int(v & 0xFF) >> 3, g = Int((v >> 8) & 0xFF) >> 3, b = Int((v >> 16) & 0xFF) >> 3, a = Int(v >> 24) >> 5
        return (r << 13) | (g << 8) | (b << 3) | a
    }

    static let binCount = 1 << 18

    static func histogramEntries(_ pixels: UnsafeBufferPointer<UInt32>) -> [Entry] {
        var counts = [Int](repeating: 0, count: binCount)
        var sums = [Int](repeating: 0, count: binCount * 4)
        counts.withUnsafeMutableBufferPointer { c in
            sums.withUnsafeMutableBufferPointer { s in
                for v in pixels where v >> 24 != 0 {
                    let key = binKey(v)
                    c[key] += 1
                    let base = key * 4
                    s[base] += Int(v & 0xFF)
                    s[base + 1] += Int((v >> 8) & 0xFF)
                    s[base + 2] += Int((v >> 16) & 0xFF)
                    s[base + 3] += Int(v >> 24)
                }
            }
        }
        var entries: [Entry] = []
        for key in 0..<binCount where counts[key] > 0 {
            let n = Float(counts[key])
            let base = key * 4
            let r: Float = Float(sums[base]) / n
            let g: Float = Float(sums[base + 1]) / n
            let b: Float = Float(sums[base + 2]) / n
            let a: Float = Float(sums[base + 3]) / n
            entries.append(Entry(r: r, g: g, b: b, a: a, weight: n))
        }
        return entries
    }

    static func medianCut(_ pixels: UnsafeBufferPointer<UInt32>, maxColors: Int) -> [UInt32] {
        var entries = histogramEntries(pixels)
        let hasTransparent = pixels.contains { $0 >> 24 == 0 }
        let target = maxColors - (hasTransparent ? 1 : 0)
        var palette: [UInt32] = hasTransparent ? [0] : []
        guard !entries.isEmpty else { return palette.isEmpty ? [0] : palette }

        struct Box { var start: Int; var end: Int; var score: Float; var channel: Int }
        func makeBox(_ start: Int, _ end: Int) -> Box {
            var lo: [Float] = [255, 255, 255, 255], hi: [Float] = [0, 0, 0, 0]
            var weight: Float = 0
            for i in start..<end {
                let e = entries[i]
                for c in 0..<4 {
                    lo[c] = min(lo[c], e[c]); hi[c] = max(hi[c], e[c])
                }
                weight += e.weight
            }
            var channel = 0, range: Float = -1
            for c in 0..<4 where hi[c] - lo[c] > range {
                range = hi[c] - lo[c]; channel = c
            }
            let splittable = end - start > 1 && range > 0
            return Box(start: start, end: end, score: splittable ? range * weight.squareRoot() : -1, channel: channel)
        }

        var boxes = [makeBox(0, entries.count)]
        while boxes.count < target {
            guard let index = boxes.indices.max(by: { boxes[$0].score < boxes[$1].score }), boxes[index].score > 0 else { break }
            let box = boxes[index]
            let channel = box.channel
            entries[box.start..<box.end].sort { $0[channel] < $1[channel] }
            let total = entries[box.start..<box.end].reduce(Float(0)) { $0 + $1.weight }
            var running: Float = 0
            var split = box.start + 1
            for i in box.start..<box.end {
                running += entries[i].weight
                if running >= total / 2 {
                    split = min(max(i + 1, box.start + 1), box.end - 1)
                    break
                }
            }
            boxes[index] = makeBox(box.start, split)
            boxes.append(makeBox(split, box.end))
        }

        for box in boxes {
            var r: Float = 0, g: Float = 0, b: Float = 0, a: Float = 0, w: Float = 0
            for i in box.start..<box.end {
                let e = entries[i]
                r += e.r * e.weight; g += e.g * e.weight; b += e.b * e.weight; a += e.a * e.weight; w += e.weight
            }
            palette.append(pack(r / w, g / w, b / w, a / w))
        }
        return palette
    }

    @inline(__always) static func pack(_ r: Float, _ g: Float, _ b: Float, _ a: Float) -> UInt32 {
        func c(_ v: Float) -> UInt32 { UInt32(min(max(v.rounded(), 0), 255)) }
        let alpha = c(a)
        if alpha == 0 { return 0 }
        return c(r) | (c(g) << 8) | (c(b) << 16) | (alpha << 24)
    }

    static func kMeans(_ pixels: UnsafeBufferPointer<UInt32>, palette: [UInt32], iterations: Int) -> [UInt32] {
        let entries = histogramEntries(pixels)
        guard entries.count * palette.count <= 40_000_000, palette.count > 1 else { return palette }
        var centers = palette.map(unpack)
        let fixedTransparent = palette.first == 0
        for _ in 0..<iterations {
            var sums = [[Float]](repeating: [0, 0, 0, 0, 0], count: centers.count)
            for e in entries {
                let index = nearest(e.r, e.g, e.b, e.a, in: centers, skipTransparent: fixedTransparent)
                sums[index][0] += e.r * e.weight
                sums[index][1] += e.g * e.weight
                sums[index][2] += e.b * e.weight
                sums[index][3] += e.a * e.weight
                sums[index][4] += e.weight
            }
            for i in centers.indices where sums[i][4] > 0 && !(fixedTransparent && i == 0) {
                let w = sums[i][4]
                centers[i] = (sums[i][0] / w, sums[i][1] / w, sums[i][2] / w, sums[i][3] / w)
            }
        }
        return centers.map { pack($0.0, $0.1, $0.2, $0.3) }
    }

    @inline(__always) static func unpack(_ v: UInt32) -> (Float, Float, Float, Float) {
        (Float(v & 0xFF), Float((v >> 8) & 0xFF), Float((v >> 16) & 0xFF), Float(v >> 24))
    }

    @inline(__always) static func nearest(
        _ r: Float, _ g: Float, _ b: Float, _ a: Float, in centers: [(Float, Float, Float, Float)], skipTransparent: Bool
    ) -> Int {
        var best = 0
        var bestDistance = Float.greatestFiniteMagnitude
        centers.withUnsafeBufferPointer { c in
            for i in 0..<c.count {
                if skipTransparent && i == 0 { continue }
                let dr = c[i].0 - r, dg = c[i].1 - g, db = c[i].2 - b, da = c[i].3 - a
                let d = 0.30 * dr * dr + 0.59 * dg * dg + 0.11 * db * db + 2 * da * da
                if d < bestDistance { bestDistance = d; best = i }
            }
        }
        return best
    }

    static func map(_ pixels: UnsafeBufferPointer<UInt32>, count: Int, width: Int, palette: [UInt32], dither: Bool) -> [UInt8] {
        let centers = palette.map(unpack)
        let transparentIndex = palette.firstIndex(of: 0)
        let skipTransparent = transparentIndex == 0
        var cache = [Int16](repeating: -1, count: binCount)
        var indices = [UInt8](repeating: 0, count: count)
        let height = count / max(width, 1)

        func lookup(_ r: Float, _ g: Float, _ b: Float, _ a: Float, cache: UnsafeMutableBufferPointer<Int16>) -> Int {
            let key = binKey(pack(r, g, b, max(a, 1)))
            let cached = cache[key]
            if cached >= 0 { return Int(cached) }
            let index = nearest(r, g, b, a, in: centers, skipTransparent: skipTransparent)
            cache[key] = Int16(index)
            return index
        }

        cache.withUnsafeMutableBufferPointer { cacheBuffer in
            indices.withUnsafeMutableBufferPointer { out in
                if !dither {
                    for i in 0..<count {
                        let v = pixels[i]
                        if v >> 24 == 0, let transparentIndex { out[i] = UInt8(transparentIndex); continue }
                        let (r, g, b, a) = unpack(v)
                        out[i] = UInt8(lookup(r, g, b, a, cache: cacheBuffer))
                    }
                    return
                }
                var current = [Float](repeating: 0, count: (width + 2) * 3)
                var next = [Float](repeating: 0, count: (width + 2) * 3)
                for y in 0..<height {
                    for x in 0..<width {
                        let i = y * width + x
                        let v = pixels[i]
                        if v >> 24 == 0, let transparentIndex { out[i] = UInt8(transparentIndex); continue }
                        let (sr, sg, sb, a) = unpack(v)
                        let e = (x + 1) * 3
                        let r = min(max(sr + current[e], 0), 255)
                        let g = min(max(sg + current[e + 1], 0), 255)
                        let b = min(max(sb + current[e + 2], 0), 255)
                        let index = lookup(r, g, b, a, cache: cacheBuffer)
                        out[i] = UInt8(index)
                        let chosen = centers[index]
                        let er = r - chosen.0, eg = g - chosen.1, eb = b - chosen.2
                        current[e + 3] += er * 7 / 16; current[e + 4] += eg * 7 / 16; current[e + 5] += eb * 7 / 16
                        next[e - 3] += er * 3 / 16; next[e - 2] += eg * 3 / 16; next[e - 1] += eb * 3 / 16
                        next[e] += er * 5 / 16; next[e + 1] += eg * 5 / 16; next[e + 2] += eb * 5 / 16
                        next[e + 3] += er / 16; next[e + 4] += eg / 16; next[e + 5] += eb / 16
                    }
                    swap(&current, &next)
                    for k in next.indices { next[k] = 0 }
                }
            }
        }
        return indices
    }

    static func compact(_ image: PaletteImage) -> PaletteImage {
        var used = [Bool](repeating: false, count: image.palette.count)
        for index in image.indices { used[Int(index)] = true }
        guard used.contains(false) else { return image }
        var remap = [UInt8](repeating: 0, count: image.palette.count)
        var palette: [UInt32] = []
        for (i, color) in image.palette.enumerated() where used[i] {
            remap[i] = UInt8(palette.count)
            palette.append(color)
        }
        let indices = image.indices.map { remap[Int($0)] }
        return PaletteImage(width: image.width, height: image.height, palette: palette, indices: indices, isExact: image.isExact)
    }
}

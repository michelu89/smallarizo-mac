import Compression
import Foundation

public enum IndexedPNG {
    public enum Failure: Error { case tooManyColors, compressionFailed }

    /// Translucent entries first to keep tRNS short; smallest bit depth that fits.
    public static func encode(_ image: PaletteImage, dpi: Double? = nil) throws -> Data {
        guard !image.palette.isEmpty, image.palette.count <= 256 else { throw Failure.tooManyColors }

        let order = image.palette.indices.sorted { lhs, rhs in
            let la = image.palette[lhs] >> 24, ra = image.palette[rhs] >> 24
            if (la == 255) != (ra == 255) { return la != 255 }
            return lhs < rhs
        }
        var remap = [UInt8](repeating: 0, count: image.palette.count)
        for (newIndex, oldIndex) in order.enumerated() { remap[oldIndex] = UInt8(newIndex) }
        let palette = order.map { image.palette[$0] }
        let translucentCount = palette.firstIndex { $0 >> 24 == 255 } ?? palette.count

        let bitDepth: Int =
            switch palette.count {
            case ...2: 1
            case ...4: 2
            case ...16: 4
            default: 8
            }

        let rowBytes = (image.width * bitDepth + 7) / 8
        var raw = [UInt8](repeating: 0, count: (rowBytes + 1) * image.height)
        raw.withUnsafeMutableBufferPointer { out in
            image.indices.withUnsafeBufferPointer { idx in
                for y in 0..<image.height {
                    let rowStart = y * (rowBytes + 1) + 1
                    let src = y * image.width
                    if bitDepth == 8 {
                        for x in 0..<image.width { out[rowStart + x] = remap[Int(idx[src + x])] }
                    } else {
                        let perByte = 8 / bitDepth
                        for x in 0..<image.width {
                            let value = remap[Int(idx[src + x])]
                            let shift = (perByte - 1 - x % perByte) * bitDepth
                            out[rowStart + x / perByte] |= value << UInt8(shift)
                        }
                    }
                }
            }
        }

        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        var header = Data()
        header.appendBigEndian(UInt32(image.width))
        header.appendBigEndian(UInt32(image.height))
        header.append(contentsOf: [UInt8(bitDepth), 3, 0, 0, 0])
        png.appendChunk("IHDR", header)
        png.appendChunk("sRGB", Data([0]))
        if let dpi, dpi > 0 {
            let perMeter = UInt32((dpi / 0.0254).rounded())
            var phys = Data()
            phys.appendBigEndian(perMeter)
            phys.appendBigEndian(perMeter)
            phys.append(1)
            png.appendChunk("pHYs", phys)
        }

        var plte = Data(capacity: palette.count * 3)
        for color in palette {
            plte.append(contentsOf: [UInt8(color & 0xFF), UInt8((color >> 8) & 0xFF), UInt8((color >> 16) & 0xFF)])
        }
        png.appendChunk("PLTE", plte)
        if translucentCount > 0 {
            png.appendChunk("tRNS", Data(palette.prefix(translucentCount).map { UInt8($0 >> 24) }))
        }
        png.appendChunk("IDAT", try zlib(raw))
        png.appendChunk("IEND", Data())
        return png
    }

    static func zlib(_ input: [UInt8]) throws -> Data {
        let capacity = input.count + input.count / 8 + 1024
        var output = [UInt8](repeating: 0, count: capacity)
        let written = input.withUnsafeBufferPointer { src in
            output.withUnsafeMutableBufferPointer { dst in
                compression_encode_buffer(dst.baseAddress!, capacity, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 || input.isEmpty else { throw Failure.compressionFailed }
        var data = Data([0x78, 0x9C])
        data.append(contentsOf: output.prefix(written))
        data.appendBigEndian(adler32(input))
        return data
    }

    static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        var index = 0
        bytes.withUnsafeBufferPointer { p in
            while index < p.count {
                let end = min(index + 5552, p.count)
                while index < end {
                    a &+= UInt32(p[index]); b &+= a
                    index += 1
                }
                a %= 65521; b %= 65521
            }
        }
        return (b << 16) | a
    }

    static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        let table = crcTable
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }
}

extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        append(contentsOf: [UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }

    mutating func appendChunk(_ type: String, _ body: Data) {
        appendBigEndian(UInt32(body.count))
        var typed = Data(type.utf8)
        typed.append(body)
        append(typed)
        appendBigEndian(IndexedPNG.crc32(typed))
    }
}

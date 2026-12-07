import CoreEngine
import CoreGraphics
import Foundation

#if canImport(CWebP)
import CWebP
#endif

public enum WebPCodec {
    public static var isAvailable: Bool {
        #if canImport(CWebP)
        true
        #else
        false
        #endif
    }

    public static func encode(_ image: CGImage, quality: Double, lossless: Bool = false) throws -> Data {
        #if canImport(CWebP)
        guard let bitmap = RGBABitmap(image) else { throw CompressionError.encodingFailed }
        var output: UnsafeMutablePointer<UInt8>?
        let size = bitmap.pixels.withUnsafeBufferPointer { pixels -> Int in
            if lossless {
                WebPEncodeLosslessRGBA(pixels.baseAddress, Int32(bitmap.width), Int32(bitmap.height), Int32(bitmap.width * 4), &output)
            } else {
                WebPEncodeRGBA(
                    pixels.baseAddress, Int32(bitmap.width), Int32(bitmap.height), Int32(bitmap.width * 4), Float(quality * 100), &output)
            }
        }
        guard size > 0, let output else { throw CompressionError.encodingFailed }
        defer { WebPFree(output) }
        return Data(bytes: output, count: size)
        #else
        throw CompressionError.unsupported
        #endif
    }

    public static func encodeAsync(_ image: SendableImage, quality: Double, lossless: Bool = false) async throws -> Data {
        try await BlockingWork.run { try encode(image.cgImage, quality: quality, lossless: lossless) }
    }
}

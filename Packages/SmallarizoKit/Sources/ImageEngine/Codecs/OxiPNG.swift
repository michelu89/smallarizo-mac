import CoreEngine
import Foundation

#if canImport(COxiPNG)
import COxiPNG
#endif

public enum OxiPNG {
    public static var isAvailable: Bool {
        #if canImport(COxiPNG)
        true
        #else
        false
        #endif
    }

    public static func optimize(_ png: Data, level: UInt8 = 2) -> Data {
        #if canImport(COxiPNG)
        var output: UnsafeMutablePointer<UInt8>?
        var length: UInt = 0
        let status = png.withUnsafeBytes { raw in
            smz_oxipng_optimize(raw.bindMemory(to: UInt8.self).baseAddress, UInt(raw.count), level, &output, &length)
        }
        guard status == 0, let output else { return png }
        defer { smz_oxipng_free(output, length) }
        return Int(length) < png.count ? Data(bytes: output, count: Int(length)) : png
        #else
        return png
        #endif
    }

    public static func optimizeAsync(_ png: Data, level: UInt8 = 2) async -> Data {
        (try? await BlockingWork.run { optimize(png, level: level) }) ?? png
    }
}

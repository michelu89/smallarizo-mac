import CoreEngine
import SwiftUI

extension Goal {
    var title: LocalizedStringResource {
        switch self {
        case .auto: "Automatic"
        case .messenger: "For sending"
        case .email5MB: "Email (under 5 MB)"
        case .portal2MB: "Portal < 2 MB"
        case .smallest: "Tiny"
        case .customSize: "Fit to size"
        }
    }

    var subtitle: LocalizedStringResource {
        switch self {
        case .auto: "Looks like the original"
        case .messenger: "At most 2560 px, JPEG"
        case .email5MB: "Under 5 MB in total"
        case .portal2MB: "For upload forms"
        case .smallest: "Much smaller, visibly softer"
        case .customSize: "Fixed target size"
        }
    }

    var symbolName: String {
        switch self {
        case .auto: "dial.medium"
        case .messenger: "square.and.arrow.up.fill"
        case .email5MB: "envelope.fill"
        case .portal2MB: "arrow.up.doc.fill"
        case .smallest: "arrow.down.circle.fill"
        case .customSize: "scalemass.fill"
        }
    }

    static func fitToSizeSubtitle(targetBytes: Int) -> LocalizedStringResource {
        "As good as possible up to \(Formatting.bytes(targetBytes))"
    }

    static let offered: [Goal] = [.auto, .customSize, .smallest]
}

extension QualityLevel {
    var title: LocalizedStringResource {
        switch self {
        case .lossless: "Lossless"
        case .noVisibleDifference: "No visible difference"
        case .slightlyVisible: "Slightly visible"
        case .clearlyVisible: "Clearly visible"
        }
    }

    var color: Color {
        switch self {
        case .lossless, .noVisibleDifference: .green
        case .slightlyVisible: .yellow
        case .clearlyVisible: .orange
        }
    }
}

extension TargetSizeChoice {
    func title(customBytes: Int) -> String {
        switch self {
        case .oneMB: "1 MB"
        case .twoMB: "2 MB"
        case .fiveMB: "5 MB"
        case .custom: Formatting.bytes(customBytes)
        }
    }
}

extension ResultDescription {
    var text: LocalizedStringResource {
        switch self {
        case .alreadyOptimal: "Already optimal"
        case .animatedUnchanged: "Animated – left unchanged"
        case .signedPDFUnchanged: "Signed PDF – left unchanged"
        case .multiPageUnchanged: "Multi-page TIFF – left unchanged"
        case .vectorCleaned: "SVG cleaned up – stays perfectly sharp"
        case .fitsTarget(let bytes): "Now fits in \(Formatting.bytes(bytes))"
        case .alreadyUnderTarget(let bytes): "Was already under \(Formatting.bytes(bytes)) – only optimised slightly"
        case .targetMissed(let bytes): "\(Formatting.bytes(bytes)) not reachable – as small as possible"
        case .changed(let format?, let edge?): "Saved as \(format.displayName), scaled to \(edge) px"
        case .changed(let format?, nil): "Saved as \(format.displayName)"
        case .changed(nil, let edge?): "Scaled to \(edge) px"
        case .changed(nil, nil): "Smaller, no visible difference"
        }
    }
}

extension ImageKind {
    var displayName: String {
        switch self {
        case .jpeg: "JPEG"
        case .png: "PNG"
        case .heic: "HEIC"
        case .webp: "WebP"
        case .pdf: "PDF"
        case .tiff: "TIFF"
        case .bmp: "BMP"
        case .gif: "GIF"
        case .avif: "AVIF"
        case .jxl: "JPEG XL"
        case .svg: "SVG"
        }
    }
}

extension CompressionError {
    var message: LocalizedStringResource {
        switch self {
        case .unreadable: "The file could not be read"
        case .unsupported: "Format not supported"
        case .encodingFailed: "Compression failed"
        case .storageFailed: "The result could not be saved"
        case .downloadFailed: "Download from iCloud failed"
        case .passwordRequired: "Password protected"
        case .wrongPassword: "Wrong password"
        }
    }
}

enum Formatting {
    static let locale = locale(for: Bundle.main.preferredLocalizations.first)

    static func locale(for language: String?) -> Locale {
        Locale(identifier: language?.hasPrefix("de") == true ? "de_DE" : "en_US")
    }

    static func bytes(_ count: Int) -> String {
        Int64(count).formatted(.byteCount(style: .file).locale(locale))
    }

    static func reductionLabel(_ fraction: Double) -> String {
        let value = (-fraction).formatted(.percent.precision(.fractionLength(0)).locale(locale))
        return value.replacingOccurrences(of: "-", with: "\u{2212}")
    }
}

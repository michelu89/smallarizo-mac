import Foundation
import UniformTypeIdentifiers

public enum ImageKind: String, Sendable, Hashable, CaseIterable, Codable {
    case jpeg
    case png
    case heic
    case webp
    case pdf
    case tiff
    case bmp
    case gif
    case avif
    case jxl
    case svg

    public static let webpType = UTType.webP
    public static let avifType = UTType("public.avif") ?? UTType(importedAs: "public.avif")
    public static let jxlType = UTType("public.jpeg-xl") ?? UTType(importedAs: "public.jpeg-xl")

    public init?(_ type: UTType) {
        if type.conforms(to: .jpeg) {
            self = .jpeg
        } else if type.conforms(to: .png) {
            self = .png
        } else if type.conforms(to: .heic) || type.conforms(to: .heif) {
            self = .heic
        } else if type.conforms(to: Self.webpType) || type.identifier == "org.webmproject.webp" {
            self = .webp
        } else if type.conforms(to: .pdf) {
            self = .pdf
        } else if type.conforms(to: .tiff) {
            self = .tiff
        } else if type.conforms(to: .bmp) {
            self = .bmp
        } else if type.conforms(to: .gif) {
            self = .gif
        } else if type.conforms(to: Self.avifType) {
            self = .avif
        } else if type.conforms(to: Self.jxlType) {
            self = .jxl
        } else if type.conforms(to: .svg) {
            self = .svg
        } else {
            return nil
        }
    }

    public init?(typeIdentifier: String) {
        guard let type = UTType(typeIdentifier) else {
            if typeIdentifier == "org.webmproject.webp" { self = .webp; return }
            return nil
        }
        self.init(type)
    }

    public var utType: UTType {
        switch self {
        case .jpeg: .jpeg
        case .png: .png
        case .heic: .heic
        case .webp: Self.webpType
        case .pdf: .pdf
        case .tiff: .tiff
        case .bmp: .bmp
        case .gif: .gif
        case .avif: Self.avifType
        case .jxl: Self.jxlType
        case .svg: .svg
        }
    }

    public var preferredFilenameExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        case .heic: "heic"
        case .webp: "webp"
        case .pdf: "pdf"
        case .tiff: "tiff"
        case .bmp: "bmp"
        case .gif: "gif"
        case .avif: "avif"
        case .jxl: "jxl"
        case .svg: "svg"
        }
    }

    public var isLossy: Bool { self == .jpeg || self == .heic || self == .webp || self == .avif || self == .jxl }
    public var isImage: Bool { self != .pdf }
    public var isRaster: Bool { self != .pdf && self != .svg }
    public var isLosslessSource: Bool { self == .png || self == .tiff || self == .bmp || self == .gif }
}

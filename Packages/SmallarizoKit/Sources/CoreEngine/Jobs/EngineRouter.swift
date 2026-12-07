import Foundation

public enum ContentClass: String, Sendable, Hashable {
    case uiText
    case photoLike
}

public struct ImageTraits: Sendable, Hashable {
    public var hasAlpha: Bool
    public var content: ContentClass
    public var isScreenshot: Bool
    public var isRetina: Bool

    public init(hasAlpha: Bool, content: ContentClass, isScreenshot: Bool = false, isRetina: Bool = false) {
        self.hasAlpha = hasAlpha
        self.content = content
        self.isScreenshot = isScreenshot
        self.isRetina = isRetina
    }
}

public struct OutputPlan: Sendable, Hashable {
    public var kind: ImageKind
    public var palettize: Bool
    public var downscaleRetina: Bool

    public init(kind: ImageKind, palettize: Bool, downscaleRetina: Bool) {
        self.kind = kind
        self.palettize = palettize
        self.downscaleRetina = downscaleRetina
    }
}

public struct EngineRouter: Sendable {
    private let engines: [any CompressionEngine]

    public init(engines: [any CompressionEngine]) {
        self.engines = engines
    }

    public func engine(for kind: ImageKind) -> (any CompressionEngine)? {
        engines.first { $0.supports(kind) }
    }

    public static func plan(
        for source: ImageKind, goal: Goal, traits: ImageTraits, preference: OutputPreference, canEncode: (ImageKind) -> Bool
    ) -> OutputPlan {
        let mailSafe = goal == .email5MB || goal == .portal2MB
        let base = plan(for: source, goal: goal, traits: traits)
        switch preference {
        case .automatic:
            return base
        case .webp:
            guard !mailSafe, canEncode(.webp) else { return base }
            return OutputPlan(kind: .webp, palettize: false, downscaleRetina: base.downscaleRetina)
        case .keepOriginal:
            guard source.isRaster, canEncode(source) else { return base }
            if source == .png { return OutputPlan(kind: .png, palettize: true, downscaleRetina: base.downscaleRetina) }
            return OutputPlan(kind: source, palettize: false, downscaleRetina: base.downscaleRetina)
        }
    }

    public static func plan(for source: ImageKind, goal: Goal, traits: ImageTraits) -> OutputPlan {
        let downscale = traits.isScreenshot && traits.isRetina && (goal == .messenger || goal == .smallest)
        switch source {
        case .jpeg:
            return OutputPlan(kind: .jpeg, palettize: false, downscaleRetina: downscale)
        case .heic:
            switch goal {
            case .auto, .smallest, .customSize:
                return OutputPlan(kind: .heic, palettize: false, downscaleRetina: downscale)
            case .messenger, .email5MB, .portal2MB:
                return OutputPlan(kind: .jpeg, palettize: false, downscaleRetina: downscale)
            }
        case .webp:
            switch goal {
            case .auto, .smallest, .customSize:
                return OutputPlan(kind: .webp, palettize: false, downscaleRetina: downscale)
            case .messenger, .email5MB, .portal2MB:
                return OutputPlan(kind: traits.hasAlpha ? .webp : .jpeg, palettize: false, downscaleRetina: downscale)
            }
        case .pdf:
            return OutputPlan(kind: .pdf, palettize: false, downscaleRetina: false)
        case .svg:
            return OutputPlan(kind: .svg, palettize: false, downscaleRetina: false)
        case .tiff, .bmp, .gif, .avif, .jxl:
            if traits.hasAlpha || source == .gif {
                return OutputPlan(kind: .png, palettize: true, downscaleRetina: downscale)
            }
            switch traits.content {
            case .photoLike: return OutputPlan(kind: .jpeg, palettize: false, downscaleRetina: downscale)
            case .uiText: return OutputPlan(kind: .png, palettize: true, downscaleRetina: downscale)
            }
        case .png:
            if traits.hasAlpha {
                return OutputPlan(kind: .png, palettize: true, downscaleRetina: downscale)
            }
            switch traits.content {
            case .photoLike: return OutputPlan(kind: .jpeg, palettize: false, downscaleRetina: downscale)
            case .uiText: return OutputPlan(kind: .png, palettize: true, downscaleRetina: downscale)
            }
        }
    }

    public static func outputKind(for source: ImageKind, goal: Goal, hasAlpha: Bool, isPhotoLike: Bool) -> ImageKind {
        plan(for: source, goal: goal, traits: ImageTraits(hasAlpha: hasAlpha, content: isPhotoLike ? .photoLike : .uiText)).kind
    }
}

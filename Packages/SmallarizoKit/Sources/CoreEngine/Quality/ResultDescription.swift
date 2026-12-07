import Foundation
import ImageIO

public enum TargetSizeChoice: String, Sendable, Hashable, CaseIterable, Identifiable, Codable {
    case oneMB, twoMB, fiveMB, custom

    public var id: String { rawValue }

    public func bytes(customMB: Double) -> Int {
        switch self {
        case .oneMB: 1_000_000
        case .twoMB: 2_000_000
        case .fiveMB: 5_000_000
        case .custom: max(50_000, Int((customMB * 1_000_000).rounded()))
        }
    }
}

public struct TargetSizeOption: Sendable, Hashable, Identifiable {
    public let choice: TargetSizeChoice
    public let bytes: Int
    public var isCustom: Bool { choice == .custom }
    public var id: TargetSizeChoice { choice }
}

public extension TargetSizeChoice {
    static func orderedOptions(customMB: Double) -> [TargetSizeOption] {
        let fixed = [TargetSizeChoice.oneMB, .twoMB, .fiveMB].map { TargetSizeOption(choice: $0, bytes: $0.bytes(customMB: customMB)) }
        let custom = TargetSizeOption(choice: .custom, bytes: TargetSizeChoice.custom.bytes(customMB: customMB))
        let all = fixed.contains { $0.bytes == custom.bytes } ? fixed : fixed + [custom]
        return all.sorted { $0.bytes < $1.bytes }
    }

    static func displayedSelection(_ choice: TargetSizeChoice, customMB: Double) -> TargetSizeChoice {
        guard choice == .custom else { return choice }
        let bytes = TargetSizeChoice.custom.bytes(customMB: customMB)
        return [TargetSizeChoice.oneMB, .twoMB, .fiveMB].first { $0.bytes(customMB: customMB) == bytes } ?? .custom
    }
}

public enum ResultDescription: Sendable, Hashable {
    case alreadyOptimal
    case animatedUnchanged
    case signedPDFUnchanged
    case multiPageUnchanged
    case vectorCleaned
    case fitsTarget(bytes: Int)
    case alreadyUnderTarget(bytes: Int)
    case targetMissed(bytes: Int)
    case changed(format: ImageKind?, longEdge: Int?)

    public static func describe(_ results: [JobResult], target: Int?) -> ResultDescription? {
        guard !results.isEmpty else { return nil }
        let over = target.map { results.reduce(0) { $0 + $1.outputBytes } > $0 } ?? false
        let unchanged = results.filter { $0.passThrough != nil }
        if unchanged.count == results.count {
            if results.allSatisfy({ $0.passThrough == .signedPDF }) { return .signedPDFUnchanged }
            if results.allSatisfy({ $0.passThrough == .animated }) { return .animatedUnchanged }
            if results.allSatisfy({ $0.passThrough == .multiPage }) { return .multiPageUnchanged }
            if let target, results.reduce(0, { $0 + $1.originalBytes }) <= target { return .alreadyUnderTarget(bytes: target) }
            if let target, over || results.contains(where: \.missedTarget) { return .targetMissed(bytes: target) }
            return .alreadyOptimal
        }
        if let target {
            if over || results.contains(where: \.missedTarget) { return .targetMissed(bytes: target) }
            let original = results.reduce(0) { $0 + $1.originalBytes }
            return original <= target ? .alreadyUnderTarget(bytes: target) : .fitsTarget(bytes: target)
        }
        let changed = results.filter { $0.passThrough == nil }
        if !changed.isEmpty && changed.allSatisfy({ $0.outputKind == .svg }) { return .vectorCleaned }
        let outputKinds = Set(changed.map(\.outputKind))
        let converted = changed.contains { $0.outputKind != $0.sourceKind }
        let format = (converted && outputKinds.count == 1) ? outputKinds.first : nil
        let resized = changed.filter { result in
            guard let before = result.sourceLongEdge, let after = result.outputLongEdge else { return false }
            return after < before
        }
        let longEdge = resized.isEmpty ? nil : resized.compactMap(\.outputLongEdge).max()
        return .changed(format: format, longEdge: longEdge)
    }
}

public enum ImageGeometry {
    public static func longEdge(of url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return longEdge(source)
    }

    public static func longEdge(of data: Data) -> Int? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return longEdge(source)
    }

    private static func longEdge(_ source: CGImageSource) -> Int? {
        guard CGImageSourceGetCount(source) > 0,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return max(width, height)
    }
}

import Foundation

public enum QualityLevel: String, Sendable, Hashable, Codable {
    case lossless
    case noVisibleDifference
    case slightlyVisible
    case clearlyVisible

    public static let invisibleThreshold = 0.985
    public static let slightThreshold = 0.95

    public static func from(ssim: Double) -> QualityLevel {
        if ssim >= invisibleThreshold { return .noVisibleDifference }
        if ssim >= slightThreshold { return .slightlyVisible }
        return .clearlyVisible
    }

    public var sacrificesQuality: Bool { self == .slightlyVisible || self == .clearlyVisible }
}

public struct QualityAlternative: Sendable {
    public let data: Data
    public let kind: ImageKind
    public let level: QualityLevel

    public init(data: Data, kind: ImageKind, level: QualityLevel) {
        self.data = data
        self.kind = kind
        self.level = level
    }
}

public struct CompressionOutput: Sendable {
    public let data: Data
    public let kind: ImageKind
    public let passThrough: PassThroughReason?
    public var isPassThrough: Bool { passThrough != nil }
    public let quality: Double?
    public let ssim: Double?
    public let missedTarget: Bool
    public let notes: Set<ResultNote>
    public let level: QualityLevel?
    public let alternative: QualityAlternative?

    public init(
        data: Data, kind: ImageKind, passThrough: PassThroughReason? = nil, quality: Double? = nil, ssim: Double? = nil,
        missedTarget: Bool = false, notes: Set<ResultNote> = [], level: QualityLevel? = nil, alternative: QualityAlternative? = nil
    ) {
        self.level = passThrough != nil ? .lossless : level
        self.alternative = alternative
        self.missedTarget = missedTarget
        self.notes = notes
        self.data = data
        self.kind = kind
        self.passThrough = passThrough
        self.quality = quality
        self.ssim = ssim
    }
}

public protocol CompressionEngine: Sendable {
    func supports(_ kind: ImageKind) -> Bool
    func compress(_ job: Job, progress: @escaping @Sendable (Double) -> Void) async throws -> CompressionOutput
    func compress(
        _ job: Job,
        progress: @escaping @Sendable (Double) -> Void,
        pages: @escaping @Sendable (_ current: Int, _ total: Int) -> Void
    ) async throws -> CompressionOutput
    func passThroughData(for job: Job) throws -> Data
}

public extension CompressionEngine {
    func passThroughData(for job: Job) throws -> Data {
        guard let original = try? Data(contentsOf: job.sourceURL) else { throw CompressionError.unreadable }
        return original
    }

    func compress(
        _ job: Job,
        progress: @escaping @Sendable (Double) -> Void,
        pages: @escaping @Sendable (_ current: Int, _ total: Int) -> Void
    ) async throws -> CompressionOutput {
        try await compress(job, progress: progress)
    }
}

public protocol ResultStoring: Sendable {
    func store(_ data: Data, for sourceURL: URL, kind: ImageKind) throws -> URL
}

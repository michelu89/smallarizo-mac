import Foundation

public enum OutputPreference: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case automatic
    case keepOriginal
    case webp
    public var id: String { rawValue }
}

public struct Job: Sendable, Identifiable, Hashable {
    public let id: UUID
    public let sourceURL: URL
    public let kind: ImageKind
    public let originalBytes: Int
    public let pixelCount: Int
    public let goal: Goal
    public let byteBudget: Int?
    public let password: String?
    public let needsDownload: Bool
    public let isReadable: Bool
    public var outputPreference: OutputPreference = .automatic

    public init(
        id: UUID = UUID(),
        sourceURL: URL,
        kind: ImageKind,
        originalBytes: Int,
        pixelCount: Int,
        goal: Goal,
        byteBudget: Int? = nil,
        needsDownload: Bool = false,
        isReadable: Bool = true,
        password: String? = nil
    ) {
        self.password = password
        self.id = id
        self.sourceURL = sourceURL
        self.kind = kind
        self.originalBytes = originalBytes
        self.pixelCount = pixelCount
        self.goal = goal
        self.byteBudget = byteBudget
        self.needsDownload = needsDownload
        self.isReadable = isReadable
    }

    public func refreshed() -> Job {
        guard let item = FileIntake().resolve([sourceURL]).items.first else { return self }
        var job = Job(
            id: id, sourceURL: sourceURL, kind: item.kind, originalBytes: item.byteCount,
            pixelCount: item.pixelCount, goal: goal, byteBudget: byteBudget,
            needsDownload: false, isReadable: item.isReadable, password: password
        )
        job.outputPreference = outputPreference
        return job
    }

    public func with(password: String) -> Job {
        var job = Job(
            id: UUID(), sourceURL: sourceURL, kind: kind, originalBytes: originalBytes, pixelCount: pixelCount,
            goal: goal, byteBudget: byteBudget, needsDownload: needsDownload, isReadable: isReadable, password: password)
        job.outputPreference = outputPreference
        return job
    }

    public func with(preference: OutputPreference) -> Job {
        var job = self
        job.outputPreference = preference
        return job
    }

    public func renewed(goal: Goal? = nil, byteBudget: Int?? = .none) -> Job {
        var job = Job(
            sourceURL: sourceURL, kind: kind, originalBytes: originalBytes, pixelCount: pixelCount, goal: goal ?? self.goal,
            byteBudget: byteBudget ?? self.byteBudget, needsDownload: needsDownload, isReadable: isReadable, password: password)
        job.outputPreference = outputPreference
        return job
    }

    public static func rebudget(_ jobs: [Job], goal: Goal, target: Int?) -> [Job] {
        let budgets = budgets(for: jobs.map(\.originalBytes), target: target)
        return zip(jobs, budgets).map { job, budget in job.renewed(goal: goal, byteBudget: .some(budget)) }
    }

    static func budgets(for sizes: [Int], target: Int?) -> [Int?] {
        let total = sizes.reduce(0) { $0 + max($1, 1) }
        return sizes.map { size in
            guard let target, total > 0 else { return nil }
            let share = Double(max(size, 1)) / Double(total)
            return max(1, Int((Double(target) * share).rounded(.down)))
        }
    }

    public static func batch(
        from items: [IntakeItem], goal: Goal, customTargetBytes: Int? = nil, preference: OutputPreference = .automatic
    ) -> [Job] {
        let batchTarget = goal == .customSize ? customTargetBytes : goal.targetBytes
        let budgets = budgets(for: items.map(\.byteCount), target: batchTarget)
        return zip(items, budgets).map { item, budget in
            var job = Job(
                sourceURL: item.url,
                kind: item.kind,
                originalBytes: item.byteCount,
                pixelCount: item.pixelCount,
                goal: goal,
                byteBudget: budget,
                needsDownload: item.needsDownload,
                isReadable: item.isReadable
            )
            job.outputPreference = preference
            return job
        }
    }
}

public struct JobResult: Sendable, Hashable, Identifiable {
    public var id: UUID { jobID }
    public let jobID: UUID
    public let sourceURL: URL
    public let outputURL: URL
    public let outputKind: ImageKind
    public let originalBytes: Int
    public let outputBytes: Int
    public let passThrough: PassThroughReason?
    public let missedTarget: Bool
    public let notes: Set<ResultNote>
    public let sourceKind: ImageKind
    public let sourceLongEdge: Int?
    public let outputLongEdge: Int?
    public let level: QualityLevel?
    public let alternative: ResultAlternative?
    public let budget: Int?

    public var wasAlreadyOptimal: Bool { passThrough == .alreadyOptimal }

    public init(
        jobID: UUID,
        sourceURL: URL,
        outputURL: URL,
        outputKind: ImageKind,
        originalBytes: Int,
        outputBytes: Int,
        passThrough: PassThroughReason?,
        missedTarget: Bool = false,
        notes: Set<ResultNote> = [],
        sourceKind: ImageKind? = nil,
        sourceLongEdge: Int? = nil,
        outputLongEdge: Int? = nil,
        level: QualityLevel? = nil,
        alternative: ResultAlternative? = nil,
        budget: Int? = nil
    ) {
        self.budget = budget
        self.level = level
        self.alternative = alternative
        self.sourceKind = sourceKind ?? outputKind
        self.sourceLongEdge = sourceLongEdge
        self.outputLongEdge = outputLongEdge
        self.missedTarget = missedTarget
        self.notes = notes
        self.jobID = jobID
        self.sourceURL = sourceURL
        self.outputURL = outputURL
        self.outputKind = outputKind
        self.originalBytes = originalBytes
        self.outputBytes = outputBytes
        self.passThrough = passThrough
    }

    public var savedFraction: Double {
        guard originalBytes > 0 else { return 0 }
        return max(0, 1 - Double(outputBytes) / Double(originalBytes))
    }
}

public struct ResultAlternative: Sendable, Hashable {
    public let outputURL: URL
    public let outputKind: ImageKind
    public let outputBytes: Int
    public let level: QualityLevel

    public init(outputURL: URL, outputKind: ImageKind, outputBytes: Int, level: QualityLevel) {
        self.outputURL = outputURL
        self.outputKind = outputKind
        self.outputBytes = outputBytes
        self.level = level
    }
}

public extension JobResult {
    var offersBetterQuality: Bool {
        guard let alternative, let level else { return false }
        return level.sacrificesQuality && !alternative.level.sacrificesQuality
    }

    func swapped() -> JobResult? {
        guard let alternative, let level else { return nil }
        return JobResult(
            jobID: jobID, sourceURL: sourceURL, outputURL: alternative.outputURL, outputKind: alternative.outputKind,
            originalBytes: originalBytes, outputBytes: alternative.outputBytes, passThrough: nil,
            missedTarget: budget.map { alternative.outputBytes > $0 } ?? false,
            notes: notes, sourceKind: sourceKind, sourceLongEdge: sourceLongEdge,
            outputLongEdge: alternative.outputKind.isImage ? ImageGeometry.longEdge(of: alternative.outputURL) : nil,
            level: alternative.level,
            alternative: ResultAlternative(outputURL: outputURL, outputKind: outputKind, outputBytes: outputBytes, level: level),
            budget: budget
        )
    }

    func with(alternative: ResultAlternative?) -> JobResult {
        JobResult(
            jobID: jobID, sourceURL: sourceURL, outputURL: outputURL, outputKind: outputKind, originalBytes: originalBytes,
            outputBytes: outputBytes, passThrough: passThrough, missedTarget: missedTarget, notes: notes, sourceKind: sourceKind,
            sourceLongEdge: sourceLongEdge, outputLongEdge: outputLongEdge, level: level, alternative: alternative, budget: budget)
    }
}

public enum ResultNote: String, Sendable, Hashable {
    case webpWouldBeLarger
    case pdfA
    case stillEncrypted
}

public enum PassThroughReason: String, Sendable, Hashable {
    case multiPage
    case alreadyOptimal
    case animated
    case signedPDF
}

public enum CompressionError: Error, Sendable, Hashable {
    case unreadable
    case unsupported
    case encodingFailed
    case storageFailed
    case downloadFailed
    case passwordRequired
    case wrongPassword
}

public enum JobState: Sendable, Hashable {
    case queued
    case downloading
    case running(progress: Double)
    case finished(JobResult)
    case failed(CompressionError)
    case cancelled

    public var isTerminal: Bool {
        switch self {
        case .queued, .downloading, .running: false
        case .finished, .failed, .cancelled: true
        }
    }

    public var progress: Double {
        switch self {
        case .queued, .downloading: 0
        case .running(let progress): progress
        case .finished, .failed, .cancelled: 1
        }
    }
}

public enum JobEvent: Sendable, Hashable {
    case started(UUID)
    case downloading(UUID)
    case progress(UUID, Double)
    case pages(UUID, current: Int, total: Int)
    case finished(JobResult)
    case failed(UUID, CompressionError)
    case cancelled(UUID)
    case batchFinished
}

import Foundation

public enum ScreenshotWatchPolicy {
    public static let maxAge: TimeInterval = 30

    public struct Candidate: Sendable, Hashable {
        public let url: URL
        public let created: Date
        public let isImage: Bool
        public let isScreenshot: Bool

        public init(url: URL, created: Date, isImage: Bool, isScreenshot: Bool) {
            self.url = url
            self.created = created
            self.isImage = isImage
            self.isScreenshot = isScreenshot
        }
    }

    public static func shouldOffer(
        _ candidate: Candidate, watchStarted: Date, now: Date, known: Set<String>, ownOutputs: Set<String>
    ) -> Bool {
        let name = candidate.url.lastPathComponent
        guard candidate.isImage, candidate.isScreenshot else { return false }
        guard !name.hasPrefix("."), !known.contains(name), !ownOutputs.contains(name) else { return false }
        if OutputName.hasKnownSuffix(name) { return false }
        guard candidate.created >= watchStarted.addingTimeInterval(-1) else { return false }
        return now.timeIntervalSince(candidate.created) <= maxAge
    }
}

public struct BurstBatcher: Sendable {
    public let quietPeriod: TimeInterval
    private(set) var pending: [URL] = []
    private(set) var lastAdded: Date?

    public init(quietPeriod: TimeInterval = 1.5) {
        self.quietPeriod = quietPeriod
    }

    public var isEmpty: Bool { pending.isEmpty }

    public mutating func add(_ url: URL, at date: Date) {
        if !pending.contains(url) { pending.append(url) }
        lastAdded = date
    }

    public mutating func flushIfDue(now: Date) -> [URL]? {
        guard let lastAdded, !pending.isEmpty, now.timeIntervalSince(lastAdded) >= quietPeriod else { return nil }
        let batch = pending
        pending = []
        self.lastAdded = nil
        return batch
    }
}

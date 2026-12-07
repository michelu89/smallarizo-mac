import Foundation

public enum Goal: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    case auto
    case messenger
    case email5MB
    case portal2MB
    case smallest
    case customSize

    public var id: String { rawValue }

    public var targetBytes: Int? {
        switch self {
        case .email5MB: 5_000_000
        case .portal2MB: 2_000_000
        default: nil
        }
    }

    public var maxLongEdge: Int? {
        switch self {
        case .messenger: 2560
        case .smallest: 2048
        default: nil
        }
    }

    public var convertsToSRGB: Bool { self != .auto }

    public var minimumSSIM: Double {
        switch self {
        case .smallest: 0.95
        default: QualityGuard.defaultThreshold
        }
    }
}

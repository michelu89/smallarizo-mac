import CoreGraphics

public struct SendableImage: Sendable {
    public let cgImage: CGImage
    public init(_ cgImage: CGImage) { self.cgImage = cgImage }
}

/// Immutable after decoding.
struct SendableProperties: @unchecked Sendable {
    let value: [CFString: Any]
    init(_ value: [CFString: Any]) { self.value = value }
}

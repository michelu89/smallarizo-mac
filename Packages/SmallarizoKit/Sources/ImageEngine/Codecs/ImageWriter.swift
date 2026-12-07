import CoreGraphics
import Foundation
import ImageIO

public enum ImageWriter {
    public static func data(_ image: CGImage, typeIdentifier: String, options: [CFString: Any] = [:]) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, typeIdentifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    public static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        data(image, typeIdentifier: "public.jpeg", options: [kCGImageDestinationLossyCompressionQuality: quality])
    }
}

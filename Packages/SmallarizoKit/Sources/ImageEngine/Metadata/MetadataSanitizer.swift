import CoreEngine
import Foundation
import ImageIO

public enum MetadataSanitizer {
    private static var serialKeys: [CFString] {
        [kCGImagePropertyExifBodySerialNumber, kCGImagePropertyExifLensSerialNumber, kCGImagePropertyExifCameraOwnerName]
    }

    public static func sanitizedProperties(from source: [CFString: Any]) -> [CFString: Any] {
        var output: [CFString: Any] = [:]
        if var exif = source[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            for key in serialKeys { exif.removeValue(forKey: key) }
            exif.removeValue(forKey: kCGImagePropertyExifPixelXDimension)
            exif.removeValue(forKey: kCGImagePropertyExifPixelYDimension)
            exif.removeValue(forKey: kCGImagePropertyExifMakerNote)
            exif.removeValue(forKey: kCGImagePropertyExifSubjectArea)
            output[kCGImagePropertyExifDictionary] = exif
        }
        if var tiff = source[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            tiff.removeValue(forKey: kCGImagePropertyTIFFHostComputer)
            output[kCGImagePropertyTIFFDictionary] = tiff
        }
        if let iptc = source[kCGImagePropertyIPTCDictionary] {
            output[kCGImagePropertyIPTCDictionary] = iptc
        }
        for key in [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
            if let value = source[key] { output[key] = value }
        }
        output[kCGImagePropertyOrientation] = 1
        return output
    }

    private static func gpsTagPaths(in metadata: CGImageMetadata) -> [String] {
        let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] ?? []
        return tags.compactMap { tag in
            guard let prefix = CGImageMetadataTagCopyPrefix(tag) as String?,
                let name = CGImageMetadataTagCopyName(tag) as String?,
                prefix == "exif", name.hasPrefix("GPS")
            else { return nil }
            return "\(prefix):\(name)"
        }
    }

    public static func losslessStrip(_ url: URL, kind: ImageKind) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let type = CGImageSourceGetType(source)
        else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else { return nil }

        var options: [CFString: Any] = [
            kCGImageMetadataShouldExcludeGPS: true
        ]
        if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
            let mutable = CGImageMetadataCreateMutableCopy(metadata)
        {
            for path in [
                "exifEX:BodySerialNumber", "exifEX:LensSerialNumber", "exifEX:CameraOwnerName",
                "aux:SerialNumber", "aux:LensSerialNumber", "aux:OwnerName",
            ]
                + Self.gpsTagPaths(in: mutable)
            {
                CGImageMetadataRemoveTagWithPath(mutable, nil, path as CFString)
            }
            options[kCGImageDestinationMetadata] = mutable
            options[kCGImageDestinationMergeMetadata] = false
            options[kCGImageMetadataShouldExcludeXMP] = true
        }
        var error: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &error) else {
            error?.release()
            return nil
        }
        let result = data as Data
        guard ImageCodec.decode(result) != nil,
            let written = CGImageSourceCreateWithData(result as CFData, nil),
            CGImageSourceGetCount(written) == CGImageSourceGetCount(source)
        else { return nil }
        return result
    }
}

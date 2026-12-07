import AppKit
import CoreEngine
import UniformTypeIdentifiers

extension AppState {
    func dragStarted(with types: [UTType]) {
        dragConversionHint = Self.conversionHint(for: types, preference: settings.outputPreference)
    }

    func dragFinished() {
        dragConversionHint = nil
    }

    static func conversionHint(for types: [UTType], preference: OutputPreference) -> LocalizedStringResource? {
        let kinds = types.compactMap(ImageKind.init)
        switch preference {
        case .keepOriginal:
            return nil
        case .webp:
            return kinds.contains(where: { $0.isRaster && $0 != .webp }) ? "Will be saved as WebP" : nil
        case .automatic:
            guard let kind = kinds.first(where: { [.tiff, .bmp, .gif, .avif, .jxl].contains($0) }) else { return nil }
            return kind == .gif ? "GIF will be saved as PNG" : "\(kind.displayName) will be saved as PNG or JPEG"
        }
    }

    func flashUnsupportedDrag() {
        rejectsDrag = true
        NSAccessibility.post(
            element: NSApp as Any, notification: .announcementRequested,
            userInfo: [
                .announcement: String(localized: "File type not supported"),
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            self?.rejectsDrag = false
        }
    }
}

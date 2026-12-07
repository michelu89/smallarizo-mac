import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Storage
import SwiftUI
import Testing

@testable import Smallarizo

@MainActor
enum Fixtures {
    static func defaults() -> UserDefaults {
        let name = "SmallarizoTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    static func makeState(
        defaults: UserDefaults = defaults(), removalDelay: Duration = .seconds(60)
    ) -> AppState {
        let state = AppState(
            settings: AppSettings(defaults: defaults),
            saveOptions: SaveOptions(defaults: defaults),
            historyStore: HistoryStore(
                fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("SmallarizoTests-History-\(UUID().uuidString).json"))
        )
        state.removalDelay = removalDelay
        return state
    }

    static func folder(_ prefix: String = "AppTests") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func photo(in folder: URL, name: String = "photo.jpg", width: Int = 1600, height: Int = 1200, noise: Int = 16) throws -> URL {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let colors = [CGColor(red: 0.9, green: 0.4, blue: 0.2, alpha: 1), CGColor(red: 0.1, green: 0.3, blue: 0.8, alpha: 1)] as CFArray
        context.drawLinearGradient(
            CGGradient(colorsSpace: nil, colors: colors, locations: nil)!, start: .zero, end: CGPoint(x: width, y: height), options: [])
        if let data = context.data {
            let p = data.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * height)
            var seed: UInt32 = 12345
            for i in stride(from: 0, to: context.bytesPerRow * height, by: 4) {
                seed = seed &* 1_103_515_245 &+ 12345
                let n = Int(seed >> 24) % (2 * noise + 1) - noise
                for c in 0..<3 { p[i + c] = UInt8(clamping: Int(p[i + c]) + n) }
            }
        }
        let url = folder.appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 1.0] as CFDictionary)
        CGImageDestinationFinalize(destination)
        return url
    }

    static func screenshotPNG(to url: URL) {
        let context = CGContext(
            data: nil, width: 1440, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1440, height: 900))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 100, y: 100, width: 600, height: 80))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Screenshot"] as [CFString: Any],
        ]
        CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
    }

    static func encryptedPDF(in folder: URL, password: String) throws -> URL {
        let url = folder.appendingPathComponent("locked.pdf")
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        let info: [CFString: Any] = [kCGPDFContextUserPassword: password, kCGPDFContextOwnerPassword: password]
        let context = CGContext(url as CFURL, mediaBox: &box, info as CFDictionary)!
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 20, y: 20, width: 100, height: 100))
        context.endPDFPage()
        context.closePDF()
        return url
    }

    static let timeoutScale: Double = Double(ProcessInfo.processInfo.environment["SMALLARIZO_TEST_TIMEOUT_SCALE"] ?? "") ?? 1

    static func waitUntil(_ timeout: Duration = .seconds(30), _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout * timeoutScale
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    static func renderPNG(_ view: some View, name: String, scheme: ColorScheme, locale: String = "en_US") throws {
        guard ProcessInfo.processInfo.environment["SMALLARIZO_SNAPSHOTS"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Snapshots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let content =
            view
            .padding(12)
            .frame(width: Design.panelWidth)
            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: Design.Radius.panel))
            .padding(16)
            .background(scheme == .dark ? Color.black : Color(white: 0.85))
            .environment(\.colorScheme, scheme)
            .environment(\.isSnapshot, true)
            .environment(\.locale, Locale(identifier: locale))
        let host = NSHostingView(rootView: content)
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: dir.appendingPathComponent("\(name)-\(scheme == .dark ? "dark" : "light").png"))
        window.orderOut(nil)
    }
}

final class BundleToken {}

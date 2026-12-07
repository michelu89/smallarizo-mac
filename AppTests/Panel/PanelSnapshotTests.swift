import AppKit
import CoreEngine
import Foundation
import SwiftUI
import Testing

@testable import Smallarizo

@Suite("Panel snapshots")
@MainActor
struct PanelSnapshotTests {
    private func result(_ name: String, _ before: Int, _ after: Int, source: ImageKind = .heic, output: ImageKind = .jpeg) -> FileItem {
        let id = UUID()
        let result = JobResult(
            jobID: id, sourceURL: URL(fileURLWithPath: "/x/\(name).HEIC"),
            outputURL: URL(fileURLWithPath: "/y/\(name).jpg"), outputKind: output, originalBytes: before, outputBytes: after,
            passThrough: nil, sourceKind: source, sourceLongEdge: 4032, outputLongEdge: 4032
        )
        return FileItem(id: id, sourceURL: result.sourceURL, goal: .auto, state: .finished(result))
    }

    @Test("Drop state and result state render without errors")
    func snapshots() throws {
        for scheme in [ColorScheme.light, .dark] {
            let empty = Fixtures.makeState()
            try Fixtures.renderPNG(PanelContentView().environment(empty), name: "1-drop", scheme: scheme)

            let one = Fixtures.makeState()
            one.showForPreview([result("IMG_4512", 3_400_000, 820_000)])
            try Fixtures.renderPNG(PanelContentView().environment(one), name: "2-result-single", scheme: scheme)

            let many = Fixtures.makeState()
            many.showForPreview(
                [
                    result("IMG_4512", 3_400_000, 820_000), result("Beach holiday", 5_100_000, 1_300_000),
                    result("Screenshot 2026-11-14 at 00.12.03", 2_200_000, 310_000, source: .png, output: .png),
                ], target: 5_000_000)
            try Fixtures.renderPNG(PanelContentView().environment(many), name: "3-result-batch", scheme: scheme)
            many.send(.dropped); many.send(.jobsFinished(hasItems: true)); many.send(.mailPressed(overLimit: true))
            try Fixtures.renderPNG(PanelContentView().environment(many), name: "4-mail-offer", scheme: scheme)

            try Fixtures.renderPNG(MenuPopoverView().environment(one).frame(width: 320), name: "5-menubar", scheme: scheme)

            many.send(.mailOfferDismissed)
            many.requestMerge()
            many.mergeFitsSize = true
            try Fixtures.renderPNG(PanelContentView().environment(many), name: "6-merge-setup", scheme: scheme)
        }
    }

    @Test("Licence screen renders in a real window")
    func licenceWindow() throws {
        guard ProcessInfo.processInfo.environment["SMALLARIZO_SNAPSHOTS"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Snapshots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for scheme in [ColorScheme.light, .dark] {
            let host = NSHostingView(rootView: LicensesView().environment(\.colorScheme, scheme))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 780, height: 540), styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(1.0))
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("7-licenses-\(scheme == .dark ? "dark" : "light").png"))
            window.orderOut(nil)
        }
    }

    @Test("Save settings render in a real window, light and dark")
    func saveSettingsWindow() throws {
        guard ProcessInfo.processInfo.environment["SMALLARIZO_SNAPSHOTS"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Snapshots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let state = Fixtures.makeState()
        for scheme in [ColorScheme.light, .dark] {
            let host = NSHostingView(rootView: SaveSettings().environment(state).frame(width: 520, height: 640))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(1.0))
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("8-save-settings-\(scheme == .dark ? "dark" : "light").png"))
            window.orderOut(nil)
        }
    }

    @Test("General settings render in German and English")
    func generalSettingsLanguages() throws {
        guard ProcessInfo.processInfo.environment["SMALLARIZO_SNAPSHOTS"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Snapshots")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let state = Fixtures.makeState()
        for language in ["de", "en"] {
            let host = NSHostingView(
                rootView: GeneralSettings().environment(state).environment(\.locale, Locale(identifier: language))
                    .frame(width: 520, height: 720))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 720), styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(1.0))
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("9-general-\(language).png"))
            window.orderOut(nil)
        }
    }
}

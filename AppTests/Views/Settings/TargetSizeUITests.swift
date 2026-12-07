import AppKit
import CoreEngine
import Foundation
import SwiftUI
import Testing

@testable import Smallarizo

@Suite("Target size UI")
@MainActor
struct TargetSizeUITests {
    private func text(_ resource: LocalizedStringResource, _ locale: String) -> String {
        var resource = resource
        resource.locale = Locale(identifier: locale)
        return String(localized: resource)
    }

    @Test("Subtitle text follows every selectable size, German and English")
    func subtitleFollowsSelection() {
        let state = Fixtures.makeState()
        state.settings.customTargetMB = 3
        let expected: [(TargetSizeChoice, String, String)] = [
            (.oneMB, "So gut wie möglich bis 1 MB", "As good as possible up to 1 MB"),
            (.twoMB, "So gut wie möglich bis 2 MB", "As good as possible up to 2 MB"),
            (.custom, "So gut wie möglich bis 3 MB", "As good as possible up to 3 MB"),
            (.fiveMB, "So gut wie möglich bis 5 MB", "As good as possible up to 5 MB"),
        ]
        for (choice, german, english) in expected {
            state.settings.targetChoice = choice
            let subtitle = Goal.fitToSizeSubtitle(targetBytes: state.settings.targetBytes)
            #expect(text(subtitle, "de_DE") == german)
            #expect(text(subtitle, "en_US") == english)
        }
        state.settings.targetChoice = .custom
        state.settings.customTargetMB = 0.5
        #expect(text(Goal.fitToSizeSubtitle(targetBytes: state.settings.targetBytes), "de_DE") == "So gut wie möglich bis 500 kB")
        let name = "TargetUI-relaunch-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let first = AppSettings(defaults: defaults)
        first.targetChoice = .fiveMB
        #expect(AppSettings(defaults: defaults).targetBytes == 5_000_000)
    }

    @Test("Rendered tile, picker and hover state (images for review)")
    func renderedImages() throws {
        let state = Fixtures.makeState()
        state.settings.customTargetMB = 3
        for (choice, label) in [(TargetSizeChoice.oneMB, "1"), (.twoMB, "2"), (.custom, "custom3"), (.fiveMB, "5")] {
            state.settings.targetChoice = choice
            for locale in ["de_DE", "en_US"] {
                try Fixtures.renderPNG(
                    GoalTile(goal: .customSize, style: .wide).environment(state), name: "tile-\(label)-\(locale)", scheme: .light,
                    locale: locale)
            }
        }
        for scheme in [ColorScheme.light, .dark] {
            let tag = scheme == .dark ? "dark" : "light"
            try Fixtures.renderPNG(GoalTile(goal: .auto, style: .hero).environment(state), name: "hero-idle-\(tag)", scheme: scheme)
            try Fixtures.renderPNG(
                GoalTile(goal: .auto, style: .hero, previewTargeted: true).environment(state), name: "hero-hover-\(tag)", scheme: scheme
            )
            try Fixtures.renderPNG(
                DropStateView(focus: Namespace().wrappedValue).environment(state), name: "dropstate-\(tag)", scheme: scheme)
        }
    }
}

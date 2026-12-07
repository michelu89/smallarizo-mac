import Foundation
import Testing

@testable import Smallarizo

@Suite("Localization")
@MainActor
struct LocalizationTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let catalogs = [
        "App/Resources/Localizable.xcstrings",
        "App/Resources/AppShortcuts.xcstrings",
        "App/Resources/ServicesMenu.xcstrings",
        "App/Resources/InfoPlist.xcstrings",
        "Packages/SmallarizoKit/Sources/DropKit/Resources/Localizable.xcstrings",
    ]
    static let languageNeutral: Set<String> = ["Smallarizo"]

    @Test("English is the source language and every text has a German translation in every catalog")
    func complete() throws {
        for path in Self.catalogs {
            let data = try Data(contentsOf: Self.root.appendingPathComponent(path))
            let catalog = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(catalog["sourceLanguage"] as? String == "en", "\(path)")
            let strings = try #require(catalog["strings"] as? [String: Any])
            for (key, value) in strings where !Self.languageNeutral.contains(key) {
                let german = ((value as? [String: Any])?["localizations"] as? [String: Any])?["de"] as? [String: Any]
                let text = (german?["stringUnit"] as? [String: Any])?["value"] as? String
                let plural = ((german?["variations"] as? [String: Any])?["plural"] as? [String: Any])?.values.compactMap {
                    (($0 as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
                }
                #expect(!(text ?? "").isEmpty || !(plural ?? []).isEmpty, "missing German for “\(key)” in \(path)")
            }
        }
    }

    @Test("Language choice is stored for the next launch and numbers follow the language")
    func languageChoice() {
        let defaults = Fixtures.defaults()
        let settings = AppSettings(defaults: defaults, domain: "x.unused")
        #expect(settings.appLanguage == .system && !settings.needsRestartForLanguage)
        settings.appLanguage = .de
        #expect(defaults.stringArray(forKey: "AppleLanguages") == ["de"])
        #expect(settings.needsRestartForLanguage)
        settings.appLanguage = .system
        #expect(defaults.stringArray(forKey: "AppleLanguages") != ["de"])
        #expect(!settings.needsRestartForLanguage)
        #expect(AppLanguage.from(["en-US", "de-DE"]) == .en && AppLanguage.from(["de-DE"]) == .de && AppLanguage.from(nil) == .system)
        #expect(Int64(3_100_000).formatted(.byteCount(style: .file).locale(Formatting.locale(for: "de"))).contains(","))
        #expect(Int64(3_100_000).formatted(.byteCount(style: .file).locale(Formatting.locale(for: "en"))).contains("."))
    }
}

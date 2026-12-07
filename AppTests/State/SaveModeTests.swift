import Foundation
import Testing

@testable import Smallarizo

@Suite("Save mode")
@MainActor
struct SaveModeTests {
    @Test("A stored “replace original” setting becomes “next to the original” and is rewritten")
    func migratesReplaceOriginal() {
        let defaults = Fixtures.defaults()
        defaults.set("replaceOriginal", forKey: "saveMode")
        #expect(AppSettings(defaults: defaults).saveMode == .nextToOriginal)
        #expect(defaults.string(forKey: "saveMode") == "nextToOriginal")
    }

    @Test("Unknown or missing values fall back to the default, known ones stay")
    func storedValues() {
        #expect(SaveMode.stored(nil) == .temporaryOnly)
        #expect(SaveMode.stored("nonsense") == .temporaryOnly)
        #expect(SaveMode.stored("toFolder") == .toFolder)
        #expect(SaveMode.allCases == [.temporaryOnly, .nextToOriginal, .toFolder])
    }
}

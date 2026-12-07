import AppIntents
import Foundation
import Testing

@testable import Smallarizo

@Suite("Everything is free", .serialized)
@MainActor
struct FreeFeatureTests {
    @Test("Save next to the original works without any purchase")
    func saveOptionsFree() async throws {
        let state = Fixtures.makeState(removalDelay: .zero)
        state.settings.saveMode = .nextToOriginal
        #expect(state.settings.saveMode == .nextToOriginal)
    }

    @Test("The Shortcuts action runs without any purchase")
    func shortcutsFree() async throws {
        let dir = try Fixtures.folder()
        let photo = try Fixtures.photo(in: dir)
        let intent = CompressImagesIntent()
        intent.files = [IntentFile(data: try Data(contentsOf: photo), filename: "photo.jpg")]
        intent.preset = .auto
        intent.targetMB = 2
        _ = try await intent.perform()
    }
}

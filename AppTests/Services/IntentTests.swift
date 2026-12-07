import CoreEngine
import Testing

@testable import Smallarizo

@Suite("Shortcuts goals")
struct IntentTests {
    @Test("Shortcuts offer exactly the goals of the app")
    func sameGoals() {
        #expect(PresetEntity.allCases.map(\.goal) == Goal.offered)
        #expect(PresetEntity(rawValue: "messenger") == nil)
        #expect(PresetEntity(rawValue: "email5MB") == nil)
    }
}

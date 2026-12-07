import CoreEngine
import Foundation
import Testing

@Suite("Engine router")
struct RouterTests {
    @Test("JPEG always stays JPEG", arguments: Goal.allCases)
    func jpegStaysJPEG(goal: Goal) {
        #expect(EngineRouter.outputKind(for: .jpeg, goal: goal, hasAlpha: false, isPhotoLike: true) == .jpeg)
    }

    @Test("HEIC stays HEIC for auto and smallest")
    func heicStaysForAuto() {
        #expect(EngineRouter.outputKind(for: .heic, goal: .auto, hasAlpha: false, isPhotoLike: true) == .heic)
        #expect(EngineRouter.outputKind(for: .heic, goal: .smallest, hasAlpha: false, isPhotoLike: true) == .heic)
        #expect(EngineRouter.outputKind(for: .heic, goal: .customSize, hasAlpha: false, isPhotoLike: true) == .heic)
    }

    @Test("HEIC becomes JPEG for sharing goals", arguments: [Goal.messenger, .email5MB, .portal2MB])
    func heicBecomesJPEG(goal: Goal) {
        #expect(EngineRouter.outputKind(for: .heic, goal: goal, hasAlpha: false, isPhotoLike: true) == .jpeg)
    }

    @Test("PNG routing", arguments: Goal.allCases)
    func pngRouting(goal: Goal) {
        #expect(EngineRouter.outputKind(for: .png, goal: goal, hasAlpha: false, isPhotoLike: true) == .jpeg)
        #expect(EngineRouter.outputKind(for: .png, goal: goal, hasAlpha: false, isPhotoLike: false) == .png)
        #expect(EngineRouter.outputKind(for: .png, goal: goal, hasAlpha: true, isPhotoLike: true) == .png)
        #expect(EngineRouter.outputKind(for: .png, goal: goal, hasAlpha: true, isPhotoLike: false) == .png)
    }

    @Test("Router picks an engine that supports the kind")
    func engineSelection() {
        let router = EngineRouter(engines: [FakeEngine(kinds: [.png]), FakeEngine(kinds: [.jpeg, .heic])])
        #expect(router.engine(for: .png)?.supports(.png) == true)
        #expect(router.engine(for: .heic)?.supports(.heic) == true)
        #expect(EngineRouter(engines: []).engine(for: .jpeg) == nil)
    }
}

@Suite("Goals and batches")
struct PresetTests {
    @Test func goalParameters() {
        #expect(Goal.email5MB.targetBytes == 5_000_000)
        #expect(Goal.portal2MB.targetBytes == 2_000_000)
        #expect(Goal.auto.targetBytes == nil)
        #expect(Goal.messenger.maxLongEdge == 2560)
        #expect(Goal.auto.convertsToSRGB == false)
        #expect(Goal.messenger.convertsToSRGB)
        #expect(Goal.auto.minimumSSIM == 0.985)
        #expect(!Goal.allCases.map(\.rawValue).contains { $0.localizedCaseInsensitiveContains("whatsapp") })
    }

    @Test("Batch budget is split proportionally to original sizes")
    func budgetSplit() {
        let items = [1_000_000, 3_000_000, 6_000_000].enumerated().map { index, bytes in
            IntakeItem(url: URL(fileURLWithPath: "/tmp/\(index).jpg"), kind: .jpeg, byteCount: bytes, pixelCount: 100)
        }
        let jobs = Job.batch(from: items, goal: .email5MB)
        #expect(jobs.map(\.byteBudget) == [500_000, 1_500_000, 3_000_000])
        #expect(jobs.compactMap(\.byteBudget).reduce(0, +) <= 5_000_000)
        #expect(Job.batch(from: items, goal: .auto).allSatisfy { $0.byteBudget == nil })
    }
}

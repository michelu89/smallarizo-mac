import CoreEngine
import Foundation
import Testing

@Suite("Screenshot watching")
struct ScreenshotWatchTests {
    let start = Date(timeIntervalSince1970: 1_000_000)

    private func candidate(
        _ name: String, at seconds: TimeInterval, image: Bool = true, screenshot: Bool = true
    ) -> ScreenshotWatchPolicy.Candidate {
        .init(url: URL(fileURLWithPath: "/S/\(name)"), created: start.addingTimeInterval(seconds), isImage: image, isScreenshot: screenshot)
    }

    @Test("A new screenshot is offered")
    func newScreenshot() {
        #expect(
            ScreenshotWatchPolicy.shouldOffer(
                candidate("Bildschirmfoto 1.png", at: 10), watchStarted: start, now: start.addingTimeInterval(12), known: [], ownOutputs: []
            ))
    }

    @Test("Old files, known files, own outputs, non-screenshots and non-images are not offered")
    func notOffered() {
        let now = start.addingTimeInterval(12)
        #expect(
            !ScreenshotWatchPolicy.shouldOffer(candidate("old.png", at: -3600), watchStarted: start, now: now, known: [], ownOutputs: []))
        #expect(
            !ScreenshotWatchPolicy.shouldOffer(candidate("a.png", at: 10), watchStarted: start, now: now, known: ["a.png"], ownOutputs: []))
        #expect(
            !ScreenshotWatchPolicy.shouldOffer(candidate("b.png", at: 10), watchStarted: start, now: now, known: [], ownOutputs: ["b.png"]))
        #expect(
            !ScreenshotWatchPolicy.shouldOffer(
                candidate("Image-klein.png", at: 10), watchStarted: start, now: now, known: [], ownOutputs: []))
        #expect(
            !ScreenshotWatchPolicy.shouldOffer(
                candidate("photo.jpg", at: 10, screenshot: false), watchStarted: start, now: now, known: [], ownOutputs: []))
        #expect(
            !ScreenshotWatchPolicy.shouldOffer(
                candidate("notiz.txt", at: 10, image: false), watchStarted: start, now: now, known: [], ownOutputs: []))
        #expect(!ScreenshotWatchPolicy.shouldOffer(candidate(".tmp.png", at: 10), watchStarted: start, now: now, known: [], ownOutputs: []))
        #expect(
            !ScreenshotWatchPolicy.shouldOffer(
                candidate("c.png", at: 10), watchStarted: start, now: start.addingTimeInterval(100), known: [], ownOutputs: []))
    }

    @Test("Own outputs with a counter are not offered; other names with numbers are")
    func ownOutputsWithCounter() {
        let now = start.addingTimeInterval(12)
        for name in ["Shot-small 2.png", "Bildschirmfoto-klein 3.png", "Shot-small.png", "Shot-klein 12.jpg"] {
            #expect(
                !ScreenshotWatchPolicy.shouldOffer(candidate(name, at: 10), watchStarted: start, now: now, known: [], ownOutputs: []))
        }
        for name in ["Screenshot 2.png", "Shot-small x.png", "small 2.png"] {
            #expect(
                ScreenshotWatchPolicy.shouldOffer(candidate(name, at: 10), watchStarted: start, now: now, known: [], ownOutputs: []))
        }
        #expect(OutputName.knownSuffixes == ["-klein", "-small"])
    }

    @Test("A burst of screenshots is released as one batch after a quiet moment")
    func burst() {
        var batcher = BurstBatcher(quietPeriod: 1.5)
        let a = URL(fileURLWithPath: "/S/a.png"), b = URL(fileURLWithPath: "/S/b.png"), c = URL(fileURLWithPath: "/S/c.png")
        batcher.add(a, at: start)
        batcher.add(b, at: start.addingTimeInterval(0.8))
        #expect(batcher.flushIfDue(now: start.addingTimeInterval(1.5)) == nil)
        batcher.add(c, at: start.addingTimeInterval(1.6))
        batcher.add(c, at: start.addingTimeInterval(1.7))
        #expect(batcher.flushIfDue(now: start.addingTimeInterval(3.0)) == nil)
        #expect(batcher.flushIfDue(now: start.addingTimeInterval(3.3)) == [a, b, c])
        #expect(batcher.isEmpty)
        #expect(batcher.flushIfDue(now: start.addingTimeInterval(10)) == nil)
    }
}

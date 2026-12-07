import Foundation
import Testing

@testable import Smallarizo

@Suite("Panel state machine")
struct PanelMachineTests {
    private func machine(_ events: PanelEvent...) -> PanelMachine {
        var m = PanelMachine()
        for e in events { m.handle(e) }
        return m
    }

    @Test("Drag shows the drop zone; ending without a drop restores the previous state")
    func dragWithoutDrop() {
        #expect(machine(.dragBegan).phase == .dropZone)
        #expect(machine(.dragBegan, .dragEndedWithoutDrop).phase == .hidden)
        #expect(machine(.dropped, .jobsFinished(hasItems: true), .dragBegan, .dragEndedWithoutDrop).phase == .results)
        #expect(
            machine(.dropped, .jobsFinished(hasItems: true), .mailPressed(overLimit: true), .dragBegan, .dragEndedWithoutDrop).phase
                == .results)
    }

    @Test("Drop → working → results; repeated drags never leave a stuck state")
    func dropFlow() {
        #expect(machine(.dragBegan, .dropped).phase == .working)
        #expect(machine(.dragBegan, .dropped, .jobsFinished(hasItems: true)).phase == .results)
        #expect(machine(.dragBegan, .dropped, .jobsFinished(hasItems: false)).phase == .dropZone)
        #expect(machine(.dragBegan, .dragBegan, .dragEndedWithoutDrop).phase == .hidden)
        let m = machine(.dropped, .dragBegan, .dragEndedWithoutDrop)
        #expect(m.phase == .working)
        var n = m
        n.handle(.jobsFinished(hasItems: true))
        #expect(n.phase == .results)
        #expect(machine(.dropped, .dragBegan, .jobsFinished(hasItems: true), .dragEndedWithoutDrop).phase == .results)
    }

    @Test("With open results a drag shows “Add more” and keeps the cards")
    func addingMore() {
        let results = machine(.dropped, .jobsFinished(hasItems: true))
        var m = results
        m.handle(.dragBeganWithResults)
        #expect(m.phase == .addingMore)
        m.handle(.dragEndedWithoutDrop)
        #expect(m.phase == .results)
        #expect(machine(.dropped, .jobsFinished(hasItems: true), .dragBeganWithResults, .dropped).phase == .working)
        #expect(
            machine(.dropped, .jobsFinished(hasItems: true), .dragBeganWithResults, .dropped, .jobsFinished(hasItems: true)).phase
                == .results)
        #expect(machine(.dropped, .jobsFinished(hasItems: true), .idleTimeout, .dragBeganWithResults).phase == .addingMore)
        #expect(
            machine(.dropped, .jobsFinished(hasItems: true), .idleTimeout, .dragBeganWithResults, .dragEndedWithoutDrop).phase == .hidden)
        #expect(machine(.dropped, .jobsFinished(hasItems: true), .dragBeganWithResults, .idleTimeout).phase == .addingMore)
        #expect(machine(.dropped, .dragBeganWithResults, .jobsFinished(hasItems: true), .dragEndedWithoutDrop).phase == .results)
    }

    @Test("Chosen files wait for a goal; cancelling hides")
    func goalChoice() {
        #expect(machine(.filesChosen).phase == .choosingGoal)
        #expect(machine(.filesChosen, .goalChosen).phase == .working)
        #expect(machine(.filesChosen, .goalCancelled).phase == .hidden)
    }

    @Test("Cancelling the goal choice returns to what was shown before")
    func goalCancelRestores() {
        #expect(machine(.dropped, .jobsFinished(hasItems: true), .filesChosen, .goalCancelled).phase == .results)
        #expect(machine(.dropped, .filesChosen, .goalCancelled).phase == .working)
        #expect(machine(.dropped, .filesChosen, .jobsFinished(hasItems: true), .goalCancelled).phase == .results)
        #expect(machine(.dropped, .filesChosen, .jobsFinished(hasItems: false), .goalCancelled).phase == .hidden)
        #expect(
            machine(.dropped, .jobsFinished(hasItems: true), .mailPressed(overLimit: true), .filesChosen, .goalCancelled).phase
                == .results)
        #expect(machine(.hotKey(hasItems: false), .filesChosen, .goalCancelled).phase == .hidden)
        #expect(machine(.dropped, .filesChosen, .filesChosen, .goalCancelled).phase == .working)
        #expect(machine(.dropped, .filesChosen, .goalChosen, .jobsFinished(hasItems: true)).phase == .results)
        #expect(machine(.dropped, .filesChosen, .hotKey(hasItems: true), .hotKey(hasItems: true)).beforeGoal == nil)
    }

    @Test("E-mail: offer above the limit, completion and failure paths")
    func mail() {
        let results = machine(.dropped, .jobsFinished(hasItems: true))
        var m = results
        m.handle(.mailPressed(overLimit: false))
        #expect(m.phase == .results)
        m.handle(.mailPressed(overLimit: true))
        #expect(m.phase == .mailOffer)
        m.handle(.mailOfferDismissed)
        #expect(m.phase == .results)
        m.handle(.mailCompleted)
        #expect(m.phase == .hidden)
        #expect(machine(.dropped, .jobsFinished(hasItems: true), .mailPressed(overLimit: true), .goalChosen).phase == .working)
        #expect(machine(.dropped, .jobsFinished(hasItems: true), .mailPressed(overLimit: true), .idleTimeout).phase == .hidden)
    }

    @Test("Close, share, drag-out and removing the last item hide; idle never hides while working")
    func hiding() {
        for event in [PanelEvent.closePressed, .shareCompleted, .dragOutSucceeded, .allItemsRemoved, .mailCompleted] {
            #expect(machine(.dropped, .jobsFinished(hasItems: true), event).phase == .hidden)
        }
        #expect(machine(.dropped, .idleTimeout).phase == .working)
        #expect(machine(.dragBegan, .idleTimeout).phase == .dropZone)
        #expect(machine(.dropped, .jobsFinished(hasItems: true), .idleTimeout).phase == .hidden)
        #expect(machine(.dropped, .closePressed, .jobsFinished(hasItems: true)).phase == .hidden)
    }

    @Test("Shortcut toggles; menu-bar share shows the results")
    func hotKeyAndMenu() {
        #expect(machine(.hotKey(hasItems: false)).phase == .dropZone)
        #expect(machine(.hotKey(hasItems: true)).phase == .results)
        #expect(machine(.hotKey(hasItems: true), .hotKey(hasItems: true)).phase == .hidden)
        #expect(machine(.showResults).phase == .results)
        #expect(machine(.dropped, .showResults).phase == .working)
    }
}

@Suite("Panel state machine – merge")
struct MergePhaseTests {
    private func results() -> PanelMachine {
        var m = PanelMachine()
        m.handle(.dropped)
        m.handle(.jobsFinished(hasItems: true))
        return m
    }

    @Test("Combine into one PDF opens the setup; Cancel returns to the results")
    func openAndCancel() {
        var m = results()
        #expect(m.handle(.mergeRequested) == .mergeSetup)
        #expect(m.handle(.mergeCancelled) == .results)
    }

    @Test("PDF erstellen works like a chosen goal and ends in the results")
    func create() {
        var m = results()
        m.handle(.mergeRequested)
        #expect(m.handle(.goalChosen) == .working)
        #expect(m.handle(.jobsFinished(hasItems: true)) == .results)
    }

    @Test("The setup does not slide away on the idle timer and survives a drag without a drop")
    func stable() {
        var m = results()
        m.handle(.mergeRequested)
        #expect(m.handle(.idleTimeout) == .mergeSetup)
        m.handle(.dragBeganWithResults)
        #expect(m.handle(.dragEndedWithoutDrop) == .mergeSetup)
    }

    @Test("Merge is only reachable from the results")
    func onlyFromResults() {
        var m = PanelMachine()
        #expect(m.handle(.mergeRequested) == .hidden)
        m.handle(.dropped)
        #expect(m.handle(.mergeRequested) == .working)
        #expect(m.handle(.mergeCancelled) == .working)
    }
}

@Suite("Mail routing")
struct MailRouteTests {
    let otherMail = (
        url: URL(fileURLWithPath: "/Applications/Other Mail.app"), bundleID: Optional("com.example.othermail"),
        name: "Other Mail"
    )
    let mail = (url: URL(fileURLWithPath: "/System/Applications/Mail.app"), bundleID: Optional("com.apple.mail"), name: "Mail")

    @Test("Another mail app as default opens the attachments in that app, not Apple Mail")
    func otherMailDefault() {
        #expect(
            MailRoute.decide(defaultMailApp: otherMail, composeAvailable: true) == .openWith(appURL: otherMail.url, name: "Other Mail"))
    }

    @Test("Apple Mail as default uses the compose service when available")
    func appleMail() {
        #expect(MailRoute.decide(defaultMailApp: mail, composeAvailable: true) == .appleMailCompose)
        #expect(MailRoute.decide(defaultMailApp: mail, composeAvailable: false) == .openWith(appURL: mail.url, name: "Mail"))
    }

    @Test("Without any mail program the share menu is the fallback")
    func noMailApp() {
        #expect(MailRoute.decide(defaultMailApp: nil, composeAvailable: false) == .sharePicker)
        #expect(MailRoute.decide(defaultMailApp: nil, composeAvailable: true) == .appleMailCompose)
    }
}

@Suite("Drop hover hysteresis")
struct DropHoverTests {
    @Test("Moving from one tile to the next switches directly, without an empty moment")
    func tileToTile() {
        var hover = DropHover()
        let first = hover.enter(.auto)
        let second = hover.enter(.customSize)
        let cleared = hover.clearIfStill(.auto)
        #expect(first && second && !cleared)
        #expect(hover.current == .customSize)
    }

    @Test("Leaving all tiles clears after the delay; re-entering the same tile keeps it")
    func leaveAndReenter() {
        var hover = DropHover()
        hover.enter(.auto)
        let again = hover.enter(.auto)
        let cleared = hover.clearIfStill(.auto)
        #expect(!again && cleared)
        #expect(hover.current == nil)
        hover.enter(.smallest)
        hover.reset()
        #expect(hover.current == nil)
    }
}

import CoreEngine
import Foundation
import os

enum Log {
    static let panel = Logger(subsystem: "app.smallarizo.mac", category: "panel")
    static let jobs = Logger(subsystem: "app.smallarizo.mac", category: "jobs")
    static let sharing = Logger(subsystem: "app.smallarizo.mac", category: "sharing")
    static let menu = Logger(subsystem: "app.smallarizo.mac", category: "menu")
}

enum PanelPhase: Equatable, Sendable {
    case hidden
    case dropZone
    case choosingGoal
    case working
    case results
    case mailOffer
    case addingMore
    case mergeSetup

    var isVisible: Bool { self != .hidden }
}

enum PanelEvent: Equatable, Sendable {
    case dragBegan
    case dragBeganWithResults
    case dragEndedWithoutDrop
    case dropped
    case filesChosen
    case goalChosen
    case goalCancelled
    case jobsFinished(hasItems: Bool)
    case closePressed
    case allItemsRemoved
    case shareCompleted
    case mailCompleted
    case mailPressed(overLimit: Bool)
    case mailOfferDismissed
    case dragOutSucceeded
    case idleTimeout
    case hotKey(hasItems: Bool)
    case showResults
    case mergeRequested
    case mergeCancelled
}

struct PanelMachine: Equatable, Sendable {
    private(set) var phase: PanelPhase = .hidden
    private(set) var beforeDrag: PanelPhase?
    private(set) var beforeGoal: PanelPhase?
    private(set) var isWorkingInBackground = false

    @discardableResult
    mutating func handle(_ event: PanelEvent) -> PanelPhase {
        let old = phase
        switch event {
        case .dragBegan:
            if phase != .dropZone && phase != .addingMore { beforeDrag = phase }
            if phase == .working { isWorkingInBackground = true }
            phase = .dropZone
        case .dragBeganWithResults:
            if phase != .dropZone && phase != .addingMore { beforeDrag = phase }
            if phase == .working { isWorkingInBackground = true }
            phase = .addingMore
        case .dragEndedWithoutDrop:
            phase = isWorkingInBackground ? .working : (beforeDrag ?? .hidden)
            if phase == .mailOffer { phase = .results }
            beforeDrag = nil
        case .dropped, .goalChosen:
            phase = .working
            beforeDrag = nil
            beforeGoal = nil
            isWorkingInBackground = false
        case .filesChosen:
            if phase != .choosingGoal { beforeGoal = beforeDrag ?? phase }
            if isWorkingInBackground { beforeGoal = .working }
            phase = .choosingGoal
            beforeDrag = nil
            isWorkingInBackground = false
        case .goalCancelled:
            if phase == .choosingGoal {
                phase = beforeGoal == .mailOffer ? .results : (beforeGoal ?? .hidden)
                if phase == .dropZone || phase == .addingMore { phase = .hidden }
            }
            beforeGoal = nil
        case .jobsFinished(let hasItems):
            isWorkingInBackground = false
            let finished: PanelPhase = hasItems ? .results : .dropZone
            if phase == .working {
                phase = finished
            } else if phase == .dropZone || phase == .addingMore, beforeDrag == .working {
                beforeDrag = finished
            } else if phase == .choosingGoal, beforeGoal == .working {
                beforeGoal = hasItems ? .results : .hidden
            }
        case .closePressed, .shareCompleted, .mailCompleted, .dragOutSucceeded, .allItemsRemoved:
            phase = .hidden
            beforeDrag = nil
            beforeGoal = nil
        case .mailPressed(let overLimit):
            if overLimit && (phase == .results || phase == .mailOffer) { phase = .mailOffer }
        case .mailOfferDismissed:
            if phase == .mailOffer { phase = .results }
        case .idleTimeout:
            if phase == .results || phase == .mailOffer || phase == .choosingGoal || (phase == .dropZone && beforeDrag == nil) {
                phase = .hidden
                beforeGoal = nil
            }
        case .hotKey(let hasItems):
            phase = phase.isVisible ? .hidden : (hasItems ? .results : .dropZone)
            beforeDrag = nil
            beforeGoal = nil
        case .showResults:
            if phase != .working { phase = .results }
        case .mergeRequested:
            if phase == .results || phase == .mailOffer { phase = .mergeSetup }
        case .mergeCancelled:
            if phase == .mergeSetup { phase = .results }
        }
        if old != phase {
            let from = String(describing: old), to = String(describing: phase), cause = String(describing: event)
            Log.panel.info("phase \(from, privacy: .public) → \(to, privacy: .public) on \(cause, privacy: .public)")
        }
        return phase
    }
}

struct DropHover: Equatable, Sendable {
    static let exitDelay: Duration = .milliseconds(90)

    private(set) var current: Goal?

    @discardableResult
    mutating func enter(_ goal: Goal) -> Bool {
        defer { current = goal }
        return current != goal
    }

    @discardableResult
    mutating func clearIfStill(_ goal: Goal) -> Bool {
        guard current == goal else { return false }
        current = nil
        return true
    }

    mutating func reset() { current = nil }
}

import CoreEngine
import DropKit
import Foundation
import Observation

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system, de, en
    var id: String { rawValue }

    static func from(_ languages: [String]?) -> AppLanguage {
        guard let first = languages?.first else { return .system }
        return first.hasPrefix("de") ? .de : first.hasPrefix("en") ? .en : .system
    }

    static var running: AppLanguage {
        Bundle.main.preferredLocalizations.first?.hasPrefix("de") == true ? .de : .en
    }
}

@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, domain: String = Bundle.main.bundleIdentifier ?? "app.smallarizo.mac") {
        self.defaults = defaults
        autoShowPanel = defaults.object(forKey: Keys.autoShowPanel) as? Bool ?? true
        mailRecipient = defaults.string(forKey: Keys.mailRecipient) ?? ""
        targetChoice = TargetSizeChoice(rawValue: defaults.string(forKey: Keys.targetChoice) ?? "") ?? .twoMB
        customTargetMB = defaults.object(forKey: Keys.customTargetMB) as? Double ?? 3
        let storedSaveMode = defaults.string(forKey: Keys.saveMode)
        let migratedSaveMode = SaveMode.stored(storedSaveMode)
        if let storedSaveMode, storedSaveMode != migratedSaveMode.rawValue {
            defaults.set(migratedSaveMode.rawValue, forKey: Keys.saveMode)
        }
        saveMode = migratedSaveMode
        hotKey = HotKeyChoice(rawValue: defaults.string(forKey: Keys.hotKey) ?? "") ?? .controlOptionCommandK
        lifetimeSavedBytes = Int64(defaults.integer(forKey: Keys.lifetimeSaved))
        autoScreenshots = defaults.bool(forKey: Keys.autoScreenshots)
        panelPosition = PanelPosition(rawValue: defaults.string(forKey: Keys.panelPosition) ?? "") ?? .right
        showsEdgeHandle = defaults.object(forKey: Keys.showsEdgeHandle) as? Bool ?? true
        screenMode = PanelScreenMode(rawValue: defaults.string(forKey: Keys.screenMode) ?? "") ?? .followMouse
        outputPreference = OutputPreference(rawValue: defaults.string(forKey: Keys.outputPreference) ?? "") ?? .automatic
        appLanguage = AppLanguage.from(defaults.persistentDomain(forName: domain)?[Keys.appleLanguages] as? [String])
        launchLanguage = appLanguage
    }

    enum Keys {
        static let autoShowPanel = "autoShowPanel"
        static let mailRecipient = "mailRecipient"
        static let targetChoice = "targetChoice"
        static let customTargetMB = "customTargetMB"
        static let saveMode = "saveMode"
        static let hotKey = "hotKey"
        static let lifetimeSaved = "lifetimeSavedBytes"
        static let autoScreenshots = "autoScreenshots"
        static let panelPosition = "panelPosition"
        static let showsEdgeHandle = "showsEdgeHandle"
        static let screenMode = "screenMode"
        static let outputPreference = "outputPreference"
        static let appleLanguages = "AppleLanguages"
    }

    var autoShowPanel: Bool { didSet { defaults.set(autoShowPanel, forKey: Keys.autoShowPanel) } }
    var mailRecipient: String { didSet { defaults.set(mailRecipient, forKey: Keys.mailRecipient) } }
    var targetChoice: TargetSizeChoice { didSet { defaults.set(targetChoice.rawValue, forKey: Keys.targetChoice) } }
    var customTargetMB: Double { didSet { defaults.set(customTargetMB, forKey: Keys.customTargetMB) } }
    var saveMode: SaveMode { didSet { defaults.set(saveMode.rawValue, forKey: Keys.saveMode) } }
    var hotKey: HotKeyChoice { didSet { defaults.set(hotKey.rawValue, forKey: Keys.hotKey) } }
    private(set) var lifetimeSavedBytes: Int64
    var autoScreenshots: Bool { didSet { defaults.set(autoScreenshots, forKey: Keys.autoScreenshots) } }
    var panelPosition: PanelPosition { didSet { defaults.set(panelPosition.rawValue, forKey: Keys.panelPosition) } }
    var showsEdgeHandle: Bool { didSet { defaults.set(showsEdgeHandle, forKey: Keys.showsEdgeHandle) } }
    var screenMode: PanelScreenMode { didSet { defaults.set(screenMode.rawValue, forKey: Keys.screenMode) } }
    var outputPreference: OutputPreference { didSet { defaults.set(outputPreference.rawValue, forKey: Keys.outputPreference) } }
    var appLanguage: AppLanguage {
        didSet {
            if appLanguage == .system {
                defaults.removeObject(forKey: Keys.appleLanguages)
            } else {
                defaults.set([appLanguage.rawValue], forKey: Keys.appleLanguages)
            }
        }
    }

    @ObservationIgnored private var launchLanguage: AppLanguage = .system

    var needsRestartForLanguage: Bool { appLanguage != launchLanguage }

    var targetBytes: Int { targetChoice.bytes(customMB: customTargetMB) }

    var trimmedRecipient: String? {
        let value = mailRecipient.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    func addSavings(_ bytes: Int) {
        guard bytes != 0 else { return }
        lifetimeSavedBytes = max(0, lifetimeSavedBytes + Int64(bytes))
        defaults.set(Int(lifetimeSavedBytes), forKey: Keys.lifetimeSaved)
    }
}

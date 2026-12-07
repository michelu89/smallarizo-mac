import AppKit
import Carbon.HIToolbox

enum HotKeyChoice: String, CaseIterable, Identifiable {
    case off
    case controlOptionCommandK
    case controlOptionSpace
    case optionCommandS

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: String(localized: "Off")
        case .controlOptionCommandK: "⌃⌥⌘K"
        case .controlOptionSpace: String(localized: "⌃⌥ Space")
        case .optionCommandS: "⌥⌘S"
        }
    }

    var keyCode: UInt32? {
        switch self {
        case .off: nil
        case .controlOptionCommandK: UInt32(kVK_ANSI_K)
        case .controlOptionSpace: UInt32(kVK_Space)
        case .optionCommandS: UInt32(kVK_ANSI_S)
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .off: 0
        case .controlOptionCommandK: UInt32(controlKey | optionKey | cmdKey)
        case .controlOptionSpace: UInt32(controlKey | optionKey)
        case .optionCommandS: UInt32(optionKey | cmdKey)
        }
    }
}

@MainActor
final class GlobalHotKey {
    var onPress: (() -> Void)?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    func register(_ choice: HotKeyChoice) {
        unregister()
        guard let keyCode = choice.keyCode else { return }
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x534D_4C5A), id: 1)
        let status = RegisterEventHotKey(keyCode, choice.carbonModifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr {
            Log.panel.error("hot key \(choice.rawValue, privacy: .public) not registered: \(status)")
            hotKeyRef = nil
        } else {
            Log.panel.info("hot key \(choice.rawValue, privacy: .public) registered")
        }
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                let manager = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated { manager.onPress?() }
                return noErr
            }, 1, &spec, context, &handlerRef)
    }
}

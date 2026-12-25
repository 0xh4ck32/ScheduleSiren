import AppKit
import Carbon.HIToolbox
import MeetingAlarmCore
import ServiceManagement

extension MacPresence {
    /// Read at the moment an alarm is due. Needs no permission.
    static var current: MacPresence {
        if MacEnvironment.countsAsAway { return MacPresence(isLocked: true, isDisplayAsleep: false, idle: 0) }
        if MacEnvironment.countsAsInUse { return MacPresence(isLocked: false, isDisplayAsleep: false, idle: 0) }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
        // ~0 stands for any kind of keyboard or pointer event.
        let anyInput = CGEventType(rawValue: ~0)!
        return MacPresence(
            // Another user may be in front (fast user switching).
            isLocked: session["CGSSessionScreenIsLocked"] as? Bool ?? false
                || !(session[kCGSessionOnConsoleKey as String] as? Bool ?? true),
            isDisplayAsleep: NSScreen.screens.allSatisfy { CGDisplayIsAsleep($0.displayID) != 0 },
            idle: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput))
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
    }
}

/// Opening the app at login (MR-09).
@MainActor
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    /// False when macOS refused, or wants the user to allow it first.
    static func set(_ isOn: Bool) -> Bool {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            AlarmLog.app.error("login item change failed: \(error.localizedDescription, privacy: .public)")
        }
        if isOn, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        return self.isOn == isOn
    }
}

/// One keyboard shortcut that works in every app. This system call needs no
/// permission, unlike watching the keyboard.
@MainActor
final class HotKey {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let hotKey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action() } // Carbon calls on the main thread
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// False when another app already has the shortcut.
    @discardableResult
    func set(_ shortcut: KeyShortcut?) -> Bool {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        guard let shortcut else { return true }
        let id = EventHotKeyID(signature: OSType(0x4D414C4D), id: 1) // "MALM"
        return RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &reference) == noErr
    }
}

import Foundation
import MeetingAlarmCore

/// Which displays the alert covers (MR-06).
enum AlertDisplays: String, CaseIterable {
    case all, current
}

/// A global keyboard shortcut. The label is what the key types, for display.
struct KeyShortcut: Codable, Hashable {
    var keyCode: UInt32
    /// Carbon modifier flags, as the system's hot key call wants them.
    var modifiers: UInt32
    var key: String

    /// Control-Option-Command-J.
    static let standard = KeyShortcut(keyCode: 38, modifiers: 0x1000 | 0x0800 | 0x0100, key: "J")

    var text: String {
        [(0x1000, "⌃"), (0x0800, "⌥"), (0x0200, "⇧"), (0x0100, "⌘")]
            .filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }
}

/// Settings only the Mac has, beside the ones it shares with the iPhone app.
/// Each device keeps its own (PR-01, PR-04).
extension SettingsStore {
    /// The iPhone rings for the same meetings and neither device can tell
    /// what the other does, so the user can leave alerts to the iPhone.
    var alertsOnMac: Bool {
        get { defaults.object(forKey: "mac.alertsOnMac.v1") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "mac.alertsOnMac.v1") }
    }

    var menuBarStyle: MenuBarText.Style {
        get { defaults.string(forKey: "mac.menuBarStyle.v1").flatMap(MenuBarText.Style.init) ?? .title }
        set { defaults.set(newValue.rawValue, forKey: "mac.menuBarStyle.v1") }
    }

    var alertDisplays: AlertDisplays {
        get { defaults.string(forKey: "mac.alertDisplays.v1").flatMap(AlertDisplays.init) ?? .all }
        set { defaults.set(newValue.rawValue, forKey: "mac.alertDisplays.v1") }
    }

    /// nil = no shortcut.
    var joinShortcut: KeyShortcut? {
        get {
            guard let data = defaults.data(forKey: "mac.joinShortcut.v1") else { return .standard }
            return try? JSONDecoder().decode(KeyShortcut?.self, from: data)
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "mac.joinShortcut.v1") }
    }

    /// Alerts left out because nobody was at the Mac, for a day and a half.
    var skippedAlerts: [SkippedAlert] {
        get { defaults.data(forKey: "mac.skippedAlerts.v2").flatMap { try? JSONDecoder().decode([SkippedAlert].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "mac.skippedAlerts.v2") }
    }

    /// When the person closed each of the two notices about them. Apart, so
    /// that closing the harmless one never hides "Nothing rang".
    var closedMissedAlerts: Date? {
        get { defaults.object(forKey: "mac.closedMissedAlerts.v1") as? Date }
        set { defaults.set(newValue, forKey: "mac.closedMissedAlerts.v1") }
    }
    var closedSilentAlerts: Date? {
        get { defaults.object(forKey: "mac.closedSilentAlerts.v1") as? Date }
        set { defaults.set(newValue, forKey: "mac.closedSilentAlerts.v1") }
    }
}

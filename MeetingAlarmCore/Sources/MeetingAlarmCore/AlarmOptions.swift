import Foundation

/// User choices for how alarms behave, applied to every alarm (FR-19).
public struct AlarmOptions: Sendable, Hashable {
    public let snoozeMinutes: Int
    /// Opaque key; the app maps it to a bundled sound.
    public let soundID: String
    /// AlarmKit offers one button beside Stop. For meetings with a join
    /// link the user can have it join instead of snooze.
    public let prefersJoinButton: Bool

    public init(snoozeMinutes: Int, soundID: String, prefersJoinButton: Bool) {
        self.snoozeMinutes = snoozeMinutes
        self.soundID = soundID
        self.prefersJoinButton = prefersJoinButton
    }
}

/// How one alarm presents itself; the AlarmKit adapter only renders this.
public struct AlarmPresentationSpec: Sendable, Hashable {
    public enum SecondaryAction: Sendable, Hashable {
        case snooze(minutes: Int)
        case join
    }

    public let secondary: SecondaryAction
    public let soundID: String
    /// Whether any member has a join link. The link itself is never stored
    /// with the alarm; it is read from the calendar when the user taps Join.
    public let canJoin: Bool
    /// Title for the snooze countdown, which stays on the Lock Screen
    /// (generic when the user hides titles, PR-04).
    public let lockScreenTitle: String

    /// Everything here that AlarmKit fixes at schedule time. Part of the
    /// alarm identity, so changing a setting replaces the affected alarms.
    let fingerprint: String

    public init(options: AlarmOptions, presentedTitle: String, canJoin: Bool, showsTitles: Bool) {
        secondary = options.prefersJoinButton && canJoin ? .join : .snooze(minutes: options.snoozeMinutes)
        soundID = options.soundID
        self.canJoin = canJoin
        lockScreenTitle = showsTitles ? presentedTitle : AlarmTitleComposer.genericTitle
        let action = switch secondary {
        case .snooze(let minutes): "snooze\(minutes)+intent" // replaces alarms set before Snooze told the app
        case .join: "join"
        }
        // "answers" replaces alarms set before Stop told the app.
        // "hidden" replaces alarms set when a single meeting still showed its title.
        fingerprint = "\(action)|answers|link=\(canJoin)|titles=\(showsTitles ? "true" : "hidden")|\(options.soundID)"
    }
}

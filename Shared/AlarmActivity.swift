import AlarmKit
import AppIntents
import Foundation

/// Metadata attached to every alarm. Compiled into the app (which schedules)
/// and the widget extension (which draws the snooze countdown), so both see
/// the same type. Opaque IDs only: never titles or links (PR-04/PR-05).
struct MeetingAlarmMetadata: AlarmMetadata {
    let memberIDs: [String]
    var canJoin = false
}

/// What the alarm buttons do. `LiveActivityIntent`s always run in the app's
/// process, which installs these at launch; the extension leaves them empty.
@MainActor
enum AlarmIntentHandlers {
    static var join: (([String]) async -> Void)?
    static var stopped: ((String) async -> Void)?
    static var snoozed: ((_ alarmID: String, _ minutes: Int) async -> Void)?
}

/// Runs beside the system's own snooze countdown, so the app can tell the
/// widgets and the Watch. It must not touch the alarm.
struct SnoozeAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Snooze Alarm"
    static let isDiscoverable = false

    @Parameter(title: "Alarm") var alarmID: String
    @Parameter(title: "Minutes") var minutes: Int

    init() {}
    init(alarmID: UUID, minutes: Int) {
        self.alarmID = alarmID.uuidString
        self.minutes = minutes
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        await AlarmIntentHandlers.snoozed?(alarmID, minutes)
        return .result()
    }
}

/// Runs beside the system's own Stop, so the app can tell the other devices.
/// iOS leaves it out when an alarm is swiped away. It must not touch the alarm.
struct AlarmStoppedIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Alarm Stopped"
    static let isDiscoverable = false

    @Parameter(title: "Alarm") var alarmID: String

    init() {}
    init(alarmID: UUID) { self.alarmID = alarmID.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        await AlarmIntentHandlers.stopped?(alarmID)
        return .result()
    }
}

/// Stops the alarm and opens the meeting link through the app. The link is
/// looked up in the calendar when tapped, so it is never stored.
struct JoinMeetingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Join Meeting"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @Parameter(title: "Alarm") var alarmID: String
    @Parameter(title: "Meetings") var memberIDs: [String]

    init() {}
    init(alarmID: UUID, memberIDs: [String]) {
        self.alarmID = alarmID.uuidString
        self.memberIDs = memberIDs
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { try? AlarmManager.shared.stop(id: id) }
        await AlarmIntentHandlers.stopped?(alarmID)
        await AlarmIntentHandlers.join?(memberIDs)
        return .result()
    }
}

/// Ends a snoozed alarm from its Lock Screen countdown.
struct StopAlarmIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Alarm"
    static let isDiscoverable = false

    @Parameter(title: "Alarm") var alarmID: String

    init() {}
    init(alarmID: UUID) { self.alarmID = alarmID.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: alarmID) { try AlarmManager.shared.stop(id: id) }
        await AlarmIntentHandlers.stopped?(alarmID)
        return .result()
    }
}

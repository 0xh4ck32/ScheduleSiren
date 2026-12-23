import AppIntents
import Foundation
import MeetingAlarmCore

/// Shortcuts and Siri actions (MR-07). They run in the app, which lives in
/// the menu bar.
enum ShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case setupNeeded, nothingToJoin
    case failed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .setupNeeded: "Open Schedule Siren to finish setting it up."
        case .nothingToJoin: "No meeting with a video link is left today."
        case .failed(let reason): "\(reason)"
        }
    }
}

@MainActor
private func check() async throws -> ReconciliationOutcome {
    let app = MacCoordinator.shared
    guard !app.needsSetup else { throw ShortcutError.setupNeeded }
    await app.check()
    guard let outcome = app.outcome else { throw ShortcutError.setupNeeded }
    if outcome.lastReconciliationAt == nil, let reason = outcome.failures.first { throw ShortcutError.failed(reason) }
    return outcome
}

struct NextMeetingIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Meeting"
    static let description = IntentDescription("Tells you when your next meeting starts.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Date?> & ProvidesDialog {
        let lines = try await check().lines
        guard let next = NextMeeting.next(in: lines, now: Date()) else {
            return .result(value: nil, dialog: "You have no meetings in the next 7 days.")
        }
        let text = NextMeeting.describe(next, showsTitle: MacCoordinator.shared.settings.snapshotShowsTitles, now: Date())
        return .result(value: next.startDate, dialog: "\(text)")
    }
}

struct JoinNextMeetingIntent: AppIntent {
    static let title: LocalizedStringResource = "Join Next Meeting"
    static let description = IntentDescription("Opens the video call of the meeting nearest to now.")

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try await check()
        guard MacCoordinator.shared.joinNext() else { throw ShortcutError.nothingToJoin }
        return .result()
    }
}

struct PauseAlertsIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Alarms Until"
    static let description = IntentDescription("Pauses meeting alerts on this Mac until a time you choose, or until you resume them.")

    @Parameter(title: "Until", description: "Leave empty to pause until you resume.")
    var until: Date?

    static var parameterSummary: some ParameterSummary { Summary("Pause alarms until \(\.$until)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = MacCoordinator.shared
        guard !app.needsSetup else { throw ShortcutError.setupNeeded }
        if let until, until <= Date() { throw $until.needsValueError("Until when should alarms be paused?") }
        await app.setPaused(true, until: until)
        if let reason = app.outcome?.failures.first { throw ShortcutError.failed(reason) }
        guard let until else { return .result(dialog: "Alerts on this Mac are paused until you resume them.") }
        return .result(dialog: "Alerts on this Mac are paused until \(MacNotices.moment(until)).")
    }
}

struct ResumeAlertsIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Alarms"
    static let description = IntentDescription("Turns meeting alerts on this Mac back on.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = MacCoordinator.shared
        guard !app.needsSetup else { throw ShortcutError.setupNeeded }
        await app.setPaused(false)
        if let reason = app.outcome?.failures.first { throw ShortcutError.failed(reason) }
        return .result(dialog: "Alerts on this Mac are on again.")
    }
}

struct MacShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NextMeetingIntent(), phrases: ["When is my next meeting in \(.applicationName)", "Next meeting in \(.applicationName)"],
            shortTitle: "Next Meeting", systemImageName: "calendar")
        AppShortcut(
            intent: JoinNextMeetingIntent(), phrases: ["Join my next meeting in \(.applicationName)", "Join next meeting in \(.applicationName)"],
            shortTitle: "Join Next Meeting", systemImageName: "video")
        AppShortcut(
            intent: PauseAlertsIntent(), phrases: ["Pause \(.applicationName)", "Pause alarms in \(.applicationName)"],
            shortTitle: "Pause Alarms", systemImageName: "pause.circle")
        AppShortcut(
            intent: ResumeAlertsIntent(), phrases: ["Resume \(.applicationName)", "Resume alarms in \(.applicationName)"],
            shortTitle: "Resume Alarms", systemImageName: "play.circle")
    }
}

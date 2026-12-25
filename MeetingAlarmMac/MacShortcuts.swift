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

struct SyncAlarmsIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Alarms Now"
    static let description = IntentDescription("Checks your calendar and updates your meeting alerts on this Mac.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let outcome = try await check()
        let app = MacCoordinator.shared
        let count = outcome.verifiedAlarmCount
        var text = count == 1 ? "1 alert is set." : "\(count) alerts are set."
        if !app.settings.alertsOnMac { text += " Alerts are off on this Mac." } else if app.isPaused { text += " Alerts are paused." }
        if outcome.unscheduledCount > 0 || !outcome.failures.isEmpty { text += " Some alerts need attention in the app." }
        return .result(value: count, dialog: "\(text)")
    }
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
    static let title: LocalizedStringResource = "Pause Alarms"
    static let description = IntentDescription("Pauses meeting alerts on this Mac for a while, or until you resume them.")

    @Parameter(title: "Duration", description: "Leave empty to pause until you resume.", defaultUnit: .minutes,
               supportsNegativeNumbers: false)
    var duration: Measurement<UnitDuration>?

    @Parameter(title: "Until", description: "An exact end, instead of a duration.")
    var until: Date?

    static var parameterSummary: some ParameterSummary { Summary("Pause alarms for \(\.$duration) or until \(\.$until)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = MacCoordinator.shared
        guard !app.needsSetup else { throw ShortcutError.setupNeeded }
        let end: Date?
        do { end = try PauseEnd.end(after: duration?.converted(to: .seconds).value, at: until) } catch {
            throw $duration.needsValueError("How long should alarms be paused?")
        }
        await app.setPaused(true, until: end)
        if let reason = app.outcome?.failures.first { throw ShortcutError.failed(reason) }
        guard let end else { return .result(dialog: "Alerts on this Mac are paused until you resume them.") }
        return .result(dialog: "Alerts on this Mac are paused until \(PauseEnd.text(end)).")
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
            intent: SyncAlarmsIntent(), phrases: ["Sync \(.applicationName)", "Sync alarms in \(.applicationName)"],
            shortTitle: "Sync Alarms", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(
            intent: PauseAlertsIntent(), phrases: ["Pause \(.applicationName)", "Pause alarms in \(.applicationName)"],
            shortTitle: "Pause Alarms", systemImageName: "pause.circle")
        AppShortcut(
            intent: ResumeAlertsIntent(), phrases: ["Resume \(.applicationName)", "Resume alarms in \(.applicationName)"],
            shortTitle: "Resume Alarms", systemImageName: "play.circle")
    }
}

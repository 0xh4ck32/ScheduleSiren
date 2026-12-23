import AppIntents
import Foundation
import MeetingAlarmCore

/// Shortcuts and Siri actions. They run in the app's process and go through
/// the same serialized coordinator as the UI.
enum ShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case setupNeeded
    case failed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .setupNeeded: "Open Schedule Siren to finish setting it up."
        case .failed(let reason): "\(reason)"
        }
    }
}

@MainActor
private func sync() async throws -> ReconciliationOutcome {
    let app = AppCoordinator.shared
    guard !app.needsOnboarding else { throw ShortcutError.setupNeeded }
    await app.reconcile(.shortcut)
    guard let outcome = app.outcome else { throw ShortcutError.setupNeeded }
    if outcome.lastReconciliationAt == nil, let reason = outcome.failures.first { throw ShortcutError.failed(reason) }
    return outcome
}

struct SyncAlarmsIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Alarms Now"
    static let description = IntentDescription("Checks your calendar and updates your meeting alarms.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let outcome = try await sync()
        let count = outcome.verifiedAlarmCount
        var text = count == 1 ? "1 alarm is set." : "\(count) alarms are set."
        if AppCoordinator.shared.isPaused { text += " Alarms are paused." }
        if outcome.unscheduledCount > 0 || !outcome.failures.isEmpty { text += " Some alarms need attention in the app." }
        return .result(value: count, dialog: "\(text)")
    }
}

struct PauseAlarmsIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Alarms"
    static let description = IntentDescription("Pauses meeting alarms for a while, or until you resume them.")

    @Parameter(title: "Duration", description: "Leave empty to pause until you resume.", defaultUnit: .minutes,
               supportsNegativeNumbers: false)
    var duration: Measurement<UnitDuration>?

    static var parameterSummary: some ParameterSummary {
        Summary("Pause alarms for \(\.$duration)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !AppCoordinator.shared.needsOnboarding else { throw ShortcutError.setupNeeded }
        let seconds = duration?.converted(to: .seconds).value
        if let seconds, seconds <= 0 { throw $duration.needsValueError("How long should alarms be paused?") }
        let until = seconds.map { Date().addingTimeInterval($0) }
        await AppCoordinator.shared.setPaused(true, until: until)
        // Never claim silence that AlarmKit didn't confirm.
        if let reason = AppCoordinator.shared.outcome?.failures.first { throw ShortcutError.failed(reason) }
        guard let until else { return .result(dialog: "Meeting alarms are paused until you resume them.") }
        return .result(dialog: "Meeting alarms are paused until \(until.formatted(.dateTime.weekday().hour().minute())).")
    }
}

struct ResumeAlarmsIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Alarms"
    static let description = IntentDescription("Turns meeting alarms back on.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !AppCoordinator.shared.needsOnboarding else { throw ShortcutError.setupNeeded }
        await AppCoordinator.shared.setPaused(false)
        let outcome = AppCoordinator.shared.outcome
        if let reason = outcome?.failures.first { throw ShortcutError.failed(reason) }
        let count = outcome?.verifiedAlarmCount ?? 0
        return .result(dialog: count == 1 ? "Resumed. 1 alarm is set." : "Resumed. \(count) alarms are set.")
    }
}

struct NextMeetingIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Meeting"
    static let description = IntentDescription("Tells you when your next meeting starts.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Date?> & ProvidesDialog {
        let lines = try await sync().lines
        guard let next = NextMeeting.next(in: lines, now: Date()) else {
            return .result(value: nil, dialog: "You have no meetings in the next 7 days.")
        }
        let text = NextMeeting.describe(next, showsTitle: AppCoordinator.shared.settings.snapshotShowsTitles, now: Date())
        return .result(value: next.startDate, dialog: "\(text)")
    }
}

struct MeetingAlarmShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NextMeetingIntent(),
            phrases: ["When is my next meeting in \(.applicationName)", "Next meeting in \(.applicationName)"],
            shortTitle: "Next Meeting", systemImageName: "calendar")
        AppShortcut(
            intent: SyncAlarmsIntent(),
            phrases: ["Sync \(.applicationName)", "Sync alarms in \(.applicationName)"],
            shortTitle: "Sync Alarms", systemImageName: "arrow.triangle.2.circlepath")
        AppShortcut(
            intent: PauseAlarmsIntent(),
            phrases: ["Pause \(.applicationName)", "Pause alarms in \(.applicationName)"],
            shortTitle: "Pause Alarms", systemImageName: "pause.circle")
        AppShortcut(
            intent: ResumeAlarmsIntent(),
            phrases: ["Resume \(.applicationName)", "Resume alarms in \(.applicationName)"],
            shortTitle: "Resume Alarms", systemImageName: "play.circle")
    }
}

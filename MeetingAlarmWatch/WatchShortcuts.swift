import AppIntents
import Foundation
import MeetingAlarmCore

/// Shortcuts and Siri on the Watch. The iPhone does the work and confirms it.
/// "Join Next Meeting" is missing: watchOS can't open a video call.
enum ShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case setupNeeded, noAnswer, failed

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .setupNeeded: "Open Schedule Siren on your iPhone to finish setting it up."
        case .noAnswer: "Your iPhone didn't answer. Bring it closer and try again."
        case .failed: "Something went wrong on your iPhone. Open Schedule Siren there to check your alarms."
        }
    }
}

@MainActor
private func ask(_ request: WatchRequest) async throws -> WatchState {
    guard let reply = try? await WatchModel.shared.ask(request) else { throw ShortcutError.noAnswer }
    guard !reply.state.needsSetup else { throw ShortcutError.setupNeeded }
    // Never claim what the iPhone didn't confirm.
    guard reply.result != .failed else { throw ShortcutError.failed }
    return reply.state
}

struct NextMeetingIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Meeting"
    static let description = IntentDescription("Tells you when your next meeting starts.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Date?> & ProvidesDialog {
        await WatchModel.shared.refresh()
        guard let state = WatchModel.shared.state else { throw ShortcutError.noAnswer }
        guard !state.needsSetup, let snapshot = state.snapshot else { throw ShortcutError.setupNeeded }
        let now = Date()
        guard let next = snapshot.meetings.filter({ $0.meetingStart > now }).min(by: { $0.meetingStart < $1.meetingStart }) else {
            return .result(value: nil, dialog: "You have no meetings in the next 7 days.")
        }
        let old = snapshot.isStale(referenceNow: now, maxAge: WidgetContent.staleAfter)
            ? " Your iPhone hasn't sent an update recently, so this may have changed." : ""
        return .result(value: next.meetingStart, dialog: "\(spokenStart(title: next.title, start: next.meetingStart, now: now) + old)")
    }
}

struct SyncAlarmsIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Alarms Now"
    static let description = IntentDescription("Checks your calendar and updates your meeting alarms on your iPhone.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let state = try await ask(.refresh)
        let count = state.snapshot?.verifiedAlarmCount ?? 0
        var text = count == 1 ? "1 alarm is set." : "\(count) alarms are set."
        switch WidgetContent(state: state, now: Date())?.notice {
        case .offOnPhone: text += " Alarms are off on your iPhone."
        case .paused: text += " Alarms are paused."
        case .needsAttention: text += " Some alarms need attention in the app."
        case .stale, nil: break
        }
        return .result(value: count, dialog: "\(text)")
    }
}

struct PauseAlarmsIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause Alarms"
    static let description = IntentDescription("Pauses meeting alarms for a while, or until you resume them.")

    @Parameter(title: "Duration", description: "Leave empty to pause until you resume.", defaultUnit: .minutes,
               supportsNegativeNumbers: false)
    var duration: Measurement<UnitDuration>?

    @Parameter(title: "Until", description: "An exact end, instead of a duration.")
    var until: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Pause alarms for \(\.$duration) or until \(\.$until)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let end: Date?
        do { end = try PauseEnd.end(after: duration?.converted(to: .seconds).value, at: until) } catch {
            throw $duration.needsValueError("How long should alarms be paused?")
        }
        _ = try await ask(.pause(until: end))
        guard let end else { return .result(dialog: "Meeting alarms are paused until you resume them.") }
        return .result(dialog: "Meeting alarms are paused until \(PauseEnd.text(end)).")
    }
}

struct ResumeAlarmsIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Alarms"
    static let description = IntentDescription("Turns meeting alarms back on.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let count = try await ask(.resume).snapshot?.verifiedAlarmCount ?? 0
        return .result(dialog: count == 1 ? "Resumed. 1 alarm is set." : "Resumed. \(count) alarms are set.")
    }
}

struct WatchShortcuts: AppShortcutsProvider {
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

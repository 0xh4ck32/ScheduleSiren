import Foundation
import MeetingAlarmCore
import SwiftUI
import WidgetKit

/// One render moment. `content` is nil when there is nothing to trust yet:
/// no snapshot, or one this version can't read.
struct MeetingEntry: TimelineEntry {
    let date: Date
    let content: WidgetContent?
}

/// Shared by all widgets. Read-only: the app is the only scheduler and the
/// only writer of the snapshot (widget-design §5.3, §9). Never logs content.
struct MeetingProvider: TimelineProvider {
    func placeholder(in context: Context) -> MeetingEntry { .example }

    func getSnapshot(in context: Context, completion: @escaping (MeetingEntry) -> Void) {
        completion(context.isPreview ? .example : entry(Self.read(), at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MeetingEntry>) -> Void) {
        let data = Self.read()
        #if os(watchOS)
        let snapshot = data?.snapshot
        #else
        let snapshot = data
        #endif
        let entries = WidgetContent.timelineDates(snapshot: snapshot, now: .now).map { entry(data, at: $0) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    private static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MeetingAlarmShared.appGroupID)
    }

    #if os(watchOS)
    // The Watch shows what the iPhone last sent (PRD §13.1).
    private func entry(_ state: WatchState?, at date: Date) -> MeetingEntry {
        MeetingEntry(date: date, content: state.flatMap { WidgetContent(state: $0, now: date) })
    }

    private static func read() -> WatchState? {
        container.flatMap { WatchStateStore(directoryURL: $0).read() }
    }
    #else
    private func entry(_ snapshot: SyncSnapshot?, at date: Date) -> MeetingEntry {
        MeetingEntry(date: date, content: snapshot.map { WidgetContent(snapshot: $0, now: date) })
    }

    private static func read() -> SyncSnapshot? {
        container.flatMap { SnapshotStore(directoryURL: $0).read() }
    }
    #endif
}

extension MeetingEntry {
    /// Fictional meetings for the widget gallery (PRD §5).
    static var example: MeetingEntry {
        let now = Date()
        func meeting(_ title: String, _ minutes: Double) -> SnapshotMeeting {
            let start = now.addingTimeInterval(minutes * 60)
            return SnapshotMeeting(id: title, title: title, meetingStart: start, alarmDate: start, alarmVerified: true, isFallbackToStart: false)
        }
        let snapshot = SyncSnapshot(
            version: SyncSnapshot.currentVersion, generatedAt: now,
            meetings: [meeting("Design Sync", 25), meeting("1:1 with Alex", 90), meeting("Roadmap Review", 180)],
            verifiedAlarmCount: 3, unscheduledCount: 0, coverageEnd: nil,
            lastCalendarReadAt: now, lastReconciliationAt: now, health: .healthy)
        // A wide calendar day, so the example is never empty near midnight.
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(secondsFromGMT: Self.offsetPuttingNoonNear(now)) ?? calendar.timeZone
        return MeetingEntry(date: now, content: WidgetContent(snapshot: snapshot, now: now, calendar: calendar))
    }

    private static func offsetPuttingNoonNear(_ date: Date) -> Int {
        let hour = Int(date.timeIntervalSince1970 / 3600) % 24
        return (12 - hour) * 3600
    }
}

// MARK: - Wording shared by every widget

extension WidgetContent.Alarm {
    var symbol: String {
        switch self {
        case .verified: "bell.fill"
        case .snoozed: "zzz"
        case .passed: "bell"
        case .off: "bell.slash"
        case .paused: "pause.circle"
        case .missing: "exclamationmark.triangle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    var isVerified: Bool { if case .verified = self { true } else { false } }
}

extension WidgetContent.Notice {
    /// Where there is only room for the state, not for how long.
    var silence: String? {
        switch self {
        case .paused: "Alarms paused"
        case .offOnPhone: "Alarms off"
        case .needsAttention, .stale: nil
        }
    }

    var symbol: String {
        switch self {
        case .paused: "pause.circle.fill"
        case .offOnPhone: "bell.slash.fill"
        case .needsAttention: "exclamationmark.triangle.fill"
        case .stale: "clock.badge.exclamationmark"
        }
    }

    var text: String {
        switch self {
        case .paused(let until?): "Paused until \(PauseEnd.text(until))"
        case .paused(nil): "\(alarmNoun.capitalized)s paused"
        case .offOnPhone: "Off on your iPhone"
        case .needsAttention: "Needs attention"
        case .stale: "May be out of date"
        }
    }
}

// iOS redraws a widget only at timeline entries, and may do so late. Text that
// depends on the current time must therefore run by itself, never be a String.

extension WidgetContent.Row {
    /// "in 2 hr, 20 min", then "in 24 minutes" in the last hour, then "now".
    /// Has units, so it never reads as a time of day, and rounds up to the
    /// minute. Only some live text runs inside a widget: `.dateRange` with
    /// `.components` stands still there, though it runs in the app.
    func countdown(from date: Date) -> Text {
        shownTime.timeIntervalSince(date) > WidgetContent.countdownInMinutes
            ? Text("in \(Text(shownTime.addingTimeInterval(59), style: .relative))")
            : Text(.currentDate, format: lastHourFormat)
    }

    /// Rounds to the nearest minute; 29 s more make that up.
    var lastHourFormat: SystemFormatStyle.DateReference {
        .reference(to: shownTime.addingTimeInterval(29), allowedFields: [.hour, .minute], maxFieldCount: 1, thresholdField: .year)
    }

    var isSnoozed: Bool { if case .snoozed = alarm { true } else { false } }

    /// What the bell alone can't say; nil when the alarm rings at the start,
    /// whose time is already shown.
    var alarmNote: String? {
        switch alarm {
        case .verified(let date):
            switch alarmLeadMinutes ?? 0 {
            case 0: nil
            case let lead where lead > 0:
                "\(alarmNoun.capitalized) \(Duration.seconds(lead * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))) before"
            default: "\(alarmNoun.capitalized) \(date.formatted(.dateTime.hour().minute()))" // a later meeting in the same row
            }
        case .snoozed: "\(start.formatted(.dateTime.hour().minute())) meeting, snoozed"
        case .passed: "\(alarmNoun.capitalized) time passed"
        case .off: "\(alarmNoun.capitalized) off"
        case .paused: "Paused"
        case .missing: "No \(alarmNoun) set"
        case .unknown: "\(alarmNoun.capitalized) not confirmed"
        }
    }

    /// For VoiceOver, where the symbol says nothing.
    var alarmLabel: String { alarmNote ?? "\(alarmNoun.capitalized) at start" }
}

extension WidgetContent.Day {
    /// Never just the weekday for the same day next week: that reads as today.
    var name: String {
        switch daysAhead {
        case 1: "Tomorrow"
        case ..<7: date.formatted(.dateTime.weekday(.wide))
        default: date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
    }

    /// For the narrow column of the medium widget.
    var shortName: String {
        daysAhead < 7 ? date.formatted(.dateTime.weekday(.abbreviated)) : date.formatted(.dateTime.month(.abbreviated).day())
    }
}

extension WidgetContent {
    /// The data's true age, such as "5 minutes ago".
    var age: Text {
        Text(.currentDate, format: ageFormat)
    }

    /// For the Watch app, whose list redraws every minute by itself.
    func age(at now: Date) -> String { String(ageFormat.format(max(now, syncedAt)).characters) }

    private var ageFormat: SystemFormatStyle.DateReference {
        .reference(to: syncedAt, allowedFields: [.day, .hour, .minute], maxFieldCount: 1, thresholdField: .year)
    }

    /// Shown in every state (widget-design §8.5).
    var ageText: Text { Text("Checked \(age)") }
}

/// FR-16: tapping a widget opens the app and checks the calendar.
let refreshURL = URL(string: "schedulesiren://refresh")!

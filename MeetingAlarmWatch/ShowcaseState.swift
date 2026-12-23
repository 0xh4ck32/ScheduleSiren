#if DEBUG
import Foundation
import MeetingAlarmCore

/// What the iPhone would send about the made-up meetings, for the App Store
/// screenshots: newly made simulators rarely connect to each other.
enum ShowcaseState {
    static var isWanted: Bool { ProcessInfo.processInfo.arguments.contains("-MASeedShowcase") }

    static func make(now: Date = Date()) -> WatchState {
        let meetings = ShowcaseMeeting.all(now: now)
        let coverageEnd = meetings.last?.start
        let snapshot = SyncSnapshot(
            version: SyncSnapshot.currentVersion, generatedAt: now,
            meetings: meetings.map {
                SnapshotMeeting(
                    id: $0.title, title: $0.title, meetingStart: $0.start, alarmDate: $0.start, alarmVerified: true,
                    isFallbackToStart: false, alarmState: .verified)
            },
            verifiedAlarmCount: meetings.count, unscheduledCount: 0, coverageEnd: coverageEnd, lastCalendarReadAt: now,
            lastReconciliationAt: now, health: .healthy, pausedUntil: nil)
        let lines = meetings.map {
            AgendaLine(
                id: $0.title, title: $0.title, startDate: $0.start, decision: .eligible, plannedAlarmDate: $0.start,
                isFallbackToStart: false, isVerified: true,
                joinLink: MeetingLinkDetector.link(eventURL: $0.link, location: nil, notes: nil),
                endDate: $0.start + TimeInterval($0.minutes * 60))
        }
        let outcome = ReconciliationOutcome(
            lines: lines, unscheduledOccurrenceIDs: [], lastCalendarReadAt: now, lastReconciliationAt: now,
            verifiedAlarmCount: meetings.count, unscheduledCount: 0, coverageEnd: coverageEnd, health: .healthy, failures: [])
        return WatchState(snapshot: snapshot, outcome: outcome, needsSetup: false, showsTitles: true, now: now)
    }
}
#endif

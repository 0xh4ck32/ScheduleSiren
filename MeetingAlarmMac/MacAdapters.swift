import EventKit
import Foundation
import MeetingAlarmCore
import Synchronization
import WidgetKit

/// The Mac app raises its own alerts, so only calendar access can be missing.
final class MacPermissions: PermissionsProviding {
    private let status: @Sendable () -> EKAuthorizationStatus
    private let ask: @Sendable () async -> Bool
    /// What macOS answered in this run. After the user decides,
    /// `authorizationStatus` can stay "not determined" until the app is
    /// opened again, so the answer itself counts until then.
    private let answer = Mutex<Bool?>(nil)

    init(
        status: @escaping @Sendable () -> EKAuthorizationStatus = {
            MacEnvironment.isDemo ? (MacEnvironment.showsSetup ? .notDetermined : .fullAccess) : CalendarService.authorizationStatus
        },
        ask: @escaping @Sendable () async -> Bool = { MacEnvironment.isDemo ? true : await CalendarService.requestFullAccess() }
    ) {
        self.status = status
        self.ask = ask
    }

    var calendarAccess: CalendarAccess {
        let access = CalendarService.access(for: status())
        return access == .undetermined && answer.withLock { $0 } == true ? .granted : access
    }
    var isAlarmAuthorized: Bool { true }

    /// macOS shows its question only once.
    var canAskForCalendar: Bool { status() == .notDetermined && answer.withLock { $0 } == nil }

    func askForCalendar() async {
        let granted = await ask()
        answer.withLock { $0 = granted }
        AlarmLog.app.info("calendar access request: granted=\(granted, privacy: .public)")
    }
}

/// Hands the meetings to the desktop widgets.
final class MacSnapshots: SnapshotWriting {
    /// macOS limits how often widgets may update, and the app checks every
    /// 5 minutes. Without a change, only the age of the data gets renewed.
    static let longestWait: TimeInterval = 30 * 60

    private struct Shown { var snapshot: SyncSnapshot; var updated: Date }
    private let shown = Mutex<Shown?>(nil)
    private let directory: @Sendable () -> URL?
    private let updateWidgets: @Sendable () -> Void

    init(
        directory: @escaping @Sendable () -> URL? = {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MeetingAlarmShared.appGroupID)
        },
        updateWidgets: @escaping @Sendable () -> Void = { WidgetCenter.shared.reloadAllTimelines() }
    ) {
        self.directory = directory
        self.updateWidgets = updateWidgets
    }

    func writeSnapshot(_ snapshot: SyncSnapshot) throws {
        guard let directory = directory() else { throw CocoaError(.fileNoSuchFile) }
        try SnapshotStore(directoryURL: directory).write(snapshot)
        let isDue = shown.withLock { last in
            if let last, last.snapshot.meetings == snapshot.meetings, last.snapshot.health == snapshot.health,
               snapshot.generatedAt.timeIntervalSince(last.updated) < Self.longestWait { return false }
            last = Shown(snapshot: snapshot, updated: snapshot.generatedAt)
            return true
        }
        if isDue { updateWidgets() }
    }

    /// A closed app gives no alerts, so the widgets must stop promising them.
    func appWillQuit() {
        guard let directory = directory() else { return }
        let store = SnapshotStore(directoryURL: directory)
        guard let last = store.read() else { return }
        try? store.write(last.withoutAlerts)
        updateWidgets()
    }
}

extension SyncSnapshot {
    var withoutAlerts: SyncSnapshot {
        SyncSnapshot(
            version: version, generatedAt: generatedAt,
            meetings: meetings.map {
                SnapshotMeeting(
                    id: $0.id, title: $0.title, meetingStart: $0.meetingStart, alarmDate: $0.alarmDate, alarmVerified: false,
                    isFallbackToStart: $0.isFallbackToStart, alarmGroupKey: $0.alarmGroupKey,
                    alarmState: $0.alarmState == .off ? .off : .missing, isPaused: $0.isPaused)
            },
            verifiedAlarmCount: 0, unscheduledCount: unscheduledCount, coverageEnd: coverageEnd,
            lastCalendarReadAt: lastCalendarReadAt, lastReconciliationAt: lastReconciliationAt,
            health: health == .paused ? .paused : .needsAttention)
    }
}

/// For demos and tests, whose meetings must not reach the widgets.
struct NoSnapshots: SnapshotWriting {
    func writeSnapshot(_ snapshot: SyncSnapshot) throws {}
}

/// The running app checks by itself (`MacCoordinator.tick`).
struct NoBackgroundRefresh: RefreshScheduling {
    func requestNextRefresh() {}
}

enum MacEnvironment {
    /// `-MADemo` (Debug builds only): fictional meetings held in memory, and
    /// separate settings. Nothing is read from or written to a calendar.
    static var isDemo: Bool {
        #if DEBUG
        CommandLine.arguments.contains("-MADemo")
        #else
        false
        #endif
    }

    static var isMuted: Bool { isDemo && CommandLine.arguments.contains("-MAMute") }

    /// Alerts show although nobody touches the Mac.
    static var countsAsInUse: Bool { isDemo && CommandLine.arguments.contains("-MAInUse") }

    /// Alerts stay silent although somebody uses the Mac.
    static var countsAsAway: Bool { isDemo && CommandLine.arguments.contains("-MAAway") }

    /// Setup from the start; its calendar question is answered with yes.
    static var showsSetup: Bool { isDemo && CommandLine.arguments.contains("-MAShowSetup") }

    static var showsMenuWindow: Bool { isDemo && CommandLine.arguments.contains("-MAMenuWindow") }

    /// `-MAReset`: every end-to-end test starts with the standard settings.
    static func resetDemo() {
        guard isDemo, CommandLine.arguments.contains("-MAReset") else { return }
        UserDefaults.alarmRecords.removePersistentDomain(forName: UserDefaults.demoSuite)
        SettingsStore(defaults: .alarmRecords).onboardingCompleted = !showsSetup
        if !showsSetup { SettingsStore(defaults: .alarmRecords).sendsProblemReports = false }
    }

    /// Never the user's own calendars in a demo.
    static func calendarChoices() -> [CalendarService.CalendarChoice] {
        guard isDemo else { return CalendarService.calendarChoices() }
        return [
            .init(id: "demo", title: "Work", sourceName: "Fictional", meetingCount: 4),
            .init(id: "demo-home", title: "Home", sourceName: "Fictional", meetingCount: 1),
        ]
    }

    static var calendar: any CalendarReading {
        #if DEBUG
        if isDemo { return DemoCalendar() }
        #endif
        return EventKitCalendarReader()
    }
}

#if DEBUG
/// Fictional meetings around the moment the app was opened.
struct DemoCalendar: CalendarReading {
    private static let opened = Date()

    static var meetings: [MeetingOccurrence] {
        let minute: TimeInterval = 60
        let zoom = MeetingLinkDetector.link(eventURL: "https://zoom.us/j/5550100123", location: nil, notes: nil)
        func make(_ title: String, _ start: TimeInterval, _ length: TimeInterval = 30, free: Bool = false, link: MeetingLink? = nil, info: EventInfo = EventInfo()) -> MeetingOccurrence {
            let begin = opened + start * minute
            return MeetingOccurrence(
                id: "demo-\(title)", title: title, startDate: begin, endDate: begin + length * minute, isAllDay: false,
                isMarkedFree: free, calendarID: "demo", joinLink: link, info: info)
        }
        let info = EventInfo(
            place: EventPlace(location: "Example Office\n200 Example Street, Springfield, IL 62701"),
            people: [
                .init(name: "Alex Example", reply: .accepted, isOrganizer: true), .init(name: "You Example", reply: .accepted, isYou: true),
                .init(name: "Sam Sample", reply: .tentative), .init(name: "Kim Placeholder", reply: .waiting),
                .init(name: "Lee Fictional", reply: .declined), .init(name: "Room 4B", reply: .accepted, isRoom: true),
            ],
            notes: "Bring the sketches. Plan: https://example.com/plan")
        let soon = CommandLine.arguments.contains("-MARingSoon") ? 0.15 : 12
        return [
            make("Morning Sync", -10, link: zoom), make("Design Review", soon, 60, link: zoom, info: info),
            make("Lunch", 45, free: true), make("1:1 with Alex", 60), make("Roadmap", 24 * 60),
        ]
    }

    func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]?) throws -> [MeetingOccurrence] {
        Self.meetings.filter { $0.endDate > from && $0.startDate < to && (calendarIDs == nil || calendarIDs!.contains($0.calendarID ?? "")) }
    }
}
#endif

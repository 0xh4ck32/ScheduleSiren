import EventKit
import MeetingAlarmCore
import SwiftUI
import Testing
import UserNotifications
@testable import MeetingAlarm

/// Redraws with the coordinator, as Settings does.
private struct Hours: View {
    @ObservedObject var app: AppCoordinator
    var body: some View { WorkingHoursPage(hours: app.setting(\.workingHours)) }
}

/// Every iPhone screen in its states, drawn and pressed inside the test app.
/// Meetings are fictional. One at a time: the screens share the coordinator.
@Suite(.serialized) @MainActor
final class ScreenTests {
    private let app = AppCoordinator.shared
    private let now = Date()

    init() { reset() }

    private func reset() {
        for key in SettingsStore.allKeys { UserDefaults.standard.removeObject(forKey: key) }
        app.settings.onboardingCompleted = true
        app.settings.sendsProblemReports = false
        app.outcome = nil
        app.deliveryIssues = []
        app.joinChoices = []
        app.ringing = []
        app.calendarAccessGranted = true
        app.alarmAuthorized = true
        app.calendarAccessDenied = false
        app.alarmsDenied = false
    }

    /// Hours until a meeting that is still today: in an hour it may already be
    /// tomorrow, which Today doesn't list.
    private var soon: Double {
        let midnight = Calendar.current.dateInterval(of: .day, for: now)!.end
        return min(1, midnight.timeIntervalSince(now) / 3600 / 3)
    }

    private func line(
        _ title: String, _ hours: Double, _ decision: EligibilityDecision = .eligible, planned: Bool = true, verified: Bool = true,
        off: Bool = false, lead: Double = 0, link: Bool = false, fallback: Bool = false, paused: Bool = false, snoozed: Bool = false, dates: Int = 0
    ) -> AgendaLine {
        let start = now.addingTimeInterval(hours * 3600)
        let ring = start.addingTimeInterval(-lead * 60)
        return AgendaLine(
            id: title, title: title, startDate: start, decision: decision, plannedAlarmDate: planned ? ring : nil,
            isFallbackToStart: fallback, isVerified: verified, isAlarmOffByUser: off,
            verifiedAlarmDates: (0..<dates).map { ring.addingTimeInterval(Double($0) * 300) },
            joinLink: link ? MeetingLinkDetector.link(eventURL: "https://zoom.us/j/5550100123", location: nil, notes: nil) : nil,
            endDate: start.addingTimeInterval(3600), isSilencedByPause: paused,
            snoozedUntil: snoozed ? now.addingTimeInterval(300) : nil)
    }

    private var everyKind: [AgendaLine] {
        [line("Started", -0.2, link: true), line("Next", 0.4 * soon, link: true), line("Early", 0.8, lead: 10), line("Off", 0.9, planned: false, verified: false, off: true),
         line("Gap", 1, planned: false, verified: false), line("Planned", 1.1, verified: false), line("Declined", 1.2, .excluded(.declinedInvitation), planned: false, verified: false),
         line("All day", 1.3, .excluded(.allDay), planned: false, verified: false), line("Late", 1.4, fallback: true), line("Later", 50, dates: 2)]
    }

    private func outcome(
        _ lines: [AgendaLine] = [], health: SnapshotHealth = .healthy, missing: Int = 0, failures: [String] = [], wasRead: Bool = true
    ) -> ReconciliationOutcome {
        ReconciliationOutcome(
            lines: lines, unscheduledOccurrenceIDs: [], lastCalendarReadAt: wasRead ? now : nil, lastReconciliationAt: wasRead ? now : nil,
            verifiedAlarmCount: lines.filter(\.isVerified).count, unscheduledCount: missing,
            coverageEnd: now.addingTimeInterval(7 * 86400), health: health, failures: failures)
    }

    // MARK: A ringing alarm

    @Test func aRingingAlarmOffersEveryAnswer() async throws {
        app.outcome = outcome([line("Next", 0, link: true), line("Other", 1)])
        app.ringing = [RingingAlarm(id: UUID(), memberIDs: ["Next"], snoozeMinutes: 5)]
        let host = try ScreenHost(RingingAlarmView(coordinator: app))
        for text in ["Next", "Starting now", "Join Next with Zoom", "Snooze 5 minutes", "Stop"] { #expect(await host.shows(text), "\(host.labels)") }
        #expect(!host.labels.contains { $0.contains("Other") })
        // Without Snooze, and with a meeting that isn't known yet.
        app.ringing = [RingingAlarm(id: UUID(), memberIDs: ["Gone"], snoozeMinutes: nil)]
        #expect(await host.shows("Meeting"))
        #expect(!host.labels.contains { $0.contains("Snooze") || $0.hasPrefix("Join") })
        host.close()
    }

    // MARK: Today and Upcoming

    /// Regression: a countdown inside a ticking timeline kept the app at 75%
    /// CPU with nobody touching it, although the screen looked and worked right.
    @Test func screensWithACountdownRestOnceDrawn() async throws {
        app.outcome = outcome([line("Next", 0.02, link: true)])
        for (index, screen) in [AnyView(TodayView(coordinator: app)), AnyView(UpcomingView(coordinator: app)),
                       AnyView(MeetingDetailsSheet(line: line("Next", 0.02), coordinator: app))].enumerated() {
            let host = try ScreenHost(screen, size: CGSize(width: 402, height: 874))
            #expect(await host.shows("Next"), "screen \(index): \(host.labels)")
            try await Task.sleep(for: .seconds(1))
            let before = Self.cpuTime()
            try await Task.sleep(for: .seconds(2))
            #expect(Self.cpuTime() - before < 0.6)
            host.close()
        }
    }

    private static func cpuTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6 }
    }

    @Test(arguments: [false, true]) func todayAndUpcomingShowEveryKindOfMeeting(isRegular: Bool) async throws {
        app.outcome = outcome(everyKind, missing: 1)
        let today = try ScreenHost(TodayView(coordinator: app), isRegular: isRegular)
        #expect(await today.shows("Next"))
        today.close()
        let upcoming = try ScreenHost(UpcomingView(coordinator: app), isRegular: isRegular)
        #expect(await upcoming.shows("Later"))
        #expect(await upcoming.shows("1 alarm not set"))
        upcoming.close()
    }

    @Test func largeTextKeepsTheWholeTitle() async throws {
        app.outcome = outcome(everyKind)
        let screen = try ScreenHost(UpcomingView(coordinator: app).environment(\.dynamicTypeSize, .accessibility3), size: CGSize(width: 402, height: 6000))
        defer { screen.close() }
        #expect(await screen.shows("Declined"))
    }

    @Test func emptyScreensOnlySayNoMeetingsAfterReadingTheCalendar() async throws {
        let cases: [(ReconciliationOutcome?, String)] = [
            (nil, "Refresh to load your meetings."), (outcome(), "No meetings in the next 7 days."),
            (outcome(failures: ["Fictional failure"], wasRead: false), "Fictional failure"),
            (outcome(wasRead: false), "couldn't be loaded"),
        ]
        for (result, text) in cases {
            app.outcome = result
            let screen = try ScreenHost(UpcomingView(coordinator: app))
            #expect(await screen.shows(text))
            screen.close()
        }
        app.outcome = nil
        let today = try ScreenHost(TodayView(coordinator: app))
        #expect(await today.shows("Refresh to load your agenda."))
        app.outcome = outcome()
        #expect(await today.shows("No meetings left today"))
        today.close()
    }

    @Test func aPauseAndMissingPermissionsComeFirst() async throws {
        await app.setPaused(true, until: now.addingTimeInterval(3600))
        app.calendarAccessGranted = false
        app.alarmAuthorized = false
        let screen = try ScreenHost(UpcomingView(coordinator: app))
        defer { screen.close() }
        #expect(await screen.shows("Alarms are paused until"))
        #expect(await screen.shows("Permissions needed"))
        await screen.tap("Resume")
        #expect(!app.settings.alarmsPaused && app.settings.pausedUntil == nil)
        await app.setPaused(true)
        #expect(await screen.shows("No meeting will ring until you resume."))
        await app.setPaused(false)
    }

    @Test func aSharedPauseShowsEveryDevice() async throws {
        let cloud = PauseStandIn()
        app.sharePauses(through: cloud)
        defer { app.sharePauses(through: nil) }
        let pause = SharedPause(isPaused: true, until: nil, changedAt: now.addingTimeInterval(-120), source: .mac)
        await cloud.receive(pause)
        await cloud.add(.mac, confirmed: pause)
        await cloud.add(.iPad)
        await app.sharing?.sync()
        #expect(app.settings.alarmsPaused)
        let screen = try ScreenHost(TodayView(coordinator: app))
        defer { screen.close() }
        #expect(await screen.shows("Mac, paused"))
        #expect(await screen.shows("iPad may still ring. Open Schedule Siren there to pause it."), "Without a tap")
        #expect(!screen.labels.contains { $0.contains("Paused on your Mac.") })
        await screen.tap("iPad, may still ring")
        #expect(await screen.shows("Paused on your Mac. iPad may still ring. Open Schedule Siren there to pause it."))
        await cloud.receive(SharedPause(isPaused: false, until: nil, changedAt: now.addingTimeInterval(-90), source: .mac))
        await app.sharing?.sync()
        #expect(!app.settings.alarmsPaused)
        #expect(await screen.shows("iPad and Mac may still be paused"))
    }

    @Test func pausesGoToTheOtherDevicesUnlessSwitchedOff() async throws {
        let cloud = PauseStandIn()
        app.sharePauses(through: cloud)
        defer { app.sharePauses(through: nil) }
        #expect(await app.answer(.pause(until: nil)).state.sentAt > now)
        await app.sharing?.sync()
        #expect(await cloud.pause?.source == .watch)
        let screen = try ScreenHost(SettingsView(coordinator: app))
        defer { screen.close() }
        await screen.tap("Share pauses with my devices")
        #expect(!app.settings.sharesPauses)
        await app.setPaused(false)
        await app.sharing?.sync()
        #expect(await cloud.pause?.isPaused == true)
        app.sharing?.turn(on: true)
        await cloud.fail(with: .noAccount)
        await app.sharing?.sync()
        #expect(await screen.shows("Sign in to iCloud to share pauses"))
        await app.setPaused(false)
    }

    /// The Mac asks for this after it left out an alert.
    @Test func theAlarmsOfACheckGoToTheOtherDevices() async throws {
        let cloud = PauseStandIn()
        app.sharePauses(through: cloud)
        defer { app.sharePauses(through: nil) }
        let set = line("Set", 1, dates: 1)
        app.report(outcome([set, line("Gap", 2, planned: false, verified: false)]), with: nil)
        await app.sharing?.sync()
        let kind: DeviceKind = UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
        #expect(await cloud.alarms(of: kind)?.codes == [MeetingCode.code(title: "Set", start: set.startDate)])
        app.report(outcome(wasRead: false), with: nil)
        await app.sharing?.sync()
        #expect(await cloud.alarms(of: kind)?.codes.count == 1, "A failed check says nothing")
        let screen = try ScreenHost(SettingsView(coordinator: app), size: CGSize(width: 402, height: 4000))
        defer { screen.close() }
        #expect(await screen.shows("Your Mac can then also tell which meetings have an alarm"))
    }

    @Test func aNewMeetingIsAnnouncedToTheOtherDevices() async throws {
        let cloud = PauseStandIn()
        app.sharePauses(through: cloud)
        defer { app.sharePauses(through: nil) }
        let old = line("Old", 1), new = line("New", 2)
        app.report(outcome([old]), with: nil)
        app.report(outcome([old, new]), with: nil)
        await app.sharing?.sync()
        #expect(await cloud.switches.calendarChange?.new == [MeetingCode.code(title: "New", start: new.startDate)])
    }

    @Test func aMeetingTurnedOffGoesToTheOtherDevices() async throws {
        let cloud = PauseStandIn()
        app.sharePauses(through: cloud)
        defer { app.sharePauses(through: nil) }
        for isOn in [false, true] {
            let meeting = line("Shared", 1)
            app.outcome = outcome([meeting])
            await app.setAlarmEnabled(isOn, for: meeting.id)
            await app.sharing?.sync()
            #expect(await cloud.switches.byCode[MeetingCode.code(title: "Shared", start: meeting.startDate)]?.isOn == isOn)
        }
    }

    @Test func theTabsShowTheirScreens() async throws {
        // Still today, also late in the evening.
        let midnight = Calendar.current.dateInterval(of: .day, for: now)!.end
        app.outcome = outcome([line("Next", min(1, midnight.timeIntervalSince(now) / 7200))])
        let screen = try ScreenHost(RootView())
        defer { screen.close() }
        for tab in ["Today", "Upcoming", "Settings"] { #expect(await screen.shows(tab)) }
        #expect(await screen.shows("Next"))
    }

    @Test func chosenWorkingHoursCanBeChanged() async throws {
        let screen = try ScreenHost(NavigationStack { Hours(app: app) })
        defer { screen.close() }
        await screen.tap("Only during these hours")
        #expect(app.settings.workingHours?.weekdays == [2, 3, 4, 5, 6])
        #expect(await screen.shows("From"))
        await screen.tap("Only during these hours")
        #expect(app.settings.workingHours == nil)
    }

    @Test func aPauseCanEndOnADate() async throws {
        var end: Date?
        let screen = try ScreenHost(PauseUntilDateView { end = $0 }, size: CGSize(width: 402, height: 800))
        defer { screen.close() }
        #expect(await screen.shows("Alarms start again on"))
        await screen.tap("Pause")
        let expected = Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: 7, to: Date())!)
        #expect(end == expected)
    }

    @Test func whatCouldNotBeRepairedIsShownWithAWayToTryAgain() async throws {
        app.outcome = outcome([line("Next", 1)], health: .needsAttention, failures: ["1 alarm couldn't be set."])
        for screen in [AnyView(TodayView(coordinator: app)), AnyView(UpcomingView(coordinator: app))] {
            let host = try ScreenHost(screen)
            #expect(await host.shows("1 alarm couldn't be set."))
            #expect(await host.shows("Try again"))
            host.close()
        }
        app.outcome = outcome(failures: ["Fictional failure"], wasRead: false)
        let today = try ScreenHost(TodayView(coordinator: app))
        #expect(await today.shows("Your meetings couldn't be loaded."))
        today.close()
    }

    @Test func notificationsAreOfferedUntilAnswered() async throws {
        app.outcome = outcome([line("Next", 1)])
        app.warningPermission = .notDetermined
        defer { app.warningPermission = .authorized }
        let screen = try ScreenHost(TodayView(coordinator: app))
        defer { screen.close() }
        #expect(await screen.shows("Turn on notifications"))
        await screen.tap("Not now")
        #expect(app.settings.declinedWarnings)
        for _ in 0..<40 where screen.labels.contains("Turn on notifications") { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!screen.labels.contains("Turn on notifications"))
        for (permission, text) in [(UNAuthorizationStatus.notDetermined, "Allow"), (.denied, "Open Settings")] {
            app.warningPermission = permission
            let settings = try ScreenHost(SettingsView(coordinator: app), size: CGSize(width: 402, height: 4000))
            #expect(await settings.shows(text))
            settings.close()
        }
    }

    // MARK: Details and status

    @Test func detailsExplainEveryKindOfMeeting() async throws {
        let cases: [(AgendaLine, String)] = [
            (line("Next", 1, link: true), "Alarm rings at"), (line("Two", 1, dates: 2), "Then at"),
            (line("Late", 1, fallback: true), "usual earlier time"), (line("Planned", 1, verified: false), "Planned for"),
            (line("Off", 1, planned: false, verified: false, off: true), "Ring an alarm"), (line("Started", -0.2), "has started"),
            (line("Snoozed", -0.01, snoozed: true), "rings again at"), (line("Paused", 1, paused: true), "Turn them on"),
            (line("Declined", 1, .excluded(.declinedInvitation), planned: false, verified: false), "No alarm will ring"),
            (line("All day", 1, .excluded(.allDay), planned: false, verified: false), "all day"),
        ]
        for (line, text) in cases {
            app.outcome = outcome([line])
            let screen = try ScreenHost(MeetingDetailsSheet(line: line, coordinator: app))
            #expect(await screen.shows(text), "\(line.title)")
            screen.close()
        }
    }

    @Test func detailsShowPlacePeopleAndNotes() async throws {
        let start = now.addingTimeInterval(soon * 3600)
        func meeting(_ location: String?) -> AgendaLine {
            AgendaLine(
                id: "Next", title: "Next", startDate: start, decision: .eligible, plannedAlarmDate: start, isFallbackToStart: false, isVerified: true,
                endDate: start.addingTimeInterval(5400),
                info: EventInfo(
                    place: EventPlace(location: location),
                    people: [.init(name: "Sam Sample", reply: .tentative), .init(name: "Alex Example", isOrganizer: true)]
                        + (1...9).map { .init(name: "Person \($0)", reply: .waiting) },
                    notes: "Read https://example.com/plan\n" + String(repeating: "More\n", count: 20)))
        }
        let line = meeting("Example Office\n200 Example Street, Springfield, IL 62701")
        app.outcome = outcome([line])
        let screen = try ScreenHost(MeetingDetailsSheet(line: line, coordinator: app))
        for text in ["1 hr, 30 min", "200 Example Street", "Organizer", "Sam Sample", "Maybe", "No reply", "Read https"] {
            #expect(await screen.shows(text), "\(text): \(screen.labels)")
        }
        try await screen.save("details")
        try await screen.save("details-dark", dark: true)
        #expect(!screen.labels.contains { $0.contains("Person 9") })
        await screen.tap("Show all 11")
        #expect(await screen.shows("Person 9"))
        await screen.tap("Show more")
        #expect(await screen.shows("Show less"))
        screen.close()

        // Beside the list, and with the largest text.
        let wide = try ScreenHost(UpcomingView(coordinator: app), size: CGSize(width: 900, height: 1300), isRegular: true)
        #expect(await wide.shows("Organizer"))
        try await wide.save("details-wide")
        wide.close()
        let large = try ScreenHost(MeetingDetailsSheet(line: line, coordinator: app).environment(\.dynamicTypeSize, .accessibility3))
        #expect(await large.shows("200 Example Street"))
        try await large.save("details-large")
        large.close()

        // A room is no address, and an event without details shows no empty parts.
        let room = meeting("Room 4B")
        app.outcome = outcome([room])
        let plain = try ScreenHost(MeetingDetailsSheet(line: room, coordinator: app))
        #expect(await plain.shows("Room 4B"))
        plain.close()
        app.outcome = outcome([self.line("Bare", 1)])
        let bare = try ScreenHost(MeetingDetailsSheet(line: self.line("Bare", 1), coordinator: app))
        #expect(await bare.shows("Bare"))
        #expect(!bare.labels.contains { $0 == "People" || $0 == "Notes" })
        bare.close()
    }

    @Test func onlyInstalledMapsAppsAreOffered() throws {
        #expect(app.mapsApps == [.apple], "The simulator has neither Google Maps nor Waze")
        let before = app.openLink
        defer { app.openLink = before }
        var opened: [URL] = []
        app.openLink = { opened.append($0) }
        let url = try #require(URL(string: "maps://?q=Example"))
        app.open(url)
        #expect(opened == [url])
        // iOS answers "not installed" for every scheme missing from this list.
        let listed = Bundle.main.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String] ?? []
        #expect(Set(MapsApp.allCases.compactMap { $0.installedCheck?.scheme }) == Set(listed))
    }

    @Test(arguments: [
        ([], [.apple]), (["comgooglemaps"], [.apple, .google]), (["waze"], [.apple, .waze]),
        (["comgooglemaps", "waze"], [.apple, .google, .waze]),
    ] as [([String], [MapsApp])]) func eachInstalledMapsAppIsOffered(installed: [String], offered: [MapsApp]) {
        let before = app.canOpenLink
        defer { app.canOpenLink = before }
        app.canOpenLink = { installed.contains($0.scheme ?? "") }
        #expect(app.mapsApps == offered)
        #expect(app.mapsApps.map(\.name) == offered.map { [.apple: "Apple Maps", .google: "Google Maps", .waze: "Waze"][$0] })
    }

    @Test func theWatchGetsDetailsWhenItAsks() async throws {
        let info = EventInfo(place: EventPlace(location: "Room 4B"))
        app.outcome = outcome([AgendaLine(
            id: "a", title: "Next", startDate: now + 3600, decision: .eligible, plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false, info: info)])
        #expect(await app.answer(.details(id: "a")).details?.info == info)
        #expect(await app.answer(.details(id: "gone")).details == nil)
        #expect(await app.answer(.refresh).details == nil)
    }

    @Test func alarmStatusListsEachProblemOnce() async throws {
        let states: [(SnapshotHealth, String)] = [(.healthy, "Ready"), (.stale, "May be out of date"), (.needsAttention, "Needs attention"), (.paused, "Paused")]
        for (health, text) in states {
            app.outcome = outcome(health: health, failures: ["Fictional problem"])
            app.deliveryIssues = ["Fictional problem"]
            let screen = try ScreenHost(SyncHealthView(coordinator: app))
            #expect(await screen.shows(text))
            #expect(screen.labels.filter { $0.contains("Fictional problem") }.count == 1)
            screen.close()
        }
        app.outcome = nil
        app.deliveryIssues = []
        let screen = try ScreenHost(SyncHealthView(coordinator: app))
        #expect(await screen.shows("Not checked yet"))
        screen.close()
    }

    // MARK: Settings

    @Test func settingsShowAndChangeWhatIsSaved() async throws {
        app.settings.extraLeadMinutes = [5]
        app.outcome = outcome(everyKind, health: .needsAttention, missing: 2)
        let screen = try ScreenHost(SettingsView(coordinator: app), size: CGSize(width: 402, height: 4000))
        defer { screen.close() }
        #expect(await screen.shows("Third alarm"))
        await screen.tap("Only meetings with other people")
        #expect(app.settings.requiresOtherAttendees)
        await screen.tap("Include tentative and unanswered")
        #expect(!app.settings.includesTentativeAndUnanswered)
        await screen.tap("Include declined invitations")
        #expect(app.settings.includesDeclined)
        #expect(!screen.labels.contains { $0.hasPrefix("Alarm time for all-day events") })
        await screen.tap("Include all-day events")
        #expect(app.settings.includesAllDay)
        #expect(await screen.shows("Alarm time for all-day events"))
        #expect(app.settings.currentConfiguration().eligibility.allDayMinute == 540)
        await screen.tap("Show meeting titles in alarms and widgets")
        #expect(!app.settings.snapshotShowsTitles)
        await screen.tap("Send problem reports")
        #expect(app.settings.sendsProblemReports)
        #expect(await screen.shows("Privacy policy"))
        #expect(await screen.shows("Acknowledgments"))
    }

    @Test func theLicensesOfTheShippedCodeCanBeRead() async throws {
        let screen = try ScreenHost(NavigationStack { AcknowledgmentsView() })
        defer { screen.close() }
        #expect(await screen.shows("Apple Public Source License 2.0"))
        #expect(await screen.shows("Copyright (c) 2015 Sentry"))
        #expect(Acknowledgments.paragraphs.contains { $0.contains("Karl Stenerud") })
        try await screen.save("acknowledgments")
    }

    /// It says "All-day" and when it rings, and has no alarm time of its own.
    @Test func anAllDayEventThatRingsSaysWhen() async throws {
        let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: now.addingTimeInterval(2 * 86400))!
        let event = AgendaLine(
            id: "day", title: "Fictional Offsite", startDate: start, decision: .eligible, plannedAlarmDate: start, isFallbackToStart: false,
            isVerified: true, verifiedAlarmDates: [start], endDate: start.addingTimeInterval(15 * 3600 - 1), isAllDay: true)
        #expect(event.ringText(.verified) == start.formatted(.dateTime.hour().minute()))
        app.outcome = outcome([event])
        let row = try ScreenHost(List { AgendaRowView(line: event, onToggleAlarm: { _ in }) })
        #expect(await row.shows("All-day"), "\(row.labels)")
        try await row.save("all-day-row")
        row.close()
        let details = try ScreenHost(MeetingDetailsList(line: event, now: now, coordinator: app))
        defer { details.close() }
        #expect(await details.shows("all day"))
        #expect(await details.shows("You can change the alarm time for all-day events in Settings."))
        #expect(!details.labels.contains { $0.hasPrefix("Alarm time") }, "\(details.labels)")
        try await details.save("all-day-details")
    }

    /// The Apple Watch gets the next 7 days of meetings, so the iPhone must
    /// not claim that they stay on it.
    @Test func privacyTextsAllowForTheWatch() async throws {
        let permission = try #require(Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") as? String)
        #expect(permission.contains("Only your devices can read your meetings."))
        let screen = try ScreenHost(OnboardingView(coordinator: app))
        defer { screen.close() }
        #expect(await screen.shows("Only your devices can read your meetings."))
    }

    @Test func soundsCalendarsAndHoursHaveTheirPages() async throws {
        let sounds = try ScreenHost(NavigationStack { SoundSettingsPage(coordinator: app) })
        for sound in [AlarmSound.chime, .system] {
            await sounds.tap(sound.name)
            #expect(app.settings.sound == sound)
        }
        #expect(await sounds.shows("Set by"), "The system sound has no volume of ours")
        await sounds.tap(AlarmSound.chime.name)
        app.settings.volume = .low
        #expect(app.settings.alarmOptions.soundID == "chime-low")
        sounds.close()
        let choices = [CalendarService.CalendarChoice(id: "work", title: "Work", sourceName: "Fictional"),
                       CalendarService.CalendarChoice(id: "home", title: "Home", sourceName: "Fictional")]
        app.settings.calendarLeadMinutes = ["work": 10]
        let calendars = try ScreenHost(NavigationStack { CalendarLeadPage(coordinator: app, choices: choices) })
        #expect(await calendars.shows("Home"))
        calendars.close()
        let hours = try ScreenHost(NavigationStack { WorkingHoursPage(hours: app.setting(\.workingHours)) })
        await hours.tap("Only during these hours")
        #expect(app.settings.workingHours?.weekdays == [2, 3, 4, 5, 6])
        hours.close()
    }

    @Test func coverageSummaryNamesTheState() {
        #expect(CoverageSummary(outcome: nil).title == "Not checked yet")
        #expect(CoverageSummary(outcome: outcome([line("A", 1)])).title == "1 alarm set")
        #expect(CoverageSummary(outcome: outcome(health: .paused)).title == "Alarms are paused")
        #expect(CoverageSummary(outcome: outcome(health: .paused), isOff: true).title == "Alarms are off on this \(deviceName)")
        #expect(CoverageSummary(outcome: outcome(health: .stale)).title == "May be out of date")
        #expect(CoverageSummary(outcome: outcome(health: .needsAttention, missing: 2)).detail.hasPrefix("2 alarms not set"))
    }

    // MARK: First run

    @Test func setupWorksWithoutAnyPermission() async throws {
        app.calendarAccessGranted = false
        app.calendarAccessDenied = true
        app.alarmAuthorized = false
        app.alarmsDenied = true
        let screen = try ScreenHost(OnboardingView(coordinator: app))
        defer { screen.close() }
        await screen.tap("Get started")
        #expect(await screen.shows("Open Settings"), "iOS won't ask again")
        await screen.tap("Continue without calendar")
        #expect(await screen.shows("Hard to miss"))
        await screen.tap("Continue without alarms")
        #expect(await screen.shows("Setup isn't finished"))
        #expect(await screen.shows("until you allow calendar access and alarms"))
        #expect(await screen.shows("Open Settings"))
        #expect(await screen.shows("Finish later"))
        #expect(!screen.labels.contains("Turn on alarms"), "It would turn nothing on")
    }

    /// Apple's guidelines for a page before the system's question. And a
    /// regression: after access was allowed, setup stayed on the same page.
    @Test func setupGoesOnAsSoonAsAccessIsAllowed() async throws {
        app.calendarAccessGranted = false
        app.alarmAuthorized = false
        let screen = try ScreenHost(OnboardingView(coordinator: app))
        defer { screen.close() }
        await screen.tap("Get started")
        #expect(await screen.shows("Why “Full Access”?"))
        #expect(screen.labels.contains("Continue") && !screen.labels.contains("Not now"), "\(screen.labels)")
        app.calendarAccessGranted = true
        #expect(await screen.shows("Hard to miss"))
        #expect(screen.labels.contains("Continue") && !screen.labels.contains("Not now"), "\(screen.labels)")
        app.alarmAuthorized = true
        #expect(await screen.shows("Your next 7 days"))
    }

    /// EventKit reports access late; a refusal is never overruled.
    @Test func theAnswerCountsUntilEventKitKnowsIt() {
        #expect(CalendarService.status(.notDetermined, wasGranted: true) == .fullAccess)
        #expect(CalendarService.status(.notDetermined, wasGranted: false) == .notDetermined)
        #expect(CalendarService.status(.denied, wasGranted: true) == .denied)
    }

    /// The Watch then says "Finish setup on your iPhone".
    @Test func setupIsUnfinishedUntilAlarmsCouldBeSet() {
        func snapshot(read: Date?) -> SyncSnapshot {
            SyncSnapshot(
                version: SyncSnapshot.currentVersion, generatedAt: now, meetings: [], verifiedAlarmCount: 0, unscheduledCount: 0,
                coverageEnd: nil, lastCalendarReadAt: read, lastReconciliationAt: read, health: .needsAttention)
        }
        #expect(AppCoordinator.neverWorked(isAllowed: false, snapshot: nil, alarms: 0))
        #expect(AppCoordinator.neverWorked(isAllowed: false, snapshot: snapshot(read: nil), alarms: 0))
        #expect(!AppCoordinator.neverWorked(isAllowed: false, snapshot: snapshot(read: nil), alarms: 2), "These still ring")
        #expect(!AppCoordinator.neverWorked(isAllowed: false, snapshot: snapshot(read: now), alarms: 0))
        #expect(!AppCoordinator.neverWorked(isAllowed: true, snapshot: nil, alarms: 0))
    }

    /// Nothing went wrong, so Today doesn't say that loading failed.
    @Test(arguments: [(false, true, "Allow calendar access to see"), (true, false, "Allow alarms to see"), (false, false, "Allow calendar access and alarms to see")])
    func todaySaysWhatToAllow(calendar: Bool, alarms: Bool, text: String) async throws {
        app.calendarAccessGranted = calendar
        app.alarmAuthorized = alarms
        app.outcome = outcome(health: .needsAttention, failures: ["Fictional failure"], wasRead: false)
        let screen = try ScreenHost(TodayView(coordinator: app))
        defer { screen.close() }
        #expect(await screen.shows(text))
        #expect(!screen.labels.contains { $0.contains("couldn't be loaded") })
    }

    /// After setup: notifications, problem reports (PR-09: nothing is decided
    /// before the answer) and the widget tip, one after the other.
    @Test(arguments: [("Send reports", true), ("Don't send", false)])
    func todayAsksOneThingAtATime(answer: String, sends: Bool) async throws {
        UserDefaults.standard.removeObject(forKey: "settings.sendsProblemReports.v1")
        app.settings.offersWidgetTip = true
        app.warningPermission = .notDetermined
        defer { app.warningPermission = .authorized }
        app.outcome = outcome([line("Next", 0.4 * soon)])
        let screen = try ScreenHost(TodayView(coordinator: app))
        defer { screen.close() }
        #expect(await screen.shows("Turn on notifications"))
        #expect(!screen.labels.contains("Send problem reports?") && !screen.labels.contains("Got it"))
        await screen.tap("Not now")
        #expect(await screen.shows("Send problem reports?"))
        #expect(await screen.shows("meetings and calendars are never included"))
        #expect(await screen.shows("Privacy policy"))
        #expect(app.settings.problemReportChoice == nil)
        await screen.tap(answer)
        #expect(app.settings.problemReportChoice == sends)
        #expect(await screen.shows("Lock Screen: touch and hold, tap Customize, then Add Widgets"))
        await screen.tap("Got it")
        #expect(!app.settings.offersWidgetTip)
    }

    /// Taking calendar access back leaves the alarms, and Today says so.
    @Test func todaySaysWhatHappensWithoutCalendarAccess() async throws {
        app.calendarAccessGranted = false
        app.calendarAccessDenied = true
        app.outcome = outcome(
            health: .needsAttention, failures: ["Calendar access isn't turned on. Alarms already set will still ring, but won't be updated."], wasRead: false)
        let screen = try ScreenHost(TodayView(coordinator: app))
        defer { screen.close() }
        #expect(await screen.shows("Turn on calendar access in Settings"))
        #expect(await screen.shows("Alarms already set will still ring"))
    }

    /// Whoever set up an older build is asked on Today, once.
    @Test func todayAsksWhoWasNeverAsked() async throws {
        UserDefaults.standard.removeObject(forKey: "settings.sendsProblemReports.v1")
        app.outcome = outcome([line("Next", 0.4 * soon)])
        let screen = try ScreenHost(TodayView(coordinator: app))
        defer { screen.close() }
        #expect(await screen.shows("Send problem reports?"))
        try await screen.save("today-reports")
        await screen.tap("Don't send")
        #expect(app.settings.problemReportChoice == false)
        #expect(!screen.labels.contains("Send problem reports?"))
    }

    @Test func setupWithPermissionsEndsWithThePlan() async throws {
        try DemoDataSeeder.seed()
        let screen = try ScreenHost(OnboardingView(coordinator: app))
        defer { screen.close() }
        await screen.tap("Get started")
        await screen.tap("Continue")
        await screen.tap("Continue")
        #expect(await screen.shows("Your next 7 days"))
        #expect(await screen.shows("Fictional Standup"))
        for text in ["Alarm time", "Calendars", "Sound", "Turn on alarms"] { #expect(await screen.shows(text), "\(text)") }
        #expect(app.settings.selectedCalendarIDs == nil, "Calendars added later ring too")
    }

    /// The seventh day has the same weekday as today.
    @Test func thePlanNamesDaysWithoutDoubt() {
        let week = Calendar.current.date(byAdding: .day, value: 7, to: now)!
        #expect(PlanPreview.day(now) == "Today")
        #expect(PlanPreview.day(Calendar.current.date(byAdding: .day, value: 1, to: now)!) == "Tomorrow")
        #expect(PlanPreview.day(week) == week.formatted(.dateTime.weekday().month().day()))
    }

    @Test func setupStartsWithEveryCalendarButKeepsEarlierChoices() {
        let choices = ["work", "home"].map { CalendarService.CalendarChoice(id: $0, title: $0, sourceName: "Fictional") }
        var new = SetupCalendars(choices: choices)
        #expect(new.selected == ["work", "home"] && new.usesAll && !new.isEmpty && new.result == nil && new.summary == "All")
        new.selected = ["work"]
        #expect(new.result == ["work"] && !new.usesAll && new.summary == "1 of 2")
        new.selected = []
        #expect(new.isEmpty)
        // Chosen before, also a calendar that is missing right now.
        for saved in [["home"], ["home", "gone"], ["work", "home"]] {
            let earlier = SetupCalendars(choices: choices, saved: saved)
            #expect(earlier.selected == Set(saved) && earlier.result == saved)
        }
        #expect(SetupCalendars(choices: choices, saved: []).isEmpty)
    }

    @Test func setupPreviewGivesAllDayEventsNoTime() async throws {
        let allDay = line("Offsite", 30, .excluded(.allDay), planned: false, verified: false)
        let declined = line("Declined", 30, .excluded(.declinedInvitation), planned: false, verified: false)
        let screen = try ScreenHost(List { PlanPreview(plan: [allDay, declined], hasFailed: false, willRing: true) })
        defer { screen.close() }
        let day = PlanPreview.day(allDay.startDate)
        #expect(await screen.shows("\(day) · All-day"), "\(screen.labels)")
        #expect(await screen.shows("\(day) \(declined.startDate.formatted(.dateTime.hour().minute())) · Declined"), "\(screen.labels)")
    }

    @Test func alarmHoursNameTheirDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        func summary(_ days: Set<Int>) -> String {
            WorkingHoursPage.summary(WorkingHours(startMinute: 540, endMinute: 1020, weekdays: days), calendar: calendar)
        }
        #expect(WorkingHoursPage.summary(nil) == "Any time")
        #expect(summary([2, 3, 4, 5, 6]).hasPrefix("Mon–Fri, "))
        #expect(summary([2, 4]).hasPrefix("Mon, Wed, "))
        #expect(summary([1, 3, 4, 5, 7]).hasPrefix("Sun, Tue–Thu, Sat, "))
        #expect(summary(Set(1...7)).hasPrefix("Every day, "))
        #expect(summary([]).hasPrefix("No days, "))
    }

    // MARK: Shortcuts, Watch and alarm buttons

    @Test func shortcutsCheckPauseAndResume() async throws {
        try DemoDataSeeder.seed()
        app.refreshAuthorizationStates()
        _ = try? await SyncAlarmsIntent().perform()
        _ = try? await NextMeetingIntent().perform()
        let pause = PauseAlarmsIntent()
        pause.duration = Measurement(value: 1, unit: .hours)
        _ = try? await pause.perform()
        #expect(app.settings.pausedUntil != nil)
        pause.duration = nil
        _ = try? await pause.perform()
        #expect(app.settings.alarmsPaused)
        _ = try? await ResumeAlarmsIntent().perform()
        #expect(!app.settings.alarmsPaused)
        #expect(MeetingAlarmShortcuts.appShortcuts.count == 5)
    }

    @Test func theWatchGetsAnAnswerToEveryRequest() async throws {
        #expect(await app.answer(nil).result == .failed)
        for request in [WatchRequest.refresh, .pause(until: nil), .resume, .setAlarm(id: "gone", enabled: false), .setAlarm(id: "gone", enabled: true)] {
            #expect(await app.answer(request).state.needsSetup == false)
        }
        #expect(await app.answer(.join(id: "gone")).result == .linkGone)
    }

    @Test func theWatchCanReadAndChangeTheSettings() async throws {
        #expect(await app.answer(.settings).settings?.leadMinutes == 0)
        let reply = await app.answer(.change(.leadMinutes(10)))
        #expect(reply.settings?.leadMinutes == 10 && app.settings.leadMinutes == 10)
        #expect(await app.answer(.change(.ringsOnPhone(false))).state.status?.ringsOnPhone == false)
        _ = await app.answer(.setLeadTime(id: "gone", minutes: 5))
    }

    @Test func aMeetingKeepsItsOwnAlarmTime() async {
        await app.setLeadTime(minutes: 10, for: "gone")
        await app.setLeadTime(minutes: 100_000, for: "gone")
        #expect(app.deliveryIssues.contains { $0.contains("couldn't be saved") })
        await app.setLeadTime(minutes: nil, for: "gone")
        for index in 0..<30 { app.reportIssue("\(index)") }
        #expect(app.deliveryIssues.count == 20)
    }

    // MARK: The same on every device

    @Test func meetingsThatStartTogetherEachHaveTheirJoin() async throws {
        app.outcome = outcome([line("First", 0, link: true), line("Second", 0, link: true)])
        app.ringing = [RingingAlarm(id: UUID(), memberIDs: ["First", "Second"], snoozeMinutes: 5)]
        let host = try ScreenHost(RingingAlarmView(coordinator: app))
        defer { host.close() }
        for title in ["First", "Second"] { #expect(await host.shows("Join \(title) with Zoom"), "\(host.labels)") }
    }

    @Test func hiddenTitlesStayOffTheRingingScreen() async throws {
        app.settings.snapshotShowsTitles = false
        app.outcome = outcome([line("Secret", 0, link: true)])
        app.ringing = [RingingAlarm(id: UUID(), memberIDs: ["Secret"], snoozeMinutes: 5)]
        let host = try ScreenHost(RingingAlarmView(coordinator: app))
        defer { host.close() }
        #expect(await host.shows("Meeting"))
        #expect(await host.shows("Join with Zoom"))
        #expect(!host.labels.contains { $0.contains("Secret") })
    }

    @Test func alarmsCanBeTurnedOffOnThisDevice() async throws {
        app.outcome = outcome([line("Next", soon)])
        let settings = try ScreenHost(SettingsView(coordinator: app), size: CGSize(width: 402, height: 4000))
        #expect(await settings.shows(deviceName == "iPhone" ? "Your Apple Watch rings with this iPhone" : "leave alarms to your other devices"))
        await settings.tap("Ring alarms on this \(deviceName)")
        settings.close()
        #expect(!app.settings.ringsOnThisDevice)
        #expect(!app.isPaused, "A choice for this device, not a pause that goes to the others")
        #expect(app.configuration.paused)
        #expect(app.watchState.status?.ringsOnPhone == false)
        let today = try ScreenHost(TodayView(coordinator: app))
        defer { today.close() }
        #expect(await today.shows("Alarms are off on this \(deviceName)"))
        #expect(!today.labels.contains("Pause alarms"))
        // The meetings say the same: a pause would need "Resume".
        app.outcome = outcome([line("Next", soon, paused: true), line("Later", 2 * soon, paused: true)])
        #expect(await today.shows("Alarm off"))
        #expect(!today.labels.contains { $0.contains("Paused") }, "\(today.labels)")
        await today.tap("Turn on")
        #expect(app.settings.ringsOnThisDevice && !app.configuration.paused)
    }

    @Test func alarmsArePausedBesideTheRefreshButton() async throws {
        app.outcome = outcome([line("Next", 1)])
        for screen in [AnyView(TodayView(coordinator: app)), AnyView(UpcomingView(coordinator: app))] {
            let host = try ScreenHost(screen)
            #expect(await host.shows("Pause alarms"))
            host.close()
        }
    }

    /// A button that is disabled or becomes a spinner makes iOS build the
    /// toolbar again: on an iPhone Duo its glass flashed over half the screen.
    @Test func theRefreshButtonStaysTheSameDuringACheck() async throws {
        app.outcome = outcome([line("Next", 1)])
        for screen in [AnyView(TodayView(coordinator: app)), AnyView(UpcomingView(coordinator: app))] {
            let host = try ScreenHost(screen)
            defer { host.close() }
            #expect(await host.isEnabled("Refresh calendars and alarms"))
            app.isReconciling = true
            defer { app.isReconciling = false }
            try await Task.sleep(for: .milliseconds(200))
            #expect(await host.isEnabled("Refresh calendars and alarms"))
        }
    }

    @Test func oneTapChecksOnce() async throws {
        var checks = 0
        let host = try ScreenHost(RefreshButton {
            checks += 1
            try? await Task.sleep(for: .milliseconds(300))
        })
        defer { host.close() }
        await host.tap("Refresh calendars and alarms")
        await host.tap("Refresh calendars and alarms")
        #expect(checks == 1, "The second tap came during the first check")
        try await Task.sleep(for: .milliseconds(400))
        await host.tap("Refresh calendars and alarms")
        #expect(checks == 2)
    }

    @Test func settingsUseTheSharedWords() async throws {
        app.calendarAccessGranted = false
        app.alarmAuthorized = false
        let screen = try ScreenHost(SettingsView(coordinator: app), size: CGSize(width: 402, height: 4000))
        defer { screen.close() }
        for text in ["Alarm time", "Send problem reports", "Allow"] { #expect(await screen.shows(text), "\(text)") }
        #expect(!screen.labels.contains { $0.contains("Advance notice") || $0.contains("Grant") || $0.contains("Arm ") })
        let status = try ScreenHost(SyncHealthView(coordinator: app))
        defer { status.close() }
        for text in ["Status", "Problems", "Check now"] { #expect(await status.shows(text), "\(text)") }
    }

    @Test func aRunningMeetingStaysOnTodayWithItsJoin() async throws {
        app.outcome = outcome([line("Started", -0.2, link: true)])
        let screen = try ScreenHost(TodayView(coordinator: app))
        defer { screen.close() }
        #expect(await screen.shows("Join Started"))
        #expect(!screen.labels.contains { $0.contains("No meetings left") })
    }

    @Test func joiningTheNextMeetingNeedsALink() async throws {
        #expect(await app.joinNext(in: [line("Plain", 1)], now: now) == false)
    }
}

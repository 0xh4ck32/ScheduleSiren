import AppKit
import MeetingAlarmCore
import SwiftUI
import Testing

/// Holds a view in a window that never reaches the screen, and presses its
/// controls through their accessibility elements.
@MainActor
final class MacScreen {
    private let window: NSWindow

    /// SwiftUI only builds its accessibility tree when something asks for it.
    private static let turnOnAccessibility: Void = NSApplication.shared.accessibilitySetValue(
        true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))

    init(_ view: some View, size: CGSize = CGSize(width: 560, height: 1600)) {
        Self.turnOnAccessibility
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    /// Kept in TEST_RUNNER_MAC_IMAGES, when that names a folder.
    func save(_ name: String, dark: Bool = false) throws {
        guard let folder = ProcessInfo.processInfo.environment["MAC_IMAGES"], let view = window.contentView else { return }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        view.layoutSubtreeIfNeeded()
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: name + ".png"))
    }

    private func elements() -> [NSObject] {
        window.contentView?.layoutSubtreeIfNeeded()
        var found: [NSObject] = [], seen = Set<ObjectIdentifier>()
        func visit(_ object: NSObject) {
            guard seen.insert(ObjectIdentifier(object)).inserted else { return }
            found.append(object)
            for case let child as NSObject in Self.read(object, "accessibilityChildren") as? [Any] ?? [] { visit(child) }
            (object as? NSView)?.subviews.forEach(visit)
        }
        if let view = window.contentView { visit(view) }
        return found
    }

    /// Elements come in many classes; all answer the same selectors.
    private static func read(_ object: NSObject, _ name: String) -> Any? {
        let selector = Selector(name)
        return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
    }

    private static func texts(_ object: NSObject) -> [String] {
        ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { read(object, $0) as? String }
    }

    var texts: [String] { elements().flatMap(Self.texts).filter { !$0.isEmpty } }

    func shows(_ text: String) async -> Bool {
        for _ in 0..<40 {
            if texts.contains(where: { $0.contains(text) }) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    func press(_ label: String, sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0..<40 {
            let all = elements()
            let controls = all.enumerated().compactMap { index, element -> NSObject? in
                guard Self.texts(element).contains(label) else { return nil }
                // A switch has no name of its own: its label comes just before it.
                let isText = Self.read(element, "accessibilityRole") as? String == "AXStaticText"
                guard isText else { return element }
                return all.dropFirst(index + 1).prefix(2).first { Self.read($0, "accessibilityRole") as? String == "AXCheckBox" }
            }
            if let control = controls.first {
                // A switch answers "false" although it changes, so tests
                // check what the press did.
                typealias Press = @convention(c) (NSObject, Selector) -> Bool
                let press = #selector(NSAccessibilityProtocol.accessibilityPerformPress)
                _ = unsafeBitCast(control.method(for: press), to: Press.self)(control, press)
                try? await Task.sleep(for: .milliseconds(80))
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("\(label) can't be pressed. There is: \(texts)", sourceLocation: sourceLocation)
    }
}

/// Redraws with the coordinator, as the settings window does.
private struct Hours: View {
    @ObservedObject var app: MacCoordinator
    var body: some View { WorkingHoursPage(hours: app.setting(\.workingHours)).formStyle(.grouped) }
}

/// The Mac's windows and menu with their own settings and fictional
/// meetings. Nothing is shown, and no real calendar or login item is touched.
@Suite(.serialized) @MainActor
struct MacScreenTests {
    @Test func theMenuTurnsAlertsOffAndOnAndPauses() async {
        let rig = Rig(titles: ["Fictional"], startsIn: 900)
        await rig.app.check()
        let menu = MacScreen(MenuView(coordinator: rig.app), size: CGSize(width: 360, height: 500))
        #expect(await menu.shows("Fictional"))
        await menu.press("Alert for Fictional")
        #expect(await rig.waits { rig.app.outcome?.lines.first?.isAlarmOffByUser == true })
        await rig.app.setPaused(true, until: Date() + 3600)
        #expect(await menu.shows("Alerts are paused until"))
        await menu.press("Resume")
        #expect(await rig.waits { !rig.app.isPaused })
        rig.app.settings.alertsOnMac = false
        await rig.app.check()
        #expect(await menu.shows("Alerts are off on this Mac."))
        #expect(await menu.shows("Alert off"))
        await menu.press("Turn on")
        #expect(rig.app.settings.alertsOnMac)
    }

    /// The window shows the iPhone's Today: the next meeting, then the rest.
    @Test func theWindowShowsTodayAndTurnsAnAlertOff() async throws {
        let rig = Rig(titles: ["Fictional"], startsIn: 900)
        await rig.app.check()
        let today = MacScreen(TodayPage(coordinator: rig.app), size: CGSize(width: 860, height: 600))
        #expect(await today.shows("Fictional"))
        #expect(await today.shows("Remaining today"))
        #expect(await today.shows("Nothing else today."))
        await today.press("Alert for Fictional")
        #expect(await rig.waits { rig.app.outcome?.lines.first?.isAlarmOffByUser == true })
        #expect(await today.shows("Alert off"))
        #expect(!today.texts.contains { $0.localizedCaseInsensitiveContains("alarm") && !$0.contains("Schedule Siren") }, "The Mac says alert")
    }

    @Test func theWindowShowsTheComingDaysAndAMeetingsDetails() async throws {
        let rig = Rig(titles: ["Fictional"], startsIn: 2 * 24 * 3600)
        await rig.app.check()
        let upcoming = MacScreen(UpcomingPage(coordinator: rig.app, selectedID: .constant(nil)), size: CGSize(width: 860, height: 600))
        #expect(await upcoming.shows("1 alert in the next 7 days"))
        #expect(await upcoming.shows("Fictional"))
        #expect(await upcoming.shows("Alerts you at"), "The details of the first meeting are open")
        #expect(!upcoming.texts.contains { $0.contains("will ring") || $0.contains("Alarm ") })
        await upcoming.press("Show an alert")
        #expect(await rig.waits { rig.app.outcome?.lines.first?.isAlarmOffByUser == true })
        #expect(await upcoming.shows("No alerts in the next 7 days"))
    }

    @Test func aMeetingCanHaveItsOwnAlertTime() async throws {
        let rig = Rig(titles: ["Fictional"], startsIn: 7200)
        await rig.app.check()
        let id = try #require(rig.app.outcome?.lines.first?.id)
        await rig.app.setLeadTime(minutes: 30, for: id)
        let line = try #require(rig.app.outcome?.lines.first)
        #expect(line.leadOverride?.minutes == 30 && line.isVerified)
        #expect(line.plannedAlarmDate == line.startDate - 1800)
        await rig.app.setLeadTime(minutes: nil, for: id)
        #expect(rig.app.outcome?.lines.first?.leadOverride == nil)
    }

    @Test func theWindowSaysWhyNothingIsListed() async {
        let refused = Rig(permissions: MacPermissions(status: { .denied }))
        await refused.app.check()
        let empty = Rig(titles: [])
        await empty.app.check()
        for (app, text) in [(refused.app, "can't see your calendar"), (empty.app, "No meetings")] {
            #expect(await MacScreen(TodayPage(coordinator: app)).shows(text))
            #expect(await MacScreen(UpcomingPage(coordinator: app, selectedID: .constant(nil))).shows(text))
        }
    }

    @Test func detailsShowPlacePeopleAndNotes() async throws {
        let meeting = DemoCalendar.meetings[1]
        let rig = Rig(startsIn: 900)
        await rig.app.check()
        var opened: [URL] = []
        rig.app.openLink = { opened.append($0) }
        let line = AgendaLine(
            id: "demo", title: meeting.title, startDate: meeting.startDate, decision: .eligible, plannedAlarmDate: meeting.startDate,
            isFallbackToStart: false, isVerified: true, joinLink: meeting.joinLink, endDate: meeting.endDate, info: meeting.info)
        let details = MacScreen(MeetingDetailsList(line: line, now: Date(), coordinator: rig.app).background(Theme.page), size: CGSize(width: 440, height: 1100))
        for text in ["(1 hr)", "200 Example Street", "Alex Example", "Organizer", "You Example (you)", "Maybe", "No reply", "Declined", "Room", "Bring the sketches"] {
            #expect(await details.shows(text), "\(text): \(details.texts)")
        }
        try details.save("details")
        try details.save("details-dark", dark: true)
        #expect(rig.app.mapsApps == [.apple, .google], "Waze's link shows no address on a computer")
        let place = try #require(line.info.place)
        rig.app.open(try #require(MapsApp.google.url(for: place)))
        #expect(opened.map { $0.host() } == ["www.google.com"])
    }

    @Test func longListsAndNotesUnfold() async throws {
        let many = (1...12).map { EventPerson(name: "Person \($0)", reply: .accepted) }
        let people = MacScreen(Form { PeopleSection(people: many) }.formStyle(.grouped))
        #expect(await people.shows("Person 6"))
        #expect(!people.texts.contains { $0.contains("Person 12") })
        await people.press("Show all 12")
        #expect(await people.shows("Person 12"))
        let notes = MacScreen(Form { NotesSection(notes: String(repeating: "Line\n", count: 30)) { _ in } }.formStyle(.grouped))
        await notes.press("Show more")
        #expect(await notes.shows("Show less"))
    }

    @Test func aMeetingClickedInTheMenuOpensInTheWindow() async throws {
        let rig = Rig(titles: ["First", "Second"], startsIn: 900)
        await rig.app.check()
        let line = try #require(rig.app.outcome?.lines.last)
        rig.app.showDetails(of: line)
        #expect(rig.app.windowRequests == 1)
        let window = MacScreen(MainView(coordinator: rig.app), size: CGSize(width: 940, height: 660))
        #expect(await window.shows("Alerts you at"))
        #expect(await rig.waits { rig.app.requestedMeetingID == nil }, "Asked for once only")
    }

    @Test func theMenuOpensTheWindow() async {
        let rig = Rig(startsIn: 900)
        await rig.app.check()
        await MacScreen(MenuView(coordinator: rig.app)).press("All meetings")
        #expect(rig.app.windowRequests == 1)
    }

    @Test func theWholeWindowRenders() async throws {
        let rig = Rig(calendar: DemoCalendar())
        await rig.app.check()
        for (page, name, text) in [(MainView.Page.today, "today", "Remaining today"), (.upcoming, "upcoming", "Roadmap")] {
            let screen = MacScreen(MainView(coordinator: rig.app, page: page), size: CGSize(width: 980, height: 660))
            #expect(await screen.shows(text))
            try screen.save("window-\(name)-light")
            try screen.save("window-\(name)-dark", dark: true)
        }
        let line = try #require(rig.app.outcome?.lines.first { $0.title == "Roadmap" })
        let details = MacScreen(MeetingDetailsList(line: line, now: rig.app.now, coordinator: rig.app).background(Theme.page), size: CGSize(width: 440, height: 460))
        #expect(await details.shows("Alert for this meeting"))
        try details.save("window-details-light")
    }

    @Test func theMenuAsksForWhatIsMissing() async {
        let refused = Rig(permissions: MacPermissions(status: { .denied }, ask: { false }))
        var opened = 0
        refused.app.openCalendarPrivacy = { opened += 1 }
        await refused.app.check()
        let menu = MacScreen(MenuView(coordinator: refused.app))
        #expect(await menu.shows("can't see your calendar"))
        await menu.press("Allow")
        #expect(opened == 1)
        let new = Rig { $0.onboardingCompleted = false }
        #expect(await MacScreen(MenuView(coordinator: new.app)).shows("Finish setting up"))
        let away = Rig(startsIn: 900) { $0.skippedAlerts = [SkippedAlert(date: Date(), title: "Team sync", start: Date(), code: nil)] }
        await away.app.check()
        #expect(await MacScreen(MenuView(coordinator: away.app)).shows("No alerts while you were away"))
    }

    /// The meetings are lines of their own, after the ones still ahead, and
    /// the notice goes when it is closed, until another alert is left out.
    @Test func whatTheMacLeftOutIsAListThatCanBeClosed() async throws {
        func skipped(_ title: String, hoursAgo: Double) -> SkippedAlert {
            SkippedAlert(date: Date().addingTimeInterval(-1), title: title, start: Date() - hoursAgo * 3600, code: nil)
        }
        let long = "Fictional review and planning of the upcoming quarter with every team "
        let rig = Rig(startsIn: 900) { $0.skippedAlerts = [skipped(long, hoursAgo: 3), skipped("Team sync", hoursAgo: 2), skipped("Standup", hoursAgo: 1)] }
        await rig.app.check()
        let menu = MacScreen(MenuView(coordinator: rig.app).background(Theme.page), size: CGSize(width: 360, height: 420))
        #expect(await menu.shows("No alerts while you were away"))
        let texts = menu.texts
        let next = try #require(texts.firstIndex { $0.contains("Fictional") && !$0.contains("review") })
        let notice = try #require(texts.firstIndex { $0.contains("No alerts while") })
        #expect(next < notice, "\(texts)")
        #expect(texts.contains { $0.contains("Team sync") } && !texts.contains { $0.contains("more") })
        try menu.save("menu-away")
        try menu.save("menu-away-dark", dark: true)
        await menu.press("Close")
        #expect(await rig.waits { !menu.texts.contains { $0.contains("while you were away") } })
        #expect(rig.app.skippedToday == 3, "Status in Settings still counts them")
        rig.app.settings.skippedAlerts.append(SkippedAlert(date: Date().addingTimeInterval(1), title: "Another", start: Date(), code: nil))
        await rig.app.check()
        #expect(await menu.shows("Another"))
        #expect(!menu.texts.contains { $0.contains("Team sync") })
    }

    /// Whoever set up an older build is asked in the menu, once.
    @Test(arguments: [("Send reports", true), ("Don't send", false)])
    func theMenuAsksWhoWasNeverAsked(answer: String, sends: Bool) async {
        let rig = Rig(startsIn: 900) { $0.defaults.removeObject(forKey: "settings.sendsProblemReports.v1") }
        await rig.app.check()
        let menu = MacScreen(MenuView(coordinator: rig.app))
        #expect(await menu.shows("Send problem reports?"))
        try? menu.save("menu-reports")
        await menu.press(answer)
        #expect(rig.app.settings.problemReportChoice == sends)
        #expect(await rig.waits { !menu.texts.contains("Send problem reports?") })
    }

    @Test func theMenuBarLabelShowsTheState() async {
        for (configure, calendar) in [({ _ in }, true), ({ $0.alarmsPaused = true }, true), ({ _ in }, false)] as [((SettingsStore) -> Void, Bool)] {
            let rig = Rig(permissions: MacPermissions(status: { calendar ? .fullAccess : .denied }), startsIn: 900, configure: configure)
            await rig.app.check()
            let image = ImageRenderer(content: MenuBarLabel(coordinator: rig.app)).nsImage
            #expect((image?.size.width ?? 0) > 10)
        }
    }

    /// The licenses of the code we ship ask for their text in every copy.
    @Test func theLicensesOfTheShippedCodeCanBeRead() async throws {
        let page = MacScreen(AcknowledgmentsView(), size: CGSize(width: 500, height: 480))
        #expect(await page.shows("Apple Public Source License 2.0"))
        #expect(await page.shows("Copyright (c) 2015 Sentry"))
        let text = Acknowledgments.paragraphs.joined(separator: "\n")
        for owner in ["Karl Stenerud", "YANDEX LLC", "Facebook, Inc.", "Torch Mobile, Inc.", "APPLE PUBLIC SOURCE LICENSE"] {
            #expect(text.contains(owner))
        }
        let project = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "project.yml"), encoding: .utf8)
        let version = try #require(project.firstMatch(of: /getsentry\/sentry-cocoa\s+exactVersion: (\S+)/)).1
        #expect(Acknowledgments.paragraphs.first == "Sentry \(version)", "Run tools/acknowledgments.py after changing Sentry's version")
    }

    @Test func settingsAreSavedAsTheyChange() async {
        let rig = Rig(startsIn: 900)
        let general = MacScreen(GeneralSettings(coordinator: rig.app).formStyle(.grouped))
        await general.press("Show alerts on this Mac")
        #expect(!rig.app.settings.alertsOnMac)
        await general.press("Send problem reports")
        #expect(rig.app.settings.sendsProblemReports)
        #expect(await general.shows("Privacy policy"))
        #expect(await general.shows("Acknowledgments…"))
        await general.press("Remove shortcut")
        #expect(rig.app.settings.joinShortcut == nil)
        let alerts = MacScreen(AlertSettings(coordinator: rig.app).formStyle(.grouped))
        await alerts.press("Use each event's own alert times")
        #expect(rig.app.settings.usesEventAlerts)
        await alerts.press("Show meeting titles in alerts and widgets")
        #expect(!rig.app.settings.snapshotShowsTitles)
    }

    @Test func settingsAndSetupOfferTheVolume() async {
        let rig = Rig(startsIn: 900) { $0.volume = .low }
        #expect(await MacScreen(AlertSettings(coordinator: rig.app).formStyle(.grouped)).shows("Low"))
        let new = Rig { $0.onboardingCompleted = false }
        #expect(await MacScreen(SetupView(coordinator: new.app, step: .alerts)).shows("Medium"))
    }

    @Test func meetingChoicesAreSavedAsTheyChange() async {
        let rig = Rig(startsIn: 900) { $0.excludedKeywords = ["lunch"]; $0.selectedCalendarIDs = [] }
        let screen = MacScreen(MeetingSettings(coordinator: rig.app).formStyle(.grouped))
        #expect(await screen.shows("No calendars selected"))
        await screen.press("Remove lunch")
        #expect(rig.app.settings.excludedKeywords.isEmpty)
        await screen.press("Only meetings with other people")
        #expect(rig.app.settings.requiresOtherAttendees)
        await screen.press("Include declined invitations")
        #expect(rig.app.settings.includesDeclined)
        #expect(!screen.texts.contains { $0.contains("time for all-day events") })
        await screen.press("Include all-day events")
        #expect(rig.app.settings.includesAllDay)
        #expect(await screen.shows("Alert time for all-day events"))
        await screen.press("Alert for all calendars")
        #expect(rig.app.settings.selectedCalendarIDs == nil)
        let hours = MacScreen(Hours(app: rig.app))
        await hours.press("Only during these hours")
        #expect(rig.app.settings.workingHours?.weekdays == [2, 3, 4, 5, 6])
        #expect(await hours.shows("Days"))
        #expect(WorkingHoursPage.summary(rig.app.settings.workingHours) != "Any time")
    }

    @Test func statusSaysWhetherAlertsWork() async {
        let rig = Rig(startsIn: 900)
        let screen = MacScreen(StatusSettings(coordinator: rig.app).formStyle(.grouped))
        #expect(await screen.shows("Not checked yet"))
        await screen.press("Check now")
        #expect(await screen.shows("Ready"))
        await rig.app.setPaused(true)
        #expect(await screen.shows("Paused"))
        let refused = Rig(permissions: MacPermissions(status: { .denied }))
        await refused.app.check()
        #expect(await MacScreen(StatusSettings(coordinator: refused.app).formStyle(.grouped)).shows("Problems"))
        #expect(await MacScreen(MacSettingsView(coordinator: rig.app)).shows("Show alerts on this Mac"))
    }

    @Test func setupLeadsFromWelcomeToAlerts() async {
        let rig = Rig(permissions: MacPermissions(status: { .notDetermined }, ask: { true })) { $0.onboardingCompleted = false }
        let choices = ["work", "home"].map { CalendarService.CalendarChoice(id: $0, title: $0.capitalized, sourceName: "Fictional") }
        let screen = MacScreen(SetupView(coordinator: rig.app, readChoices: { choices }))
        await screen.press("Get started")
        #expect(await screen.shows("Why “Full Access”?"))
        #expect(!screen.texts.contains("Not now"))
        await screen.press("Continue")
        #expect(await screen.shows("Your alerts"))
        #expect(await screen.shows("Sound"))
        await screen.press("Continue")
        #expect(await screen.shows("Your next 7 days"))
        #expect(await screen.shows("Fictional"))
        #expect(rig.app.outcome == nil, "Nothing is set yet")
        await screen.press("Choose calendars")
        #expect(await screen.shows("Which calendars alert?"))
        await screen.press("Home — Fictional, No meetings in the next 7 days")
        await screen.press("Done")
        #expect(await screen.shows("1 of 2"))
        #expect(await rig.waits { rig.app.settings.selectedCalendarIDs == ["work"] })
        var loginItem: Bool?
        rig.app.changeLoginItem = { loginItem = $0; return true }
        await screen.press("Turn on alerts")
        #expect(await rig.waits { !rig.app.needsSetup && rig.app.outcome != nil })
        #expect(loginItem == true)
    }

    /// "Turn on alerts" would turn nothing on.
    @Test func setupWithoutCalendarAccessSaysWhatIsMissing() async {
        let rig = Rig(permissions: MacPermissions(status: { .notDetermined }, ask: { false })) { $0.onboardingCompleted = false }
        var opened = 0
        rig.app.openCalendarPrivacy = { opened += 1 }
        let screen = MacScreen(SetupView(coordinator: rig.app, readChoices: { [] }))
        await screen.press("Get started")
        await screen.press("Continue")
        #expect(await screen.shows("quit Schedule Siren (⌘Q) and open it again"))
        #expect(opened == 0)
        await screen.press("Open System Settings")
        #expect(opened == 1)
        await screen.press("Continue without calendar")
        await screen.press("Continue")
        #expect(await screen.shows("Setup isn't finished"))
        #expect(!screen.texts.contains("Turn on alerts"))
        await screen.press("Open System Settings")
        #expect(opened == 2)
        await screen.press("Finish later")
        #expect(await rig.waits { !rig.app.needsSetup })
    }

    @Test func theAlertIsAnsweredWithItsButtons() async throws {
        let rig = Rig()
        await rig.app.check()
        #expect(await rig.waits { !rig.app.alerts.isEmpty })
        let alert = MacScreen(AlertView(coordinator: rig.app), size: CGSize(width: 1400, height: 900))
        #expect(await alert.shows("Fictional"))
        try await Task.sleep(for: .milliseconds(800)) // ignores input at first
        await alert.press("Snooze 5 minutes")
        #expect(await rig.waits { rig.app.alerts.isEmpty })
    }

    @Test func joinOpensTheLinkOfTheMeetingNearestToNow() async throws {
        let rig = Rig()
        var opened: [URL] = []
        rig.app.openLink = { opened.append($0) }
        #expect(!rig.app.joinNext(), "Nothing is known before the first check")
        await rig.app.check()
        #expect(rig.app.joinNext())
        #expect(await rig.waits { !rig.app.alerts.isEmpty })
        #expect(rig.app.joinNext(), "Joins from the alert and closes it")
        #expect(await rig.waits { rig.app.alerts.isEmpty })
        #expect(opened.map(\.host) == ["zoom.us", "zoom.us"])
    }

    @Test func theNotificationAnswersTheAlertToo() async throws {
        for action in [AlertNotifications.Action.snooze, .join] {
            let rig = Rig()
            var opened = 0
            rig.app.openLink = { _ in opened += 1 }
            await rig.app.check()
            #expect(await rig.waits { !rig.app.alerts.isEmpty })
            let id = try #require(rig.app.alerts.first).id
            rig.app.notificationAnswered(.open, alertID: id)
            rig.app.notificationAnswered(action, alertID: "another alert")
            #expect(!rig.app.alerts.isEmpty && opened == 0)
            rig.app.notificationAnswered(action, alertID: id)
            #expect(await rig.waits { rig.app.alerts.isEmpty })
            #expect(opened == (action == .join ? 1 : 0))
        }
    }

    @Test func aRefusedLoginItemIsExplained() async {
        let rig = Rig(startsIn: 900)
        rig.app.changeLoginItem = { _ in false }
        let screen = MacScreen(GeneralSettings(coordinator: rig.app).formStyle(.grouped))
        await screen.press("Open at login")
        #expect(await screen.shows("macOS didn't change the login setting"))
        #expect(!rig.app.opensAtLogin)
    }

    @Test func singleCalendarsCanBeChosen() async {
        let rig = Rig(startsIn: 900) { $0.selectedCalendarIDs = ["work"] }
        let choices = [CalendarService.CalendarChoice(id: "work", title: "Work", sourceName: "Fictional", meetingCount: 1),
                       CalendarService.CalendarChoice(id: "home", title: "Home", sourceName: "Fictional", meetingCount: 2)]
        let screen = MacScreen(MeetingSettings(coordinator: rig.app, choices: choices).formStyle(.grouped))
        await screen.press("Home — Fictional, 2 meetings in the next 7 days")
        #expect(rig.app.settings.selectedCalendarIDs == ["work", "home"])
        await screen.press("Work — Fictional, 1 meeting in the next 7 days")
        #expect(rig.app.settings.selectedCalendarIDs == ["home"])
    }

    @Test func aCustomAlertTimeIsChecked() async {
        for (text, expected, message) in [("25", 25, nil), ("soon", nil, "whole number"), ("9999", nil, "Enter 0")] as [(String, Int?, String?)] {
            var minutes: Int?
            let picker = LeadTimePicker(
                title: "Alert time", minutes: Binding(get: { minutes }, set: { minutes = $0 }), isCustom: true, customText: text)
            let screen = MacScreen(Form { picker }.formStyle(.grouped))
            await screen.press("Set time")
            #expect(minutes == expected)
            if let message { #expect(await screen.shows(message)) }
        }
    }

    @Test func demoMeetingsAreFictionalAndAroundNow() throws {
        let meetings = try DemoCalendar().fetchOccurrences(from: Date() - 3600, to: Date() + 7200, calendarIDs: nil)
        #expect(meetings.map(\.title) == ["Morning Sync", "Design Review", "Lunch", "1:1 with Alex"])
    }

    @Test func shortcutsAnswerOrSayWhySetupIsMissing() async {
        #expect(MacCoordinator.shared.needsSetup, "The test bundle has settings of its own")
        await #expect(throws: ShortcutError.self) { _ = try await NextMeetingIntent().perform() }
        await #expect(throws: ShortcutError.self) { _ = try await JoinNextMeetingIntent().perform() }
        await #expect(throws: ShortcutError.self) { _ = try await SyncAlarmsIntent().perform() }
        await #expect(throws: ShortcutError.self) { _ = try await PauseAlertsIntent().perform() }
        await #expect(throws: ShortcutError.self) { _ = try await ResumeAlertsIntent().perform() }
        #expect(MacShortcuts.appShortcuts.count == 5)
    }

    @Test func leadTimesAreNamed() {
        #expect([0, 1, 10].map(LeadTimeText.label) == ["At start", "1 minute before", "10 minutes before"])
        #expect(Set(AlarmSound.choices.map(\.name)).count == 4)
    }

    // MARK: The same on every device

    @Test func aMeetingCanHaveThreeAlerts() async {
        let rig = Rig(startsIn: 900) { $0.extraLeadMinutes = [5, 1] }
        #expect(await MacScreen(AlertSettings(coordinator: rig.app).formStyle(.grouped)).shows("Third alert"))
        rig.app.extraLead(0).wrappedValue = 10
        #expect(rig.app.settings.extraLeadMinutes == [10, 1], "The third one stays")
        rig.app.extraLead(1).wrappedValue = nil
        #expect(rig.app.settings.extraLeadMinutes == [10])
    }

    @Test func calendarsCanHaveTheirOwnAlertTime() async {
        let rig = Rig(startsIn: 900)
        #expect(await MacScreen(AlertSettings(coordinator: rig.app).formStyle(.grouped)).shows("Times by calendar"))
        let page = CalendarLeadPage(coordinator: rig.app, choices: [CalendarService.CalendarChoice(id: "work", title: "Work", sourceName: "Fictional")])
        #expect(await MacScreen(page.formStyle(.grouped)).shows("Work"))
    }

    @Test func statusCountsMissingAlertsAndSaysHowFarTheyReach() async {
        let rig = Rig(startsIn: 900)
        await rig.app.check()
        let screen = MacScreen(StatusSettings(coordinator: rig.app).formStyle(.grouped))
        for text in ["Alerts not set", "Alerts set through", "Notifications about problems"] { #expect(await screen.shows(text), "\(text)") }
    }

    @Test func aProblemIsAlsoANotificationWhileNoWindowIsOpen() async {
        let center = WarningStandIn()
        let rig = Rig(permissions: MacPermissions(status: { .denied }), warnings: center)
        await rig.app.check()
        #expect(center.delivered[WarningNotifications.problemID]?.content.title == "Your alerts need attention")
        #expect(center.pending.isEmpty, "The Mac may sleep all night without a check")
        await rig.app.check()
        #expect(center.posted == 1)
        rig.app.notificationAnswered(.open, alertID: WarningNotifications.problemID)
        #expect(rig.app.windowRequests == 1)
    }

    @Test func aPauseReadsTheSameAsOnTheIPhone() async {
        let rig = Rig(titles: ["Fictional"], startsIn: 900)
        await rig.app.setPaused(true)
        let menu = MacScreen(MenuView(coordinator: rig.app), size: CGSize(width: 360, height: 500))
        #expect(await menu.shows("Alerts are paused"))
        #expect(await menu.shows("There are no alerts until you resume."))
        #expect(await menu.shows("Alert for Fictional"), "The bell stays, in gray")
    }

    @Test func theMenuChecksTheCalendar() async {
        let rig = Rig(titles: ["Fictional"], startsIn: 900)
        let menu = MacScreen(MenuView(coordinator: rig.app), size: CGSize(width: 360, height: 500))
        // The menu may check by itself when it opens.
        #expect(await menu.shows("Check calendar now"))
        try? await Task.sleep(for: .milliseconds(300))
        let before = rig.app.lastCheck
        await menu.press("Check calendar now")
        #expect(rig.app.lastCheck != before)
        #expect(await menu.shows("Checked"))
    }

    @Test func aRunningMeetingStaysOnToday() async {
        let rig = Rig(startsIn: -300)
        await rig.app.check()
        #expect(await MacScreen(TodayPage(coordinator: rig.app)).shows("Join Fictional"))
    }

    @Test func theAlertIsStopped() async {
        let now = Date()
        let alert = ActiveAlert(id: "a", meetings: [.init(id: "1", title: "Fictional", start: now)], now: now)
        let screen = MacScreen(AlertContent(alerts: [alert], snoozeMinutes: 5), size: CGSize(width: 1400, height: 900))
        #expect(await screen.shows("Stop"))
        #expect(!screen.texts.contains("Dismiss"))
    }

    @Test func anAllDayEventAlertsAtItsOwnTime() async throws {
        let midnight = Calendar.current.startOfDay(for: Date()), day: TimeInterval = 86400
        let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: midnight))
        let rig = Rig(calendar: FictionalCalendar(meetings: [
            MeetingOccurrence(id: "day", title: "Offsite", startDate: tomorrow, endDate: tomorrow + day - 1, isAllDay: true, isMarkedFree: true),
        ])) { $0.includesAllDay = true }
        await rig.app.check()
        let line = try #require(rig.app.outcome?.lines.first)
        #expect(line.isVerified && line.plannedAlarmDate == Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow))

        let menu = MacScreen(MenuAgenda(lines: [line], now: Date()), size: CGSize(width: 360, height: 120))
        #expect(await menu.shows("All-day"))
        #expect(await menu.shows("Alert \(try #require(line.ringText(.verified)))"))
        let alert = ActiveAlert(id: "a", meetings: [.init(id: "day", title: "Offsite", start: line.startDate, end: line.endDate, isAllDay: true)], now: Date())
        let screen = MacScreen(AlertContent(alerts: [alert], snoozeMinutes: 5), size: CGSize(width: 1400, height: 900))
        #expect(await screen.shows("Today"))
        #expect(await screen.shows("All-day"))
    }

    @Test func meetingFiltersAreExplained() async {
        let rig = Rig(startsIn: 900)
        #expect(await MacScreen(MeetingSettings(coordinator: rig.app).formStyle(.grouped)).shows("invitations you answered Maybe"))
    }
}

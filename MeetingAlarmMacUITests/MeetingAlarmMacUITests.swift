import XCTest

/// Drives the real Mac app with fictional meetings and settings of its own
/// (`-MADemo`). Run with tools/mactest.sh; it takes over the pointer.
@MainActor
final class MeetingAlarmMacUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        // Going on shows every problem of a run, which costs a password each.
        continueAfterFailure = ProcessInfo.processInfo.environment["KEEP_GOING"] == "1"
        app = XCUIApplication()
        // Without this, the test runner crashes when it clicks in a window.
        _ = CGMainDisplayID()
    }

    override func tearDown() async throws {
        app.terminate()
    }

    /// Keeps what the app shows, and nothing else on the screen.
    private func fail(_ what: String) {
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "elements, \(what)"
        tree.lifetime = .keepAlways
        add(tree)
        XCTFail(what)
    }

    // MARK: - Menu

    func testMenuListsMeetingsAndSwitchesAnAlertOff() {
        launch()
        openMenu()
        see("Design Review", within: 10)
        for title in ["1:1 with Alex", "Lunch"] { XCTAssertTrue(shows(title), title) }
        XCTAssertFalse(shows("Roadmap"), "Tomorrow's meeting isn't listed")
        let bell = control("Alert for Design Review")
        XCTAssertEqual(isOn(bell), true)
        bell.click()
        waitUntil("The alert is off") { self.isOn(self.control("Alert for Design Review")) == false }
        control("Alert for Design Review").click()
        waitUntil("The alert is on again") { self.isOn(self.control("Alert for Design Review")) == true }
        control("Join Design Review").click()
        control("Check calendar now").click()
        see(startingWith: "Checked", within: 5)
    }

    func testPausingAndResuming() {
        launch()
        openMenu()
        for (choice, notice) in [("For 1 hour", "Alerts are paused until"), ("For the rest of today", "Alerts are paused until"), ("Until I resume", "Alerts are paused.")] {
            control("Pause alerts").click()
            app.menuItems[choice].firstMatch.click()
            reopenMenuIfClosed()
            see(startingWith: notice, within: 5)
            control("Resume").click()
            waitUntil("Resumed") { !self.shows(startingWith: notice) }
        }
        control("Open at login").click()
        waitUntil("The login notice is gone") { !self.shows(startingWith: "No alerts after a restart") }
    }

    func testASharedPauseShowsEveryDevice() {
        launch("-MAPauseDevices")
        openMenu()
        control("Pause alerts").click()
        app.menuItems["Until a date…"].firstMatch.click()
        button("Pause").click()
        reopenMenuIfClosed()
        see(startingWith: "Alerts are paused until", within: 5)
        see("iPhone, paused", within: 15)
        // It has 8 seconds to answer, and the app looks every 5 seconds.
        see("iPad, may still ring", within: 15)
        see(containing: "Open Schedule Siren there to pause it", within: 5)
        control("iPad, may still ring").click()
        // It names only another device as the one that paused.
        see(containing: "Open Schedule Siren there to pause it", within: 5)
        XCTAssertFalse(shows(containing: "Paused on your"))
        control("Resume").click()
        waitUntil("Resumed") { !self.shows(startingWith: "Alerts are paused") }
        openSettings("General")
        XCTAssertTrue(shows("Share pauses with my devices"))
    }

    func testTheBellOpensTheMenu() throws {
        launch()
        // Full menu bars hide items; nothing is wrong with the app then.
        guard let bell = bell() else { throw XCTSkip("macOS doesn't show the bell on this screen") }
        bell.click()
        waitUntil("The menu opens beside the window") { self.app.buttons.matching(self.named("Quit", [.button])).count == 2 }
    }

    // MARK: - Window

    func testOpeningTheAppAgainShowsTodayAndUpcoming() throws {
        app.launchArguments = ["-MADemo", "-MAReset", "-MAMute", "-MAInUse"]
        app.launch()
        XCTAssertFalse(app.windows.firstMatch.waitForExistence(timeout: 3), "No window opens by itself")
        let running = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.0xh4ck32.schedulesiren").first?.bundleURL)
        NSWorkspace.shared.openApplication(at: running, configuration: NSWorkspace.OpenConfiguration())
        see("Remaining today", within: 10)
        // The next meeting is on the big card, the rest are rows.
        XCTAssertTrue(shows("Design Review") && lists("1:1 with Alex") && !lists("Roadmap"), "Only today's meetings")
        openPage("Upcoming")
        waitUntil("Roadmap is listed") { self.lists("Roadmap") }
        see("3 alerts in the next 7 days", within: 5)
        control("Alert for Roadmap").click()
        see("2 alerts in the next 7 days", within: 5)
        meeting("Roadmap").map(click)
        // The details' switch has no name of its own on the Mac.
        waitUntil("Roadmap's details are open") {
            self.shows("Show an alert") && self.isOn(self.app.windows.firstMatch.switches.firstMatch) == false
        }
        openPage("Today")
        see("Remaining today", within: 5)
    }

    /// Regression: the link of a widget also opened the setup window.
    func testAWidgetsLinkOpensOnlyTheWindow() throws {
        app.launchArguments = ["-MADemo", "-MAReset", "-MAMute", "-MAInUse"]
        app.launch()
        let running = try XCTUnwrap(NSRunningApplication.runningApplications(withBundleIdentifier: "com.0xh4ck32.schedulesiren").first?.bundleURL)
        let link = try XCTUnwrap(URL(string: "schedulesiren://refresh"))
        NSWorkspace.shared.open([link], withApplicationAt: running, configuration: NSWorkspace.OpenConfiguration())
        see("Remaining today", within: 10)
        XCTAssertEqual(app.windows.count, 1)
        XCTAssertFalse(shows("Never miss a meeting"))
    }

    func testTheMenuOpensTheWindow() {
        launch()
        openMenu()
        control("All meetings").click()
        see("Remaining today", within: 10)
    }

    func testAMeetingInTheMenuOpensItsDetails() {
        launch()
        openMenu()
        see("Design Review", within: 10)
        button("Design Review").click()
        see(containing: "Alex Example, Organizer", within: 10)
    }

    func testDetailsOfTodaysMeetings() {
        openWindow()
        for (title, text) in [("Lunch", "This event is marked Free"), ("Morning Sync", "This meeting has started, so there won't be an alert.")] {
            openDetails(title)
            see(startingWith: text, within: 5)
            button("Done").click()
            waitUntil("The details are closed") { !self.shows(startingWith: text) }
        }
    }

    func testAFreeEventIsTurnedOnForOnce() {
        launch()
        openMenu()
        let bell = control("Alert for Lunch")
        waitFor(bell, 10)
        XCTAssertEqual(isOn(bell), false)
        bell.click()
        waitUntil("Lunch is on") { self.isOn(self.control("Alert for Lunch")) == true }
        XCTAssertFalse(shows("Marked Free"))
        control("Alert for Lunch").click()
        see("Marked Free", within: 10)
    }

    func testAMeetingGetsItsOwnAlertTime() {
        openWindow()
        openPage("Upcoming")
        openDetails("Roadmap")
        see("Show an alert", within: 5)
        pick("10 minutes before", from: "Alert time")
        waitUntil("The meeting has its own time") { self.choice(of: "Alert time") == "10 minutes before" }
        see("Alerts you at", within: 5)
        toggle("Show an alert")
        waitUntil("A meeting without an alert has no time") { !self.shows("Alerts you at") }
        toggle("Show an alert")
        see("Alerts you at", within: 5)
        // The strip above the list leads to a day.
        let days = app.buttons.matching(NSPredicate(format: "label ENDSWITH ', no meetings'"))
        waitFor(days.firstMatch, 5)
        days.firstMatch.click()
        waitUntil("The day is chosen") { days.firstMatch.isSelected }
    }

    func testPausingInTheWindow() {
        openWindow()
        control("Pause alerts").click()
        app.menuItems["Until I resume"].firstMatch.click()
        see(startingWith: "Alerts are paused.", within: 5)
        openPage("Upcoming")
        openDetails("Roadmap")
        see(startingWith: "Alerts are paused or off.", within: 5)
        control("Resume").click()
        see("Show an alert", within: 5)
        control("Check calendar now").click()
        see(startingWith: "Calendar last checked at", within: 5)
    }

    func testQuit() {
        launch()
        openMenu()
        control("Quit").click()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10))
    }

    // MARK: - Alerts

    func testAnAlertIsSnoozed() {
        launch("-MARingSoon")
        waitFor(button("Snooze 5 minutes"), 25)
        XCTAssertTrue(shows("Design Review"))
        answer("Snooze 5 minutes")
        openMenu()
        see(startingWith: "Snoozed", within: 5)
    }

    func testAnAlertIsDismissedAndStaysAway() {
        launch("-MARingSoon")
        waitFor(button("Stop"), 25)
        answer("Stop")
        XCTAssertFalse(button("Stop").waitForExistence(timeout: 5), "It must not come back")
    }

    func testJoiningFromAnAlertClosesIt() {
        launch("-MARingSoon")
        waitFor(button("Join Design Review with Zoom"), 25)
        answer("Join Design Review with Zoom")
    }

    /// The demo's iPhone has no alarm for any meeting.
    func testAMissedAlertNamesTheMeetingUntilItIsClosed() {
        launch("-MARingSoon", "-MAAway", "-MAPauseDevices")
        openMenu()
        see(containing: "had no alarm for", within: 25)
        XCTAssertFalse(button("Stop").exists, "No alert while nobody uses the Mac")
        button("Close").click()
        waitUntil("The notice is gone") { !self.shows(containing: "had no alarm for") }
    }

    /// Control-Option-Command-J, which works in every app.
    func testTheKeyboardShortcutJoinsFromAnAlert() {
        launch("-MARingSoon")
        waitFor(button("Stop"), 25)
        button("Stop").typeKey("j", modifierFlags: [.control, .option, .command])
        XCTAssertTrue(button("Stop").waitForNonExistence(timeout: 10))
    }

    // MARK: - Settings

    func testGeneralSettings() {
        launch()
        openSettings("General")
        toggle("Show alerts on this Mac")
        toggle("Open at login")
        toggle("Send problem reports")
        pick("Countdown only", from: "Show")
        pick("Icon only", from: "Show")
        pick("Meeting title and countdown", from: "Show")
        button("⌃⌥⌘J").click()
        window.typeKey("k", modifierFlags: [.control, .option, .command])
        waitFor(button("⌃⌥⌘K"), 5)
        control("Remove shortcut").click()
        waitFor(button("None"), 5)
        button("None").click()
        window.typeKey(.escape, modifierFlags: [])
        waitFor(button("None"), 5)
        reveal(app.descendants(matching: .any).matching(named("Acknowledgments…", [.button, .link])).firstMatch).click()
        see("Copyright (c) 2015 Sentry", within: 5)
        button("Done").click()
        waitUntil("The licenses are closed") { !self.shows("Copyright (c) 2015 Sentry") }
        // The first switch is off now, so the menu offers to turn it on.
        openMenu()
        see("Alerts are off on this Mac.", within: 5)
        control("Turn on").click()
        waitUntil("Alerts are on") { !self.shows("Alerts are off on this Mac.") }
    }

    func testAlertSettings() {
        launch()
        openSettings("Alerts")
        pick("5 minutes before", from: "Alert time")
        pick("1 minute before", from: "Second alert")
        pick("Custom…", from: "Alert time")
        let field = app.textFields.firstMatch
        waitFor(field, 5)
        field.click()
        field.typeText("25")
        button("Set time").click()
        pick("10 minutes", from: "Snooze")
        pick("Low", from: "Volume")
        pick("The display I'm using", from: "Cover")
        toggle("Use each event's own alert times")
        toggle("Show meeting titles in alerts and widgets")
    }

    func testMeetingSettings() {
        launch()
        openSettings("Meetings")
        toggle("Alert for all calendars")
        see(containing: "Home", within: 5)
        toggle("Alert for all calendars")
        toggle("Include events marked Free")
        toggle("Include declined invitations")
        toggle("Include all-day events")
        see(containing: "Alert time for all-day events", within: 5)
        toggle("Include tentative and unanswered")
        toggle("Only meetings with other people")
        toggle("Only meetings with other people")
        let field = app.textFields.firstMatch
        reveal(field).click()
        field.typeText("Design\r")
        waitFor(control("Remove Design"), 5)
        // Both choices show in the menu.
        openMenu()
        waitUntil("Lunch is on") { self.isOn(self.control("Alert for Lunch")) == true }
        XCTAssertFalse(control("Alert for Design Review").exists)
    }

    func testACalendarGetsItsOwnTime() {
        launch()
        openSettings("Alerts")
        pick("1 minute before", from: "Second alert")
        pick("5 minutes before", from: "Third alert")
        reveal(window.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Times by calendar'")).firstMatch).click()
        waitUntil("The calendars are listed") { self.shows("Work") && self.shows("Home") }
        pick("10 minutes before", from: "Work")
        waitUntil("The calendar has its own time") { self.choice(of: "Work") == "10 minutes before" }
        XCTAssertEqual(choice(of: "Home"), "Default")
    }

    /// All demo meetings are in the calendar "Work".
    func testWithoutMeetingsEveryPageSaysSo() {
        launch()
        openSettings("Meetings")
        toggle("Alert for all calendars")
        flip("Work")
        see("No more meetings today", within: 10)
        flip("Home")
        see(startingWith: "No calendars", within: 5)
        flip("Home")
        waitUntil("The warning is gone") { !self.shows(startingWith: "No calendars") }
        control("All meetings").click()
        see("No meetings left today. See Upcoming for the days ahead.", within: 10)
        openPage("Upcoming")
        see("No meetings in the next 7 days.", within: 5)
    }

    func testAlertHours() {
        launch()
        openSettings("Meetings")
        reveal(window.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Alert hours'")).firstMatch).click()
        toggle("Only during these hours")
        see("Days", within: 5)
        toggle("Monday")
    }

    func testStatus() {
        launch()
        openSettings("Status")
        see("Ready", within: 10)
        XCTAssertTrue(shows("Allowed"))
        button("Check now").click()
        see("Ready", within: 10)
    }

    // MARK: - Setup

    func testSetupEndsWithAlertsOn() {
        app.launchArguments = ["-MADemo", "-MAReset", "-MAMute", "-MAShowSetup"]
        app.launch()
        see("Never miss a meeting", within: 10)
        button("Get started").click()
        see("Your calendar", within: 5)
        button("Continue").click()
        see("Your alerts", within: 10)
        pick("1 minute before", from: "Alert time")
        pick("High", from: "Volume")
        button("Continue").click()
        see("Your next 7 days", within: 10)
        button("Turn on alerts").click()
        waitUntil("Setup is gone") { !self.shows("Your next 7 days") }
        // The next start goes straight to the meetings, with the choice made.
        app.terminate()
        app.launchArguments = ["-MADemo", "-MAMute", "-MAMenuWindow"]
        app.launch()
        see("Design Review", within: 10)
        XCTAssertFalse(shows("Never miss a meeting"))
        XCTAssertTrue(shows(startingWith: "Alert "), "\(texts().map(\.text))")
    }

    func testSetupStartsFromTheMenuAndCanBeCorrected() {
        app.launchArguments = ["-MADemo", "-MAReset", "-MAMute", "-MAShowSetup", "-MAMenuWindow"]
        app.launch()
        see("Finish setting up Schedule Siren to get alerts.", within: 10)
        button("Continue").click()
        see("Never miss a meeting", within: 10)
        button("Get started").click()
        see("Your calendar", within: 5)
        // The menu's notice has a "Continue" of its own.
        let next = window.buttons.matching(named("Continue", [.button])).firstMatch
        next.click()
        see("Your alerts", within: 10)
        next.click()
        see("Your next 7 days", within: 10)
        XCTAssertTrue(shows(containing: "Design Review"), "All calendars are used")
        button("Choose calendars").click()
        see("Which calendars alert?", within: 10)
        flip("Work")
        button("Done").click()
        see("Your next 7 days", within: 10)
        XCTAssertFalse(shows("All"))
        button("Back").click()
        see("Your alerts", within: 5)
        next.click()
        see("Your next 7 days", within: 10)
    }

    // MARK: - Helpers

    /// The window with Today and Upcoming, without the menu.
    private func openWindow() {
        app.launchArguments = ["-MADemo", "-MAReset", "-MAMute", "-MAInUse"]
        app.launch()
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.0xh4ck32.schedulesiren").first?.bundleURL else {
            return fail("The app isn't running")
        }
        NSWorkspace.shared.openApplication(at: running, configuration: NSWorkspace.OpenConfiguration())
        see("Remaining today", within: 10)
    }

    private func openDetails(_ title: String) {
        waitUntil("\(title) is listed") { self.lists(title) }
        meeting(title).map(click)
    }

    /// A calendar's switch, whose name also says how many meetings it has.
    private func flip(_ calendar: String) {
        let found = window.descendants(matching: .any).matching(NSPredicate(
            format: "elementType IN %@ AND label BEGINSWITH %@", [XCUIElement.ElementType.checkBox, .switch, .toggle].map(\.rawValue), calendar + " —")).firstMatch
        waitFor(found, 5)
        let before = isOn(found)
        reveal(found).click()
        waitUntil("\(calendar) changes") { self.isOn(found) != before }
    }

    private func choice(of title: String) -> String? { inRow(title, [.popUpButton, .menuButton]).value as? String }

    private func launch(_ extra: String...) {
        app.launchArguments = ["-MADemo", "-MAReset", "-MAMute", "-MAInUse", "-MAMenuWindow"] + extra
        app.launch()
    }

    private func openMenu() {
        waitFor(control("Quit"), 5)
    }

    /// Since macOS 27 a program of its own shows the menu bar items.
    private func bell() -> XCUIElement? {
        let host = XCUIApplication(bundleIdentifier: "com.apple.MenuBarAgent")
        let ours = NSPredicate(format: "label CONTAINS 'Schedule Siren' OR title CONTAINS 'Schedule Siren' OR label CONTAINS 'Design Review' OR title CONTAINS 'Design Review'")
        return [app.statusItems.firstMatch, host.statusItems.matching(ours).firstMatch].first { $0.waitForExistence(timeout: 5) }
    }

    /// The settings or setup window.
    private var window: XCUIElement { app.windows.matching(NSPredicate(format: "title != 'Schedule Siren'")).firstMatch }

    /// Today or Upcoming, in the window's sidebar.
    private func openPage(_ name: String) {
        let row = app.outlines.staticTexts.matching(
            NSPredicate(format: "label == %@ OR value == %@", name, name)).firstMatch
        waitFor(row, 5)
        row.click()
    }

    /// The window's rows show a meeting's title as a button: a click opens
    /// its details.
    private func meeting(_ title: String) -> CGRect? {
        var found: CGRect?
        func visit(_ node: any XCUIElementSnapshot) {
            if node.elementType == .menuBar || found != nil { return }
            if node.elementType == .button, node.label == title { found = node.frame }
            node.children.forEach(visit)
        }
        if let root = try? app.snapshot() { visit(root) }
        return found
    }

    private func lists(_ title: String) -> Bool { meeting(title) != nil }

    private func click(_ frame: CGRect) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - window.frame.minX, dy: frame.midY - window.frame.minY)).click()
    }

    private func reopenMenuIfClosed() { if !control("Quit").waitForExistence(timeout: 2) { openMenu() } }

    /// The window opens on the tab that was used last.
    private func openSettings(_ tab: String) {
        openMenu()
        control("Settings").click()
        let item = window.descendants(matching: .any).matching(named(tab, [.button, .radioButton, .tab, .toolbarButton])).firstMatch
        waitFor(item, 5)
        item.click()
    }

    /// Ignores clicks at first, so that none meant for another app counts.
    private func answer(_ label: String) {
        waitUntil("\(label) can be clicked") { self.button(label).isEnabled }
        button(label).click()
        XCTAssertTrue(button(label).waitForNonExistence(timeout: 10), "The alert didn't close")
    }

    private func named(_ label: String, _ types: [XCUIElement.ElementType]) -> NSPredicate {
        NSPredicate(format: "elementType IN %@ AND (label == %@ OR title == %@)", types.map(\.rawValue), label, label)
    }

    private func button(_ label: String) -> XCUIElement { app.buttons.matching(named(label, [.button])).firstMatch }

    private func control(_ label: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(named(label, [.button, .menuButton, .popUpButton, .checkBox, .switch, .toggle])).firstMatch
    }

    /// Every text on the app's windows with its place, also those that work as
    /// buttons for VoiceOver, such as the title of a meeting. Compared here,
    /// because a query for `value` misses the texts that only have a label.
    private func texts() -> [(text: String, frame: CGRect)] {
        var found: [(String, CGRect)] = []
        func visit(_ node: any XCUIElementSnapshot) {
            if node.elementType == .menuBar { return }
            if node.elementType == .staticText {
                let text = [node.value as? String, node.label, node.title].compactMap(\.self).first { !$0.isEmpty }
                if let text { found.append((text, node.frame)) }
            } else if node.elementType == .button, !node.label.isEmpty {
                found.append((node.label, node.frame))
            }
            node.children.forEach(visit)
        }
        if let root = try? app.snapshot() { visit(root) }
        return found
    }

    private func shows(_ text: String) -> Bool { texts().contains { $0.text == text } }
    private func shows(startingWith text: String) -> Bool { texts().contains { $0.text.hasPrefix(text) } }
    private func shows(containing text: String) -> Bool { texts().contains { $0.text.contains(text) } }

    private func see(_ text: String, within seconds: TimeInterval) { waitUntil("“\(text)” shows", within: seconds) { self.shows(text) } }
    private func see(startingWith text: String, within seconds: TimeInterval) {
        waitUntil("“\(text)…” shows", within: seconds) { self.shows(startingWith: text) }
    }
    private func see(containing text: String, within seconds: TimeInterval) {
        waitUntil("“…\(text)…” shows", within: seconds) { self.shows(containing: text) }
    }

    private func isOn(_ element: XCUIElement) -> Bool? {
        guard element.exists else { return nil }
        return (element.value as? NSNumber)?.boolValue ?? (element.value as? String).map { $0 == "1" }
    }

    /// The control on the same line as its title, which is a text of its own.
    private func inRow(_ title: String, _ types: [XCUIElement.ElementType]) -> XCUIElement {
        let own = window.descendants(matching: .any).matching(named(title, types)).firstMatch
        if own.exists { return reveal(own) }
        waitUntil(title) { self.shows(title) }
        let window = window
        func place() -> CGRect { texts().first { $0.text == title }?.frame ?? .null }
        for _ in 0..<12 where !window.frame.insetBy(dx: 0, dy: 40).contains(CGPoint(x: place().midX, y: place().midY)) {
            window.scroll(byDeltaX: 0, deltaY: place().midY < window.frame.midY ? 80 : -80)
        }
        let y = place().midY
        let all = window.descendants(matching: .any)
            .matching(NSPredicate(format: "elementType IN %@", types.map(\.rawValue))).allElementsBoundByIndex
        guard let nearest = all.min(by: { abs($0.frame.midY - y) < abs($1.frame.midY - y) }), abs(nearest.frame.midY - y) < 30 else {
            fail("Nothing to click beside \(title)")
            return window
        }
        return nearest
    }

    private func toggle(_ title: String) {
        let types: [XCUIElement.ElementType] = [.checkBox, .switch, .toggle]
        let before = isOn(inRow(title, types))
        inRow(title, types).click()
        waitUntil("\(title) changes") { self.isOn(self.inRow(title, types)) != before }
    }

    private func pick(_ choice: String, from title: String) {
        inRow(title, [.popUpButton, .menuButton]).click()
        let item = app.menuItems[choice].firstMatch
        waitFor(item, 5)
        item.click()
    }

    /// Scrolls the settings down to what is below the edge.
    @discardableResult
    private func reveal(_ element: XCUIElement) -> XCUIElement {
        for _ in 0..<10 where !(element.exists && element.isHittable) {
            window.scroll(byDeltaX: 0, deltaY: -80)
        }
        return element
    }

    private func waitUntil(_ what: String, within seconds: TimeInterval = 10, _ condition: () -> Bool) {
        let end = Date() + seconds
        while !condition() {
            guard Date() < end else { return fail("\(what): didn't happen") }
            RunLoop.current.run(until: Date() + 0.2)
        }
    }

    private func waitFor(_ element: XCUIElement, _ seconds: TimeInterval) {
        if !element.waitForExistence(timeout: seconds) { fail("\(element) is missing") }
    }
}

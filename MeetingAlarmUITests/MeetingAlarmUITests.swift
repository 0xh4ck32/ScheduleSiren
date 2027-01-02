import XCTest

extension XCUIElement {
    /// Like waitForExistence, which takes a full second even when the
    /// element is already there.
    func appears(within timeout: TimeInterval) -> Bool {
        exists || waitForExistence(timeout: timeout)
    }
}

/// End-to-end UI tests for Schedule Siren (docs/TESTING.md).
///
/// Runs against Debug SIMULATOR builds with fictional seeded data
/// (DemoDataSeeder). On device builds the seeder is compiled out, so
/// data-dependent tests XCTSkip and only the launch smoke test runs.
///
/// Every test launches with -MAUITestReset (DEBUG-gated in-app state
/// reset), so each run starts from known-clean app state. System-level
/// permissions are granted deterministically by tools/uitest.sh (calendar
/// via simctl privacy) plus ensurePermissions for AlarmKit.
///
/// QUERY STRATEGY: XCUIElementQuery's `["x"]` subscript matches the
/// IDENTIFIER only, and SwiftUI sets no identifiers in this app — so
/// every query goes through explicit label predicates (helpers below).
/// iOS 26 Forms expose no scroll-view element to XCUITest, so deep
/// sections are reached with coordinate-drag swipes (reveal()).
///
/// This base class holds the helpers; the tests are in the classes below.
/// Classes run in parallel on simulator clones (tools/test.sh full), so
/// keep them about equally long. SmokeUITests is the quick check.
class MeetingAlarmUITestCase: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-MAUITestReset", "-MASeedDemoData"]
        // Another time of day, such as after 11 PM (docs/TESTING.md).
        app.launchEnvironment["TZ"] = ProcessInfo.processInfo.environment["TZ"]
        // CRITICAL: without a monitor, XCUITest's default handler dismisses
        // permission alerts with the NEGATIVE option ("Don't Allow") before
        // test code can act. The monitor taps Allow on any "Allow…" button
        // (calendar full access, AlarmKit). XCTestCase-level API in this
        // XCTest version; monitors run when an alert interferes with a test
        // action — hence the harmless touch after each grant below.
        addUIInterruptionMonitor(withDescription: "Permission alerts") { alert in
            Self.tapAllow(in: alert)
        }
        app.launch()
    }

    /// Taps the first Allow-prefixed button inside a system alert.
    /// Returns true when handled (suppresses the default dismissal).
    static func tapAllow(in alert: XCUIElement) -> Bool {
        for candidate in ["Allow Full Access", "Allow", "Allow While Using App"] {
            let button = alert.buttons.matching(
                NSPredicate(format: "label == %@", candidate)
            ).firstMatch
            if button.exists && button.isEnabled {
                button.tap()
                return true
            }
        }
        let prefixMatch = alert.buttons.matching(
            NSPredicate(format: "label BEGINSWITH[c] 'Allow'")
        ).firstMatch
        if prefixMatch.exists && prefixMatch.isEnabled {
            prefixMatch.tap()
            return true
        }
        return false
    }

    override func tearDownWithError() throws {
        app.terminate()
    }

    // MARK: - Query helpers (label-based; see QUERY STRATEGY above)

    /// An iPad shows a meeting's details beside the list, not in a sheet, and
    /// the next meeting beside the rest of the day.
    var isWide: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func closeDetails() {
        if !isWide { button("Done").tap() }
    }

    func tab(_ name: String) -> XCUIElement {
        // On an iPad the tabs are plain buttons at the top.
        (isWide ? app.buttons : app.tabBars.buttons)
            .matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    func button(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    func buttonStarting(_ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", prefix)).firstMatch
    }

    func toggle(_ label: String) -> XCUIElement {
        app.switches.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    func textField(_ label: String) -> XCUIElement {
        app.textFields.matching(
            NSPredicate(format: "label == %@ OR placeholderValue == %@", label, label)
        ).firstMatch
    }

    func text(_ label: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    func textStarting(_ prefix: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] %@", prefix)).firstMatch
    }

    /// An agenda row's title. It opens the details sheet, so VoiceOver (and
    /// XCUITest) sees it as a button rather than static text.
    func agendaTitle(_ prefix: String) -> XCUIElement {
        buttonStarting(prefix)
    }

    /// A title whose verified alarm rings at the start. The row shows that
    /// with the bell alone; VoiceOver hears it as the title's value.
    func titleRingingAtStart(_ title: String) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH[c] %@ AND value == 'Rings at start'", title)
        ).firstMatch
    }

    func textContaining(_ fragment: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", fragment)).firstMatch
    }

    // MARK: - Harness helpers

    /// Grant calendar + alarm permissions through the in-app UI
    /// (Today's "Permissions needed" section), with the interruption
    /// monitor doing the system-alert tapping. A harmless touch follows
    /// each grant because XCUITest only consults interruption monitors
    /// on app interactions.
    func ensurePermissions() {
        for _ in 0..<4 {
            var needsWork = false
            if button("Allow calendar access").exists {
                button("Allow calendar access").tap()
                waitForPermissionButtonToDisappear("Allow calendar access")
                needsWork = true
            }
            if button("Allow alarms").exists {
                button("Allow alarms").tap()
                waitForPermissionButtonToDisappear("Allow alarms")
                needsWork = true
            }
            if !needsWork { return }
        }
    }

    /// Synthesize a harmless touch so XCUITest consults the interruption
    /// monitor (monitors only run on interactions with the app).
    func triggerInterruptionCheck() {
        let navBar = app.navigationBars.firstMatch
        if navBar.exists { navBar.tap() }
    }

    /// Poll until a permission button vanishes (grant took effect),
    /// keeping the interruption monitor triggered meanwhile. Direct
    /// alert handling is a fallback in case the monitor doesn't fire.
    func waitForPermissionButtonToDisappear(_ label: String, timeout: TimeInterval = 6) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !button(label).exists { return }
            // Fallback: handle a visible system alert directly.
            let alert = app.alerts.firstMatch
            if alert.exists {
                _ = Self.tapAllow(in: alert)
            }
            triggerInterruptionCheck()
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    /// Synthetic scroll gesture: drag from lower-center to upper-center.
    /// iOS 26 SwiftUI Forms expose NO scroll-view element to XCUITest
    /// (verified: `app.scrollViews.count == 0` on Settings), so
    /// element-based swipes are unavailable; a coordinate drag scrolls
    /// any scrollable content. A press-then-drag never activates the
    /// control under the start point.
    func swipeUpOnScreen() {
        let window = app.windows.firstMatch
        guard window.exists else { return }
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    /// Scrolls the screen until the element exists — Form cells render
    /// lazily, so deep sections (Debug, Calendars) need
    /// explicit swiping. Element proxies re-resolve as cells render.
    @discardableResult
    func reveal(_ element: XCUIElement, maxSwipes: Int = 12) -> Bool {
        if element.exists { return true }
        guard app.windows.firstMatch.appears(within: 3) else { return false }
        for _ in 0..<maxSwipes {
            if element.exists { return true }
            swipeUpOnScreen()
            Thread.sleep(forTimeInterval: 0.5)
        }
        Thread.sleep(forTimeInterval: 0.7) // let scroll momentum settle
        return element.exists
    }

    /// Tap an element and verify the expected outcome, retrying up to
    /// `attempts` times. Used for TOGGLES: a SwiftUI Form toggle's
    /// accessibility frame spans the whole row, so a center tap lands on
    /// the label area and does NOT flip the switch (verified: value stays
    /// "0"). The switch control sits at the row's right edge — tap there.
    @discardableResult
    func tapUntil(_ element: XCUIElement, verify: () -> Bool, attempts: Int = 3) -> Bool {
        for _ in 0..<attempts {
            switchPoint(of: element).tap()
            Thread.sleep(forTimeInterval: 0.6)
            if verify() { return true }
        }
        return verify()
    }

    /// The switch is as far from the edge on a wide iPad row as on an iPhone.
    private func switchPoint(of element: XCUIElement) -> XCUICoordinate {
        element.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -min(35, element.frame.width / 2), dy: 0))
    }

    /// Tap a toggle's switch control (right edge of its row frame).
    func tapSwitch(_ element: XCUIElement) {
        switchPoint(of: element).tap()
    }

    /// Scroll the window up by `fraction` of its height — reveals rows
    /// sitting below the visible area. A partly-off-screen row's switch
    /// control is off-screen too, so its tap misses (verified: a row at
    /// y≈861 on an 874pt screen stayed "1" after a right-edge tap).
    func scrollWindowUp(_ fraction: CGFloat) {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 + fraction / 2))
            .press(forDuration: 0.05,
                   thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 - fraction / 2)))
    }

    /// Full setup: permissions, then the fictional meetings, which
    /// -MASeedDemoData loads at launch once calendar access is granted.
    func seedAndReconcile() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Fictional meetings exist only in simulator builds")
        #else
        if button("Allow calendar access").exists || button("Allow alarms").exists {
            ensurePermissions()
            app.terminate()
            app.launch()
        }
        // Shown once the first alarm check ends. Today itself may list no
        // meeting late at night.
        XCTAssertTrue(textStarting("Alarms last checked").appears(within: 15), "The first alarm check must finish")
        #endif
    }

    /// Open a Settings sub-page (its row label carries the current value,
    /// e.g. "Calendars, All").
    func openSettingsPage(_ name: String) {
        openSettingsPageNamed(name, title: name)
    }

    func openSettingsPageNamed(_ rowName: String, title name: String) {
        openSettings()
        let row = buttonStarting(rowName)
        XCTAssertTrue(reveal(row), "Settings row '\(name)' not found")
        row.tap()
        XCTAssertTrue(
            app.navigationBars[name].appears(within: 5),
            "Settings page '\(name)' did not open"
        )
    }

    func openSettings() {
        tab("Settings").tap()
        // The tab keeps its navigation stack: leave an open sub-page first.
        for page in ["Calendars", "Excluded keywords", "Alarm sound", "Alarm hours", "Times by calendar", "Acknowledgments"] where app.navigationBars[page].exists {
            app.navigationBars[page].buttons.firstMatch.tap()
            _ = app.navigationBars["Settings"].appears(within: 3)
        }
        // Settings preserves scroll position across tab switches, and
        // seeding swiped deep into the form. Lazy Form cells keep
        // off-screen elements unrendered — return to the top (until the
        // first section's toggle appears) before interacting.
        if !button("View alarm status").exists {
            let window = app.windows.firstMatch
            if window.exists {
                for _ in 0..<6 {
                    if button("View alarm status").exists { break }
                    let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
                    let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
                    start.press(forDuration: 0.05, thenDragTo: end)
                    Thread.sleep(forTimeInterval: 0.35)
                }
            }
        }
        Thread.sleep(forTimeInterval: 0.7) // let scroll momentum settle
    }

    func openToday() {
        tab("Today").tap()
    }

    func openUpcoming() {
        tab("Upcoming").tap()
    }

    /// Open the "Alarm time" picker (its label carries the current
    /// value, e.g. "Alarm time, At start") and select an option.
    func selectLeadOption(_ option: String) {
        let picker = buttonStarting("Alarm time")
        XCTAssertTrue(reveal(picker), "Alarm time picker not found")
        picker.tap()
        // Options appear as buttons, cells, or plain text depending on
        // the SwiftUI picker rendering — try each before failing.
        let optionButton = button(option)
        if optionButton.appears(within: 3) {
            optionButton.tap()
            return
        }
        let optionCell = app.cells.matching(
            NSPredicate(format: "label == %@", option)
        ).firstMatch
        if optionCell.exists {
            optionCell.tap()
            return
        }
        let optionText = text(option)
        XCTAssertTrue(optionText.appears(within: 3), "Picker option '\(option)' not found")
        optionText.tap()
    }

    /// Moves past a permission page, whether or not it was granted before.
    func advancePermission(allow label: String, until next: XCUIElement) {
        if button(label).exists {
            button(label).tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let alert = springboard.alerts.firstMatch
            if alert.appears(within: 5) { _ = Self.tapAllow(in: alert) }
        } else {
            button("Continue").tap()
        }
        _ = next.appears(within: 10)
    }

    func goBack() {
        // iPhone Duo has the button in its side bar.
        let inBar = app.navigationBars.buttons.firstMatch
        (inBar.exists ? inBar : app.buttons["BackButton"].firstMatch).tap()
    }

    /// Picks an option from a menu-style picker by its row title.
    func choose(_ option: String, from picker: String) {
        let row = buttonStarting(picker + ",")
        XCTAssertTrue(reveal(row), "\(picker) picker not found")
        row.tap()
        XCTAssertTrue(button(option).appears(within: 3), "Option '\(option)' not found")
        button(option).tap()
    }

    /// Attach the current screen as a named screenshot for post-run review.
    func captureScreen(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// The quick check run while a feature is built (tools/test.sh). Keep it under a minute.
final class SmokeUITests: MeetingAlarmUITestCase {
    /// Runs everywhere (device included): the app launches and both
    /// primary tabs render their core sections.
    func testLaunchSmoke() throws {
        ensurePermissions()
        openToday()
        XCTAssertTrue(textStarting("Remaining today").appears(within: 10))
        openSettings()
        XCTAssertTrue(textStarting("Alarm coverage").appears(within: 5))
        XCTAssertTrue(textStarting("Timing").appears(within: 5))
    }

    /// Today shows the structure the owner specified: remaining-today
    /// meetings (fictional fixtures), honest empty state otherwise.
    func testTodayShowsRemainingToday() throws {
        try seedAndReconcile()
        XCTAssertTrue(textStarting("Remaining today").appears(within: 10))
        // After 11 PM only the meeting in progress is left, whose title is a button.
        let hasMeetings = textStarting("Fictional").exists || agendaTitle("Fictional").exists
        let emptyState = textStarting("No meetings left today").exists
        let reconcilePrompt = textStarting("Refresh to load your agenda.").exists
        XCTAssertTrue(
            hasMeetings || emptyState || reconcilePrompt,
            "Today must show fictional remaining-today meetings or an honest empty state"
        )
    }

    /// Exclusions are explainable in the Upcoming horizon (FR-04):
    /// the all-day fixture always shows its reason.
    func testExclusionsAreExplainable() throws {
        try seedAndReconcile()
        openUpcoming()
        XCTAssertTrue(
            agendaTitle("Fictional All-Day Block").appears(within: 10),
            "All-day fixture must appear in the horizon"
        )
        XCTAssertTrue(
            textStarting("All-day").exists,
            "All-day exclusion must carry its reason (FR-04)"
        )
        // The in-progress fixture shows the honest "In progress"
        // state (FR-13 skip — not mislabeled as a capacity gap).
        XCTAssertTrue(agendaTitle("Fictional Past Meeting").exists)
        XCTAssertTrue(
            textStarting("In progress").exists,
            "An already-started meeting must not read as a gap"
        )
    }

    /// FR-08 per-meeting toggle round-trip on a deterministic eligible
    /// meeting (Upcoming tab — time-of-day independent).
    func testPerMeetingToggleRoundTrip() throws {
        try seedAndReconcile()
        openUpcoming()
        let designReviewToggle = toggle("Alarm for Fictional Design Review")
        XCTAssertTrue(reveal(designReviewToggle), "Eligible fixture must offer a toggle")

        // Wait for the verified badge before toggling (reconcile done).
        XCTAssertTrue(
            titleRingingAtStart("Fictional Design Review").appears(within: 20)
        )

        // Turn off → durable override reads as "Alarm off".
        designReviewToggle.tap()
        XCTAssertTrue(
            textStarting("Alarm off").appears(within: 15),
            "Turning the alarm off must read as user-off, not a gap"
        )

        // Turn back on → verified returns (same deterministic alarm ID).
        let toggleAgain = toggle("Alarm for Fictional Design Review")
        XCTAssertTrue(toggleAgain.appears(within: 5))
        toggleAgain.tap()
        XCTAssertTrue(
            titleRingingAtStart("Fictional Design Review").appears(within: 20),
            "Re-enabling must re-arm and verify the alarm"
        )
    }

    /// Event details sheet opens from an agenda row and closes.
    func testDetailsSheet() throws {
        try seedAndReconcile()
        openUpcoming()
        let row = agendaTitle("Fictional Design Review")
        XCTAssertTrue(reveal(row), "Design Review fixture not found")
        row.tap()
        XCTAssertTrue(textStarting("Alarm for this meeting").appears(within: 5))
        closeDetails()
        if !isWide { XCTAssertTrue(textStarting("Alarm for this meeting").waitForNonExistence(timeout: 5)) }
    }
}

/// Choices and details of single meetings.
final class MeetingUITests: MeetingAlarmUITestCase {
    /// The week strip counts each day's alarms and jumps to a day.
    func testWeekStripJumpsToDay() throws {
        try seedAndReconcile()
        openUpcoming()
        XCTAssertTrue(textContaining("will ring in the next 7 days").appears(within: 20))
        let start = Date().addingTimeInterval(3 * 24 * 3600)
        let day = buttonStarting(start.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        XCTAssertTrue(day.appears(within: 5))
        XCTAssertTrue(day.label.hasSuffix("1 meeting will ring"), day.label)
        day.tap()
        XCTAssertTrue(agendaTitle("Fictional 1:1").appears(within: 5))
        XCTAssertTrue(day.isSelected)
        captureScreen("27-upcoming-jumped")
    }

    /// Scrolling moves the strip's highlight forward; it never goes blank.
    func testWeekStripHighlightFollowsScrolling() throws {
        try XCTSkipIf(isWide, "The whole week fits on an iPad, so nothing scrolls")
        try seedAndReconcile()
        // With small text, a week without holidays can fit on the screen.
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        openUpcoming()
        XCTAssertTrue(textContaining("will ring in the next 7 days").appears(within: 20))
        let days = (0...7).map {
            buttonStarting(Calendar.current.date(byAdding: .day, value: $0, to: Date())!
                .formatted(.dateTime.weekday(.wide).month(.wide).day()))
        }
        let window = app.windows.firstMatch
        var last = 0
        for step in 0..<20 where last == 0 || step < 8 {
            let selected = days.indices.filter { days[$0].exists && days[$0].isSelected }
            XCTAssertEqual(selected.count, 1, "One day is highlighted after \(step) scrolls")
            XCTAssertGreaterThanOrEqual(selected.first ?? 0, last, "Scrolling down never goes back a day")
            last = selected.first ?? last
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.62)))
        }
        XCTAssertGreaterThan(last, 0, "The highlight must move on")
    }

    /// The next-meeting card must never claim an alarm the user turned off.
    func testNextMeetingCardShowsAlarmOff() throws {
        try seedAndReconcile()
        let off = toggle("Alarm for Fictional Standup")
        guard off.appears(within: 10) else {
            throw XCTSkip("Standup fixture falls after midnight at this hour")
        }
        XCTAssertTrue(textStarting("Alarm set").appears(within: 20))
        off.tap()
        XCTAssertTrue(textStarting("Alarm off").appears(within: 15))
        XCTAssertFalse(textContaining("alarm rings").exists)
        off.tap()
        XCTAssertTrue(textContaining("alarm rings").appears(within: 20))
    }

    /// An event marked Free rings only when its own bell is turned on.
    func testAFreeEventIsTurnedOnForOnce() throws {
        app.terminate()
        app.launchArguments.append("-MASeedFreeEvent")
        app.launch()
        try seedAndReconcile()
        openUpcoming()
        let bell = toggle("Alarm for Fictional On-Call Standup")
        XCTAssertTrue(reveal(bell))
        XCTAssertEqual(bell.value as? String, "0")
        XCTAssertTrue(textStarting("Marked Free").exists)
        captureScreen("32-free-event-off")
        bell.tap()
        XCTAssertTrue(titleRingingAtStart("Fictional On-Call Standup").appears(within: 20))
        XCTAssertFalse(textStarting("Marked Free").exists)
        captureScreen("33-free-event-on")
        bell.tap()
        XCTAssertTrue(textStarting("Marked Free").appears(within: 15))
    }

    /// The whole way, with an all-day event from the calendar.
    func testAllDayEventsRingOnceTheyAreIncluded() throws {
        app.terminate()
        app.launchArguments.append("-MASeedAllDayEvent")
        app.launch()
        try seedAndReconcile()
        openSettings()
        let allDay = toggle("Include all-day events")
        XCTAssertTrue(reveal(allDay))
        XCTAssertEqual(allDay.value as? String, "0", "Off unless the user turns it on")
        XCTAssertTrue(tapUntil(allDay, verify: { toggle("Include all-day events").value as? String == "1" }))
        XCTAssertTrue(reveal(app.datePickers.firstMatch), "Its time can be chosen")
        captureScreen("34-all-day-setting")
        openUpcoming()
        let bell = toggle("Alarm for Fictional Offsite")
        XCTAssertTrue(reveal(bell))
        XCTAssertEqual(bell.value as? String, "1")
        XCTAssertTrue(textStarting("Rings 9:00").appears(within: 15))
        captureScreen("35-all-day-event")
    }

    /// Meetings that start together share the card, each with its own bell.
    func testMeetingsAtTheSameTimeShareTheCard() throws {
        app.terminate()
        app.launchArguments.append("-MASeedSameTime")
        app.launch()
        try seedAndReconcile()
        let planning = toggle("Alarm for Fictional Planning"), standup = toggle("Alarm for Fictional Standup")
        guard planning.appears(within: 10) else {
            throw XCTSkip("The fixtures fall after midnight at this hour")
        }
        XCTAssertTrue(standup.exists)
        let rest = textStarting("Remaining today").frame
        for card in [planning.frame, standup.frame] {
            XCTAssertTrue(isWide ? card.maxX < rest.minX : card.maxY < rest.minY)
        }
        XCTAssertTrue(textStarting("Alarm rings at start").appears(within: 20))
        captureScreen("29-today-same-time")
        planning.tap()
        XCTAssertTrue(textStarting("Alarm off").appears(within: 15))
        XCTAssertTrue(textStarting("Alarm rings at start").exists, "The other meeting keeps its alarm")
        captureScreen("30-today-same-time-one-off")
        app.staticTexts["Fictional Planning"].firstMatch.tap()
        XCTAssertTrue(button("Done").appears(within: 5))
    }

    /// FR-08: a meeting's own lead time is applied, survives reopening the
    /// sheet, and can go back to the default.
    func testPerMeetingLeadTime() throws {
        try seedAndReconcile()
        openUpcoming()
        let row = agendaTitle("Fictional Design Review")
        XCTAssertTrue(reveal(row))
        row.tap()
        choose("15 minutes before", from: "Alarm time")
        XCTAssertTrue(button("Alarm time, 15 minutes before").appears(within: 15))
        captureScreen("20-meeting-own-time")
        closeDetails()

        row.tap()
        XCTAssertTrue(button("Alarm time, 15 minutes before").appears(within: 5), "The choice must be kept")
        choose("Default", from: "Alarm time")
        XCTAssertTrue(button("Alarm time, Default").appears(within: 15))
    }

    /// FR-18: only a meeting with a recognized link offers Join. Not tapped:
    /// it would leave the app.
    func testJoinButtonOnlyForMeetingLinks() throws {
        try seedAndReconcile()
        openUpcoming()
        agendaTitle("Fictional Design Review").tap()
        XCTAssertTrue(button("Join with Zoom").appears(within: 10))
        closeDetails()
        let plain = agendaTitle("Fictional Customer Call")
        XCTAssertTrue(reveal(plain))
        plain.tap()
        XCTAssertTrue(textStarting("Alarm for this meeting").appears(within: 5))
        XCTAssertTrue(buttonStarting("Join with").waitForNonExistence(timeout: 5))
    }

    /// Join leaves the app for the meeting's link.
    func testJoinOpensTheMeetingLink() throws {
        try seedAndReconcile()
        openUpcoming()
        agendaTitle("Fictional Design Review").tap()
        let join = button("Join with Zoom")
        XCTAssertTrue(join.appears(within: 10))
        join.tap()
        // Zoom isn't installed on the simulator, so its link opens in Safari.
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15))
        safari.terminate()
        app.activate()
        XCTAssertTrue(join.appears(within: 10), "Coming back shows the meeting again")
        closeDetails()
    }

    /// The refresh button stays usable during and after a check.
    func testRefreshButtonChecksAgain() throws {
        try seedAndReconcile()
        let refresh = button("Refresh calendars and alarms")
        XCTAssertTrue(refresh.appears(within: 5))
        for _ in 0..<2 {
            refresh.tap()
            XCTAssertTrue(refresh.isEnabled)
        }
        XCTAssertTrue(textStarting("Alarms last checked").appears(within: 15))
        openUpcoming()
        refresh.tap()
        XCTAssertTrue(titleRingingAtStart("Fictional Customer Call").appears(within: 20))
    }

    /// The largest text moves controls under the titles; everything still works.
    func testMeetingsWorkWithTheLargestText() throws {
        try seedAndReconcile()
        app.terminate()
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(tab("Upcoming").appears(within: 10))
        captureScreen("32-today-largest-text")
        openUpcoming()
        let title = agendaTitle("Fictional Customer Call")
        XCTAssertTrue(reveal(title))
        captureScreen("33-upcoming-largest-text")
        let ring = toggle("Alarm for Fictional Customer Call")
        XCTAssertTrue(reveal(ring))
        title.tap()
        XCTAssertTrue(reveal(textStarting("Alarm for this meeting")))
        captureScreen("34-details-largest-text")
    }

    /// FR-23: the address offers a maps app, and a link in the notes is shown
    /// in full before it opens. Neither is opened: it would leave the app.
    func testDetailsShowPlaceAndNotes() throws {
        try seedAndReconcile()
        openUpcoming()
        agendaTitle("Fictional Design Review").tap()
        XCTAssertTrue(textContaining("(1 hr)").appears(within: 10))
        let place = buttonStarting("Example Office, 200 Example Street")
        XCTAssertTrue(reveal(place))
        place.tap()
        XCTAssertTrue(button("Open in Apple Maps").appears(within: 5))
        XCTAssertFalse(button("Open in Waze").exists, "Not installed on the simulator")
        button("Copy address").tap()
        let link = app.links.firstMatch
        XCTAssertTrue(reveal(link))
        link.tap()
        XCTAssertTrue(app.alerts["Open this link?"].appears(within: 5))
        XCTAssertTrue(app.alerts.staticTexts["https://example.com/plan"].exists)
        app.alerts.buttons["Cancel"].tap()
        closeDetails()
    }

    /// A second alarm adds to the first, and can be turned off again.
    func testSecondAlarm() throws {
        try seedAndReconcile()
        openSettings()
        choose("10 minutes before", from: "Second alarm")
        XCTAssertTrue(button("Second alarm, 10 minutes before").appears(within: 5))
        XCTAssertTrue(buttonStarting("Third alarm,").exists)
        openUpcoming()
        let row = agendaTitle("Fictional Design Review")
        XCTAssertTrue(reveal(row))
        row.tap()
        XCTAssertTrue(textStarting("Then at").appears(within: 20), "Both alarms must be confirmed")
        captureScreen("21-two-alarms")
        closeDetails()
        openSettings()
        choose("Off", from: "Second alarm")
        XCTAssertTrue(button("Second alarm, Off").appears(within: 5))
    }
}

/// Filters, lead times and settings pages.
final class SettingsUITests: MeetingAlarmUITestCase {
    /// FR-04 keyword exclusion round-trip with explainable badge.
    func testKeywordExclusionRoundTrip() throws {
        try seedAndReconcile()
        openSettingsPage("Excluded keywords")
        let field = textField("Add a keyword")
        XCTAssertTrue(reveal(field), "Keyword field not found")
        field.tap()
        field.typeText("Customer")
        // Wait for the binding, then verify the field holds exactly
        // "Customer" (a raced read could double-type). Clear + retype if
        // not — Add stays disabled on an empty field, and a doubled
        // keyword would never match the fixture.
        Thread.sleep(forTimeInterval: 0.6)
        var typeAttempts = 0
        while (field.value as? String ?? "") != "Customer" && typeAttempts < 3 {
            for _ in 0..<40 { field.typeText("\u{8}") }
            field.typeText("Customer")
            Thread.sleep(forTimeInterval: 0.6)
            typeAttempts += 1
        }
        button("Add").tap()
        Thread.sleep(forTimeInterval: 0.5)
        // addKeyword ran ⇔ the keyword now lists in Filters (bisect point
        // between "Add didn't fire" and "exclusion didn't render").
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label == 'Customer'")).firstMatch
                .appears(within: 5),
            "Keyword must appear in the Filters list after Add"
        )
        // Dismiss the keyboard BEFORE switching tabs: an open keyboard
        // covers the tab bar and tab taps then miss (verified: screen
        // stayed on Settings). The return key carries identifier "Done"
        // (the buttons subscript matches identifiers), so query it that
        // way; tapping it submits (duplicate keyword → harmless no-op).
        // If it lingers, swipe it down (standard dismiss gesture).
        if app.keyboards.firstMatch.exists {
            let doneKey = app.keyboards.buttons["Done"]
            if doneKey.appears(within: 3) {
                doneKey.tap()
                Thread.sleep(forTimeInterval: 0.5)
            }
            if app.keyboards.firstMatch.exists {
                let kbd = app.keyboards.firstMatch
                kbd.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                    .press(forDuration: 0.05,
                           thenDragTo: kbd.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
                Thread.sleep(forTimeInterval: 0.5)
            }
        }

        openUpcoming()
        XCTAssertTrue(
            textContaining("Skipped by keyword").appears(within: 15),
            "Keyword exclusion must show its reason"
        )

        // Remove the keyword → alarm returns.
        openSettingsPage("Excluded keywords")
        let remove = button("Remove Customer")
        XCTAssertTrue(reveal(remove), "Remove button must be reachable after reopening Settings")
        remove.tap()
        Thread.sleep(forTimeInterval: 1)

        openUpcoming()
        XCTAssertTrue(
            titleRingingAtStart("Fictional Customer Call").appears(within: 20),
            "Removing the keyword must re-arm the alarm"
        )
    }

    /// The keyboard can cover the button, on an iPad in landscape for one.
    private func applyCustomLead() {
        let apply = button("Set time")
        let window = app.windows.firstMatch
        for _ in 0..<4 where !apply.isHittable {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)))
        }
        apply.tap()
    }

    /// FR-19 custom-lead validation on device-quality UI: 999 refused,
    /// 720 accepted, then restore lead 0.
    func testCustomLeadValidation() throws {
        try seedAndReconcile()
        openSettings()
        selectLeadOption("Custom…")
        let field = textField("Minutes before (0–720)")
        XCTAssertTrue(reveal(field), "Custom lead field not found")
        field.tap()
        field.typeText("999")
        applyCustomLead()
        XCTAssertTrue(
            textStarting("Enter 0–720 minutes.").appears(within: 5),
            "999 must be refused with the range message"
        )
        field.tap()
        field.typeText("\u{8}") // backspace x3
        field.typeText("\u{8}")
        field.typeText("\u{8}")
        field.typeText("720")
        applyCustomLead()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(
            textStarting("Enter 0–720 minutes.").exists,
            "720 (valid boundary) must be accepted"
        )
        // Restore lead 0 for subsequent runs.
        field.tap()
        field.typeText("\u{8}")
        field.typeText("\u{8}")
        field.typeText("\u{8}")
        field.typeText("0")
        applyCustomLead()
    }

    func testSettingsPagesOpen() throws {
        try seedAndReconcile()
        openSettingsPageNamed("Sound", title: "Alarm sound")
        button("Chime").tap()
        choose("Low", from: "Volume")
        captureScreen("23-sound")
        openSettingsPage("Alarm hours")
        tapUntil(toggle("Only during these hours"), verify: { toggle("Monday").exists })
        captureScreen("24-alarm-hours")
        for day in ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday"] {
            XCTAssertTrue(reveal(toggle(day)))
            XCTAssertTrue(tapUntil(toggle(day), verify: { toggle(day).value as? String == "0" }), day)
        }
        XCTAssertTrue(reveal(textStarting("No days selected")), "Without a day nothing rings, so the page says so")
        openSettingsPage("Times by calendar")
        captureScreen("25-times-by-calendar")
        openSettings()
        XCTAssertTrue(reveal(button("Sound, Chime")), "The chosen sound must be kept")
        let tentative = toggle("Include tentative and unanswered")
        XCTAssertTrue(reveal(tentative))
        XCTAssertEqual(tentative.value as? String, "1", "On unless the user turns it off")
        let free = toggle("Include events marked Free")
        XCTAssertTrue(reveal(free))
        XCTAssertEqual(free.value as? String, "0", "Off unless the user turns it on")
        captureScreen("28-filters")
        openSettingsPage("Acknowledgments")
        XCTAssertTrue(textStarting("Copyright (c) 2015 Sentry").appears(within: 5))
        captureScreen("29-acknowledgments")
    }
}

/// Calendar selection and first-run setup.
final class CalendarUITests: MeetingAlarmUITestCase {
    /// PRD §5 calendar selection: empty selection is honest, master
    /// toggle restores "all calendars".
    func testCalendarSelectionEmptyState() throws {
        try seedAndReconcile()
        openSettingsPage("Calendars")
        let master = toggle("Alarm for all calendars")
        XCTAssertTrue(reveal(master), "Calendar master toggle not found")
        // Tap with verify+retry: the master flipping off proves selection
        // mode engaged (per-calendar switches appear).
        tapUntil(master, verify: { toggle("Alarm for all calendars").value as? String == "0" })
        Thread.sleep(forTimeInterval: 1)

        // Uncheck every calendar toggle. Each toggle row exposes TWO
        // switch elements — the labeled full-row element and a small
        // unlabeled control — so tapping both double-toggles (net zero),
        // and the privacy toggles must not be touched. Labeled switches
        // only, excluding the master and the two privacy toggles.
        // Rows render lazily, so a single pass over the switch snapshot
        // can miss rows not yet in the tree (the snapshot is taken once).
        // Repeat — re-querying and scrolling to force remaining rows into
        // the tree — until no checked calendar switch remains.
        let skipLabels: Set<String> = [
            "Alarm for all calendars",
            "Include tentative and unanswered",
            "Show meeting titles in alarms and widgets",
        ]
        for _ in 0..<8 {
            var sawChecked = false
            for element in app.switches.allElementsBoundByIndex
            where !element.label.isEmpty && !skipLabels.contains(element.label) {
                if element.value as? String == "1" {
                    sawChecked = true
                    tapSwitch(element)
                    Thread.sleep(forTimeInterval: 0.4)
                    // Verify the flip. A row sitting partly below the
                    // visible area has its switch off-screen — the tap
                    // misses. Scroll up and retry (re-query by label;
                    // frames change as the list scrolls).
                    if toggle(element.label).value as? String == "1" {
                        scrollWindowUp(0.2)
                        Thread.sleep(forTimeInterval: 0.5)
                        tapSwitch(toggle(element.label))
                        Thread.sleep(forTimeInterval: 0.4)
                    }
                }
            }
            if !sawChecked { break }  // every calendar switch is unchecked
            scrollWindowUp(0.25)      // reveal lazily-unrendered rows below
            Thread.sleep(forTimeInterval: 0.5)
        }
        // The empty-selection message renders synchronously once the last
        // calendar is unchecked, but it sits BELOW every calendar row — a
        // lazy Form cell that isn't in the tree until scrolled into view.
        // reveal() swipes until it renders (same pattern as the other deep
        // Settings sections) instead of assuming the uncheck loop's final
        // scroll happened to leave it on-screen. (Root cause of the
        // ~50% flakiness: runs 14/15 ran identical code, one passed.)
        XCTAssertTrue(
            reveal(textStarting("No calendars selected")),
            "Empty selection must say so honestly"
        )

        // Restore: master back on → all calendars.
        let masterAgain = toggle("Alarm for all calendars")
        XCTAssertTrue(reveal(masterAgain))
        tapUntil(masterAgain, verify: { toggle("Alarm for all calendars").value as? String == "1" })
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(
            textStarting("No calendars selected").exists
        )
    }

    /// A saved calendar selection survives a relaunch. Opening Settings
    /// used to re-check every calendar and overwrite the choice.
    func testCalendarSelectionSurvivesRelaunch() throws {
        try seedAndReconcile()
        openSettingsPage("Calendars")
        tapUntil(toggle("Alarm for all calendars"),
                 verify: { toggle("Alarm for all calendars").value as? String == "0" })
        let choice = app.switches.allElementsBoundByIndex
            .first { !$0.label.isEmpty && $0.label != "Alarm for all calendars" }
        let label = try XCTUnwrap(choice?.label, "No calendars listed")
        tapUntil(toggle(label), verify: { toggle(label).value as? String == "0" })

        app.terminate()
        app.launchArguments = [] // keep the saved settings this time
        app.launch()
        openSettingsPage("Calendars")
        XCTAssertEqual(toggle("Alarm for all calendars").value as? String, "0")
        XCTAssertEqual(toggle(label).value as? String, "0", "The unchecked calendar must stay unchecked")
    }

    /// PRD §3.1: first launch walks through setup once, with every calendar
    /// on, and relaunching goes straight to the app.
    func testOnboardingRunsOnce() throws {
        app.terminate()
        app.launchArguments = ["-MAUITestReset", "-MAShowOnboarding"]
        app.launch()
        XCTAssertTrue(text("Never miss a meeting").appears(within: 10))
        captureScreen("10-setup-welcome")
        button("Get started").tap()

        XCTAssertTrue(text("Your calendar").appears(within: 5))
        captureScreen("11-setup-calendar-access")
        advancePermission(allow: "Continue", until: text("Real alarms"))
        XCTAssertTrue(text("Real alarms").appears(within: 10))
        captureScreen("12-setup-alarms")
        advancePermission(allow: "Continue", until: text("Your next 7 days"))
        XCTAssertTrue(text("Your next 7 days").appears(within: 10))
        XCTAssertTrue(button("Calendars, All").exists, "Every calendar starts on")
        choose("10 minutes before", from: "Alarm time")
        captureScreen("13-setup-plan")
        // No page after this one: whoever leaves now has alarms.
        button("Turn on alarms").tap()
        XCTAssertTrue(tab("Today").appears(within: 10))

        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(tab("Today").appears(within: 10))
        XCTAssertFalse(text("Never miss a meeting").exists, "Setup must run only once")
        openSettings()
        XCTAssertTrue(reveal(button("Alarm time, 10 minutes before")), "The chosen time must be kept")
    }
}

/// Setup and Today without calendar access. Each test ends with access
/// allowed again, as the other tests on this simulator expect.
final class PermissionUITests: MeetingAlarmUITestCase {
    private var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    /// iOS asks again after a reset, as on a new iPhone.
    private func relaunchWithoutCalendarAccess(_ arguments: [String]) {
        app.terminate()
        app.resetAuthorizationStatus(for: .calendar)
        app.launchArguments = arguments
        app.launch()
    }

    private func answerPrompt(allow: Bool) {
        let alert = springboard.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "iOS must ask")
        if allow {
            XCTAssertTrue(Self.tapAllow(in: alert))
        } else {
            alert.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch.tap()
        }
        XCTAssertTrue(alert.waitForNonExistence(timeout: 10))
    }

    override func tearDownWithError() throws {
        relaunchWithoutCalendarAccess(["-MAUITestReset"])
        let allow = button("Allow calendar access")
        if allow.waitForExistence(timeout: 10) {
            allow.tap()
            answerPrompt(allow: true)
            XCTAssertTrue(allow.waitForNonExistence(timeout: 10))
        }
        try super.tearDownWithError()
    }

    /// A refusal is explained, never blocks the way into the app, and Today
    /// keeps offering the way to fix it.
    func testSetupWithoutCalendarAccess() throws {
        ensurePermissions() // alarms, which can't be reset
        relaunchWithoutCalendarAccess(["-MAUITestReset", "-MAShowOnboarding"])
        XCTAssertTrue(button("Get started").appears(within: 10))
        button("Get started").tap()
        XCTAssertTrue(text("Your calendar").appears(within: 5))
        XCTAssertFalse(button("Not now").exists, "One button leads to the question")
        button("Continue").tap()
        answerPrompt(allow: false)
        XCTAssertTrue(textStarting("Without calendar access there are no meetings").appears(within: 10))
        XCTAssertTrue(button("Open Settings").exists)
        captureScreen("17-setup-calendar-refused")
        button("Continue without calendar").tap()
        XCTAssertTrue(text("Real alarms").appears(within: 5))
        button("Continue").tap()
        XCTAssertTrue(text("Setup isn't finished").appears(within: 5), "There is no plan to show without a calendar")
        XCTAssertTrue(textStarting("Meetings won't ring until you allow").exists)
        captureScreen("18-setup-not-finished")
        button("Finish later").tap()
        XCTAssertTrue(button("Turn on calendar access in Settings").appears(within: 10), "Today must say what is missing")
        captureScreen("19-today-calendar-refused")
        openUpcoming()
        XCTAssertTrue(button("Turn on calendar access in Settings").appears(within: 5))
        button("Turn on calendar access in Settings").tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 15), "The button opens the Settings app")
        settings.terminate()
    }

    /// Allowing access leads on by itself, also when EventKit reports it late.
    func testAllowingAccessLeadsOn() throws {
        ensurePermissions()
        relaunchWithoutCalendarAccess(["-MAUITestReset", "-MAShowOnboarding"])
        XCTAssertTrue(button("Get started").appears(within: 10))
        button("Get started").tap()
        XCTAssertTrue(text("Your calendar").appears(within: 5))
        button("Continue").tap()
        answerPrompt(allow: true)
        XCTAssertTrue(text("Real alarms").appears(within: 15), "Without another tap")
    }

    /// Access from the app's own Settings, after none was given on Today.
    func testCalendarAccessIsAllowedLater() throws {
        ensurePermissions()
        relaunchWithoutCalendarAccess(["-MAUITestReset"])
        XCTAssertTrue(button("Allow calendar access").appears(within: 10))
        XCTAssertTrue(textStarting("Allow calendar access to see").exists)
        openSettings()
        let allow = button("Allow")
        XCTAssertTrue(reveal(textStarting("Reading your events requires calendar access")))
        XCTAssertTrue(allow.appears(within: 5))
        allow.tap()
        answerPrompt(allow: true)
        openToday()
        XCTAssertTrue(button("Allow calendar access").waitForNonExistence(timeout: 10))
    }

    /// Only some calendars in setup, then all of them after all.
    func testSetupWithSomeCalendars() throws {
        app.terminate()
        app.launchArguments = ["-MAUITestReset", "-MAShowOnboarding"]
        app.launch()
        XCTAssertTrue(button("Get started").appears(within: 10))
        button("Get started").tap()
        XCTAssertTrue(text("Your calendar").appears(within: 5))
        advancePermission(allow: "Continue", until: text("Real alarms"))
        advancePermission(allow: "Continue", until: text("Your next 7 days"))
        XCTAssertTrue(button("Calendars, All").appears(within: 10))
        button("Calendars, All").tap()
        XCTAssertTrue(text("Which calendars ring?").appears(within: 5))
        let first = app.switches.allElementsBoundByIndex.first { !$0.label.isEmpty }
        let label = try XCTUnwrap(first?.label, "No calendars listed")
        XCTAssertTrue(tapUntil(toggle(label), verify: { toggle(label).value as? String == "0" }))
        goBack()
        XCTAssertTrue(text("Your next 7 days").appears(within: 10))
        XCTAssertFalse(button("Calendars, All").exists)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Calendars, '")).firstMatch.tap()
        XCTAssertTrue(tapUntil(toggle(label), verify: { toggle(label).value as? String == "1" }))
        goBack()
        XCTAssertTrue(button("Calendars, All").appears(within: 10))
    }
}

/// Pausing and alarm status.
final class PauseUITests: MeetingAlarmUITestCase {
    /// §6.3.6 pause round-trip: confirmation dialog, Today banner,
    /// resume restores the agenda state.
    func testPauseResumeRoundTrip() throws {
        try seedAndReconcile()
        openSettings()
        let pauseToggle = toggle("Pause all alarms")
        XCTAssertTrue(pauseToggle.appears(within: 5))
        // Tap with verify+retry: momentum after swipes can make the tap
        // miss; the confirmation dialog appearing proves it landed.
        tapUntil(pauseToggle, verify: { button("Until I resume").exists })
        let confirm = button("Until I resume")
        XCTAssertTrue(confirm.appears(within: 3), "Pausing must require confirmation")
        confirm.tap()
        Thread.sleep(forTimeInterval: 2)

        openToday()
        XCTAssertTrue(
            textStarting("Alarms are paused").appears(within: 10),
            "Paused state must be visible on Today"
        )
        openUpcoming()
        XCTAssertTrue(textStarting("Alarms are paused").appears(within: 5), "Upcoming must say why nothing rings")
        XCTAssertTrue(textStarting("Paused").exists)
        let locked = toggle("Alarm for Fictional Design Review")
        XCTAssertTrue(reveal(locked))
        XCTAssertFalse(locked.isEnabled, "A pause must not let a meeting's choice change unseen")
        captureScreen("26-upcoming-paused")
        openToday()
        button("Resume").tap()
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(
            textStarting("Alarms are paused").exists,
            "Resume must clear the paused banner"
        )
    }

    /// A timed pause says when it ends and can be ended early.
    func testTimedPause() throws {
        try seedAndReconcile()
        openSettings()
        let pause = toggle("Pause all alarms")
        tapUntil(pause, verify: { button("For 1 hour").exists })
        button("For 1 hour").tap()
        openToday()
        XCTAssertTrue(textStarting("Alarms are paused until").appears(within: 10))
        captureScreen("22-paused-for-an-hour")
        button("Resume").tap()
        XCTAssertTrue(textStarting("Alarms are paused until").waitForNonExistence(timeout: 10))
    }

    /// The same choices beside the refresh button.
    func testPauseFromToday() throws {
        try seedAndReconcile()
        openToday()
        tapUntil(button("Pause alarms"), verify: { button("For 1 hour").exists })
        button("For 1 hour").tap()
        XCTAssertTrue(textStarting("Alarms are paused until").appears(within: 10))
        XCTAssertFalse(button("Pause alarms").exists)
        button("Resume").tap()
        XCTAssertTrue(button("Pause alarms").appears(within: 10))
    }

    /// Off on this device only: nothing rings here until it is on again.
    func testAlarmsCanBeOffOnThisDevice() throws {
        try seedAndReconcile()
        openSettings()
        let ring = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Ring alarms on this'")).firstMatch
        XCTAssertTrue(ring.appears(within: 5))
        tapUntil(ring, verify: { ring.value as? String == "0" })
        openToday()
        XCTAssertTrue(textStarting("Alarms are off on this").appears(within: 10))
        captureScreen("31-off-on-this-device")
        button("Turn on").tap()
        XCTAssertTrue(textStarting("Alarms are off on this").waitForNonExistence(timeout: 10))
        openUpcoming()
        XCTAssertTrue(titleRingingAtStart("Fictional Customer Call").appears(within: 20), "The alarms are set again")
    }

    /// With other devices (`-MAPauseDevices`): each has an icon that says what
    /// it does, during a pause and after it.
    func testSharedPauseShowsEveryDevice() throws {
        try seedAndReconcile()
        app.terminate()
        app.launchArguments = ["-MAPauseDevices"]
        app.launch()
        openSettings()
        XCTAssertTrue(reveal(toggle("Share pauses with my devices")))
        app.swipeDown()
        let pause = toggle("Pause all alarms")
        tapUntil(pause, verify: { button("Until a date…").exists })
        button("Until a date…").tap()
        XCTAssertTrue(button("Pause").appears(within: 5))
        captureScreen("27-pause-until-a-date")
        button("Pause").tap()
        openToday()
        XCTAssertTrue(textStarting("Alarms are paused until").appears(within: 10))
        XCTAssertTrue(button("Mac, paused").appears(within: 15))
        // On an iPad it is "iPad" or "iPad 2": two of a kind have no fixed order.
        let silent = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'iPad' AND label CONTAINS 'may still ring'")).firstMatch
        XCTAssertTrue(silent.appears(within: 5))
        XCTAssertTrue(textContaining("Schedule Siren there to pause it").appears(within: 5) || textContaining("on each of them to pause it").exists)
        silent.tap()
        Thread.sleep(forTimeInterval: 1) // the card grows
        captureScreen("28-shared-pause")
        button("Resume").tap()
        XCTAssertTrue(textStarting("Alarms are paused").waitForNonExistence(timeout: 10))
    }

    /// A device that didn't hear of the resume stays silent, so the app says so.
    func testADeviceThatStaysPausedIsShown() throws {
        try seedAndReconcile()
        app.terminate()
        app.launchArguments = ["-MAPauseDevices", "-MAPauseDevicesStuck"]
        app.launch()
        openSettings()
        let pause = toggle("Pause all alarms")
        tapUntil(pause, verify: { button("For 1 hour").exists })
        button("For 1 hour").tap()
        openToday()
        for name in isWide ? ["iPad", "iPad 2"] : ["iPad"] {
            XCTAssertTrue(button("\(name), paused").appears(within: 15))
        }
        button("Resume").tap()
        XCTAssertTrue(textContaining("may still be paused").appears(within: 25))
        captureScreen("29-still-paused-elsewhere")
    }

    /// iOS asks for this permission only once per install.
    func testNotificationsAreOfferedOnToday() throws {
        try seedAndReconcile()
        openToday()
        let turnOn = button("Turn on notifications")
        guard reveal(turnOn) else { throw XCTSkip("Already answered on this simulator") }
        turnOn.tap()
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(alert.appears(within: 10), "iOS must ask")
        XCTAssertTrue(Self.tapAllow(in: alert))
        XCTAssertTrue(turnOn.waitForNonExistence(timeout: 10), "Answered, so no longer offered")
    }

    /// Sync health sheet (now reached from Settings) renders and
    /// offers an explicit refresh.
    func testSyncHealthSheet() throws {
        try seedAndReconcile()
        openSettings()
        button("View alarm status").tap()
        XCTAssertTrue(textStarting("Problems").appears(within: 5))
        XCTAssertTrue(reveal(button("Check now")))
        button("Check now").tap()
        Thread.sleep(forTimeInterval: 1)
        button("Done").tap()
    }
}

/// Screenshots of every screen for design review.
final class TourUITests: MeetingAlarmUITestCase {
    /// Walk every screen and capture it for the UI/UX review (simulator,
    /// seeded fictional data). Captures are XCTAttachments — extract them
    /// from the result bundle after the run. Defensive: a screen that fails
    /// to open is skipped, never aborts the tour.
    func testScreenshotTour() throws {
        try seedAndReconcile() // permissions + fictional data; lands on Today
        Thread.sleep(forTimeInterval: 1.0)
        captureScreen("01-today")

        tab("Upcoming").tap()
        Thread.sleep(forTimeInterval: 1.0)
        captureScreen("02-upcoming")

        openSettings() // Settings tab, scrolled to top
        captureScreen("03-settings-top")
        swipeUpOnScreen()
        Thread.sleep(forTimeInterval: 0.8)
        captureScreen("04-settings-scroll-1")
        swipeUpOnScreen()
        Thread.sleep(forTimeInterval: 0.8)
        captureScreen("05-settings-scroll-2")
        openSettingsPage("Calendars")
        if reveal(toggle("Alarm for all calendars")) {
            Thread.sleep(forTimeInterval: 0.6)
            captureScreen("06-settings-calendars")
        }

        // Meeting details sheet: tap a Fictional agenda row on Today.
        openToday()
        Thread.sleep(forTimeInterval: 0.8)
        let agendaTitles = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH[c] 'Fictional'")
        ).allElementsBoundByIndex
        for title in agendaTitles {
            title.tap()
            if button("Done").appears(within: 2) {
                Thread.sleep(forTimeInterval: 0.6)
                captureScreen("07-meeting-details")
                button("Done").tap()
                Thread.sleep(forTimeInterval: 0.6)
                break
            }
        }

        // Sync health sheet (Settings → "Sync health details").
        openSettings()
        if reveal(button("View alarm status")) {
            button("View alarm status").tap()
            if button("Done").appears(within: 3) {
                Thread.sleep(forTimeInterval: 0.6)
                captureScreen("08-sync-health")
                button("Done").tap()
            }
        }
    }
}

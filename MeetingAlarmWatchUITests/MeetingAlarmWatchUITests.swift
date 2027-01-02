import XCTest

/// Drives the Watch app against the real iPhone app on the paired simulator
/// (tools/watchtest.sh sets both up with the fictional meetings).
final class MeetingAlarmWatchUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    private func element(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Regression: the list once redrew without end. A tap then waited until
    /// the next full minute, and watchOS closed the app for not answering.
    private func tapPromptly(_ element: XCUIElement) {
        let start = Date()
        element.tap()
        XCTAssertLessThan(Date().timeIntervalSince(start), 20, "The app was too busy to answer")
    }

    /// Short drags: a swipe can pass a row, which the list then no longer draws.
    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<20 where !(element.exists && element.isHittable) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(element.isHittable)
    }

    /// The list draws a row only near the screen, so look upward too.
    private func appearsAbove(_ element: XCUIElement, within timeout: TimeInterval = 30) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !element.exists, Date() < end { app.swipeDown() }
        return element.exists
    }

    /// tools/watchtest.sh has just snoozed this meeting's alarm on the iPhone.
    func test0ASnoozedMeetingStaysAfterItsStart() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SNOOZED"] == "1", "Run by tools/watchtest.sh")
        // On a very busy Mac the iPhone once took 24 seconds to answer.
        XCTAssertTrue(element("Fictional Quick Sync").waitForExistence(timeout: 60))
        XCTAssertTrue(element("meeting, snoozed").exists)
        keepScreenshot("snoozed")
    }

    func test1TurningAnAlarmOffAndOnIsConfirmedByTheIPhone() {
        let meeting = element("Fictional Standup")
        XCTAssertTrue(meeting.waitForExistence(timeout: 30), "The iPhone's meetings never arrived")
        keepScreenshot("today")
        meeting.tap()
        let toggle = app.switches["Ring an alarm"]
        XCTAssertTrue(element("Alarm rings at").waitForExistence(timeout: 5))
        keepScreenshot("meeting")
        scrollTo(toggle)
        toggle.tap()
        XCTAssertTrue(appearsAbove(element("Alarm off")), "The iPhone never confirmed turning it off")
        keepScreenshot("alarm-off")
        scrollTo(toggle)
        toggle.tap()
        XCTAssertTrue(appearsAbove(element("Alarm rings at")), "The iPhone never confirmed turning it on")
    }

    func test2PausingAndResumingIsConfirmedByTheIPhone() {
        XCTAssertTrue(element("Fictional Standup").waitForExistence(timeout: 30))
        let pause = app.buttons["Pause alarms"]
        scrollTo(pause)
        keepScreenshot("today-bottom")
        tapPromptly(pause)
        let forever = app.buttons["Until I resume"]
        XCTAssertTrue(forever.waitForExistence(timeout: 5))
        keepScreenshot("pause-choices")
        scrollTo(forever)
        tapPromptly(forever)
        let resume = app.buttons["Resume"]
        XCTAssertTrue(appearsAbove(element("Alarms are paused")), "The iPhone never confirmed the pause")
        XCTAssertTrue(find(resume))
        keepScreenshot("paused")
        // The iPhone's other devices, "waiting" until they have answered.
        for device in ["iPad, ", "Mac, "] {
            XCTAssertTrue(find(element(device)), "\(device) is not listed")
        }
        keepScreenshot("paused-devices")
        let meeting = element("Fictional Standup")
        XCTAssertTrue(find(meeting))
        meeting.tap()
        XCTAssertTrue(find(element("Alarms are paused or off")), "A pause must not let a meeting's choice change unseen")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(find(resume))
        resume.tap()
        XCTAssertTrue(element("Alarms are paused").waitForNonExistence(timeout: 30), "The iPhone never confirmed resuming")
        scrollTo(app.buttons["Pause alarms"])
    }

    func test2PausingUntilADateIsConfirmedByTheIPhone() {
        XCTAssertTrue(element("Fictional Standup").waitForExistence(timeout: 30))
        let pause = app.buttons["Pause alarms"]
        scrollTo(pause)
        tapPromptly(pause)
        let date = app.buttons["Until a date…"]
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        scrollTo(date)
        tapPromptly(date)
        let start = app.buttons["Pause"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        keepScreenshot("pause-until-a-date")
        tapPromptly(start)
        let resume = app.buttons["Resume"]
        XCTAssertTrue(appearsAbove(element("Alarms are paused")), "The iPhone never confirmed the pause")
        XCTAssertTrue(find(resume))
        keepScreenshot("paused-until-a-date")
        resume.tap()
        XCTAssertTrue(resume.waitForNonExistence(timeout: 30), "The iPhone never confirmed resuming")
        scrollTo(app.buttons["Pause alarms"])
    }

    private func open(_ page: String) {
        let link = app.buttons[page]
        XCTAssertTrue(element("Fictional Standup").waitForExistence(timeout: 30))
        scrollTo(link)
        tapPromptly(link)
    }

    func test2UpcomingListsTheComingDays() throws {
        try XCTSkipIf(Calendar.current.component(.hour, from: Date()) >= 22, "Customer Call, 26 hours ahead, isn't tomorrow at this hour")
        open("Upcoming")
        XCTAssertTrue(app.navigationBars["Upcoming"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("Tomorrow").waitForExistence(timeout: 5))
        keepScreenshot("upcoming")
    }

    func test2AFreeEventIsTurnedOnOnTheIPhone() {
        open("Upcoming")
        let meeting = element("Fictional On-Call Standup")
        scrollTo(meeting)
        meeting.tap()
        let toggle = app.switches["Ring an alarm"]
        scrollTo(toggle)
        XCTAssertEqual(toggle.value as? String, "0")
        keepScreenshot("free-event")
        toggle.tap()
        XCTAssertTrue(appearsAbove(element("Alarm rings at")), "The iPhone never confirmed turning it on")
        scrollTo(toggle)
        toggle.tap()
        // Below the switch, and only once the iPhone has answered.
        XCTAssertTrue(find(element("This event is marked Free")), "The iPhone never confirmed turning it off")
        XCTAssertFalse(element("Alarm rings at").exists)
    }

    func test2TheStatusPageChecksTheAlarms() {
        open("Alarm status")
        XCTAssertTrue(element("Ready").waitForExistence(timeout: 10))
        keepScreenshot("status")
        let check = app.buttons["Check now"]
        scrollTo(check)
        tapPromptly(check)
        XCTAssertTrue(check.waitForExistence(timeout: 30), "The iPhone never answered")
    }

    /// Looks through the whole list from the top, in drags that never pass a
    /// row: the list draws only the rows near the screen.
    @discardableResult
    private func find(_ element: XCUIElement, passes: Int = 2) -> Bool {
        // Not under the title, and not half below the screen: a tap would miss.
        func isInReach() -> Bool {
            guard element.exists else { return false }
            let place = (element.frame.midY - app.frame.minY) / app.frame.height
            return place > 0.24 && place < 0.88 && element.isHittable
        }
        for _ in 0..<passes {
            if isInReach() { return true }
            for _ in 0..<4 { app.swipeDown(velocity: .fast) }
            for _ in 0..<35 {
                if isInReach() { return true }
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).press(
                    forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)),
                    withVelocity: 250, thenHoldForDuration: 0.2)
            }
        }
        return isInReach()
    }

    /// Opens a page behind Settings by the start of its row's label.
    private func openSettingsPage(_ name: String) {
        open("Settings")
        XCTAssertTrue(app.switches["Ring alarms on your iPhone"].waitForExistence(timeout: 30), "The iPhone never sent its settings")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(find(row), "No row \(name)")
        tapPromptly(row)
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5), "\(name) did not open")
    }

    /// Settings can't be changed while a change waits or a page slides in.
    private func waitForIPhone() {
        XCTAssertTrue(element("Waiting for iPhone").waitForNonExistence(timeout: 30), "The iPhone never answered")
        Thread.sleep(forTimeInterval: 1)
    }

    /// Taps a switch and waits until the iPhone's answer shows its new value.
    private func flip(_ toggle: XCUIElement, to value: String) {
        XCTAssertTrue(find(toggle))
        waitForIPhone()
        // The switch itself: on some pages a tap on its row does nothing.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        let isSet = expectation(for: NSPredicate(format: "value == %@ AND isEnabled == true", value), evaluatedWith: toggle)
        wait(for: [isSet], timeout: 30)
    }

    func test2CalendarsAreChosenOnTheIPhone() {
        openSettingsPage("Calendars")
        let all = app.switches["Alarm for all calendars"]
        flip(all, to: "0")
        let first = app.switches.matching(NSPredicate(format: "label != '' AND label != %@", "Alarm for all calendars")).firstMatch
        XCTAssertTrue(find(first), "Each calendar gets a switch")
        let calendar = app.switches[first.label]
        keepScreenshot("calendars")
        flip(calendar, to: "0")
        flip(calendar, to: "1")
        flip(all, to: "1")
        XCTAssertTrue(calendar.waitForNonExistence(timeout: 30))
    }

    func test2AlarmHoursAreSetOnTheIPhone() {
        openSettingsPage("Alarm hours")
        let only = app.switches["Only during these hours"]
        flip(only, to: "1")
        let monday = app.switches["Monday"]
        XCTAssertTrue(find(monday), "The days appear once hours are set")
        keepScreenshot("alarm-hours")
        flip(monday, to: "0")
        flip(monday, to: "1")
        flip(only, to: "0")
        XCTAssertTrue(monday.waitForNonExistence(timeout: 30))
    }

    /// Picks an option from a picker, which watchOS opens as a page or a wheel.
    private func choose(_ option: String, from picker: String) {
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", picker)).firstMatch
        XCTAssertTrue(find(row), "No picker \(picker)")
        waitForIPhone()
        tapPromptly(row)
        let choice = app.buttons[option]
        XCTAssertTrue(find(choice), "No option \(option)")
        choice.tap()
    }

    func test2ASecondAlarmIsSetOnTheIPhone() {
        open("Settings")
        XCTAssertTrue(app.switches["Ring alarms on your iPhone"].waitForExistence(timeout: 30), "The iPhone never sent its settings")
        choose("10 minutes before", from: "Second alarm")
        XCTAssertTrue(find(element("Third alarm")), "Only a second alarm offers a third")
        keepScreenshot("second-alarm")
        choose("Off", from: "Second alarm")
        XCTAssertTrue(element("Third alarm").waitForNonExistence(timeout: 30))
    }

    func test2ACalendarGetsItsOwnTime() {
        openSettingsPage("Times by calendar")
        let calendar = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Default")).firstMatch
        XCTAssertTrue(find(calendar), "Every calendar starts at the default time")
        let name = calendar.label.components(separatedBy: ", ")[0]
        keepScreenshot("times-by-calendar")
        choose("5 minutes before", from: name)
        let changed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", name, "5 minutes before")).firstMatch
        XCTAssertTrue(changed.waitForExistence(timeout: 30), "The iPhone never confirmed the time")
        choose("Default", from: name)
        XCTAssertTrue(changed.waitForNonExistence(timeout: 30))
    }

    func test2AKeywordIsAddedAndRemovedOnTheIPhone() {
        openSettingsPage("Excluded keywords")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        keepScreenshot("keyboard")
        app.typeText("Lunch\n")
        let remove = app.buttons["Remove Lunch"]
        if !remove.waitForExistence(timeout: 10), app.buttons["Done"].exists { app.buttons["Done"].tap() }
        XCTAssertTrue(remove.waitForExistence(timeout: 20), "The iPhone never confirmed the keyword")
        keepScreenshot("keywords")
        waitForIPhone()
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 30))
    }

    /// The switch silences both devices, so Today offers the way back.
    func test2AlarmsAreTurnedOffAndOnInTheIPhonesSettings() {
        open("Settings")
        let ring = app.switches["Ring alarms on your iPhone"]
        XCTAssertTrue(ring.waitForExistence(timeout: 30), "The iPhone never sent its settings")
        keepScreenshot("settings")
        ring.tap()
        app.navigationBars.buttons.firstMatch.tap()
        let on = app.buttons["Turn on"]
        XCTAssertTrue(appearsAbove(on), "The iPhone never confirmed turning alarms off")
        keepScreenshot("off-on-iphone")
        on.tap()
        XCTAssertTrue(on.waitForNonExistence(timeout: 30))
    }

    /// The App Store pictures need these meetings without an iPhone.
    func test2TheStorePictureShowsItsMeetings() {
        app.terminate()
        app.launchArguments = ["-MASeedShowcase"]
        app.launch()
        XCTAssertTrue(element("Design Review").waitForExistence(timeout: 10))
        // The screen of the last launch can show for a moment.
        XCTAssertTrue(element("Fictional").waitForNonExistence(timeout: 10))
    }

    /// The iPhone sends the place and notes when the meeting is opened.
    func test2AMeetingShowsItsPlaceAndNotesFromTheIPhone() {
        XCTAssertTrue(element("Fictional Standup").waitForExistence(timeout: 30))
        let meeting = element("Fictional Design Review")
        scrollTo(meeting)
        meeting.tap()
        XCTAssertTrue(element("(1 hr)").waitForExistence(timeout: 30), "The iPhone never sent the details")
        keepScreenshot("details-top")
        // The list draws a row only when it comes near the screen.
        for _ in 0..<6 where !element("Bring the sketches").exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element("Bring the sketches").exists)
        keepScreenshot("details-notes")
        for _ in 0..<6 where !element("200 Example Street").isHittable { app.swipeDown(velocity: .slow) }
        keepScreenshot("details-place")
        element("200 Example Street").tap()
        let maps = XCUIApplication(bundleIdentifier: "com.apple.NanoMaps")
        let isOpen = maps.wait(for: .runningForeground, timeout: 15)
        keepScreenshot("details-maps")
        XCTAssertTrue(isOpen, "The address opens Maps")
    }

    /// Last: it opens the fictional link on the iPhone, which leaves the app.
    func test3JoinOpensOnTheIPhoneThenExplainsHandoff() {
        XCTAssertTrue(element("Fictional Standup").waitForExistence(timeout: 30))
        let meeting = element("Fictional Design Review")
        scrollTo(meeting)
        meeting.tap()
        let join = app.buttons["Join on iPhone"]
        scrollTo(join)
        join.tap()
        scrollTo(element("Opened on your iPhone"))
        keepScreenshot("joined")
        for _ in 0..<5 where !join.isHittable { app.swipeDown(velocity: .slow) }
        join.tap()
        scrollTo(element("App Switcher"))
        keepScreenshot("handoff")
    }
}

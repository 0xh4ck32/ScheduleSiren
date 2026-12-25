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
        XCTAssertTrue(element("Fictional Quick Sync").waitForExistence(timeout: 20))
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
        XCTAssertTrue(appearsAbove(resume), "The iPhone never confirmed the pause")
        keepScreenshot("paused")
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
        XCTAssertTrue(appearsAbove(resume), "The iPhone never confirmed the pause")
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

    func test2UpcomingListsTheComingDays() {
        open("Upcoming")
        XCTAssertTrue(app.navigationBars["Upcoming"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("Tomorrow").waitForExistence(timeout: 5))
        keepScreenshot("upcoming")
    }

    func test2TheStatusPageChecksAndSetsATestAlarm() {
        open("Alarm status")
        XCTAssertTrue(element("Ready").waitForExistence(timeout: 10))
        keepScreenshot("status")
        let test = app.buttons["Try a test alarm"]
        scrollTo(test)
        tapPromptly(test)
        let cancel = app.buttons["Cancel test alarm"]
        XCTAssertTrue(element("Rings at").waitForExistence(timeout: 30), "The iPhone never confirmed the test alarm")
        scrollTo(cancel)
        keepScreenshot("test-alarm")
        tapPromptly(cancel)
        XCTAssertTrue(test.waitForExistence(timeout: 30))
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
        XCTAssertFalse(element("Fictional").exists)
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

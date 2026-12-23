import XCTest

/// Lets a real alarm ring and snoozes it. Slow, so only tools/watchtest.sh
/// runs it; the Watch must then keep showing the meeting.
final class SnoozeUITests: MeetingAlarmUITestCase {
    func testSnoozingARingingAlarm() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RING_ALARM"] == "1", "Run by tools/watchtest.sh")
        try seedAndReconcile()
        app.terminate()
        app.launchArguments.append("-MASeedRingingSoon")
        app.launch()
        XCTAssertTrue(textStarting("Alarms last checked").appears(within: 15))
        XCUIDevice.shared.press(.home)

        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let snooze = springboard.buttons.matching(NSPredicate(format: "label == 'Snooze'")).firstMatch
        if !snooze.waitForExistence(timeout: 70) {
            keep(XCTAttachment(string: springboard.debugDescription), as: "screen-contents")
            keep(XCTAttachment(screenshot: XCUIScreen.main.screenshot()), as: "no-snooze")
            return XCTFail("No Snooze button on a ringing alarm")
        }
        snooze.tap()
        XCTAssertTrue(snooze.waitForNonExistence(timeout: 10))
        // The app tells the Watch in the background.
        Thread.sleep(forTimeInterval: 5)
        keep(XCTAttachment(screenshot: XCUIScreen.main.screenshot()), as: "snoozed")

        // The app keeps the meeting on its card too.
        app.activate()
        XCTAssertTrue(textStarting("Snoozed until").appears(within: 15))
        XCTAssertTrue(app.staticTexts["Fictional Quick Sync"].firstMatch.exists)
        keep(XCTAttachment(screenshot: XCUIScreen.main.screenshot()), as: "app-snoozed")
    }

    private func keep(_ attachment: XCTAttachment, as name: String) {
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

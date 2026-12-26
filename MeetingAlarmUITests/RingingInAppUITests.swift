import XCTest

/// An alarm rings while the app is open. iOS shows nothing then, so the app
/// must. Slow and needs iOS 26.0, so it runs only with RING_ALARM=1
/// (docs/TESTING.md).
final class RingingInAppUITests: MeetingAlarmUITestCase {
    func testTheAppShowsItsRingingAlarm() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RING_ALARM"] == "1", "Rings a real alarm")
        try seedAndReconcile()
        app.terminate()
        // With a quieter copy of a sound, as most people's alarms.
        app.launchArguments += ["-MASeedRingingSoon", "-settings.soundID.v1", "chime", "-settings.volume.v1", "low"]
        app.launch()
        XCTAssertTrue(textStarting("Alarms last checked").appears(within: 15))
        openSettings() // it must not matter which screen is open

        let snooze = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Snooze '")).firstMatch
        XCTAssertTrue(snooze.waitForExistence(timeout: 70), "Nothing on screen while the alarm rings")
        XCTAssertTrue(app.buttons["Stop"].exists)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "ringing-in-app"
        picture.lifetime = .keepAlways
        add(picture)
        Thread.sleep(forTimeInterval: 1) // ignores taps at first
        snooze.tap()
        XCTAssertTrue(snooze.waitForNonExistence(timeout: 10), "The alarm still rings")
        tab("Today").tap()
        XCTAssertTrue(textStarting("Snoozed until").appears(within: 15))
    }

    /// Join ends the alarm and opens the meeting.
    func testJoinEndsItAndOpensTheMeeting() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RING_ALARM"] == "1", "Rings a real alarm")
        try seedAndReconcile()
        app.terminate()
        app.launchArguments += ["-MASeedShowcase", "-MASeedRingingSoon"]
        app.launch()
        let join = app.buttons["Join Design Review with Zoom"]
        XCTAssertTrue(join.waitForExistence(timeout: 85), "Nothing on screen while the alarm rings")
        Thread.sleep(forTimeInterval: 1) // ignores taps at first
        join.tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 20), "The meeting's link must open")
        safari.terminate()
        app.activate()
        XCTAssertTrue(join.waitForNonExistence(timeout: 10), "The alarm still rings")
    }

    /// The person answers on another device while this one rings.
    func testStopElsewhereEndsIt() throws {
        try ringWithAnswerElsewhere("stop")
        tab("Today").tap()
        XCTAssertFalse(textStarting("Snoozed until").exists)
    }

    /// Later than this device's own Snooze, so a new alarm has to take over.
    func testSnoozeElsewhereSnoozesIt() throws {
        try ringWithAnswerElsewhere("snooze")
        tab("Today").tap()
        XCTAssertTrue(textStarting("Snoozed until").appears(within: 15))
    }

    private func ringWithAnswerElsewhere(_ answer: String) throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RING_ALARM"] == "1", "Rings a real alarm")
        try seedAndReconcile()
        app.terminate()
        app.launchArguments += ["-MASeedRingingSoon", "-MAPauseDevices", "-MAAnswerElsewhere", answer]
        app.launch()
        let stop = app.buttons["Stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 85), "Nothing on screen while the alarm rings")
        XCTAssertTrue(stop.waitForNonExistence(timeout: 20), "The alarm still rings")
    }

    /// The system's own Stop. history.txt must then say "alarm stopped: made
    /// here", or the other devices hear nothing of it.
    func testStopOutsideTheApp() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RING_ALARM"] == "1", "Rings a real alarm")
        try seedAndReconcile()
        app.terminate()
        app.launchArguments += ["-MASeedRingingSoon", "-MAPauseDevices"]
        app.launch()
        XCTAssertTrue(textStarting("Alarms last checked").appears(within: 15))
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let stop = springboard.buttons.matching(NSPredicate(format: "label ==[c] 'Stop'")).firstMatch
        if !stop.waitForExistence(timeout: 70) {
            let contents = XCTAttachment(string: springboard.debugDescription)
            contents.lifetime = .keepAlways
            add(contents)
            return XCTFail("No Stop button on a ringing alarm")
        }
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 3)
    }

    func testStopEndsIt() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RING_ALARM"] == "1", "Rings a real alarm")
        try seedAndReconcile()
        app.terminate()
        app.launchArguments.append("-MASeedRingingSoon")
        app.launch()
        let stop = app.buttons["Stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 85), "Nothing on screen while the alarm rings")
        Thread.sleep(forTimeInterval: 1)
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 10), "The alarm still rings")
    }
}

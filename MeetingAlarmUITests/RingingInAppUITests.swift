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

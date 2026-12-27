import XCTest

/// The App Store pictures of the Watch app. Run by
/// `bundle exec fastlane screenshots` (docs/SCREENSHOTS.md). The Watch app
/// shows made-up meetings then and needs no iPhone.
final class WatchStoreScreenshotTests: XCTestCase {
    func testScreens() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STORE_SCREENSHOTS"] == "1", "Run by fastlane screenshots")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-MASeedShowcase"]
        app.launch()
        let meeting = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Design Review'")).firstMatch
        XCTAssertTrue(meeting.waitForExistence(timeout: 30))
        keep("1-today")
        meeting.tap()
        // The switch is further down; the alarm's time is what the picture shows.
        let alarm = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Alarm rings at'")).firstMatch
        XCTAssertTrue(alarm.waitForExistence(timeout: 5))
        keep("2-meeting")
        app.navigationBars.buttons.firstMatch.tap()
        let pause = app.buttons["Pause alarms"]
        XCTAssertTrue(meeting.waitForExistence(timeout: 5))
        for _ in 0..<6 where !pause.isHittable { app.swipeUp(velocity: .slow) }
        pause.tap()
        XCTAssertTrue(app.buttons["For 1 hour"].waitForExistence(timeout: 5))
        keep("3-pause")
    }

    private func keep(_ name: String) {
        Thread.sleep(forTimeInterval: 2) // animations and scroll bars
        let attachment = XCTAttachment(
            data: XCUIScreen.main.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = "store-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

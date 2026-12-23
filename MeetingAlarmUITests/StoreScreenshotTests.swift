import XCTest

/// The App Store pictures of the iPhone and iPad app, with made-up meetings.
/// Run by `bundle exec fastlane screenshots` (docs/SCREENSHOTS.md).
final class StoreScreenshotTests: MeetingAlarmUITestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["STORE_SCREENSHOTS"] == "1", "Run by fastlane screenshots")
        // Wide, the iPad shows its two columns best.
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = .landscapeLeft }
        XCUIDevice.shared.hinge?.angle = .pi // opens an iPhone Duo
        try super.setUpWithError()
        app.terminate()
        app.launchArguments.append("-MASeedShowcase")
        // The screens don't need real alarms; the ringing one does.
        if !name.contains("testRingingAlarm") { app.launchArguments.append("-MASimulatedAlarms") }
        app.launch()
        try seedAndReconcile()
        XCTAssertTrue(agendaTitle("1:1 with Alex").appears(within: 15))
    }

    override func tearDownWithError() throws {
        // setUp skipped before there was an app.
        app?.terminate()
    }

    func testScreens() {
        settle()
        keep("2-today")

        agendaTitle("Customer Call").tap()
        XCTAssertTrue(button("Done").appears(within: 5))
        settle()
        keep("4-meeting")
        button("Done").tap()

        tab("Upcoming").tap()
        XCTAssertTrue(agendaTitle("Team Standup").appears(within: 5))
        settle()
        keep("3-upcoming")

        openSettings()
        settle()
        keep("5-settings")

        guard let hinge = XCUIDevice.shared.hinge else { return }
        tab("Today").tap()
        hinge.angle = 0
        settle()
        keep("6-closed")
    }

    func testRingingAlarm() {
        app.terminate()
        app.launchArguments = ["-MAUITestReset", "-MASeedDemoData", "-MASeedShowcase", "-MASeedRingingSoon"]
        app.launch()
        XCTAssertTrue(textStarting("Alarms last checked").appears(within: 15))
        showLockScreen()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let stop = springboard.buttons.matching(NSPredicate(format: "label == 'Stop'")).firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 70), "No alarm rang")
        Thread.sleep(forTimeInterval: 2)
        keep("1-alarm")
        stop.tap()
    }

    private func showLockScreen() {
        let lock = { _ = XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton")) }
        XCUIDevice.shared.press(.home)
        lock()
        // A new simulator welcomes its user with notifications. Unlocking once
        // takes them off the Lock Screen.
        Thread.sleep(forTimeInterval: 5)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        lock()
    }

    /// Lets animations, scroll bars and a running alarm check finish.
    private func settle() {
        Thread.sleep(forTimeInterval: 2)
        // The refresh button spins and can't be pressed during a check. The
        // first one takes about 45 seconds on a new simulator.
        let refresh = button("Refresh calendars and alarms")
        for _ in 0..<240 where refresh.exists && !refresh.isEnabled { Thread.sleep(forTimeInterval: 0.5) }
        Thread.sleep(forTimeInterval: 0.5)
    }

    /// An open iPhone Duo has its tabs at the side, as plain buttons.
    override func tab(_ name: String) -> XCUIElement {
        XCUIDevice.shared.hinge == nil ? super.tab(name) : button(name)
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(data: upright(XCUIScreen.main.screenshot().image), uniformTypeIdentifier: "public.png")
        attachment.name = "store-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// A sideways picture only carries a note to turn it, which App Store
    /// Connect may not read; this one is turned. Without transparency.
    private func upright(_ image: UIImage) -> Data {
        let pixels = CGSize(width: (image.size.width * image.scale).rounded(), height: (image.size.height * image.scale).rounded())
        var size = pixels
        // One pixel is lost on each side of the open Duo's screen.
        if size == CGSize(width: 2852, height: 2006) { size = CGSize(width: 2853, height: 2007) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            // Its last row and column are repeated rather than everything stretched.
            for shift in [size.width - pixels.width, 0] { image.draw(in: CGRect(origin: CGPoint(x: shift, y: shift), size: pixels)) }
        }
    }
}

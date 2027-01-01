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
        if !name.contains("testRinging") {
            app.launchArguments.append("-MASimulatedAlarms")
        } else if ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 0, patchVersion: 0)) {
            try allowAlarmsInSettings()
        }
        app.launch()
        try seedAndReconcile()
        XCTAssertTrue(agendaTitle("1:1 with Alex").appears(within: 15))
    }

    override func tearDownWithError() throws {
        // setUp skipped before there was an app.
        app?.terminate()
    }

    /// The screens for the pages. Two names say when the first meeting starts,
    /// so that what stands beside them shows the same times.
    func testPitchScreens() throws {
        let first = try XCTUnwrap(["9:30", "10:00", "10:30"].first { textStarting($0).exists }, "No time of the first meeting")
            .replacingOccurrences(of: ":", with: "")
        settle()
        keep("today-\(first)")

        let window = app.windows.firstMatch, isWide = window.frame.width > window.frame.height
        func showUpcoming() {
            tab("Upcoming").tap()
            XCTAssertTrue(agendaTitle("Team Standup").appears(within: 5))
            settle()
        }
        if isWide {
            // The details stand beside the list.
            showUpcoming()
            keep("upcoming")
            agendaTitle("Customer Call").tap()
            settle()
            keep("details-\(first)")
        } else {
            agendaTitle("Customer Call").tap()
            XCTAssertTrue(button("Done").appears(within: 5))
            // The sheet over the whole screen.
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.53)).press(
                forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
            settle()
            keep("details-\(first)")
            button("Done").tap()
            showUpcoming()
            keep("upcoming")
        }

        app.terminate()
        app.launchArguments += ["-MASeedLunch", "-settings.excludedKeywords.v1", "(Lunch)"]
        app.launch()
        XCTAssertTrue(textStarting("Alarms last checked").appears(within: 15))
        tab("Upcoming").tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Lunch'")).firstMatch.appears(within: 5))
        settle()
        keep("lunch")

        guard let hinge = XCUIDevice.shared.hinge else { return }
        tab("Today").tap()
        hinge.angle = 0
        settle()
        keep("closed")
    }

    /// The iOS 27 simulators refuse alarms without asking, but the switch in
    /// Settings works (developer.apple.com/forums/thread/849449).
    private func allowAlarmsInSettings() throws {
        // Only an app that has asked has the switch.
        app.launch()
        if button("Allow alarms").appears(within: 10) { button("Allow alarms").tap() }
        settle()
        // The app's page can't be opened directly in the simulator.
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.terminate()
        settings.launch()
        func row(_ label: String) -> XCUIElement { settings.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch }
        let list = settings.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 20))
        for _ in 0..<6 where !(row("Apps").exists && row("Apps").isHittable) { list.swipeUp() }
        row("Apps").tap()
        settle()
        // Wide screens show the list of apps next to the first one.
        let apps = settings.collectionViews.element(boundBy: settings.collectionViews.count - 1)
        for _ in 0..<8 where !(row("Schedule Siren").exists && row("Schedule Siren").isHittable) { apps.swipeUp() }
        if !row("Schedule Siren").exists { keep("settings") }
        row("Schedule Siren").tap()
        let alarms = settings.switches.matching(NSPredicate(format: "label CONTAINS[c] 'alarm'")).firstMatch
        if !alarms.waitForExistence(timeout: 20) {
            print("SETTINGS", settings.debugDescription)
            keep("settings")
            XCTFail("Settings has no switch for alarms")
        }
        // The element is the whole row; only its end switches.
        if alarms.value as? String != "1" { alarms.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        settle()
        XCTAssertEqual(alarms.value as? String, "1")
        settings.terminate()
        app.terminate()
    }

    /// The iPad's alarm over other apps. Its Lock Screen stays dark in the
    /// simulator.
    func testRingingBanner() throws { try ringOverOtherApps(keepingAs: "banner") }

    func testRingingBannerWithJoin() throws {
        try ringOverOtherApps(keepingAs: "banner-join", extra: ["-settings.prefersJoinButton.v1", "YES"])
    }

    private func ringOverOtherApps(keepingAs name: String, extra: [String] = []) throws {
        let stop = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons.matching(NSPredicate(format: "label == 'Stop'")).firstMatch
        for _ in 1...3 {
            app.terminate()
            app.launchArguments = ["-MAUITestReset", "-MASeedDemoData", "-MASeedShowcase", "-MASeedRingingSoon"] + extra
            waitToRingEarlyInAMinute()
            app.launch()
            XCTAssertTrue(textStarting("Alarms last checked").appears(within: 15))
            XCUIDevice.shared.press(.home)
            guard stop.waitForExistence(timeout: 80) else { continue }
            settle()
            keepWithTime(name)
            stop.tap()
            return
        }
        XCTFail("No alarm rang")
    }

    /// The app's own screen while an alarm rings and the app is open.
    func testRingingInTheApp() throws {
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
        // At the minute of the iPhone's alarm, 45 seconds after the start.
        let now = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
        let minute = try XCTUnwrap(ProcessInfo.processInfo.environment["STORE_ALARM_MINUTE"].flatMap { Int($0) })
        let wait = (minute - 1 - now.hour! * 60 - now.minute!) * 60 + 17 - now.second!
        XCTAssertTrue((0...600).contains(wait), "The simulator started too late for the iPhone's minute")
        Thread.sleep(forTimeInterval: TimeInterval(max(0, wait)))
        app.launchArguments = ["-MAUITestReset", "-MASeedDemoData", "-MASeedShowcase", "-MASeedRingingSoon"]
        app.launch()
        XCTAssertTrue(button("Stop").waitForExistence(timeout: 85), "Nothing on screen while the alarm rings")
        settle()
        keep("alarm-app")
        button("Stop").tap()
    }

    func testRingingAlarm() throws {
        try ring(keepingAs: "1-alarm", button: "Snooze")
    }

    /// With Join as the button beside Stop, as chosen in Settings.
    func testRingingAlarmWithJoin() throws {
        try ring(keepingAs: "alarm-join", button: "Join", extra: ["-settings.prefersJoinButton.v1", "YES"])
    }

    /// iOS fills a dark Lock Screen with the alarm. If the screen was still on,
    /// it shows the app's card instead ("Meeting alarm"); then once more.
    private func ring(keepingAs name: String, button: String, extra: [String] = []) throws {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func control(_ label: String) -> XCUIElement {
            springboard.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        for _ in 1...3 {
            app.terminate()
            app.launchArguments = ["-MAUITestReset", "-MASeedDemoData", "-MASeedShowcase", "-MASeedRingingSoon"] + extra
            waitToRingEarlyInAMinute()
            app.launch()
            XCTAssertTrue(textStarting("Alarms last checked").appears(within: 15))
            showLockScreen()
            guard control("Stop").waitForExistence(timeout: 70) else { continue }
            Thread.sleep(forTimeInterval: 2)
            let card = springboard.staticTexts.matching(NSPredicate(format: "label == 'Meeting alarm'")).firstMatch
            let isFullScreen = !card.exists && control(button).exists
            if isFullScreen { keepWithTime(name) }
            control("Stop").tap()
            if isFullScreen { return }
            Thread.sleep(forTimeInterval: 2)
        }
        XCTFail("No alarm rang, or iOS didn't fill the screen with it")
    }

    /// The alarm rings 45 seconds after the start. Were that at the end of a
    /// minute, the clock would already show the next one in the picture.
    private func waitToRingEarlyInAMinute() {
        let second = Calendar.current.component(.second, from: Date())
        if !(17...40).contains(second) { Thread.sleep(forTimeInterval: TimeInterval((77 - second) % 60)) }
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

    /// Lets animations and scroll bars finish.
    private func settle() { Thread.sleep(forTimeInterval: 2.5) }

    /// An open iPhone Duo has its tabs at the side, as plain buttons.
    override func tab(_ name: String) -> XCUIElement {
        XCUIDevice.shared.hinge == nil ? super.tab(name) : button(name)
    }

    /// What stands beside a ringing alarm must show the same time.
    private func keepWithTime(_ name: String) {
        keep(name + Date().formatted(Date.VerbatimFormatStyle(
            format: "-\(hour: .defaultDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)", timeZone: .current, calendar: .current)))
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

import AppKit
import MeetingAlarmCore
import SwiftUI
import Testing

private func freshSettings() -> SettingsStore {
    SettingsStore(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
}

@Test func macSettingsStartAsDecided() {
    let settings = freshSettings()
    #expect(settings.alertsOnMac, "The Mac alerts beside the iPhone unless the user turns it off")
    #expect(settings.menuBarStyle == .title)
    #expect(settings.alertDisplays == .all)
    #expect(settings.joinShortcut?.text == "⌃⌥⌘J")
    #expect(settings.sound.fileURL != nil || Bundle.main.url(forResource: "chime", withExtension: "caf") == nil)
    #expect(AlarmSound.choices.contains(settings.sound))
}

@Test func volumeStartsAtMediumAndIsKept() {
    let settings = freshSettings()
    #expect(settings.volume == .medium)
    settings.volume = .low
    #expect(settings.volume == .low)
    settings.defaults.set("deafening", forKey: "settings.volume.v1")
    #expect(settings.volume == .medium, "A damaged value never makes an alert silent")
}

@Test @MainActor func alertsAndPreviewsPlayAtTheChosenVolume() throws {
    // The tests run outside the app, whose bundle has the sounds.
    let url = try #require(Bundle(for: MacScreen.self).url(forResource: "chime", withExtension: "caf"))
    let player = try #require(AlertPresenter.player(for: url, volume: .low))
    #expect(abs(player.volume - 0.4) < 0.001)
    #expect(player.numberOfLoops == -1)
    let preview = try #require(SoundPreview.player(for: url, volume: .low))
    #expect(abs(preview.volume - 0.4) < 0.001)
}

@Test func joinShortcutCanBeChangedAndRemoved() throws {
    let settings = freshSettings()
    let custom = try #require(KeyShortcut(keyCode: 17, flags: [.command, .shift], characters: "t"))
    #expect(custom.text == "⇧⌘T")
    settings.joinShortcut = custom
    #expect(settings.joinShortcut == custom)
    settings.joinShortcut = nil
    #expect(settings.joinShortcut == nil, "Removed, not back to the standard one")
}

@Test func plainKeysAreNoShortcut() {
    #expect(KeyShortcut(keyCode: 17, flags: [.shift], characters: "T") == nil)
    #expect(KeyShortcut(keyCode: 36, flags: [.command], characters: "\r") == nil)
}

@Test func alertClosesWhenTheMeetingIsOver() {
    let now = Date()
    func alert(end: TimeInterval?) -> TimeInterval {
        ActiveAlert(id: "a", meetings: [.init(id: "m", title: "Fictional", start: now, end: end.map { now + $0 })], now: now)
            .closesAt.timeIntervalSince(now).rounded()
    }
    #expect(alert(end: 15 * 60) == 15 * 60)
    #expect(alert(end: 3 * 3600) == ActiveAlert.longest)
    #expect(alert(end: nil) == ActiveAlert.longest)
    #expect(alert(end: -5) == 60)
}

@Test @MainActor func alertCoversAllDisplaysOrOnlyTheOneInUse() {
    let left = NSRect(x: 0, y: 0, width: 100, height: 100), right = NSRect(x: 100, y: 0, width: 100, height: 100)
    func frames(_ displays: AlertDisplays, _ x: CGFloat) -> [NSRect] {
        AlertPresenter.frames(for: displays, of: [left, right], pointer: NSPoint(x: x, y: 50), main: left)
    }
    #expect(frames(.all, 150) == [left, right])
    #expect(frames(.current, 50) == [left])
    #expect(frames(.current, 150) == [right])
    #expect(frames(.current, 900) == [left], "Pointer nowhere: the main display")
    let settings = freshSettings()
    settings.alertDisplays = .current
    #expect(settings.alertDisplays == .current)
}

@Test @MainActor func alertSaysWhenTheMeetingStarts() {
    let now = Date()
    #expect(AlertContent.when(now + 600, now: now) == "Starts in 10 min")
    #expect(AlertContent.when(now + 20, now: now) == "Starts in 20 s")
    #expect(AlertContent.when(now - 5, now: now) == "Starting now")
    #expect(AlertContent.when(now - 180, now: now) == "Started 3 min ago")
}

/// This Mac runs the test, so reading its state must at least not crash.
@Test @MainActor func presenceCanBeRead() {
    #expect(MacPresence.current.idle >= 0)
}

// MARK: - Every state renders

private let zoom = MeetingLinkDetector.link(eventURL: "https://zoom.us/j/5550100123", location: nil, notes: nil)

private func line(
    _ title: String, _ minutes: Double, _ decision: EligibilityDecision = .eligible, verified: Bool = true, off: Bool = false,
    lead: Double = 0, link: MeetingLink? = nil, snoozed: Double? = nil
) -> AgendaLine {
    let start = Date() + minutes * 60
    let alarm = start - lead * 60
    return AgendaLine(
        id: title, title: title, startDate: start, decision: decision, plannedAlarmDate: verified ? alarm : nil,
        isFallbackToStart: false, isVerified: verified, isAlarmOffByUser: off, verifiedAlarmDates: verified ? [alarm] : [],
        joinLink: link, endDate: start + 1800, snoozedUntil: snoozed.map { Date() + $0 * 60 })
}

/// Set TEST_RUNNER_MAC_IMAGES=/some/folder to keep the pictures.
@MainActor
private func render(_ name: String, _ view: some View, dark: Bool = false) throws {
    let view = view.environment(\.colorScheme, dark ? .dark : .light).background(dark ? Color.black : Color.white)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    let image = try #require(renderer.cgImage, "\(name) did not render")
    #expect(image.width > 100 && image.height > 50)
    guard let folder = ProcessInfo.processInfo.environment["MAC_IMAGES"] else { return }
    let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
}

@Test @MainActor func menuRendersEveryState() throws {
    let lines = [
        line("Morning Sync", -10, verified: false, link: zoom), line("Design Review", 12, lead: 5, link: zoom),
        line("Customer Call", -1, link: zoom, snoozed: 4), line("Lunch", 45, .excluded(.markedFree), verified: false),
        line("1:1 with Alex", 60, verified: false, off: true),
        line("Quarterly roadmap planning with the whole team", 90), line("Not set", 120, verified: false),
    ]
    for dark in [false, true] {
        try render("menu-\(dark ? "dark" : "light")", MenuAgenda(lines: lines, now: Date()).frame(width: 360), dark: dark)
    }
    try render("menu-empty", MenuAgenda(lines: [], later: line("Roadmap", 24 * 60), now: Date()).frame(width: 360))
}

@Test @MainActor func alertRendersOneAndSeveralMeetings() throws {
    let now = Date()
    let one = ActiveAlert.Meeting(id: "1", title: "Design Review", start: now, end: now + 3600, link: zoom)
    let two = ActiveAlert.Meeting(id: "2", title: "Quarterly roadmap planning with the whole team", start: now, end: now + 1800)
    for (name, alerts) in [
        ("alert-one", [ActiveAlert(id: "a", meetings: [one], now: now)]),
        ("alert-shared", [ActiveAlert(id: "a", meetings: [one, two], now: now)]),
        ("alert-two", [ActiveAlert(id: "a", meetings: [one], now: now), ActiveAlert(id: "b", meetings: [two], now: now)]),
    ] {
        try render(name, AlertContent(alerts: alerts, snoozeMinutes: 5).frame(width: 1512, height: 982))
    }
}

/// Forms only draw inside a window; this one never reaches the screen.
@MainActor
private func renderWindow(_ name: String, _ view: some View, size: CGSize) async throws {
    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .aqua)
    let host = NSHostingView(rootView: view)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(200))
    let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: image)
    #expect(image.pixelsWide > 100)
    guard let folder = ProcessInfo.processInfo.environment["MAC_IMAGES"] else { return }
    try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
}

@Test @MainActor func windowsRender() async throws {
    let app = MacCoordinator.shared
    let size = CGSize(width: 540, height: 620)
    try await renderWindow("settings-general", GeneralSettings(coordinator: app).formStyle(.grouped), size: size)
    try await renderWindow("settings-alerts", AlertSettings(coordinator: app).formStyle(.grouped), size: size)
    try await renderWindow("settings-meetings", MeetingSettings(coordinator: app).formStyle(.grouped), size: size)
    try await renderWindow("settings-status", StatusSettings(coordinator: app).formStyle(.grouped), size: size)
    for step in [SetupView.Step.welcome, .calendar, .alerts] {
        try await renderWindow("setup-\(step)", SetupView(coordinator: app, step: step), size: CGSize(width: 480, height: 540))
    }
    try await renderWindow("menu-window", MenuView(coordinator: app), size: CGSize(width: 360, height: 160))
}

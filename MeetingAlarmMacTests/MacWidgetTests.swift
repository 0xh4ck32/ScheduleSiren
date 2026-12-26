import AppKit
import MeetingAlarmCore
import SwiftUI
import Testing

/// The desktop widgets and what the app hands them. Set
/// TEST_RUNNER_MAC_IMAGES to a folder to keep the pictures.
@MainActor
struct MacWidgetTests {
    private static let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!

    private func snapshot(
        _ starts: [TimeInterval], state: SnapshotAlarmState = .verified, lead: TimeInterval = 0,
        title: String? = "Fictional Planning", health: SnapshotHealth = .healthy, at date: Date = noon
    ) -> SyncSnapshot {
        SyncSnapshot(
            version: SyncSnapshot.currentVersion, generatedAt: date,
            meetings: starts.enumerated().map { index, start in
                SnapshotMeeting(
                    id: "\(index)", title: title, meetingStart: Self.noon + start, alarmDate: Self.noon + start - lead,
                    alarmVerified: state == .verified, isFallbackToStart: false, alarmState: state, isPaused: health == .paused)
            },
            verifiedAlarmCount: state == .verified ? starts.count : 0, unscheduledCount: 0, coverageEnd: nil,
            lastCalendarReadAt: date, lastReconciliationAt: date, health: health)
    }

    private func entry(_ snapshot: SyncSnapshot?) -> MeetingEntry {
        MeetingEntry(date: Self.noon, content: snapshot.map { WidgetContent(snapshot: $0, now: Self.noon) })
    }

    @Test func everyLayoutRendersInEveryState() throws {
        let hour: TimeInterval = 3600, day = 24 * hour
        let today = (1...8).map { Double($0) * hour }
        let states: [(String, MeetingEntry)] = [
            ("armed", entry(snapshot(today))), ("early", entry(snapshot(today, lead: 600))),
            ("off", entry(snapshot(today, state: .off))),
            ("closed", entry(snapshot(today).withoutAlerts)),
            ("paused", entry(snapshot(today, state: .off, health: .paused))),
            ("private", entry(snapshot(today, title: nil))),
            ("later", entry(snapshot([day, day + hour, 2 * day, 3 * day]))), ("later-one", entry(snapshot([day]))),
            ("empty", entry(snapshot([]))), ("unsynced", entry(nil)),
        ]
        for scheme in [ColorScheme.light, .dark] {
            for (name, entry) in states {
                let suffix = "\(name)-\(scheme == .dark ? "dark" : "light")"
                let home = HomeWidgetBackground(entry: entry)
                try save("widget-small-\(suffix)", NextMeetingView(entry: entry, isWide: false), 170, 170, home, scheme)
                try save("widget-medium-\(suffix)", NextMeetingView(entry: entry, isWide: true), 364, 170, home, scheme)
                try save("widget-list-medium-\(suffix)", UpcomingMeetingsView(entry: entry, rowLimit: 3), 364, 170, Theme.widgetCard, scheme)
                try save("widget-list-large-\(suffix)", UpcomingMeetingsView(entry: entry, rowLimit: 6), 364, 382, Theme.widgetCard, scheme)
            }
        }
    }

    @Test func bothWidgetsCanBeBuiltAndTheGalleryShowsMeetings() throws {
        _ = NextMeetingWidget().body
        _ = UpcomingMeetingsWidget().body
        #expect(try #require(MeetingEntry.example.content).rows.count == 3)
    }

    /// The iPhone rings an alarm; the Mac shows an alert.
    @Test func theMacSaysAlert() throws {
        func note(_ snapshot: SyncSnapshot) throws -> String? { try #require(entry(snapshot).content?.rows.first).alarmNote }
        #expect(try note(snapshot([3600], state: .off)) == "Alert off")
        #expect(try note(snapshot([3600]).withoutAlerts) == "No alert set")
        let early = try #require(try note(snapshot([3600], lead: 600)))
        #expect(early.hasPrefix("Alert 10"), "\(early)")
        #expect(WidgetContent.Notice.paused(until: nil).text == "Alerts paused")
    }

    @Test func widgetsUpdateOnAChangeAndOtherwiseEveryHalfHour() throws {
        let files = try Files()
        for (snapshot, updates) in [
            (snapshot([3600]), 1), (snapshot([3600], at: Self.noon + 300), 1), (snapshot([7200], at: Self.noon + 600), 2),
            (snapshot([7200], health: .paused, at: Self.noon + 900), 3), (snapshot([7200], health: .paused, at: Self.noon + 2700), 4),
        ] {
            try files.snapshots.writeSnapshot(snapshot)
            #expect(files.updates.count == updates)
            #expect(files.store.read() == snapshot, "Always saved, also without an update")
        }
    }

    @Test func aClosedAppPromisesNoAlerts() throws {
        let files = try Files()
        files.snapshots.appWillQuit()
        #expect(files.updates.count == 0 && files.store.read() == nil, "Nothing was ever checked")
        try files.snapshots.writeSnapshot(snapshot([3600, 7200]))
        files.snapshots.appWillQuit()
        let last = try #require(files.store.read())
        #expect(last.meetings.allSatisfy { $0.alarmState == .missing && !$0.alarmVerified } && last.verifiedAlarmCount == 0)
        #expect(last.health == .needsAttention && files.updates.count == 2)
        #expect(snapshot([3600], state: .off, health: .paused).withoutAlerts.meetings.first?.alarmState == .off)
        #expect(snapshot([3600], state: .off, health: .paused).withoutAlerts.meetings.first?.isPaused == true)
    }

    @Test func withoutASharedFolderSavingFails() {
        #expect(throws: CocoaError.self) { try MacSnapshots(directory: { nil }, updateWidgets: {}).writeSnapshot(snapshot([])) }
    }

    /// From the calendar through the app to the widget's file.
    @Test func aCheckReachesTheWidgetAndHidesTitlesWhenAsked() async throws {
        for showsTitles in [true, false] {
            let files = try Files()
            let rig = Rig(startsIn: 900, snapshots: files.snapshots) { $0.snapshotShowsTitles = showsTitles }
            await rig.app.check()
            let meeting = try #require(files.store.read()?.meetings.first)
            #expect(meeting.title == (showsTitles ? "Fictional" : nil) && meeting.alarmState == .verified)
            rig.app.willQuit()
            #expect(files.store.read()?.meetings.first?.alarmState == .missing)
        }
    }

    private final class Count: @unchecked Sendable { var count = 0 }

    private struct Files {
        let store: SnapshotStore
        let updates = Count()
        let snapshots: MacSnapshots

        init() throws {
            let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            store = SnapshotStore(directoryURL: folder)
            snapshots = MacSnapshots(directory: { folder }, updateWidgets: { [updates] in updates.count += 1 })
        }
    }

    private func save(
        _ name: String, _ view: some View, _ width: CGFloat, _ height: CGFloat, _ background: some View, _ scheme: ColorScheme
    ) throws {
        // Colours with a light and a dark value follow the app's appearance.
        NSApplication.shared.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        defer { NSApplication.shared.appearance = nil }
        let renderer = ImageRenderer(content: view.padding(16).frame(width: width, height: height)
            .background(background).environment(\.colorScheme, scheme))
        renderer.scale = 2
        let image = try #require(renderer.cgImage, "\(name) did not render")
        #expect(image.width == Int(width) * 2 && image.height == Int(height) * 2)
        if let folder = ProcessInfo.processInfo.environment["MAC_IMAGES"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(filePath: folder).appending(path: name + ".png"))
        }
    }
}

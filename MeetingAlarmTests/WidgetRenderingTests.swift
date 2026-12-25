import AlarmKit
import Foundation
import MeetingAlarmCore
import SwiftUI
import Testing

/// Renders every widget layout in every state. Set TEST_RUNNER_WIDGET_IMAGES
/// to a folder to keep the images for a design review.
@MainActor
struct WidgetRenderingTests {
    private static let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!

    private func entry(
        health: SnapshotHealth = .healthy, count: Int = 9, state: SnapshotAlarmState = .verified,
        title: String? = "Fictional Planning With A Long Title", age: TimeInterval = 300, lead: TimeInterval = 600,
        trustsStaleAlarms: Bool = true, snoozed: Bool = false
    ) -> MeetingEntry {
        let meetings = (0..<count).map { index -> SnapshotMeeting in
            let start = Self.noon.addingTimeInterval(Double(index) * 3600 + 1500)
            return SnapshotMeeting(
                id: "\(index)", title: title, meetingStart: start, alarmDate: start.addingTimeInterval(-lead),
                alarmVerified: state == .verified, isFallbackToStart: false, alarmState: state,
                snoozedUntil: snoozed && index == 0 ? Self.noon.addingTimeInterval(540) : nil,
                isPaused: health == .paused)
        }
        let synced = Self.noon.addingTimeInterval(-age)
        let snapshot = SyncSnapshot(
            version: SyncSnapshot.currentVersion, generatedAt: synced, meetings: meetings, verifiedAlarmCount: count,
            unscheduledCount: 0, coverageEnd: nil, lastCalendarReadAt: synced, lastReconciliationAt: synced, health: health)
        return MeetingEntry(date: Self.noon, content: WidgetContent(
            snapshot: snapshot, now: Self.noon, trustsStaleAlarms: trustsStaleAlarms))
    }

    /// Nothing left today; `later` holds each meeting's days ahead.
    private func finished(
        _ later: [Int], state: SnapshotAlarmState = .verified, lead: TimeInterval = 0,
        title: String? = "Fictional Planning With A Long Title", age: TimeInterval = 300, health: SnapshotHealth = .healthy
    ) -> MeetingEntry {
        let meetings = later.enumerated().map { index, days -> SnapshotMeeting in
            let day = Calendar.current.date(byAdding: .day, value: days, to: Self.noon)!
            let start = day.addingTimeInterval(Double(index) * 2700 - 3 * 3600)
            return SnapshotMeeting(
                id: "\(index)", title: title, meetingStart: start, alarmDate: start.addingTimeInterval(-lead),
                alarmVerified: state == .verified, isFallbackToStart: false, alarmState: state)
        }
        let synced = Self.noon.addingTimeInterval(-age)
        let snapshot = SyncSnapshot(
            version: SyncSnapshot.currentVersion, generatedAt: synced, meetings: meetings, verifiedAlarmCount: later.count,
            unscheduledCount: 0, coverageEnd: nil, lastCalendarReadAt: synced, lastReconciliationAt: synced, health: health)
        return MeetingEntry(date: Self.noon, content: WidgetContent(snapshot: snapshot, now: Self.noon))
    }

    /// The Watch's own layouts. Its other complications are the Lock Screen ones.
    @Test func everyWatchLayoutRendersInEveryState() throws {
        let states: [(String, MeetingEntry)] = [
            ("armed", entry()), ("at-start", entry(lead: 0)), ("one", entry(count: 1)), ("off", entry(state: .off)),
            ("missing", entry(health: .needsAttention, state: .missing)), ("paused", entry(health: .paused, state: .off)),
            ("stale", entry(age: 7 * 3600, trustsStaleAlarms: false)), ("private", entry(title: nil)),
            ("snoozed", entry(snoozed: true)),
            ("empty", entry(count: 0)), ("unsynced", MeetingEntry(date: Self.noon, content: nil)),
        ]
        for (name, entry) in states {
            try save("watch-two-\(name)", NextTwoMeetingsView(entry: entry), 176, 76, Theme.armedField, .dark, padding: 6)
            try save("watch-rectangular-\(name)", LockScreenRectangular(entry: entry), 176, 76, Color.black, .dark, padding: 2)
            try save("watch-corner-\(name)", WatchCorner(entry: entry), 44, 44, Color.black, .dark, padding: 0)
            try save("watch-circular-\(name)", LockScreenCircular(entry: entry), 48, 48, Color.black, .dark, padding: 0)
        }
    }

    @Test func everyLayoutRendersInEveryState() throws {
        let states: [(String, MeetingEntry)] = [
            ("armed", entry()), ("at-start", entry(lead: 0)), ("off", entry(state: .off)), ("missing", entry(health: .needsAttention, state: .missing)),
            ("paused", entry(health: .paused, state: .off)), ("stale", entry(age: 7 * 3600)), ("private", entry(title: nil)),
            ("snoozed", entry(snoozed: true)),
            ("empty", entry(count: 0)), ("unsynced", MeetingEntry(date: Self.noon, content: nil)),
            ("later", finished([1, 1, 1, 2, 2])), ("later-one", finished([1])), ("later-many", finished([1, 1, 2, 2, 3, 3, 4, 5])),
            ("later-week", finished([7])), ("later-private", finished([1, 3], title: nil)),
            ("later-lead", finished([1, 2, 3, 4, 5, 6], lead: 600)), ("later-off", finished([1, 1, 2], state: .off)),
            ("later-missing", finished([1, 1], state: .missing, health: .needsAttention)),
            ("later-stale", finished([1, 1, 1], age: 7 * 3600)),
        ]
        for scheme in [ColorScheme.light, .dark] {
            for (name, entry) in states {
                let suffix = "\(name)-\(scheme == .dark ? "dark" : "light")"
                let home = HomeWidgetBackground(entry: entry)
                let plain = Color(.secondarySystemGroupedBackground)
                try save("small-\(suffix)", NextMeetingView(entry: entry, isWide: false), 170, 170, home, scheme)
                try save("medium-\(suffix)", NextMeetingView(entry: entry, isWide: true), 364, 170, home, scheme)
                try save("list-medium-\(suffix)", UpcomingMeetingsView(entry: entry, rowLimit: 3), 364, 170, plain, scheme)
                try save("list-large-\(suffix)", UpcomingMeetingsView(entry: entry, rowLimit: 6), 364, 382, plain, scheme)
                guard scheme == .dark else { continue }
                try save("lock-rectangular-\(name)", LockScreenRectangular(entry: entry), 172, 76, Color.black, scheme, padding: 0)
                try save("lock-circular-\(name)", LockScreenCircular(entry: entry), 76, 76, Color.black, scheme, padding: 0)
                try save("lock-inline-\(name)", LockScreenInline(entry: entry), 260, 26, Color.black, scheme, padding: 0)
            }
        }
    }

    /// The smallest iPads have a shorter large widget: rows are left out there
    /// sooner than pushed over the edge.
    @Test func theLargeListKeepsItsMarginsOnASmallIPad() throws {
        for (name, entry) in [("lead", entry()), ("later", finished([1, 1, 2, 2, 3, 3, 4, 5], lead: 600))] {
            let renderer = ImageRenderer(content: UpcomingMeetingsView(entry: entry, rowLimit: 6)
                .padding(16).frame(width: 306, height: 306).background(Color.white).environment(\.colorScheme, .light))
            let image = try #require(renderer.cgImage)
            for (edge, y) in [("top", 0), ("bottom", image.height - 12)] {
                let strip = try #require(image.cropping(to: CGRect(x: 0, y: y, width: image.width, height: 12)))
                #expect(isBlank(strip), "\(name): something is drawn in the \(edge) margin")
            }
        }
    }

    private func isBlank(_ image: CGImage) -> Bool {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            )?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)) != nil
        }
        return drawn && pixels.allSatisfy { $0 > 250 }
    }

    /// The Lock Screen countdown after Snooze, and while the alarm rings.
    @Test func theSnoozedAlarmRenders() throws {
        func attributes(canJoin: Bool, title: LocalizedStringResource?) -> AlarmAttributes<MeetingAlarmMetadata> {
            let alert = AlarmPresentation.Alert(
                title: "Fictional Planning", stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"))
            return AlarmAttributes(
                presentation: AlarmPresentation(alert: alert, countdown: title.map { .init(title: $0) }),
                metadata: MeetingAlarmMetadata(memberIDs: ["a"], canJoin: canJoin), tintColor: Theme.amber)
        }
        let countdown = AlarmPresentationState.Mode.countdown(.init(
            totalCountdownDuration: 300, previouslyElapsedDuration: 0, startDate: .now, fireDate: .now + 300))
        let ringing = AlarmPresentationState.Mode.alert(.init(time: .init(hour: 12, minute: 0)))
        for (name, mode, canJoin, title) in [
            ("countdown", countdown, true, "Fictional Planning"), ("no-link", countdown, false, "Fictional Planning"),
            ("ringing", ringing, true, nil),
        ] as [(String, AlarmPresentationState.Mode, Bool, LocalizedStringResource?)] {
            let view = SnoozedAlarmView(
                attributes: attributes(canJoin: canJoin, title: title), state: AlarmPresentationState(alarmID: UUID(), mode: mode))
            try save("snooze-\(name)", view, 364, 160, Theme.armedField, .dark, padding: 0)
        }
        #expect(String(localized: attributes(canJoin: false, title: nil).snoozeTitle) == "Meeting")
    }

    /// WidgetKit stops the app's widgets when a configuration can't be built.
    @Test func everyWidgetConfigurationCanBeBuilt() {
        _ = NextMeetingWidget().body
        _ = UpcomingMeetingsWidget().body
        _ = LockScreenMeetingWidget().body
        _ = SnoozedAlarmActivity().body
        _ = NextTwoMeetingsWidget().body
    }

    /// The widget gallery must never look empty, whatever the time is.
    @Test func theGalleryExampleHasMeetings() throws {
        let example = MeetingEntry.example
        #expect(try #require(example.content).rows.map(\.title) == ["Design Sync", "1:1 with Alex", "Roadmap Review"])
        try save("example", NextMeetingView(entry: example), 170, 170, HomeWidgetBackground(entry: example), .light)
    }

    private func save(
        _ name: String, _ view: some View, _ width: CGFloat, _ height: CGFloat, _ background: some View,
        _ scheme: ColorScheme, padding: CGFloat = 16
    ) throws {
        let renderer = ImageRenderer(content: view.padding(padding).frame(width: width, height: height)
            .background(background).environment(\.colorScheme, scheme))
        renderer.scale = 2
        let image = try #require(renderer.uiImage, "\(name) did not render")
        #expect(image.size == CGSize(width: width, height: height))
        if let folder = ProcessInfo.processInfo.environment["WIDGET_IMAGES"] {
            try image.pngData()?.write(to: URL(filePath: folder).appending(path: name + ".png"))
        }
    }
}

/// The start's time is never repeated as the alarm's.
@MainActor
struct WidgetWordingTests {
    private func row(lead: Double, state: SnapshotAlarmState = .verified, isPaused: Bool = false) throws -> WidgetContent.Row {
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let start = noon.addingTimeInterval(3 * 3600)
        let meeting = SnapshotMeeting(
            id: "a", title: "Fictional", meetingStart: start, alarmDate: start.addingTimeInterval(-lead * 60),
            alarmVerified: state == .verified, isFallbackToStart: false, alarmState: state, isPaused: isPaused)
        let snapshot = SyncSnapshot(
            version: SyncSnapshot.currentVersion, generatedAt: noon, meetings: [meeting], verifiedAlarmCount: 1,
            unscheduledCount: 0, coverageEnd: nil, lastCalendarReadAt: noon, lastReconciliationAt: noon, health: isPaused ? .paused : .healthy)
        return try #require(WidgetContent(snapshot: snapshot, now: noon).rows.first)
    }

    @Test func countdownRoundsUpToTheMinuteAndEndsAtNow() throws {
        let row = try row(lead: 0)
        func text(_ seconds: Double) -> String { String(row.lastHourFormat.format(row.start.addingTimeInterval(-seconds)).characters) }
        #expect([3600, 301, 300, 299, 60, 1, 0].map(text) == [
            "in 1 hour", "in 6 minutes", "in 5 minutes", "in 5 minutes", "in 1 minute", "in 1 minute", "now",
        ])
    }

    @Test func alarmNoteSaysOnlyWhatTheBellCannot() throws {
        #expect(try row(lead: 0).alarmNote == nil)
        #expect(try row(lead: 0).alarmLabel == "Alarm at start")
        #expect(try row(lead: 5).alarmNote?.hasSuffix("before") == true)
        #expect(try row(lead: 0, state: .off).alarmNote == "Alarm off")
        #expect(try row(lead: 0, state: .off, isPaused: true).alarmNote == "Paused")
        #expect(try row(lead: 0, state: .missing).alarmNote == "No alarm set")
    }
}

/// Another day's meeting must never read as today's (owner requirement).
@MainActor
struct WidgetLaterDayTests {
    @Test func everyLaterDayIsNamed() {
        let today = Calendar.current.startOfDay(for: Date())
        func name(_ days: Int) -> String {
            let date = Calendar.current.date(byAdding: .day, value: days, to: today)!
            return WidgetContent.Day(date: date, daysAhead: days, rows: []).name
        }
        #expect(name(1) == "Tomorrow")
        #expect(Set((1...7).map(name)).count == 7)
        #expect(name(7) != today.formatted(.dateTime.weekday(.wide)), "The same weekday next week needs its date")
    }
}

/// Tapping a widget opens the app (FR-16).
@MainActor
struct WidgetTapTests {
    /// iOS ties a placed widget to its kind. If a kind disappears, the widget
    /// stays on the Home Screen but stops updating and ignores taps.
    @Test func placedWidgetsKeepTheirKinds() {
        #expect(NextMeetingWidget.kind == "PoCWidget")
        #expect(UpcomingMeetingsWidget.kind == "UpcomingMeetingsWidget")
        #expect(LockScreenMeetingWidget.kind == "LockScreenMeetingWidget")
    }

    @Test func appHandlesTheWidgetLink() throws {
        let types = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(schemes.contains(try #require(refreshURL.scheme)))
        #expect(refreshURL.host() == "refresh")
    }
}

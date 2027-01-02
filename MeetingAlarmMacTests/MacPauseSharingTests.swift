import CloudKit
import Foundation
import MeetingAlarmCore
import SwiftUI
import Testing

/// Pauses that come from or go to the person's other devices.
@Suite @MainActor struct MacPauseSharingTests {
    private let cloud = PauseStandIn()

    @Test func aPauseFromTheIPhoneSilencesThisMacAndIsConfirmed() async {
        let rig = Rig(startsIn: 3600)
        rig.app.sharePauses(through: cloud)
        await rig.app.check()
        #expect(rig.app.outcome?.verifiedAlarmCount == 1)
        let pause = await cloud.set(true, by: .iPhone)
        await rig.app.sharing?.sync()
        #expect(rig.app.isPaused && rig.app.outcome?.verifiedAlarmCount == 0)
        await rig.app.sharing?.sync()
        #expect(await cloud.confirmed(by: .mac)?.id == pause.id)
        await cloud.set(false, by: .iPhone)
        await rig.app.sharing?.sync()
        #expect(!rig.app.isPaused && rig.app.outcome?.verifiedAlarmCount == 1)
    }

    @Test func aPauseOnThisMacIsSent() async {
        let rig = Rig(startsIn: 3600)
        rig.app.sharePauses(through: cloud)
        await rig.app.setPaused(true, until: Date() + 3600)
        await rig.app.sharing?.sync()
        #expect(await cloud.pause?.source == .mac)
        #expect(await cloud.pause?.until != nil)
    }

    @Test func oneMeetingFollowsTheOtherDevicesAndThisMac() async throws {
        let rig = Rig(titles: ["Review", "Planning"], startsIn: 3600)
        rig.app.sharePauses(through: cloud)
        await rig.app.check()
        let review = try #require(rig.app.outcome?.lines.first { $0.title == "Review" })
        func offTitles() -> [String] { (rig.app.outcome?.lines ?? []).filter(\.isAlarmOffByUser).map(\.title) }
        await cloud.turn("Review", at: review.startDate, on: false)
        await rig.app.sharing?.sync()
        #expect(offTitles() == ["Review"])
        await rig.app.setLeadTime(minutes: 5, for: review.id)
        await rig.app.sharing?.sync()
        #expect(offTitles().isEmpty)
        let code = MeetingCode.code(title: "Review", start: review.startDate)
        #expect(await cloud.switches.byCode[code]?.isOn == true)
        await rig.app.setAlarmEnabled(false, for: review.id)
        await rig.app.sharing?.sync()
        #expect(await cloud.switches.byCode[code]?.isOn == false)
    }

    @Test func aFreeEventIsTurnedOnHereAndElsewhere() async throws {
        let start = Date() + 3600
        let rig = Rig(calendar: FictionalCalendar(meetings: [
            MeetingOccurrence(id: "free", title: "Standup", startDate: start, endDate: start + 1800, isAllDay: false, isMarkedFree: true),
        ]))
        rig.app.sharePauses(through: cloud)
        await rig.app.check()
        #expect(rig.app.outcome?.verifiedAlarmCount == 0)
        await rig.app.setAlarmEnabled(true, for: "free")
        #expect(rig.app.outcome?.verifiedAlarmCount == 1)
        await rig.app.sharing?.sync()
        let code = MeetingCode.code(title: "Standup", start: start)
        #expect(await cloud.switches.byCode[code]?.isOn == true)
        // Its own time, and the usual one again: it stays on.
        await rig.app.setLeadTime(minutes: 5, for: "free")
        #expect(rig.app.outcome?.lines.first?.leadOverride?.minutes == 5)
        await rig.app.setLeadTime(minutes: nil, for: "free")
        #expect(rig.app.outcome?.lines.first?.leadOverride == nil && rig.app.outcome?.verifiedAlarmCount == 1)
        await cloud.turn("Standup", at: start, on: false)
        await rig.app.sharing?.sync()
        #expect(rig.app.outcome?.verifiedAlarmCount == 0)
        await cloud.turn("Standup", at: start, on: true)
        await rig.app.sharing?.sync()
        #expect(rig.app.outcome?.verifiedAlarmCount == 1)
    }

    /// The Mac asks its calendar accounts, which answer a moment later.
    @Test func aMeetingAddedOnTheIPhoneShowsUpHere() async {
        let calendar = GrowingCalendar(), start = Date() + 3600
        let rig = Rig(calendar: calendar)
        rig.app.askAccountsForNews = { calendar.add("Planning", at: start) }
        rig.app.sharePauses(through: cloud)
        await rig.app.check()
        await rig.app.sharing?.sync()
        #expect(rig.app.outcome?.lines.isEmpty == true)
        await cloud.find("Planning", at: start)
        await rig.app.sharing?.sync()
        await rig.app.sharing?.looked()
        #expect(rig.app.outcome?.lines.map(\.title) == ["Planning"] && rig.app.outcome?.verifiedAlarmCount == 1)
    }

    @Test func aMeetingAddedOnThisMacIsAnnounced() async {
        let calendar = GrowingCalendar(), start = Date() + 3600
        let rig = Rig(calendar: calendar)
        rig.app.sharePauses(through: cloud)
        await rig.app.check()
        calendar.add("Planning", at: start)
        await rig.app.check()
        await rig.app.sharing?.sync()
        #expect(await cloud.switches.calendarChange?.new == [MeetingCode.code(title: "Planning", start: start)])
    }

    /// Without a push: the Mac asks by itself while its alert is open.
    @Test(arguments: [nil, 600.0]) func anAnswerOnTheIPhoneClosesTheAlert(snooze: TimeInterval?) async throws {
        let rig = Rig()
        rig.app.sharePauses(through: cloud)
        await rig.app.check()
        #expect(await rig.waits { !rig.app.alerts.isEmpty })
        let line = try #require(rig.app.outcome?.lines.first)
        let until = snooze.map { Date() + $0 }
        await cloud.answer("Fictional", at: line.startDate, snoozedUntil: until)
        for _ in 0..<2 where !rig.app.alerts.isEmpty { _ = await rig.waits { rig.app.alerts.isEmpty } }
        #expect(rig.app.alerts.isEmpty)
        #expect(await rig.waits { rig.app.outcome?.lines.first?.snoozedUntil == until && (until != nil || rig.app.outcome?.lines.first?.isAlarmOffByUser == true) })
    }

    @Test func answersOnThisMacAreSent() async throws {
        let rig = Rig()
        rig.app.sharePauses(through: cloud)
        await rig.app.check()
        #expect(await rig.waits { !rig.app.alerts.isEmpty })
        let line = try #require(rig.app.outcome?.lines.first), alert = try #require(rig.app.alerts.first)
        let code = MeetingCode.code(title: line.title, start: line.startDate)
        rig.app.snooze(alert.id)
        #expect(await rig.waits { rig.app.alerts.isEmpty })
        for _ in 0..<100 where await cloud.switches.answers.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await cloud.switches.answers[code]?.snoozedUntil != nil)
        rig.app.dismiss(alert.id)
        for _ in 0..<100 where await cloud.switches.answers[code]?.snoozedUntil != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await cloud.switches.answers[code]?.snoozedUntil == nil)
    }

    @Test func aMacWithoutCalendarAccessDoesNotConfirm() async {
        let rig = Rig(permissions: MacPermissions(status: { .denied }), startsIn: 3600)
        rig.app.sharePauses(through: cloud)
        await cloud.set(true, by: .iPhone)
        await rig.app.check()
        await rig.app.sharing?.sync()
        #expect(rig.app.isPaused)
        #expect(await cloud.confirmed(by: .mac) == nil)
    }

    /// The Mac slept, so nothing was fetched before the alert was due.
    @Test func aDueAlertWaitsForICloudButNotLong() async {
        await cloud.answer(after: .milliseconds(300))
        let paused = Rig(startsIn: 0.5)
        await paused.app.check()
        paused.app.sharePauses(through: cloud)
        await cloud.set(true, by: .iPhone)
        #expect(await paused.waits { paused.app.isPaused })
        #expect(paused.app.alerts.isEmpty)

        let slow = PauseStandIn()
        await slow.answer(after: .seconds(20))
        let rig = Rig(startsIn: 0.5)
        await rig.app.check()
        rig.app.sharePauses(through: slow)
        #expect(await rig.waits { !rig.app.alerts.isEmpty }, "iCloud didn't answer in time")
    }

    @Test func theMenuShowsEveryDevice() async throws {
        let rig = Rig(startsIn: 3600)
        await cloud.add(.iPad)
        rig.app.sharePauses(through: cloud)
        let pause = SharedPause(isPaused: true, until: nil, changedAt: Date() - 120, source: .iPhone)
        await cloud.add(.iPhone, confirmed: pause)
        await cloud.receive(pause)
        await rig.app.check()
        await rig.app.sharing?.sync()
        let screen = MacScreen(VStack { MacNotices(coordinator: rig.app) }.frame(width: 360))
        #expect(await screen.shows("iPad, may still ring"))
        #expect(await screen.shows("iPhone, paused"))
        #expect(await screen.shows("iPad may still ring. Open Schedule Siren there to pause it."), "Without a click")
        await screen.press("iPad, may still ring")
        #expect(await screen.shows("Paused on your iPhone. iPad may still ring."))
        await cloud.receive(SharedPause(isPaused: false, until: nil, changedAt: Date() - 90, source: .iPhone))
        await rig.app.sharing?.sync()
        #expect(await screen.shows("may still be paused"))
    }

    /// The whole way from a left out alert to the menu.
    @Test func aLeftOutAlertIsReportedOnlyIfTheIPhoneHadNoAlarm() async throws {
        for hadAlarm in [true, false] {
            let cloud = PauseStandIn()
            let rig = Rig(startsIn: 1)
            rig.isInUse = false
            await rig.app.check()
            let line = try #require(rig.app.outcome?.lines.first)
            let codes = hadAlarm ? [MeetingCode.code(title: line.title, start: line.startDate)] : []
            await cloud.add(.iPhone, alarms: SharedAlarms(since: Date() - 3600, codes: codes))
            rig.app.sharePauses(through: cloud)
            #expect(await rig.waits { rig.app.skippedToday == 1 })
            await rig.app.sharing?.sync()
            #expect(rig.app.alerts.isEmpty && rig.app.skippedSummary.unconfirmed.isEmpty)
            #expect(rig.app.skippedSummary.missed.isEmpty == hadAlarm)
            let screen = MacScreen(VStack { MacNotices(coordinator: rig.app) }.frame(width: 360))
            if hadAlarm {
                #expect(!rig.app.settings.skippedAlerts.isEmpty)
            } else {
                #expect(await screen.shows("Nothing rang while you were away"))
                #expect(await screen.shows("Your iPhone had no alarm for this meeting"))
                #expect(await screen.shows("Fictional"))
                try screen.save("menu-missed-alert")
                await screen.press("Close")
                #expect(await rig.waits { !screen.texts.contains { $0.contains("Nothing rang") } })
            }
            #expect(await cloud.alarms(of: .mac) == nil, "The Mac shares nothing about meetings")
        }
    }

    /// Titles switched off stay off in what is saved, too.
    @Test func hiddenTitlesAreNotSavedWithALeftOutAlert() async {
        let rig = Rig(startsIn: 0.5) { $0.snapshotShowsTitles = false }
        rig.isInUse = false
        await rig.app.check()
        #expect(await rig.waits { rig.app.skippedToday == 1 })
        #expect(rig.app.settings.skippedAlerts.map(\.title) == [nil])
        #expect(rig.app.skippedSummary.unconfirmed.map(\.title) == [nil])
    }

    @Test func aPauseCanEndOnADate() async {
        var end: Date?
        let screen = MacScreen(PauseUntilDateView { end = $0 }, size: CGSize(width: 300, height: 400))
        #expect(await screen.shows("Alerts start again on"))
        await screen.press("Pause")
        #expect(end == Calendar.current.date(byAdding: .day, value: 7, to: Calendar.current.startOfDay(for: Date())))
    }

    /// What `-MAPauseDevices` shows in the end-to-end tests.
    @Test func theDemoDevicesAnswerAndStaySilent() async {
        let rig = Rig(startsIn: 3600)
        rig.app.sharePauses(through: DemoPauseCloud())
        await rig.app.setPaused(true)
        await rig.app.sharing?.sync()
        await rig.app.sharing?.sync()
        let devices = rig.app.sharing?.overview(now: Date() + 10).devices ?? []
        #expect(devices.map(\.label) == ["iPhone, paused", "Apple Watch, paused", "iPad, may still ring", "Mac, paused"])
        rig.app.sharing?.turn(on: false)
        await rig.app.sharing?.sync()
        #expect(rig.app.sharing?.overview(now: Date()).devices.isEmpty == true)
    }

    @Test func theSwitchNeedsAnAccount() async {
        let rig = Rig(startsIn: 3600)
        rig.app.sharePauses(through: cloud)
        await cloud.fail(with: .noAccount)
        await rig.app.check()
        await rig.app.sharing?.sync()
        let screen = MacScreen(GeneralSettings(coordinator: rig.app).formStyle(.grouped).frame(width: 540, height: 900))
        #expect(await screen.shows("Sign in to iCloud to share pauses"))
        await cloud.fail(with: nil)
        await rig.app.sharing?.sync()
        #expect(await screen.shows("Share pauses with my devices"))
        await screen.press("Share pauses with my devices")
        #expect(await rig.waits { !rig.app.settings.sharesPauses })
    }

    /// What is stored: encrypted fields only, and back to what it was.
    @Test func recordsKeepNothingReadableAndComeBackWhole() throws {
        let made = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let pause = SharedPause(isPaused: true, until: made + 3600, changedAt: made, source: .watch)
        let device = SharedDevice(id: UUID(), kind: .iPhone, hasWatch: true, confirmed: pause, alarmsUntil: made + 60, seenAt: made)
        let switches = MeetingSwitches([MeetingCode.code(title: "Fictional", start: made): MeetingSwitch(isOn: false, changedAt: made)])
        let first = try CloudKitPauseCloud.record(for: pause)
        let records = [try CloudKitPauseCloud.record(for: device), try CloudKitPauseCloud.record(for: pause, updating: first), try CloudKitPauseCloud.record(for: switches), CKRecord(recordType: "Later")]
        #expect(records[1] === first)
        #expect(records.allSatisfy { $0.allKeys().allSatisfy { $0 == "contents" } })
        let found = CloudKitPauseCloud.read(records)
        #expect(found.pause == pause && found.devices == [device] && found.switches == switches)
        let broken = CKRecord(recordType: "Device")
        broken.encryptedValues["contents"] = Data("later".utf8)
        #expect(CloudKitPauseCloud.read([broken]).devices.isEmpty)
    }

    @Test func cloudKitErrorsAreUnderstood() {
        let cases: [(CKError.Code, PauseCloudError)] = [
            (.notAuthenticated, .noAccount), (.userDeletedZone, .deletedByPerson), (.serverRecordChanged, .conflict),
            (.unknownItem, .conflict), (.quotaExceeded, .unavailable), (.networkUnavailable, .unavailable),
        ]
        for (code, expected) in cases { #expect(CloudKitPauseCloud.translate(CKError(code)) == expected) }
        #expect(CloudKitPauseCloud.translate(CocoaError(.fileNoSuchFile)) == .unavailable)
    }
}

private final class GrowingCalendar: CalendarReading, @unchecked Sendable {
    private let lock = NSLock()
    private var meetings: [MeetingOccurrence] = []

    func add(_ title: String, at start: Date) {
        lock.withLock { meetings = [MeetingOccurrence(id: title, title: title, startDate: start, endDate: start + 1800, isAllDay: false)] }
    }
    func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]?) throws -> [MeetingOccurrence] { lock.withLock { meetings } }
}

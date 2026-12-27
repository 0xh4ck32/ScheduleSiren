import Foundation
import Testing
@testable import MeetingAlarmCore

private let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSinceReferenceDate: 800_000_000))!
private func at(_ minutes: Double) -> Date { noon.addingTimeInterval(minutes * 60) }

private func line(
    _ title: String = "Team sync", start: Double = 0, alarms: [Double] = [], isOff: Bool = false, isPaused: Bool = false, isActive: Bool = false
) -> AgendaLine {
    AgendaLine(
        id: title, title: title, startDate: at(start), decision: .eligible, plannedAlarmDate: alarms.first.map(at), isFallbackToStart: false,
        isVerified: !alarms.isEmpty, isAlarmOffByUser: isOff || isPaused, verifiedAlarmDates: alarms.map(at), isAlarmActive: isActive,
        isSilencedByPause: isPaused)
}

private func code(_ title: String = "Team sync", _ start: Double = 0) -> String { MeetingCode.code(title: title, start: at(start)) }

struct MeetingCodeTests {
    @Test func devicesAgreeAndMeetingsDiffer() {
        #expect(MeetingCode.code(title: " Caf\u{e9}\n", start: at(0)) == MeetingCode.code(title: "Cafe\u{301}", start: at(0).addingTimeInterval(0.2)))
        #expect(Set([code(), code("Team sync", 1), code("Team sync 2")]).count == 3)
        #expect(!code("a").contains("Team"))
    }
}

struct AlarmRecordTests {
    @Test func anAlarmCountsWhileSetAndAfterItRang() {
        var record = AlarmRecord(since: at(-60))
        record.update(with: [line(alarms: [-5, 0]), line("Later", start: 60, alarms: [60])], now: at(-30))
        #expect(Set(record.shared.codes) == [code(), code("Later", 60)])
        // The first one rang and the meeting left the list; the other alarm is lost.
        record.update(with: [line("Later", start: 60)], now: at(10))
        #expect(record.shared.codes == [code()] && record.shared.since == at(-60))
        record.update(with: [], now: at(37 * 60))
        #expect(record.shared.codes.isEmpty)
    }

    @Test func aMeetingSwitchedOffByHandIsNotMissedButAPausedOneIs() {
        var record = AlarmRecord(since: at(-60))
        record.update(with: [line(isOff: true), line("Paused", isPaused: true), line("Ringing", isActive: true), line("Gap")], now: at(-10))
        #expect(Set(record.shared.codes) == [code(), code("Ringing")])
        record.update(with: [line(), line("Ringing")], now: at(-9))
        #expect(record.shared.codes == [code("Ringing")], "Switched on again, but no alarm yet")
    }
}

struct SkippedAlertTests {
    private func skipped(_ title: String? = "Team sync", start: Double = 0, code known: Bool = true) -> SkippedAlert {
        SkippedAlert(date: at(start), title: title, start: at(start), code: known ? code(title ?? "Team sync", start) : nil)
    }

    private func device(
        _ kind: DeviceKind = .iPhone, codes: [String]? = [], since: Double = -600, seen: Double = -10
    ) -> SharedDevice {
        SharedDevice(
            id: UUID(), kind: kind, confirmed: nil, alarmsUntil: at(seen + 7 * 1440), seenAt: at(seen),
            alarms: codes.map { SharedAlarms(since: at(since), codes: $0) })
    }

    private func summary(_ skipped: [SkippedAlert], _ devices: [SharedDevice], titles: Bool = true, now: Double = 5) -> SkippedAlertSummary {
        SkippedAlertSummary(skipped, devices: devices, showsTitles: titles, now: at(now))
    }

    private func time(_ minutes: Double) -> String { at(minutes).formatted(.dateTime.hour().minute()) }

    @Test func quietWhenThePhoneHadAnAlarm() {
        let result = summary([skipped()], [device(codes: [code()])])
        #expect(result.missed == nil && result.unconfirmed == nil)
        // A second iPhone without it changes nothing.
        #expect(summary([skipped()], [device(), device(codes: [code()])]).missed == nil)
    }

    @Test func aMeetingWithoutAnyAlarmIsNamed() {
        let result = summary([skipped()], [device()])
        #expect(result.missed == "“Team sync” at \(time(0)) had no alarm on your iPhone. This Mac was silent too because you were away.")
        #expect(result.unconfirmed == nil)
    }

    @Test func withoutAnAnswerFromThePhoneNothingIsClaimed() {
        let text = "No alert on this Mac for “Team sync” at \(time(0)). You were away, and it only alerts while you're using it."
        let unsure: [[SharedDevice]] = [
            [], [device(.mac)], [device(codes: nil)], [device(since: 1)], [device(seen: -25 * 60)], [device(), device(codes: nil)],
            [device(codes: nil), device(.iPad)],
        ]
        for devices in unsure {
            let result = summary([skipped()], devices)
            #expect(result.missed == nil && result.unconfirmed == text)
        }
        #expect(summary([skipped(code: false)], [device()]).unconfirmed == text)
    }

    @Test func anIPadCountsOnlyWithoutAnIPhone() {
        #expect(summary([skipped()], [device(.iPad)]).missed?.contains("on your iPad") == true)
        #expect(summary([skipped()], [device(.iPad, codes: [code()]), device()]).missed?.contains("on your iPhone") == true)
        // An iPhone that has had no alarms for a while is out of use.
        #expect(summary([skipped()], [device(.iPad), device(seen: -8 * 1440)]).missed?.contains("on your iPad") == true)
    }

    @Test func severalMeetingsAreListedAndTitlesCanBeHidden() {
        let three = [skipped("C", start: 2), skipped("A"), skipped("B", start: 1)]
        #expect(summary(three, [device()]).missed?.hasPrefix("“A” at \(time(0)), “B” at \(time(1)), and “C” at \(time(2)) had") == true)
        #expect(summary(three + [skipped("D", start: 3)], [device()]).missed?.hasPrefix("“A” at \(time(0)), “B” at \(time(1)), and 2 more had") == true)
        #expect(summary([skipped()], [device()], titles: false).missed?.hasPrefix("Your \(time(0)) meeting had") == true)
        #expect(summary([skipped(nil)], []).unconfirmed?.hasPrefix("No alert on this Mac for your \(time(0)) meeting.") == true)
    }

    @Test func yesterdayIsOver() {
        let result = summary([skipped()], [device()], now: 13 * 60)
        #expect(result.missed == nil && result.unconfirmed == nil)
    }

    @Test func aMeetingIsListedOnceAndNotAtAllIfItAlertedLater() {
        var list: [SkippedAlert] = []
        let early = SkippedAlert(line(), showsTitle: true, date: at(-5))
        list.add(early)
        list.add(SkippedAlert(line(), showsTitle: false, date: at(0)))
        #expect(list.count == 1 && list[0].title == nil)
        list.add(skipped(nil, start: 1, code: false))
        list.add(skipped(nil, start: 1, code: false))
        #expect(list.count == 2)
        list.removeShown([code()])
        #expect(list.count == 1 && list[0].code == nil)
        list.add(skipped("Next week", start: 7 * 1440))
        #expect(list.count == 1)
    }

    /// Without a new alert to push them out, old titles stayed on the Mac.
    @Test func oldAlertsAreForgottenAndHiddenTitlesRemoved() {
        var list = [skipped("Old", start: -37 * 60), skipped("Recent", start: -60)]
        list.tidy(showsTitles: true, now: at(0))
        #expect(list.map(\.title) == ["Recent"])
        list.tidy(showsTitles: false, now: at(0))
        #expect(list == [SkippedAlert(date: at(-60), title: nil, start: at(-60), code: code("Recent", -60))])
        list.tidy(showsTitles: true, now: at(36 * 60))
        #expect(list.isEmpty)
    }
}

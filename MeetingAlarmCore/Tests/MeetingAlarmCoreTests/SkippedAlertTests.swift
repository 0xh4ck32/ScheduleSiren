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

    @Test func quietWhenThePhoneHadAnAlarm() {
        let result = summary([skipped()], [device(codes: [code()])])
        #expect(result.missed.isEmpty && result.unconfirmed.isEmpty)
        // A second iPhone without it changes nothing.
        #expect(summary([skipped()], [device(), device(codes: [code()])]).missed.isEmpty)
    }

    @Test func aMeetingWithoutAnyAlarmIsNamed() {
        let result = summary([skipped()], [device()])
        #expect(result.missed == [skipped()] && result.unconfirmed.isEmpty)
    }

    @Test func withoutAnAnswerFromThePhoneNothingIsClaimed() {
        let unsure: [[SharedDevice]] = [
            [], [device(.mac)], [device(codes: nil)], [device(since: 1)], [device(seen: -25 * 60)], [device(), device(codes: nil)],
            [device(codes: nil), device(.iPad)],
        ]
        for devices in unsure {
            let result = summary([skipped()], devices)
            #expect(result.missed.isEmpty && result.unconfirmed == [skipped()])
        }
        #expect(summary([skipped(code: false)], [device()]).unconfirmed.count == 1)
    }

    @Test func anIPadCountsOnlyWithoutAnIPhone() {
        func phone(_ devices: [SharedDevice]) -> String? {
            let result = summary([skipped()], devices)
            return result.missed.isEmpty ? nil : result.phoneName
        }
        #expect(phone([device(.iPad)]) == "iPad")
        #expect(phone([device(.iPad, codes: [code()]), device()]) == "iPhone")
        // An iPhone that has had no alarms for a while is out of use.
        #expect(phone([device(.iPad), device(seen: -8 * 1440)]) == "iPad")
    }

    @Test func meetingsComeInOrderAndTitlesCanBeHidden() {
        let three = [skipped("C", start: 2), skipped("A"), skipped("B", start: 1)]
        #expect(summary(three, [device()]).missed.map(\.title) == ["A", "B", "C"])
        #expect(summary(three, [device()], titles: false).missed.map(\.title) == [nil, nil, nil])
    }

    @Test func yesterdayIsOver() {
        let result = summary([skipped()], [device()], now: 13 * 60)
        #expect(result.missed.isEmpty && result.unconfirmed.isEmpty)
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

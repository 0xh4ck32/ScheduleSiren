import Foundation
import Testing
@testable import MeetingAlarmCore

/// What a problem report may say about earlier steps (PR-09).
@Suite struct ReportStepTests {
    private static let time = Date(timeIntervalSince1970: 1_798_000_000)
    private static let answers: [SharedChange.Step] = [
        .madeHere, .sent, .received(madeAt: time, from: nil, afterPush: false), .applied(alarms: 12), .noMeeting,
        .followed(.noAlarm), .followed(.notRinging), .followed(.ringsOn), .followed(.done), .followed(.failed), .notFollowed,
        .looked(found: true), .looked(found: false),
    ] + DeviceKind.allCases.map { .received(madeAt: time, from: $0, afterPush: true) }

    private static let code = MeetingCode.code(title: "Salary talk with Alex", start: time)

    private static var events: [HistoryEvent] {
        let snooze = AlarmAnswer(alarmDate: time, answeredAt: time, snoozedUntil: time + 300)
        let stop = AlarmAnswer(alarmDate: time, answeredAt: time)
        let change = CalendarChange(changedAt: time, new: [code], gone: ["other", "another"])
        let checks: [CheckTrigger] = [.background, .opened, .widget, .shortcut, .watch, .otherDevice, .calendar, .app]
        let problems: [PauseCloudError?] = [nil, .noAccount, .deletedByPerson, .conflict, .unavailable]
        return [
            .launched(build: "42", backgroundRefresh: "restricted"), .launched(build: "?", backgroundRefresh: nil), .leftScreen,
            .backgroundCheckCutShort, .swipedAway, .swipedAwayBeforeLaunch,
            .wokenByICloud(inBackground: true), .wokenByICloud(inBackground: false, aboutMeeting: true),
        ] + checks.flatMap { [.check($0, succeeded: true, alarms: 21), .check($0, succeeded: false)] }
            + problems.map { .iCloudContact(problem: $0) }
            + answers.flatMap { [.shared(SharedChange(snooze, $0)), .shared(SharedChange(stop, $0)), .shared(SharedChange(change, $0))] }
    }

    /// A step that isn't known would silently be missing from every report.
    @Test func everyStepOfTheHistoryIsKnown() {
        for event in Self.events { #expect(ReportStep.isKnown(event.reportText), "\(event.reportText)") }
    }

    /// The times follow the meetings, and the ID is the same on every device.
    @Test func reportsLeaveOutTimesIDsAndCodes() {
        for event in Self.events {
            #expect(!event.reportText.contains("2026") && !event.reportText.contains(Self.code), "\(event.reportText)")
        }
        let answer = AlarmAnswer(alarmDate: Date(), answeredAt: Date(), snoozedUntil: Date())
        let event = HistoryEvent.shared(SharedChange(answer, .madeHere))
        #expect(event.reportText == "sharing (alarm snoozed): made here")
        #expect(event.text.contains(answer.id.uuidString.prefix(8)), "The file on the device keeps it")
    }

    @Test(arguments: [
        "Salary talk with Alex", "check (Salary talk)", "check (app opened) Salary talk", "check (app opened)\nSalary talk", "left the screen\n",
        "sharing (alarm stopped): Salary talk", "https://zoom.us/j/5550100123", "alex@example.com", "launched, build Salary", "",
    ])
    func anythingElseIsNot(text: String) {
        #expect(!ReportStep.isKnown(text))
    }
}

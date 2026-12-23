import Foundation
import MeetingAlarmCore
import SwiftUI
import Testing
#if os(iOS)
@testable import MeetingAlarm
#endif

/// Words, symbols and colours that the iPhone and Mac apps share.
@Test @MainActor func everyStatusHasItsOwnSymbol() {
    let states: [AlarmStatus] = [
        .snoozed(until: Date()), .verified, .active, .offByUser, .paused, .planned, .alreadyStarted, .gap, .excluded(.allDay),
    ]
    #expect(Set(states.map(\.symbol)).count == states.count, "Colour is never the only sign")
    #expect(states.filter(\.willRing) == Array(states.prefix(3)))
    // Two copies of a light/dark colour are never equal; what they show is.
    func shown(_ color: Color) -> Color.Resolved { color.resolve(in: EnvironmentValues()) }
    #expect(shown(AlarmStatus.gap.color) == shown(Theme.warning))
    #expect(shown(AlarmStatus.verified.color) == shown(Theme.verified))
    #expect(shown(AlarmStatus.paused.color) == shown(Theme.secondaryText))
}

@Test func everyReasonForSilenceIsExplained() {
    let reasons: [ExclusionReason] = [
        .allDay, .canceled, .keywordExcluded("lunch"), .declinedInvitation, .tentativeInvitation, .unansweredInvitation,
        .markedFree, .noOtherAttendees, .outsideWorkingHours, .nonWorkingDay,
    ]
    #expect(Set(reasons.map(\.displayText)).count == reasons.count)
    #expect(ExclusionReason.keywordExcluded("lunch").rowText == "Skipped by keyword")
    #expect(ExclusionReason.allDay.rowText == "All-day")
}

@Test func theNextMeetingIsSpokenWithoutItsTitleWhenTitlesAreHidden() {
    let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    func line(_ hours: Double) -> AgendaLine {
        AgendaLine(id: "a", title: "Fictional", startDate: now.addingTimeInterval(hours * 3600), decision: .eligible,
                   plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false)
    }
    #expect(NextMeeting.describe(line(1), showsTitle: true, now: now).hasPrefix("Fictional starts at"))
    #expect(NextMeeting.describe(line(24), showsTitle: false, now: now).hasPrefix("Your next meeting starts on"))
    #expect(NextMeeting.next(in: [line(24), line(1), line(-1)], now: now) == line(1))
}

@Test func thePrivacyPolicyIsASecureWebPage() {
    #expect(privacyPolicyURL.scheme == "https")
    #expect(privacyPolicyURL.path().hasSuffix("/privacy/"))
}

import EventKit
import MeetingAlarmCore
import Testing
#if os(iOS)
@testable import MeetingAlarm
#endif

/// Regression: the user's reply was never read, so declined meetings rang
/// and the tentative setting did nothing (FR-04).
private func decision(_ status: EKParticipantStatus?, isOrganizer: Bool = false, including: Bool = false) -> EligibilityDecision {
    let start = Date().addingTimeInterval(3600)
    let meeting = MeetingOccurrence(
        id: "a", title: "Fictional", startDate: start, endDate: start.addingTimeInterval(1800), isAllDay: false,
        participation: CalendarService.participation(status: status, isOrganizer: isOrganizer))
    return EligibilityPolicy(includesTentativeAndUnanswered: including).evaluation(for: meeting)
}

@Test func declinedMeetingsNeverRing() {
    #expect(decision(.declined) == .excluded(.declinedInvitation))
    #expect(decision(.declined, including: true) == .excluded(.declinedInvitation))
}

@Test func theTentativeSettingDecidesForTentativeAndUnansweredInvitations() {
    #expect(decision(.tentative) == .excluded(.tentativeInvitation))
    #expect(decision(.pending) == .excluded(.unansweredInvitation))
    #expect(decision(.tentative, including: true) == .eligible)
    #expect(decision(.pending, including: true) == .eligible)
}

/// A missed meeting is worse than an extra alarm, so doubt means ringing.
@Test(arguments: [nil, .unknown, .accepted, .delegated, .completed, .inProcess] as [EKParticipantStatus?])
func anyOtherReplyRings(status: EKParticipantStatus?) {
    #expect(decision(status) == .eligible)
}

/// Some accounts list organizers as not having answered their own meeting.
@Test func yourOwnMeetingsRing() {
    #expect(decision(.pending, isOrganizer: true) == .eligible)
    #expect(decision(.tentative, isOrganizer: true) == .eligible)
}

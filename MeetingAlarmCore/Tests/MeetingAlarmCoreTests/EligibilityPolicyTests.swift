import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: eligibility defaults (FR-04)

@Test func allDayEventsAreExcludedByDefault() {
    let occurrence = MeetingOccurrence(
        id: "poc-focus-day",
        title: "PoC Focus Day",
        startDate: fixtureDate(2026, 12, 18, 9),
        endDate: fixtureDate(2026, 12, 19, 9),
        isAllDay: true
    )

    #expect(EligibilityPolicy().evaluation(for: occurrence) == .excluded(.allDay))
}

@Test func canceledEventsAreExcludedByDefault() {
    let occurrence = MeetingOccurrence(
        id: "poc-cancelled-sync",
        title: "PoC Cancelled Sync",
        startDate: fixtureDate(2026, 12, 18, 10),
        endDate: fixtureDate(2026, 12, 18, 10, 30),
        isAllDay: false,
        status: .canceled
    )

    #expect(EligibilityPolicy().evaluation(for: occurrence) == .excluded(.canceled))
}

@Test func declinedInvitationsAreExcludedByDefault() {
    let occurrence = timedOccurrence(id: "poc-declined", participation: .declined)

    #expect(EligibilityPolicy().evaluation(for: occurrence) == .excluded(.declinedInvitation))
}

@Test func tentativeInvitationsAreExcludedWhenTurnedOff() {
    let occurrence = timedOccurrence(id: "poc-tentative", participation: .tentative)

    #expect(EligibilityPolicy(includesTentativeAndUnanswered: false).evaluation(for: occurrence) == .excluded(.tentativeInvitation))
}

@Test func unansweredInvitationsAreExcludedWhenTurnedOff() {
    let occurrence = timedOccurrence(id: "poc-unanswered", participation: .notYetResponded)

    #expect(EligibilityPolicy(includesTentativeAndUnanswered: false).evaluation(for: occurrence) == .excluded(.unansweredInvitation))
}

@Test func unknownParticipationIsNotAssumedToBeDeclined() {
    // FR-04: ambiguous/missing provider metadata must not be treated as declined.
    let occurrence = timedOccurrence(id: "poc-unknown", participation: nil)

    #expect(EligibilityPolicy(includesTentativeAndUnanswered: false).evaluation(for: occurrence) == .eligible)
}

@Test func tentativeInvitationsAreIncludedByDefault() {
    let policy = EligibilityPolicy()

    #expect(policy.evaluation(for: timedOccurrence(id: "poc-t", participation: .tentative)) == .eligible)
}

@Test func unansweredInvitationsCanBeIncludedByOptIn() {
    let policy = EligibilityPolicy(includesTentativeAndUnanswered: true)

    #expect(policy.evaluation(for: timedOccurrence(id: "poc-u", participation: .notYetResponded)) == .eligible)
}

@Test func declinedInvitationsStayExcludedEvenWithTentativeOptIn() {
    // FR-04 opt-in covers tentative/unanswered only; declined stays out.
    let policy = EligibilityPolicy(includesTentativeAndUnanswered: true)

    #expect(policy.evaluation(for: timedOccurrence(id: "poc-d", participation: .declined)) == .excluded(.declinedInvitation))
}

// MARK: - Slice: keyword exclusions (FR-04)

@Test func titlesContainingExcludedKeywordsAreExcluded() {
    let policy = EligibilityPolicy(excludedKeywords: ["Focus Time", "Lunch", "PTO"])

    #expect(policy.evaluation(for: timedOccurrence(id: "poc-f", title: "Focus Time — Deep Work")) == .excluded(.keywordExcluded("Focus Time")))
    #expect(policy.evaluation(for: timedOccurrence(id: "poc-l", title: "Lunch")) == .excluded(.keywordExcluded("Lunch")))
    #expect(policy.evaluation(for: timedOccurrence(id: "poc-p", title: "PTO — Away")) == .excluded(.keywordExcluded("PTO")))
}

@Test func keywordMatchingIsCaseInsensitive() {
    let policy = EligibilityPolicy(excludedKeywords: ["Focus Time"])

    #expect(policy.evaluation(for: timedOccurrence(id: "poc-f2", title: "focus time (personal)")) == .excluded(.keywordExcluded("Focus Time")))
}

@Test func titlesWithoutExcludedKeywordsStayEligible() {
    let policy = EligibilityPolicy(excludedKeywords: ["Focus Time", "Lunch"])

    #expect(policy.evaluation(for: timedOccurrence(id: "poc-s", title: "PoC Standup")) == .eligible)
}
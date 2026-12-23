import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: group alarm title composition (G0, widget-design §15.3)

// The group alarm's presented title joins member names chronologically
// (" · "), caps each name at 24 characters (ellipsis), joins at most 4
// names, then appends " +N more". Pure string logic in core so the app
// adapter only renders a ready-made title and `swift test` covers the
// caps. Fictional fixtures only.

@Test func joinsMemberTitlesInChronologicalOrder() {
    let composed = AlarmTitleComposer.compose(
        memberTitles: ["Design Sync", "1:1 with Alex", "Roadmap Review"]
    )
    #expect(composed == "Design Sync · 1:1 with Alex · Roadmap Review")
}

@Test func namesWithinTheCapAreUntouched() {
    let exactlyAtCap = String(repeating: "x", count: AlarmTitleComposer.maxNameLength)
    #expect(AlarmTitleComposer.truncate(exactlyAtCap) == exactlyAtCap)
    #expect(AlarmTitleComposer.truncate("Short") == "Short")
}

@Test func longNamesAreTruncatedToTheCapWithAnEllipsis() {
    let long = String(repeating: "y", count: 60)
    let truncated = AlarmTitleComposer.truncate(long)
    #expect(
        truncated.count == AlarmTitleComposer.maxNameLength,
        "The ellipsis counts toward the 24-character cap"
    )
    #expect(truncated.hasSuffix("…"))
    #expect(truncated.hasPrefix(String(repeating: "y", count: AlarmTitleComposer.maxNameLength - 1)))
}

@Test func atMostFourNamesAreJoinedThenPlusMoreCount() {
    let six = ["One", "Two", "Three", "Four", "Five", "Six"]
    #expect(AlarmTitleComposer.compose(memberTitles: six) == "One · Two · Three · Four +2 more")

    let four = ["One", "Two", "Three", "Four"]
    #expect(AlarmTitleComposer.compose(memberTitles: four) == "One · Two · Three · Four")
}

@Test func truncationAppliesPerNameBeforeJoining() {
    let first = String(repeating: "a", count: 40)
    let second = String(repeating: "b", count: 30)
    let composed = AlarmTitleComposer.compose(memberTitles: [first, second])
    #expect(composed == "\(AlarmTitleComposer.truncate(first)) · \(AlarmTitleComposer.truncate(second))")
}

@Test func emptyInputFallsBackToTheGenericLabel() {
    #expect(AlarmTitleComposer.compose(memberTitles: []) == AlarmTitleComposer.genericTitle)
    #expect(AlarmTitleComposer.genericTitle == "Meeting")
}
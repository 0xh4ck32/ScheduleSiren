import Foundation
import MeetingAlarmCore
import SwiftUI
import Testing
@testable import MeetingAlarm

// The alarm of a single event marked Free, as the app saves and shows it.

private func freeLine(_ hours: Double = 1, isOn: Bool = false, paused: Bool = false) -> AgendaLine {
    let start = Date() + hours * 3600
    return AgendaLine(
        id: "free", title: "On-Call Standup", startDate: start, decision: isOn ? .eligible : .excluded(.markedFree),
        plannedAlarmDate: isOn ? start : nil, isFallbackToStart: false, isVerified: isOn, endDate: start + 1800,
        isSilencedByPause: paused, isMarkedFree: true)
}

@Test func theChoiceForAFreeEventIsSaved() throws {
    let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
    var store = AppOverrideStore()
    store.defaults = defaults
    let all: [String: OccurrenceOverride] = [
        "on": .enabled(nil), "early": .enabled(try LeadTime(minutes: 5)), "off": .disabled, "lead": .leadTime(try LeadTime(minutes: 10)),
    ]
    for (id, choice) in all { try store.saveOverride(choice, for: id) }
    #expect(try store.loadOverrides() == all)
    try store.saveOverride(.disabled, for: "on")
    #expect(try store.loadOverrides()["on"] == .disabled)
    // Saved by an older version.
    defaults.set(Data(#"{"a":{"disabled":true},"b":{"disabled":false,"leadMinutes":5},"c":{"disabled":false}}"#.utf8), forKey: "overrides.v1")
    #expect(try store.loadOverrides() == ["a": .disabled, "b": .leadTime(try LeadTime(minutes: 5))])
}

@Suite(.serialized) @MainActor struct FreeEventScreenTests {
    @Test func aFreeEventHasABellThatIsOff() async throws {
        var asked: [Bool] = []
        for size in [DynamicTypeSize.large, .accessibility3] {
            let row = List { AgendaRowView(line: freeLine(), onToggleAlarm: { asked.append($0) }) }.dynamicTypeSize(size)
            let screen = try ScreenHost(row, size: CGSize(width: 402, height: 500))
            #expect(await screen.shows("Marked Free"))
            try await screen.save("free-row-\(size)")
            await screen.tap("Alarm for On-Call Standup")
            screen.close()
        }
        #expect(asked == [true, true])
    }

    @Test func aStartedFreeEventHasNoBell() async throws {
        let screen = try ScreenHost(List { AgendaRowView(line: freeLine(-0.1), onToggleAlarm: { _ in }) }, size: CGSize(width: 402, height: 300))
        defer { screen.close() }
        #expect(await screen.shows("Marked Free"))
        #expect(!screen.labels.contains("Alarm for On-Call Standup"))
    }

    @Test func duringAPauseTheBellCantBeUsed() async throws {
        let screen = try ScreenHost(List { AgendaRowView(line: freeLine(paused: true), onToggleAlarm: { _ in }) }, size: CGSize(width: 402, height: 300))
        defer { screen.close() }
        #expect(await screen.shows("Alarm for On-Call Standup"))
        #expect(await !screen.isEnabled("Alarm for On-Call Standup"))
    }

    @Test func itsDetailsOfferTheAlarm() async throws {
        let app = AppCoordinator.shared
        for (name, line, text) in [
            ("off", freeLine(), FilterText.free), ("on", freeLine(isOn: true), "Alarm time"),
            ("paused", freeLine(paused: true), "Alarms are paused or off"), ("started", freeLine(-0.1), "Reason: Marked Free"),
        ] {
            let screen = try ScreenHost(MeetingDetailsList(line: line, now: Date(), coordinator: app), size: CGSize(width: 402, height: 800))
            #expect(await screen.shows(text), "\(name)")
            #expect(screen.labels.contains("Ring an alarm") == ["on", "off"].contains(name), "\(name)")
            try await screen.save("free-details-\(name)")
            screen.close()
        }
    }
}

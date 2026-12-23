import Foundation
import MeetingAlarmCore
import Testing
@testable import MeetingAlarm

private func freshSettings() -> SettingsStore {
    SettingsStore(defaults: UserDefaults(suiteName: "test-\(UUID().uuidString)")!)
}

@Test func settingsStartWithSafeDefaults() {
    let config = freshSettings().currentConfiguration()
    #expect(config.leads.defaults == [.atStart])
    #expect(config.alarmOptions == AlarmOptions(snoozeMinutes: 5, soundID: "default", prefersJoinButton: false))
    #expect(!config.paused && config.pausedUntil == nil)
    #expect(config.eligibility.workingHours == nil)
    #expect(!freshSettings().onboardingCompleted)
}

/// Owner decision 2026-12-18: on unless the user turns it off.
@Test func tentativeAndUnansweredRingUnlessTurnedOff() {
    let settings = freshSettings()
    #expect(settings.includesTentativeAndUnanswered)
    #expect(settings.currentConfiguration().eligibility.includesTentativeAndUnanswered)
    settings.includesTentativeAndUnanswered = false
    #expect(!settings.includesTentativeAndUnanswered)
    #expect(!settings.currentConfiguration().eligibility.includesTentativeAndUnanswered)
}

/// Owner decision 2026-12-19: off unless the user turns it on.
@Test func eventsMarkedFreeStaySilentUnlessTurnedOn() {
    let settings = freshSettings()
    #expect(!settings.currentConfiguration().eligibility.includesFreeEvents)
    settings.includesFreeEvents = true
    #expect(settings.currentConfiguration().eligibility.includesFreeEvents)
}

@Test func settingsReachTheConfiguration() throws {
    let settings = freshSettings()
    let hours = WorkingHours(startMinute: 540, endMinute: 1020, weekdays: [2, 3])
    settings.leadMinutes = 10
    settings.extraLeadMinutes = [0, 9999] // out of range is ignored
    settings.usesEventAlerts = true
    settings.calendarLeadMinutes = ["work": 15]
    settings.snoozeMinutes = 10
    settings.sound = .chime
    settings.prefersJoinButton = true
    settings.requiresOtherAttendees = true
    settings.workingHours = hours
    let config = settings.currentConfiguration()
    #expect(config.leads == LeadPolicy(
        defaults: [try LeadTime(minutes: 10), .atStart], usesEventAlerts: true, perCalendar: ["work": try LeadTime(minutes: 15)]))
    #expect(config.alarmOptions == AlarmOptions(snoozeMinutes: 10, soundID: "chime", prefersJoinButton: true))
    #expect(config.eligibility.requiresOtherAttendees)
    #expect(config.eligibility.workingHours == hours)
    settings.workingHours = nil
    #expect(settings.currentConfiguration().eligibility.workingHours == nil)
}

@Test func everyBundledSoundExists() {
    for sound in AlarmSound.allCases where sound != .system {
        #expect(sound.fileURL != nil, "\(sound.rawValue).caf is missing from the app")
    }
}

@Test func nextMeetingShortcutFollowsTheTitleSetting() throws {
    let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    func line(_ id: String, _ hours: Double, _ decision: EligibilityDecision = .eligible) -> AgendaLine {
        AgendaLine(id: id, title: "Fictional \(id)", startDate: noon.addingTimeInterval(hours * 3600), decision: decision,
                   plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false)
    }
    let next = try #require(NextMeeting.next(
        in: [line("later", 5), line("past", -1), line("excluded", 1, .excluded(.canceled)), line("next", 2)], now: noon))
    #expect(next.id == "next")
    #expect(NextMeeting.describe(next, showsTitle: true, now: noon).hasPrefix("Fictional next starts at"))
    #expect(!NextMeeting.describe(next, showsTitle: false, now: noon).contains("Fictional"))
}

@Test func anActiveAlarmIsNeverShownAsAGap() {
    let line = AgendaLine(id: "a", title: "a", startDate: Date().addingTimeInterval(300), decision: .eligible,
                          plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false, isAlarmActive: true)
    #expect(AlarmStatus(line: line) == .active)
}

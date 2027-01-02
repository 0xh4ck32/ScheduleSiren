import AVFoundation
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
    #expect(config.alarmOptions == AlarmOptions(snoozeMinutes: 5, soundID: "chime-medium", prefersJoinButton: false))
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

/// Owner decision 2027-01-01: both off at first, all-day events at 9:00.
@Test func declinedAndAllDayEventsStaySilentUnlessTurnedOn() {
    let settings = freshSettings()
    #expect(!settings.currentConfiguration().eligibility.includesDeclined)
    #expect(settings.currentConfiguration().eligibility.allDayMinute == nil)
    settings.includesDeclined = true
    settings.includesAllDay = true
    #expect(settings.currentConfiguration().eligibility.includesDeclined)
    #expect(settings.currentConfiguration().eligibility.allDayMinute == 540)
    settings.allDayMinute = 480
    #expect(settings.currentConfiguration().eligibility.allDayMinute == 480)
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
    settings.volume = .low
    settings.prefersJoinButton = true
    settings.requiresOtherAttendees = true
    settings.workingHours = hours
    let config = settings.currentConfiguration()
    #expect(config.leads == LeadPolicy(
        defaults: [try LeadTime(minutes: 10), .atStart], usesEventAlerts: true, perCalendar: ["work": try LeadTime(minutes: 15)]))
    #expect(config.alarmOptions == AlarmOptions(snoozeMinutes: 10, soundID: "chime-low", prefersJoinButton: true))
    #expect(config.eligibility.requiresOtherAttendees)
    #expect(config.eligibility.workingHours == hours)
    settings.workingHours = nil
    #expect(settings.currentConfiguration().eligibility.workingHours == nil)
}

/// The copies must be there and really be quieter, or the volume does nothing.
@Test func everyBundledSoundComesInEveryVolume() throws {
    func peak(_ id: String) throws -> Float {
        let url = try #require(Bundle.main.url(forResource: id, withExtension: "caf"), "\(id).caf is missing from the app")
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start: try #require(buffer.floatChannelData)[0], count: Int(buffer.frameLength))
        return samples.reduce(0) { max($0, abs($1)) }
    }
    for sound in AlarmSound.allCases where sound.hasVolume {
        let full = try peak(sound.rawValue)
        #expect(full > 0.8)
        for volume in AlarmVolume.allCases {
            let id = sound.soundID(at: volume)
            #expect(abs(try peak(id) / full - volume.gain) < 0.03, "\(id)")
            #expect(AlarmSound.alertSound(id: id) == .named("\(id).caf"))
        }
    }
}

@Test func theSystemSoundHasNoVolumeAndAMissingFileFallsBackToIt() {
    for volume in AlarmVolume.allCases { #expect(AlarmSound.system.soundID(at: volume) == "default") }
    #expect(AlarmSound.alertSound(id: "default") == .default)
    #expect(AlarmSound.alertSound(id: "gone-low") == .default)
}

@Test func anUpdateKeepsTheSoundButANewInstallStartsWithOneThatHasAVolume() {
    let new = freshSettings()
    #expect(new.sound == .chime)
    #expect(new.volume == .medium)
    let updated = freshSettings()
    updated.onboardingCompleted = true
    #expect(updated.sound == .system)
    updated.sound = .pulse
    #expect(updated.sound == .pulse)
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

import Foundation
import MeetingAlarmCore

extension WatchSettings {
    @MainActor
    init(_ settings: SettingsStore, calendars choices: [CalendarService.CalendarChoice]) {
        self.init()
        let sound = settings.sound
        ringsOnPhone = settings.ringsOnThisDevice
        leadMinutes = settings.leadMinutes
        extraLeadMinutes = settings.extraLeadMinutes
        usesEventAlerts = settings.usesEventAlerts
        soundID = sound.id
        sounds = AlarmSound.choices.map { Choice(id: $0.id, name: $0.name) }
        volumeID = settings.volume.id
        volumes = sound.hasVolume ? AlarmVolume.allCases.map { Choice(id: $0.id, name: $0.name) } : []
        snoozeMinutes = settings.snoozeMinutes
        snoozeChoices = SettingsStore.snoozeChoices
        prefersJoinButton = settings.prefersJoinButton
        showsTitles = settings.snapshotShowsTitles
        usesAllCalendars = settings.selectedCalendarIDs == nil
        calendars = choices.map { choice in
            Calendar(
                id: choice.id, name: choice.displayTitle, account: choice.sourceName ?? "",
                rings: settings.selectedCalendarIDs?.contains(choice.id) ?? true, leadMinutes: settings.calendarLeadMinutes[choice.id])
        }
        workingHours = settings.workingHours
        requiresOtherAttendees = settings.requiresOtherAttendees
        includesTentative = settings.includesTentativeAndUnanswered
        includesFreeEvents = settings.includesFreeEvents
        includesDeclined = settings.includesDeclined
        includesAllDay = settings.includesAllDay
        allDayMinute = settings.allDayMinute
        keywords = settings.excludedKeywords
    }
}

extension SettingsStore {
    /// A change made on the Watch. What this version doesn't offer is ignored.
    func apply(_ change: WatchSettingChange, calendarIDs: [String]) {
        switch change {
        case .ringsOnPhone(let isOn): ringsOnThisDevice = isOn
        case .leadMinutes(let minutes): leadMinutes = minutes
        case .extraLeadMinutes(let minutes): extraLeadMinutes = minutes
        case .usesEventAlerts(let isOn): usesEventAlerts = isOn
        case .sound(let id): if let new = AlarmSound(rawValue: id) { sound = new }
        case .volume(let id): if let new = AlarmVolume(rawValue: id) { volume = new }
        case .snoozeMinutes(let minutes): snoozeMinutes = minutes
        case .prefersJoinButton(let isOn): prefersJoinButton = isOn
        case .showsTitles(let isOn): snapshotShowsTitles = isOn
        case .allCalendars(let isOn): selectedCalendarIDs = isOn ? nil : calendarIDs
        case .calendar(let id, let rings):
            selectedCalendarIDs = ChosenCalendars.turning(id, on: rings, chosen: selectedCalendarIDs, available: calendarIDs)
        case .calendarLead(let id, let minutes): calendarLeadMinutes[id] = minutes
        case .workingHours(let hours): workingHours = hours
        case .requiresOtherAttendees(let isOn): requiresOtherAttendees = isOn
        case .includesTentative(let isOn): includesTentativeAndUnanswered = isOn
        case .includesFreeEvents(let isOn): includesFreeEvents = isOn
        case .includesDeclined(let isOn): includesDeclined = isOn
        case .includesAllDay(let isOn): includesAllDay = isOn
        case .allDayMinute(let minute): allDayMinute = minute
        case .addKeyword(let keyword): addKeyword(keyword)
        case .removeKeyword(let keyword): excludedKeywords.removeAll { $0 == keyword }
        }
    }

    /// Ignores an empty one, and one that is already there.
    func addKeyword(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !excludedKeywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { return }
        excludedKeywords.append(trimmed)
    }
}

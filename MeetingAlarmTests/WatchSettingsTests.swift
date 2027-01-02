import Foundation
import MeetingAlarmCore
import Testing
@testable import MeetingAlarm

/// What the Watch's settings page shows and changes on the iPhone.
@MainActor
struct WatchSettingsTests {
    private let store: SettingsStore
    private let calendars = [
        CalendarService.CalendarChoice(id: "work", title: "Work", sourceName: "Fictional"),
        CalendarService.CalendarChoice(id: "home", title: "Home", sourceName: "Fictional"),
    ]

    init() throws { store = SettingsStore(defaults: try #require(UserDefaults(suiteName: "watch-settings-\(UUID().uuidString)"))) }

    private func change(_ change: WatchSettingChange) -> WatchSettings {
        store.apply(change, calendarIDs: calendars.map(\.id))
        return WatchSettings(store, calendars: calendars)
    }

    @Test func everyChangeFromTheWatchIsSaved() {
        #expect(!change(.ringsOnPhone(false)).ringsOnPhone && !store.ringsOnThisDevice)
        #expect(change(.leadMinutes(10)).leadMinutes == 10)
        #expect(change(.extraLeadMinutes([5, 1])).extraLeadMinutes == [5, 1])
        #expect(change(.usesEventAlerts(true)).usesEventAlerts)
        #expect(change(.snoozeMinutes(10)).snoozeMinutes == 10)
        #expect(change(.prefersJoinButton(true)).prefersJoinButton)
        #expect(!change(.showsTitles(false)).showsTitles && !store.snapshotShowsTitles)
        #expect(change(.requiresOtherAttendees(true)).requiresOtherAttendees)
        #expect(!change(.includesTentative(false)).includesTentative)
        #expect(change(.includesFreeEvents(true)).includesFreeEvents)
        #expect(change(.includesDeclined(true)).includesDeclined == true && store.includesDeclined)
        #expect(change(.includesAllDay(true)).includesAllDay == true && store.includesAllDay)
        #expect(change(.allDayMinute(480)).allDayMinute == 480 && store.allDayMinute == 480)
        let hours = WorkingHours(startMinute: 540, endMinute: 1020, weekdays: [2])
        #expect(change(.workingHours(hours)).workingHours == hours)
        #expect(change(.workingHours(nil)).workingHours == nil)
    }

    @Test func aSoundWithoutVolumeOffersNone() {
        let marimba = change(.sound(id: "marimba"))
        #expect(marimba.soundID == "marimba" && marimba.volumes.map(\.name) == ["Low", "Medium", "High"])
        #expect(change(.volume(id: "low")).volumeID == "low")
        #expect(change(.sound(id: AlarmSound.system.id)).volumes.isEmpty)
        #expect(change(.sound(id: "unknown")).soundID == AlarmSound.system.id, "An unknown sound changes nothing")
        #expect(marimba.sounds.count == AlarmSound.choices.count)
    }

    @Test func calendarsAreChosenLikeOnTheIPhone() {
        #expect(WatchSettings(store, calendars: calendars).usesAllCalendars)
        #expect(change(.allCalendars(false)).calendars.map(\.rings) == [true, true], "Starts with every calendar on")
        #expect(change(.calendar(id: "home", rings: false)).calendars.map(\.rings) == [true, false])
        #expect(store.selectedCalendarIDs == ["work"])
        store.selectedCalendarIDs = ["work", "gone"]
        _ = change(.calendar(id: "home", rings: true))
        #expect(store.selectedCalendarIDs == ["work", "home"], "A calendar that is gone can't be turned off by hand")
        _ = change(.calendar(id: "home", rings: false))
        #expect(change(.calendarLead(id: "work", minutes: 15)).calendars.first?.leadMinutes == 15)
        #expect(change(.calendarLead(id: "work", minutes: nil)).calendars.first?.leadMinutes == nil)
        #expect(change(.allCalendars(true)).usesAllCalendars && store.selectedCalendarIDs == nil)
    }

    @Test func aKeywordIsAddedOnceAndNeverEmpty() {
        _ = change(.addKeyword(" Lunch "))
        #expect(change(.addKeyword("lunch")).keywords == ["Lunch"])
        #expect(change(.addKeyword("  ")).keywords == ["Lunch"])
        #expect(change(.removeKeyword("Lunch")).keywords.isEmpty)
    }
}

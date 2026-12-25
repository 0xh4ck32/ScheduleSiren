import MeetingAlarmCore
import SwiftUI

/// FR-02: a calendar can have its own lead time.
struct CalendarLeadPage<Coordinator: SettingsEditing>: View {
    @ObservedObject var coordinator: Coordinator
    let choices: [CalendarService.CalendarChoice]

    var body: some View {
        Form {
            ForEach(CalendarService.CalendarAccount.group(choices)) { account in
                Section(account.name) {
                    ForEach(account.calendars) { calendar in
                        LeadTimePicker(
                            title: calendar.title, noneLabel: "Default",
                            minutes: Binding(
                                get: { coordinator.settings.calendarLeadMinutes[calendar.id] },
                                set: { coordinator.setting(\.calendarLeadMinutes).wrappedValue[calendar.id] = $0 }))
                    }
                }
            }
        }
        .headerProminence(.increased)
        .navigationTitle("Times by calendar")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

import MeetingAlarmCore
import SwiftUI

/// Sound choice with preview; a tap selects and plays.
struct SoundSettingsPage: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var preview = SoundPreview()

    var body: some View {
        let selection = coordinator.setting(\.sound)
        Form {
            Section {
                ForEach(AlarmSound.allCases) { sound in
                    Button {
                        selection.wrappedValue = sound
                        preview.play(sound)
                    } label: {
                        HStack {
                            Text(sound.name).foregroundStyle(Color.primary)
                            Spacer()
                            if selection.wrappedValue == sound {
                                Image(systemName: "checkmark")
                                    .fontWeight(.semibold)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selection.wrappedValue == sound ? .isSelected : [])
                }
            } footer: {
                Text("Tap a sound to hear it. The \(deviceName) alarm sound can't be previewed here; use a test alarm to hear it.")
            }
        }
        .navigationTitle("Alarm sound")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { preview.stop() }
    }
}

/// FR-02: a calendar can have its own lead time.
struct CalendarLeadPage: View {
    @ObservedObject var coordinator: AppCoordinator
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
        .navigationBarTitleDisplayMode(.inline)
    }
}

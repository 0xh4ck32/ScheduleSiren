import MeetingAlarmCore
import SwiftUI

/// Sound choice with preview; a tap selects and plays.
struct SoundSettingsPage: View {
    @ObservedObject var coordinator: AppCoordinator
    @StateObject private var preview = SoundPreview()

    var body: some View {
        let selection = coordinator.setting(\.sound)
        let volume = coordinator.setting(\.volume)
        Form {
            Section {
                ForEach(AlarmSound.allCases) { sound in
                    Button {
                        selection.wrappedValue = sound
                        preview.play(sound, volume: volume.wrappedValue)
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
            Section {
                VolumePicker(sound: selection.wrappedValue, volume: volume) {
                    preview.play(selection.wrappedValue, volume: volume.wrappedValue)
                }
            } footer: {
                Text(VolumePicker.note(for: selection.wrappedValue))
            }
        }
        .navigationTitle("Alarm sound")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { preview.stop() }
    }
}

/// Low, Medium or High, for the sounds that come in these volumes.
struct VolumePicker: View {
    let sound: AlarmSound
    @Binding var volume: AlarmVolume
    /// A new choice: time to hear it.
    let onChange: () -> Void

    var body: some View {
        if sound.hasVolume {
            Picker("Volume", selection: Binding(get: { volume }, set: { volume = $0; onChange() })) {
                ForEach(AlarmVolume.allCases) { Text($0.name).tag($0) }
            }
        } else {
            LabeledContent("Volume", value: "Set by \(deviceName)")
        }
    }

    static func note(for sound: AlarmSound) -> String {
        sound.hasVolume
            ? "High is as loud as your \(deviceName)'s own alarm volume. Medium and Low are quieter. Your other devices keep their own setting."
            : "The \(deviceName) alarm sound always rings at your \(deviceName)'s own alarm volume. Choose another sound to set the volume here."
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

import MeetingAlarmCore
import SwiftUI

/// Picks the day on which alarms start again, for holidays.
struct PauseUntilDateView: View {
    let pause: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var day = Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()

    var body: some View {
        #if os(watchOS)
        VStack {
            Text("Alarms start again on").font(.footnote)
            picker.labelsHidden()
            Button("Pause", action: finish)
        }
        #elseif os(macOS)
        VStack(alignment: .leading, spacing: 12) {
            Text("Alerts start again on").font(.headline)
            picker.datePickerStyle(.graphical).labelsHidden()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Pause", action: finish).keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        #else
        NavigationStack {
            Form {
                Section {
                    picker.datePickerStyle(.graphical)
                } header: {
                    Text("Alarms start again on")
                }
            }
            .headerProminence(.increased)
            .tint(Theme.accent)
            .navigationTitle("Pause until a date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Pause", action: finish) }
            }
        }
        #endif
    }

    private var picker: some View {
        DatePicker("Alarms start again on", selection: $day, in: PauseEnd.earliestDay()..., displayedComponents: .date)
    }

    private func finish() {
        pause(PauseEnd.untilDay(day))
        dismiss()
    }
}

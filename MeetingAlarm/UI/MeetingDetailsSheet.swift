import MeetingAlarmCore
import SwiftUI

/// Event details in a sheet, where there is no room beside the list.
struct MeetingDetailsSheet: View {
    let line: AgendaLine
    @ObservedObject var coordinator: AppCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            EveryMinute { now in
                MeetingDetailsList(line: line, now: now, coordinator: coordinator) { dismiss() }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

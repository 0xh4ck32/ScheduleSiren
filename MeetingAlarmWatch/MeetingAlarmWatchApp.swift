import MeetingAlarmCore
import SwiftUI

@main
struct MeetingAlarmWatchApp: App {
    @StateObject private var model = WatchModel.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TodayView(model: model)
                .tint(Theme.accent)
                .alert("Schedule Siren", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
                    Button("OK") {}
                } message: {
                    Text(model.problem ?? "")
                }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { Task { await model.refresh() } }
        }
        // Background delivery from the iPhone: creating the model receives it.
        .backgroundTask(.watchConnectivity) { _ = await WatchModel.shared }
    }
}

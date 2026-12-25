import MeetingAlarmCore
import SwiftUI

/// How long to pause.
struct PauseChoices: View {
    let pause: (Date?) -> Void
    let pickDate: () -> Void

    var body: some View {
        Button("For 1 hour") { pause(Date() + 3600) }
        Button("For the rest of today") { pause(Calendar.current.dateInterval(of: .day, for: Date())?.end) }
        Button("Until a date…", action: pickDate)
        Button("Until I resume") { pause(nil) }
    }
}

/// The pause button beside the refresh button.
struct PauseMenu: View {
    let pause: (Date?) -> Void
    @State private var isPickingEnd = false

    var body: some View {
        let menu = Menu {
            PauseChoices(pause: pause) { isPickingEnd = true }
        } label: {
            Label("Pause \(alarmNoun)s", systemImage: "pause.circle").labelStyle(.iconOnly)
        }
        #if os(macOS)
        menu
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Pause alerts")
            .popover(isPresented: $isPickingEnd) { PauseUntilDateView(pause: pause) }
        #else
        menu.sheet(isPresented: $isPickingEnd) { PauseUntilDateView(pause: pause) }
        #endif
    }
}

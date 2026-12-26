import MeetingAlarmCore
import SwiftUI

/// The switch, or what it needs.
struct SharePausesToggle: View {
    let sharing: PauseSharing
    // Passed in: SwiftUI doesn't notice changes inside `sharing`.
    let needsAccount: Bool
    let isOn: Bool
    /// After the switch was turned: contact iCloud.
    let changed: () -> Void

    #if os(macOS)
    private static let note = "This Mac can then also tell which meetings had an alarm on your iPhone."
    #else
    private static let note = "Your Mac can then also tell which meetings have an alarm on this device."
    #endif

    var body: some View {
        if needsAccount {
            Text("Sign in to iCloud to share pauses").foregroundStyle(Theme.secondaryText)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Share pauses with my devices", isOn: Binding(
                    get: { isOn }, set: { sharing.turn(on: $0); changed() }))
                    .tint(Theme.switchOn)
                Text("Stop, Snooze and meetings you turn off or on are shared too. \(Self.note)").font(.footnote).foregroundStyle(Theme.secondaryText)
            }
        }
    }
}

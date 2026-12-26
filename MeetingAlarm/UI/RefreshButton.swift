import SwiftUI

/// Refresh button of the iPhone, iPad and Mac apps.
///
/// The arrows turn during a check; the button itself never changes. Swapping
/// them for a spinner, or disabling the button, makes iOS build the toolbar
/// again under the finger. On an iPhone Duo its glass then covers half the
/// screen for a frame.
struct RefreshButton: View {
    var label = "Refresh calendars and alarms"
    let check: () async -> Void
    @State private var isChecking = false
    @State private var turns = 0.0

    var body: some View {
        Button {
            guard !isChecking else { return }
            isChecking = true
            Task {
                await check()
                isChecking = false
            }
            Task {
                // Most checks are over at once; the arrows still turn once.
                repeat {
                    withAnimation(.linear(duration: 1)) { turns += 1 }
                    try? await Task.sleep(for: .seconds(1))
                } while isChecking
            }
        } label: {
            // Not a symbol effect: toolbars leave those out.
            Image(systemName: "arrow.triangle.2.circlepath")
                .rotationEffect(.degrees(turns * 360))
        }
        .accessibilityLabel(label)
        #if os(macOS)
        .help(label)
        #endif
    }
}

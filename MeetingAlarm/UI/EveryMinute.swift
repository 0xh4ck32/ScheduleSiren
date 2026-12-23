import SwiftUI

/// Draws its content again when a minute begins and when the app comes back.
///
/// Not a `TimelineView`: content that ticks by itself, such as a countdown,
/// makes a ticking `TimelineView` around it redraw without end (75% CPU).
struct EveryMinute<Content: View>: View {
    @ViewBuilder let content: (Date) -> Content

    @Environment(\.scenePhase) private var scenePhase
    @State private var now = Date()

    var body: some View {
        content(now)
            .task(id: scenePhase) {
                while !Task.isCancelled {
                    now = Date()
                    let untilNext = 60 - now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
                    try? await Task.sleep(for: .seconds(untilNext + 0.01))
                }
            }
    }
}

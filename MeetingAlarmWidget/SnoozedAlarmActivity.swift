import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import WidgetKit

/// The countdown of a snoozed alarm on the Lock Screen and in the Dynamic
/// Island. AlarmKit starts and ends it; Apple requires the app to supply
/// it, or the system may drop alarms that use snooze.
struct SnoozedAlarmActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<MeetingAlarmMetadata>.self) { context in
            SnoozedAlarmView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Theme.armedField)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "bell.fill").foregroundStyle(Theme.amber).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.snoozeTitle).font(.headline).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    SnoozeCountdown(mode: context.state.mode).frame(maxWidth: 64)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    SnoozeButtons(attributes: context.attributes, alarmID: context.state.alarmID)
                }
            } compactLeading: {
                Image(systemName: "bell.fill").foregroundStyle(Theme.amber)
            } compactTrailing: {
                SnoozeCountdown(mode: context.state.mode).frame(maxWidth: 48)
            } minimal: {
                Image(systemName: "bell.fill").foregroundStyle(Theme.amber)
            }
            .keylineTint(Theme.amber)
        }
    }
}

struct SnoozedAlarmView: View {
    let attributes: AlarmAttributes<MeetingAlarmMetadata>
    let state: AlarmPresentationState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isCountingDown ? "Snoozed" : "Meeting alarm")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.armedSecondary)
                    Text(attributes.snoozeTitle).font(.headline).lineLimit(2)
                }
                Spacer(minLength: 8)
                SnoozeCountdown(mode: state.mode)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .frame(maxWidth: 120, alignment: .trailing)
            }
            SnoozeButtons(attributes: attributes, alarmID: state.alarmID)
        }
        .foregroundStyle(.white)
        .padding(16)
    }

    private var isCountingDown: Bool { if case .countdown = state.mode { true } else { false } }
}

private struct SnoozeCountdown: View {
    let mode: AlarmPresentationState.Mode

    var body: some View {
        if case .countdown(let countdown) = mode, countdown.fireDate > .now {
            Text(timerInterval: Date.now...countdown.fireDate, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .foregroundStyle(Theme.amber)
                .accessibilityLabel("Rings again in")
        } else {
            Image(systemName: "bell.and.waves.left.and.right.fill").foregroundStyle(Theme.amber)
        }
    }
}

private struct SnoozeButtons: View {
    let attributes: AlarmAttributes<MeetingAlarmMetadata>
    let alarmID: UUID

    var body: some View {
        HStack(spacing: 10) {
            Button(intent: StopAlarmIntent(alarmID: alarmID)) {
                Label("Stop", systemImage: "stop.fill").frame(maxWidth: .infinity)
            }
            .tint(.white)
            if let metadata = attributes.metadata, metadata.canJoin {
                Button(intent: JoinMeetingIntent(alarmID: alarmID, memberIDs: metadata.memberIDs)) {
                    Label("Join", systemImage: "video.fill").frame(maxWidth: .infinity)
                }
                .tint(Theme.amber)
            }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.bordered)
    }
}

extension AlarmAttributes {
    /// Already generic when the user hides titles (PR-04).
    var snoozeTitle: LocalizedStringResource { presentation.countdown?.title ?? "Meeting" }
}

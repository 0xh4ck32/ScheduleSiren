import MeetingAlarmCore
import SwiftUI

/// An alarm that rings right now.
struct RingingAlarm: Identifiable, Equatable {
    let id: UUID
    let memberIDs: [String]
    /// nil when the alarm has no Snooze.
    let snoozeMinutes: Int?
}

/// iOS shows nothing when an alarm rings while its own app is open: it only
/// plays the sound (docs/PLATFORM_VERIFICATION.md). The app must then offer
/// Stop itself.
enum RingingAlarmScreen {
    @MainActor private static var window: UIWindow?

    /// A window of its own, so an open sheet can't cover it.
    @MainActor
    static func update(_ coordinator: AppCoordinator) {
        guard !coordinator.ringing.isEmpty else {
            window?.isHidden = true
            window = nil
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard window == nil, let scene = scenes.first(where: { $0.activationState != .background }) ?? scenes.first else { return }
        let new = UIWindow(windowScene: scene)
        new.windowLevel = .alert
        new.rootViewController = UIHostingController(rootView: RingingAlarmView(coordinator: coordinator))
        new.accessibilityViewIsModal = true
        new.isHidden = false
        window = new
    }
}

struct RingingAlarmView: View {
    @ObservedObject var coordinator: AppCoordinator
    /// A tap meant for the screen below must not answer the alarm.
    @State private var acceptsInput = false

    var body: some View {
        ZStack {
            Theme.armedField.ignoresSafeArea()
            ViewThatFits(in: .vertical) {
                list
                ScrollView { list }
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark) // a light status bar
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            acceptsInput = true
        }
    }

    private var list: some View {
        VStack(spacing: 40) {
            Image(systemName: "bell.and.waves.left.and.right.fill")
                .font(.system(size: 56))
                .foregroundStyle(Theme.amber)
                .accessibilityHidden(true)
            ForEach(coordinator.ringing) { section($0) }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private func section(_ alarm: RingingAlarm) -> some View {
        let meetings = (coordinator.outcome?.lines ?? []).filter { alarm.memberIDs.contains($0.id) }
        return VStack(spacing: 24) {
            if meetings.isEmpty {
                Text(alarm.id == coordinator.testAlarmID ? "Test alarm" : "Meeting").font(.largeTitle.bold())
            }
            ForEach(meetings) { meeting in
                VStack(spacing: 8) {
                    // Once for meetings that start together.
                    if meeting == meetings.first || meeting.startDate != meetings.first?.startDate {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(StartText.text(meeting.startDate, now: context.date))
                                .font(.title3.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Theme.amber)
                        }
                    }
                    VStack(spacing: 8) {
                        Text(title(meeting))
                            .font(.largeTitle.bold())
                            .multilineTextAlignment(.center)
                        Text(time(meeting))
                            .font(.title3)
                            .foregroundStyle(Theme.armedSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    if let link = meeting.joinLink {
                        Button { coordinator.joinRinging(alarm, meetingID: meeting.id) } label: {
                            Label("Join with \(link.provider.name)", systemImage: "video.fill")
                        }
                        .buttonStyle(RingingButtonStyle(isProminent: true))
                        .frame(maxWidth: 360)
                        .padding(.top, 12)
                        .accessibilityLabel(showsTitles ? "Join \(meeting.title) with \(link.provider.name)" : "Join with \(link.provider.name)")
                    }
                }
            }
            VStack(spacing: 12) {
                if let minutes = alarm.snoozeMinutes {
                    Button(minutes == 1 ? "Snooze 1 minute" : "Snooze \(minutes) minutes") { coordinator.snoozeRinging(alarm) }
                        .buttonStyle(RingingButtonStyle(isProminent: false))
                }
                Button("Stop") { coordinator.stopRinging(alarm) }
                    .buttonStyle(RingingButtonStyle(isProminent: false))
            }
            .frame(maxWidth: 360)
        }
        .disabled(!acceptsInput)
    }

    private var showsTitles: Bool { coordinator.settings.snapshotShowsTitles }

    private func title(_ meeting: AgendaLine) -> String { showsTitles ? meeting.title : AlarmTitleComposer.genericTitle }

    private func time(_ meeting: AgendaLine) -> String {
        guard let end = meeting.endDate, end > meeting.startDate else {
            return meeting.startDate.formatted(.dateTime.hour().minute())
        }
        return (meeting.startDate..<end).formatted(.interval.hour().minute())
    }
}

private struct RingingButtonStyle: ButtonStyle {
    let isProminent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.weight(.semibold))
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 56)
            .foregroundStyle(isProminent ? Theme.armedField : .white)
            .background(isProminent ? Theme.amber : .white.opacity(0.16), in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

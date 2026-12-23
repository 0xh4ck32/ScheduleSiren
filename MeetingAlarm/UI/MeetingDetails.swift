import MeetingAlarmCore
import SwiftUI

/// What a meeting's details need from the iPhone's or the Mac's coordinator.
@MainActor
protocol MeetingChoices: ObservableObject {
    var outcome: ReconciliationOutcome? { get }
    func join(_ link: MeetingLink)
    func setAlarmEnabled(_ enabled: Bool, for occurrenceID: String) async
    func setLeadTime(minutes: Int?, for occurrenceID: String) async
}

/// Event details (PRD §5): event time, alarm timing/status, per-meeting
/// lead time and on/off choice, and a join button for validated links.
struct MeetingDetailsList<Choices: MeetingChoices>: View {
    let initialLine: AgendaLine
    @ObservedObject var coordinator: Choices
    let now: Date
    /// Called after the alarm is turned on or off.
    var onAlarmChanged: () -> Void

    init(line: AgendaLine, now: Date, coordinator: Choices, onAlarmChanged: @escaping () -> Void = {}) {
        initialLine = line
        self.now = now
        self.coordinator = coordinator
        self.onAlarmChanged = onAlarmChanged
    }

    /// The latest state, so changes made here show without reopening.
    private var line: AgendaLine {
        coordinator.outcome?.lines.first { $0.id == initialLine.id } ?? initialLine
    }

    var body: some View {
        #if os(macOS)
        // A Mac form puts a box around everything in it, also around the card.
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                heading
                alarmCard
                if let link = line.joinLink { JoinButton(link: link) { coordinator.join(link) } }
            }
            .padding([.horizontal, .top], 20)
            Form { choices }
                .formStyle(.grouped)
                .scrollDisabled(true)
                .scrollContentBackground(.hidden)
                .fixedSize(horizontal: false, vertical: true)
        }
        #else
        List {
            Section {
                alarmCard
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            } header: {
                heading
                    .textCase(nil)
                    .padding(.bottom, 8)
            }
            if let link = line.joinLink {
                Section {
                    JoinButton(link: link) { coordinator.join(link) }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            choices
        }
        .headerProminence(.increased)
        #endif
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(line.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)
            Text(when)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var choices: some View {
        Section {
            if status == .paused {
                // A change made now would overwrite the user's own choice
                // without showing it.
                Text(wording("Alarms are paused. Resume them to change this meeting's alarm.", mac: "Alerts are paused or off. Turn them on to change this meeting's alert."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else if status == .alreadyStarted {
                Text(wording("This meeting has started, so its alarm won't ring.", mac: "This meeting has started, so there won't be an alert."))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else if line.decision == .eligible {
                Toggle(wording("Ring an alarm", mac: "Show an alert"), isOn: Binding(
                    get: { !line.isAlarmOffByUser },
                    set: { enabled in
                        Task {
                            await coordinator.setAlarmEnabled(enabled, for: line.id)
                            onAlarmChanged()
                        }
                    }
                ))
                .tint(Theme.switchOn)
                if !line.isAlarmOffByUser {
                    LeadTimePicker(title: "\(alarmNoun.capitalized) time", noneLabel: "Default", minutes: Binding(
                        get: { line.leadOverride?.minutes },
                        set: { minutes in
                            Task { await coordinator.setLeadTime(minutes: minutes, for: line.id) }
                        }))
                }
            } else {
                Text("\(wording("No alarm will ring", mac: "There is no alert")) for this event. Reason: \(explanation).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("\(alarmNoun.capitalized) for this meeting")
        } footer: {
            if line.decision == .eligible, status != .paused, status != .alreadyStarted {
                Text("Your choices for this meeting stay in place, even after calendar changes or app restarts. Choose Default to follow your settings again.")
            }
        }
    }

    private var status: AlarmStatus { AlarmStatus(line: line, now: now) }

    private var when: String {
        let day = line.startDate.formatted(.dateTime.weekday(.wide).month(.wide).day())
        if line.decision == .excluded(.allDay) { return "\(day), all day" }
        return "\(day) at \(line.startDate.formatted(.dateTime.hour().minute()))"
    }

    /// Alarm time and status; indigo only when the alarm is verified.
    private var alarmCard: some View {
        let isArmed = status == .verified || status.isSnoozed
        let ring = status.isSnoozed ? line.snoozedUntil : line.plannedAlarmDate
        return VStack(alignment: .leading, spacing: 4) {
            if let ring {
                Text(status.isSnoozed ? wording("Snoozed, rings again at", mac: "Snoozed, alerts again at") : isArmed ? wording("Alarm rings at", mac: "Alerts you at") : "Planned for")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isArmed ? Theme.armedSecondary : .secondary)
                Text(ring, format: .dateTime.hour().minute())
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit()
            }
            if line.verifiedAlarmDates.count > 1 {
                Text("Then at " + line.verifiedAlarmDates.dropFirst()
                    .map { $0.formatted(.dateTime.hour().minute()) }.formatted(.list(type: .and)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isArmed ? Theme.armedSecondary : .secondary)
            }
            // "Alarm rings at" already says that it is set.
            if !isArmed {
                HStack(spacing: 8) {
                    Image(systemName: status.symbol).accessibilityHidden(true)
                    Text(status.text)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(status.color)
            }
            if line.isFallbackToStart {
                Text("This \(wording("alarm rings", mac: "alert comes")) at the meeting start because its usual earlier time had passed.")
                    .font(.footnote)
                    .foregroundStyle(isArmed ? Theme.armedSecondary : Theme.warning)
            }
        }
        .foregroundStyle(isArmed ? Color.white : Color.primary)
        .modifier(AlarmCardSurface(isArmed: isArmed))
    }

    private var explanation: String {
        if case .excluded(let reason) = line.decision {
            return reason.displayText
        }
        return "n/a"
    }
}

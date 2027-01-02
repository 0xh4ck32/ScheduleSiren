import CoreLocation
import MapKit
import MeetingAlarmCore
import SwiftUI

/// One meeting: its alarm (WR-04) and Join on the iPhone (WR-05).
struct MeetingView: View {
    @ObservedObject var model: WatchModel
    let id: String

    @State private var isJoining = false
    @State private var joinText: String?
    /// Asked from the iPhone while this is open; nil until it answers.
    @State private var details: WatchDetails?

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
        .task(id: id) { details = await model.details(id) }
        // Handoff: the iPhone offers to continue, and opens the link itself.
        .userActivity(WatchState.joinActivity, isActive: isJoining) { activity in
            activity.title = "Join meeting"
            activity.userInfo = [WatchState.joinActivityID: id]
            activity.isEligibleForHandoff = true
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let agenda = model.state.flatMap { WatchAgenda(state: $0, now: now) }
        let row = agenda?.row(id)
        let skipped = agenda?.skipped(id)
        let current = model.state?.inProgress(at: now).first { $0.id == id }
        if let start = row?.start ?? skipped?.start ?? current?.start {
            let end = details?.end ?? skipped?.end ?? model.state?.joinable.first { $0.id == id }?.end
            let isAllDay = skipped?.isAllDay ?? details?.isAllDay ?? false
            List {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row?.title ?? skipped?.title ?? current?.title ?? AlarmTitleComposer.genericTitle).font(.headline)
                    Group {
                        Text(EventTime.day(start: start, end: end, isAllDay: isAllDay) + (isAllDay ? ", all day" : ""))
                        if !isAllDay { Text(EventTime.text(start: start, end: end)) }
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                }
                .listRowBackground(Color.clear)
                if let row { AlarmCard(row: row, isPending: model.pendingAlarms[id] != nil) }
                if model.state?.canJoin(id) == true { joinSection }
                let canBeTurnedOn = skipped?.canBeTurnedOn(at: now) == true
                if row != nil || canBeTurnedOn {
                    alarmSection(isOn: row.map { $0.alarm != .off } ?? false, isFree: canBeTurnedOn, isAllDay: isAllDay, notice: agenda?.content.notice)
                } else if let skipped {
                    Section("Alarm for this meeting") {
                        Text("No alarm will ring for this event. Reason: \(skipped.reason.rowText).").foregroundStyle(Theme.secondaryText)
                    }
                }
                if let info = details?.info { WatchInfoSections(info: info) }
            }
        } else {
            Text("This meeting is over or no longer in your calendar.").foregroundStyle(Theme.secondaryText)
        }
    }

    private var joinSection: some View {
        Section {
            Button("Join on iPhone", systemImage: "video.fill") { Task { await join() } }
                .disabled(isJoining && joinText == nil)
        } footer: {
            if let joinText { Text(joinText) }
        }
    }

    private func join() async {
        isJoining = true
        joinText = nil
        switch await model.join(id) {
        case .openedOnPhone:
            joinText = "Opened on your iPhone."
            isJoining = false
        case .linkGone:
            joinText = "The meeting link is no longer in your calendar."
            isJoining = false
        case .phoneNotInUse, .done, .failed, nil:
            joinText = "On your iPhone, open the App Switcher and tap Schedule Siren."
        }
    }

    private func alarmSection(isOn: Bool, isFree: Bool, isAllDay: Bool, notice: WidgetContent.Notice?) -> some View {
        let pending = model.pendingAlarms[id]
        let isWaiting = pending != nil || model.pendingTimes.contains(id)
        return Section {
            if notice?.silence != nil {
                // Changing it now would overwrite the user's own choice unseen.
                Text("Alarms are paused or off. Turn them on to change this meeting's alarm.").foregroundStyle(Theme.secondaryText)
            } else {
                Toggle("Ring an alarm", isOn: Binding(
                    get: { pending ?? isOn },
                    set: { enabled in Task { await model.setAlarm(enabled, for: id) } }))
                    .tint(Theme.switchOn)
                    .disabled(isWaiting)
                if isOn, pending != false, !isAllDay {
                    LeadTimePicker(title: "Alarm time", noneLabel: "Default", minutes: Binding(
                        get: { model.state?.status?.ownLeadMinutes[id] },
                        set: { minutes in Task { await model.setLeadTime(minutes, for: id) } }))
                        .disabled(isWaiting)
                }
            }
        } header: {
            Text("Alarm for this meeting")
        } footer: {
            if isWaiting { Text("Waiting for iPhone") } else if isFree { Text(FilterText.free) }
        }
    }
}

/// Alarm time and status; indigo only when the alarm is confirmed.
private struct AlarmCard: View {
    let row: WidgetContent.Row
    let isPending: Bool

    private var ring: (title: String, date: Date)? {
        switch row.alarm {
        case .verified(let date) where !isPending: ("Alarm rings at", date)
        case .snoozed(let date) where !isPending: ("Snoozed, rings again at", date)
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let ring {
                Text(ring.title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.armedSecondary)
                Text(ring.date, format: .dateTime.hour().minute())
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                if row.isFallbackToStart {
                    Text("At the start, because its usual earlier time had passed.").font(.footnote).foregroundStyle(Theme.armedSecondary)
                }
            } else {
                Label(isPending ? "Waiting for iPhone" : row.alarmLabel, systemImage: row.alarm.symbol)
                    .foregroundStyle(row.alarm == .missing || row.alarm == .unknown ? Theme.warning : Theme.secondaryText)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .listRowBackground(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ring == nil ? Theme.card : Theme.armedField))
    }
}

/// Place, people and notes from the iPhone's calendar.
private struct WatchInfoSections: View {
    let info: EventInfo
    /// What happens after a tap on the address, while it is worth a word.
    @State private var mapsText: String?

    var body: some View {
        if let place = info.place {
            Section {
                if place.isOnMap {
                    Button { Task { await openMaps(place) } } label: { PlaceText(place: place, isOnMap: true) }
                        .accessibilityHint("Opens it in Maps")
                } else {
                    PlaceText(place: place, isOnMap: false)
                }
            } header: {
                Text("Place")
            } footer: {
                if let mapsText { Text(mapsText) }
            }
        }
        if !info.people.isEmpty {
            Section("People") {
                ForEach(Array(info.people.enumerated()), id: \.offset) { _, person in PersonText(person: person) }
            }
        }
        if let notes = info.notes {
            Section("Notes") { Text(notes).font(.footnote) }
        }
    }

    private func openMaps(_ place: EventPlace) async {
        mapsText = place.coordinate == nil ? "Finding the address…" : nil
        mapsText = await place.openInMaps() ? nil : "Maps couldn't find this address."
    }
}

private extension EventPlace {
    /// watchOS opens no maps links, only map items, so an address without a
    /// coordinate must be looked up first. False when that fails.
    func openInMaps() async -> Bool {
        let item: MKMapItem?
        if let coordinate {
            item = MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        } else {
            item = try? await address.flatMap { MKGeocodingRequest(addressString: $0) }?.mapItems.first
        }
        guard let item else { return false }
        item.name = name
        return item.openInMaps()
    }
}

private struct PlaceText: View {
    let place: EventPlace
    let isOnMap: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(place.name).foregroundStyle(isOnMap ? Theme.accent : Color.primary)
            if let detail = place.detail { Text(detail).font(.footnote).foregroundStyle(Theme.secondaryText) }
        }
    }
}

private struct PersonText: View {
    let person: EventPerson

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(person.isYou ? "\(person.name) (you)" : person.name)
            if !person.role.isEmpty { Text(person.role).font(.footnote).foregroundStyle(Theme.secondaryText) }
        }
        .accessibilityElement(children: .combine)
    }
}

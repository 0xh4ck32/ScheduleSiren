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
        let today = model.state.flatMap { WidgetContent(state: $0, now: now, groupsSharedAlarms: false) }
        let row = today?.rows.first { $0.id == id }
        let current = model.state?.inProgress(at: now).first { $0.id == id }
        if row == nil, current == nil {
            Text("This meeting is over or no longer in your calendar.").foregroundStyle(Theme.secondaryText)
        } else {
            List {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row?.title ?? current?.title ?? AlarmTitleComposer.genericTitle).font(.headline)
                    if let start = row?.start ?? current?.start {
                        Text(EventTime.text(start: start, end: details?.end ?? current?.end)).foregroundStyle(Theme.secondaryText)
                    }
                }
                .listRowBackground(Color.clear)
                if model.state?.canJoin(id) == true { joinSection }
                if let row { alarmSection(row, notice: today?.notice) }
                if let info = details?.info { WatchInfoSections(info: info) }
            }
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

    @ViewBuilder
    private func alarmSection(_ row: WidgetContent.Row, notice: WidgetContent.Notice?) -> some View {
        let pending = model.pendingAlarms[id]
        Section {
            if case .paused = notice {
                // Changing it now would overwrite the user's own choice unseen.
                Text("Alarms are paused. Resume them to change this alarm.").foregroundStyle(Theme.secondaryText)
            } else {
                Toggle("Alarm", isOn: Binding(
                    get: { pending ?? (row.alarm != .off) },
                    set: { enabled in Task { await model.setAlarm(enabled, for: id) } }))
                    .tint(Theme.switchOn)
                    .disabled(pending != nil)
            }
        } footer: {
            Text(pending != nil ? "Waiting for iPhone" : row.alarmLabel)
        }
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

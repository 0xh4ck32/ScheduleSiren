import EventKit
import Foundation
import MeetingAlarmCore
import Synchronization

/// Read-only EventKit adapter (PR-03 / FR-01).
///
/// This is the ONLY file in the app target that touches EventKit reads,
/// and it exposes read APIs exclusively — no save/remove/mutate methods
/// are referenced here. The full-access permission EventKit requires for
/// reading is treated as read-only at the type boundary.
///
/// ONE GATED EXCEPTION (documented in docs/TESTING.md): `DemoDataSeeder`
/// (PoC/DemoDataSeeder.swift) writes FICTIONAL events, compiled only for
/// DEBUG + simulator builds — release builds contain no write path at all.
enum CalendarService {
    static var authorizationStatus: EKAuthorizationStatus {
        status(EKEventStore.authorizationStatus(for: .event), wasGranted: wasGranted.withLock { $0 })
    }

    /// After the person allows access, EventKit can go on saying "not
    /// determined" for a while, so the answer itself counts until it catches up.
    static func status(_ reported: EKAuthorizationStatus, wasGranted: Bool) -> EKAuthorizationStatus {
        reported == .notDetermined && wasGranted ? .fullAccess : reported
    }

    private static let wasGranted = Mutex(false)

    static var access: CalendarAccess { access(for: authorizationStatus) }

    static func access(for status: EKAuthorizationStatus) -> CalendarAccess {
        switch status {
        case .fullAccess: .granted
        case .denied, .restricted, .writeOnly: .revoked
        case .notDetermined: .undetermined
        @unknown default: .undetermined
        }
    }

    /// iOS 17+ full-access request (the only permission that can read
    /// events; there is no read-only API permission — PRD §3.1).
    static func requestFullAccess() async -> Bool {
        await withCheckedContinuation { continuation in
            let store = EKEventStore()
            store.requestFullAccessToEvents { granted, _ in
                wasGranted.withLock { $0 = granted }
                continuation.resume(returning: granted)
            }
        }
    }

    /// iOS reports changes for as long as a store exists. Not made before
    /// access is given: with one, a refusal looked like "never asked" later on.
    @MainActor private static var store: EKEventStore?

    @MainActor static func watchForChanges() { if store == nil { store = EKEventStore() } }

    /// iOS decides whether and when the accounts are asked.
    @MainActor static func askAccountsForNews() { store?.refreshSourcesIfNecessary() }

    /// `action` runs after each change to any calendar while the app runs,
    /// from `watchForChanges` on.
    @MainActor static func observeChanges(_ action: @escaping @MainActor () -> Void) {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated(action)
        }
    }

    static func availableCalendars() -> [EKCalendar] {
        let store = EKEventStore()
        return store.calendars(for: .event)
    }

    /// Fetch and normalize occurrences within [from, to). Read-only.
    ///
    /// PoC note: a fresh EKEventStore per fetch avoids lifetime/Sendable
    /// pitfalls (Apple: releasing a store while EventKit objects are alive
    /// can error). The 7-day horizon keeps the synchronous fetch small.
    ///
    /// - Parameter calendarIDs: nil = all calendars; otherwise restrict
    ///   the read to these identifiers (PRD §5 calendar selection). An
    ///   EMPTY selection honestly means "no calendars" — nothing is
    ///   fetched; it never silently falls back to all.
    static func fetchOccurrences(from: Date, to: Date, calendarIDs: [String]? = nil) throws -> [MeetingOccurrence] {
        // Apple documents only what nil means, not an empty list.
        if calendarIDs?.isEmpty == true { return [] }
        let store = EKEventStore()
        let all = store.calendars(for: .event)
        let calendars = calendarIDs.map { ids in all.filter { ids.contains($0.calendarIdentifier) } }
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: calendars)
        let events = store.events(matching: predicate)
        // After the read: access can end while it runs.
        try CalendarReadError.check(access: access, calendars: Set(all.map(\.calendarIdentifier)), chosen: calendarIDs)
        // Events without usable dates cannot be planned; skip them rather
        // than fabricate times (honest degradation, PRD §1 priority 1).
        let normalized = events.compactMap(Self.normalize)
        // Sanitized (PR-05): counts only, never titles.
        AlarmLog.eventkit.debug(
            "fetch: \(events.count, privacy: .public) events -> \(normalized.count, privacy: .public) usable (\(events.count - normalized.count, privacy: .public) skipped), calendarsFilter=\(calendarIDs?.count ?? -1, privacy: .public)"
        )
        return normalized
    }

    static func lacksCalendar(in ids: [String]) -> Bool {
        !Set(ids).isSubset(of: availableCalendars().map(\.calendarIdentifier))
    }

    /// PRD §5 calendar selection: available event calendars for the
    /// settings checklist. Titles stay on-device (never leave the app).
    struct CalendarChoice: Identifiable, Hashable {
        let id: String
        let title: String
        /// The calendar's account/source display name from EventKit
        /// (`EKCalendar.source?.title`) — e.g. "iCloud", "Google",
        /// "On My iPhone". Used only to group the on-device checklist.
        let sourceName: String?
        /// Two accounts can share a name, so grouping uses the identifier.
        var sourceID: String?
        /// Subscribed and birthday calendars are listed after real accounts.
        var isSecondary = false
        /// The colour the user knows this calendar by from Apple Calendar.
        var color: CGColor?
        /// Timed events in the next 7 days: what tells two calendars that
        /// are both called "Calendar" apart.
        var meetingCount = 0

        var detail: String {
            switch meetingCount {
            case 0: "No meetings in the next 7 days"
            case 1: "1 meeting in the next 7 days"
            default: "\(meetingCount) meetings in the next 7 days"
            }
        }

        /// VoiceOver label: the calendar title, disambiguated by its account
        /// when that adds information. Owner report: several calendars
        /// shared the generic title "Calendar", making the work one
        /// indistinguishable — the source name resolves it ("Calendar — Google").
        var displayTitle: String {
            guard let sourceName, !sourceName.isEmpty,
                  !title.localizedCaseInsensitiveContains(sourceName) else {
                return title
            }
            return "\(title) — \(sourceName)"
        }
    }

    /// The calendars of one account, as a section of the checklist.
    struct CalendarAccount: Identifiable {
        let id: String
        let name: String
        let calendars: [CalendarChoice]

        /// Accounts by name with subscribed/birthday ones last; calendars
        /// by title within each account.
        static func group(_ choices: [CalendarChoice]) -> [CalendarAccount] {
            func isBefore(_ a: String, _ b: String) -> Bool {
                a.localizedStandardCompare(b) == .orderedAscending
            }
            return Dictionary(grouping: choices) { $0.sourceID ?? $0.sourceName ?? "" }
                .map { key, calendars in
                    let name = calendars.first?.sourceName ?? ""
                    return CalendarAccount(
                        id: key,
                        name: name.isEmpty ? "Other" : name,
                        calendars: calendars.sorted { isBefore($0.title, $1.title) }
                    )
                }
                .sorted { a, b in
                    let aLast = a.calendars.allSatisfy(\.isSecondary)
                    let bLast = b.calendars.allSatisfy(\.isSecondary)
                    if aLast != bLast { return bLast }
                    return a.name == b.name ? a.id < b.id : isBefore(a.name, b.name)
                }
        }
    }

    private static let localAccountName = "On My \(deviceName)"

    static func calendarChoices(now: Date = Date()) -> [CalendarChoice] {
        let store = EKEventStore()
        let week = store.predicateForEvents(
            withStart: now, end: now.addingTimeInterval(7 * 24 * 60 * 60), calendars: nil)
        var counts: [String: Int] = [:]
        for event in store.events(matching: week) where !event.isAllDay {
            counts[event.calendar?.calendarIdentifier ?? "", default: 0] += 1
        }
        return store.calendars(for: .event).map { calendar in
            let source = calendar.source
            return CalendarChoice(
                id: calendar.calendarIdentifier,
                title: calendar.title,
                // EventKit calls the on-device account "Default".
                sourceName: source?.sourceType == .local ? Self.localAccountName : source?.title,
                sourceID: source?.sourceIdentifier,
                isSecondary: calendar.type == .subscription || calendar.type == .birthday,
                color: calendar.cgColor,
                meetingCount: counts[calendar.calendarIdentifier] ?? 0
            )
        }
    }

    static func normalize(_ event: EKEvent) -> MeetingOccurrence? {
        guard let startDate = event.startDate, let endDate = event.endDate else {
            return nil
        }
        // PROVISIONAL identity (PoC): series identifier + occurrence date.
        // PRD §6.3.3 warns eventIdentifier is not permanently stable across
        // provider resyncs; the robust match key (Phase 2 slice 9) waits for
        // PoC T4 evidence. Never dedupe by title.
        let occurrenceAnchor = event.occurrenceDate ?? startDate
        // Interpolated as the optional it is, as in the IDs already saved.
        let id = OccurrenceID.make(event: "\(event.eventIdentifier)", anchor: occurrenceAnchor)

        // EKEvent.h (installed SDK): "in practice, the only actionable and
        // reliable status is canceled. Any other status should be considered
        // informational at best." So only canceled is read from it; the
        // user's reply comes from their own attendee entry.
        let status: EventStatus = (event.status == .canceled) ? .canceled : .confirmed

        var isMarkedFree = event.availability == .free
        #if DEBUG && targetEnvironment(simulator)
        if DemoDataSeeder.isMarkedFree(event) { isMarkedFree = true }
        #endif

        return MeetingOccurrence(
            id: id,
            title: event.title ?? "(No title)",
            startDate: startDate,
            endDate: endDate,
            isAllDay: event.isAllDay,
            status: status,
            participation: participation(
                status: event.attendees?.first(where: \.isCurrentUser)?.participantStatus,
                isOrganizer: event.organizer?.isCurrentUser == true),
            hasOtherAttendees: hasOtherAttendees(event),
            isMarkedFree: isMarkedFree,
            calendarID: event.calendar?.calendarIdentifier,
            // Offsets are negative seconds before the start. Alerts at a
            // fixed date have no lead time to follow.
            alertMinutes: (event.alarms ?? []).filter { $0.absoluteDate == nil }
                .map { Int((-$0.relativeOffset / 60).rounded()) },
            joinLink: MeetingLinkDetector.link(
                eventURL: event.url?.absoluteString, location: event.location, notes: event.notes),
            info: info(event)
        )
    }

    private static func info(_ event: EKEvent) -> EventInfo {
        let position = event.structuredLocation?.geoLocation?.coordinate
        return EventInfo(
            place: EventPlace(
                location: event.location,
                coordinate: position.flatMap { .init(latitude: $0.latitude, longitude: $0.longitude) }),
            people: people(organizer: event.organizer, attendees: event.attendees ?? []),
            notes: event.notes)
    }

    /// Many calendars list the organizer among the attendees too, which is
    /// the entry with their reply.
    static func people(organizer: EKParticipant?, attendees: [EKParticipant]) -> [EventPerson] {
        var people = attendees.map { person($0, isOrganizer: $0.url == organizer?.url) }
        if let organizer, !people.contains(where: \.isOrganizer) { people.append(person(organizer, isOrganizer: true)) }
        return people
    }

    private static func person(_ participant: EKParticipant, isOrganizer: Bool) -> EventPerson {
        EventPerson(
            name: name(participant.name, url: participant.url), reply: reply(participant.participantStatus),
            isOrganizer: isOrganizer, isYou: participant.isCurrentUser,
            isRoom: participant.participantType == .room || participant.participantType == .resource)
    }

    /// Without a name, the address: "mailto:alex@example.com".
    static func name(_ name: String?, url: URL) -> String {
        if let name, !name.isEmpty { return name }
        let address = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        return address.lowercased().hasPrefix("mailto:") && address.count > 7 ? String(address.dropFirst(7)) : "Unknown"
    }

    static func reply(_ status: EKParticipantStatus) -> EventPerson.Reply? {
        switch status {
        case .accepted: .accepted
        case .declined: .declined
        case .tentative: .tentative
        case .pending: .waiting
        default: nil
        }
    }

    /// The user's own reply. nil (the meeting rings) when there is none, it
    /// is unclear, or the user organizes the meeting: some accounts list
    /// organizers as not having answered (FR-04: never guess "declined").
    static func participation(status: EKParticipantStatus?, isOrganizer: Bool) -> ParticipationStatus? {
        guard !isOrganizer else { return nil }
        return switch status {
        case .accepted: .accepted
        case .declined: .declined
        case .tentative: .tentative
        case .pending: .notYetResponded
        default: nil
        }
    }

    /// People besides the user; rooms and equipment don't count. nil when
    /// the event has attendees that EventKit doesn't list.
    private static func hasOtherAttendees(_ event: EKEvent) -> Bool? {
        guard event.hasAttendees else { return false }
        guard let attendees = event.attendees else { return nil }
        return attendees.contains {
            !$0.isCurrentUser && $0.participantType != .room && $0.participantType != .resource
        }
    }
}
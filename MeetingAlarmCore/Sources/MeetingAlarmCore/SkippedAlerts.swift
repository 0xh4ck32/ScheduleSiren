import Foundation

// Alerts the Mac left out because nobody was using it, and whether the
// person's iPhone had an alarm for the same meeting (PRD MR-08, PR-10).

/// The meetings a device has taken care of, as its other devices see them.
public struct SharedAlarms: Sendable, Hashable, Codable {
    /// Meetings that started before this may be missing from `codes`.
    public let since: Date
    /// `MeetingCode`s, sorted.
    public let codes: [String]

    public init(since: Date, codes: [String]) {
        self.since = since
        self.codes = codes
    }
}

/// Which meetings have an alarm here, or had one until it rang. Kept between
/// launches.
struct AlarmRecord: Sendable, Hashable, Codable {
    /// The other devices ask only about today.
    static let keeps: TimeInterval = 36 * 3600

    private let since: Date
    /// The first alarm of each meeting, by the meeting's code.
    private var alarms: [String: Date] = [:]

    init(since: Date) { self.since = since }

    /// After a check of the calendar and the alarms.
    mutating func update(with lines: [AgendaLine], now: Date) {
        // What rang stays. The rest counts only while this check confirms it.
        alarms = alarms.filter { $0.value <= now && $0.value > now.addingTimeInterval(-Self.keeps) }
        for line in lines {
            let code = MeetingCode.code(title: line.title, start: line.startDate)
            guard alarms[code] == nil else { continue }
            if let first = line.verifiedAlarmDates.first {
                alarms[code] = first
            } else if line.isAlarmOffByUser, !line.isSilencedByPause {
                // Switched off for this one meeting: the person doesn't miss it.
                alarms[code] = line.plannedAlarmDate ?? line.startDate
            } else if line.isAlarmActive {
                alarms[code] = now
            }
        }
    }

    var shared: SharedAlarms { SharedAlarms(since: since, codes: alarms.keys.sorted()) }
}

/// One meeting whose alert this Mac left out. Stays on the Mac.
public struct SkippedAlert: Sendable, Hashable, Codable {
    public let date: Date
    /// nil when titles are hidden or unknown.
    public let title: String?
    public let start: Date
    /// nil when the meeting is unknown.
    public let code: String?

    public init(date: Date, title: String?, start: Date, code: String?) {
        self.date = date
        self.title = title
        self.start = start
        self.code = code
    }

    public init(_ line: AgendaLine, showsTitle: Bool, date: Date) {
        self.init(
            date: date, title: showsTitle ? line.title : nil, start: line.startDate,
            code: MeetingCode.code(title: line.title, start: line.startDate))
    }

    func isSameMeeting(as other: SkippedAlert) -> Bool {
        code == nil && other.code == nil ? start == other.start : code == other.code
    }
}

extension [SkippedAlert] {
    /// A meeting can have several alerts, but is listed once.
    public mutating func add(_ new: SkippedAlert) {
        removeAll { $0.isSameMeeting(as: new) || new.date.timeIntervalSince($0.date) > AlarmRecord.keeps }
        append(new)
    }

    /// Forgets old ones also when no new one comes, and the titles once the
    /// person hides them.
    public mutating func tidy(showsTitles: Bool, now: Date) {
        self = filter { now.timeIntervalSince($0.date) <= AlarmRecord.keeps }.map {
            showsTitles ? $0 : SkippedAlert(date: $0.date, title: nil, start: $0.start, code: $0.code)
        }
    }

    /// A later alert of these meetings was shown after all.
    public mutating func removeShown(_ codes: Set<String>) {
        removeAll { $0.code.map(codes.contains) ?? false }
    }
}

/// What the Mac says about the alerts it left out.
public struct SkippedAlertSummary: Sendable, Hashable {
    /// Neither the Mac nor the phone was going to ring.
    public let missed: String?
    /// The phone hasn't said whether it had an alarm.
    public let unconfirmed: String?

    /// A device that was silent for longer can't be asked: it may have set or
    /// lost alarms since. It reports at least every 12 hours.
    static let freshFor: TimeInterval = 24 * 3600

    private enum Phone { case covered, missing, unknown }

    /// - Parameter devices: the person's other devices.
    public init(_ skipped: [SkippedAlert], devices: [SharedDevice], showsTitles: Bool, now: Date, calendar: Calendar = .current) {
        let today = skipped.filter { calendar.isDate($0.date, inSameDayAs: now) }.sorted { ($0.start, $0.title ?? "") < ($1.start, $1.title ?? "") }
        // Some people have only an iPad beside the Mac.
        let iPhones = devices.filter { $0.kind == .iPhone && $0.alarmsUntil > now }
        let phones = iPhones.isEmpty ? devices.filter { $0.kind == .iPad && $0.alarmsUntil > now } : iPhones
        func names(_ state: Phone) -> [String] {
            today.filter { Self.phone(phones, had: $0, now: now) == state }.map { Self.name(of: $0, showsTitle: showsTitles) }
        }
        let missing = names(.missing), unknown = names(.unknown)
        missed = missing.isEmpty ? nil
            : "\(Self.sentenceStart(Self.list(missing))) had no alarm on your \((phones.first?.kind ?? .iPhone).name). "
                + "This Mac was silent too because you were away."
        unconfirmed = unknown.isEmpty ? nil
            : "No alert on this Mac for \(Self.list(unknown)). You were away, and it only alerts while you're using it."
    }

    private static func phone(_ phones: [SharedDevice], had alert: SkippedAlert, now: Date) -> Phone {
        guard let code = alert.code, !phones.isEmpty else { return .unknown }
        if phones.contains(where: { $0.alarms?.codes.contains(code) == true }) { return .covered }
        let allKnow = phones.allSatisfy { phone in
            guard let alarms = phone.alarms else { return false }
            return alarms.since <= alert.start && now.timeIntervalSince(phone.seenAt) < freshFor
        }
        return allKnow ? .missing : .unknown
    }

    private static func name(of alert: SkippedAlert, showsTitle: Bool) -> String {
        let time = alert.start.formatted(.dateTime.hour().minute())
        guard showsTitle, let title = alert.title else { return "your \(time) meeting" }
        return "“\(title)” at \(time)"
    }

    private static func list(_ names: [String]) -> String {
        let shown = names.count > 3 ? names.prefix(2) + ["\(names.count - 2) more"] : names[...]
        return shown.formatted(.list(type: .and))
    }

    private static func sentenceStart(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}

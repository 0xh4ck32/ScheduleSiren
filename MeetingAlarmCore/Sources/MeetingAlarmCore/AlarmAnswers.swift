import Foundation

// Stop, Snooze and Join on one device also silence the same meeting's alarm on
// the person's others.

/// How a person answered the alarm of one meeting, on any device.
public struct AlarmAnswer: Sendable, Hashable, Codable {
    public let id: UUID
    /// The alarm that was answered. Devices can have different lead times.
    public let alarmDate: Date
    public let answeredAt: Date
    /// When it rings again; nil for Stop and Join.
    public let snoozedUntil: Date?
    /// Where, for the history. An iPhone's alarm can be answered on its Watch
    /// too; iOS doesn't say which it was. nil from older versions.
    public let source: DeviceKind?

    public init(id: UUID = UUID(), alarmDate: Date, answeredAt: Date, snoozedUntil: Date? = nil, source: DeviceKind? = nil) {
        self.id = id
        self.alarmDate = alarmDate
        self.answeredAt = answeredAt
        self.snoozedUntil = snoozedUntil
        self.source = source
    }

    /// See `SharedPause.received(at:)`.
    func received(at date: Date) -> AlarmAnswer {
        AlarmAnswer(id: id, alarmDate: alarmDate, answeredAt: min(answeredAt, date), snoozedUntil: snoozedUntil, source: source)
    }

    /// The same order on every device, also for two answers at one moment.
    func isNewer(than other: AlarmAnswer) -> Bool {
        (answeredAt, id.uuidString) > (other.answeredAt, other.id.uuidString)
    }

    /// Only alarms that were due by then: a later one of the same meeting
    /// still rings. A clock that is a little off must not leave out the
    /// answered alarm itself.
    func isAbout(alarmAt date: Date) -> Bool { date <= max(alarmDate, answeredAt) }
}

/// An alarm the person has just answered on this device.
public struct AnsweredAlarm: Sendable, Hashable {
    /// `MeetingCode`s of the meetings it is for.
    public let codes: [String]
    public let alarmDate: Date
}

/// What another device's answer did on this one. From least to most telling:
/// a meeting can have more than one alarm.
public enum AnswerResponse: Int, Comparable, Sendable {
    case noAlarm, notRinging, ringsOn, done, failed

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// What the answers from other devices mean for one alarm here.
enum AnswerEffect: Hashable {
    case stop, snooze(until: Date)
}

extension [String: AlarmAnswer] {
    /// nil when the alarm has to go on: one of its meetings wasn't answered,
    /// or its snooze is over.
    func effect(on alarm: OwnershipRecord, now: Date) -> AnswerEffect? {
        guard let codes = alarm.memberCodes, !alarm.occurrenceIDs.isEmpty else { return nil }
        var ends: [Date] = []
        for id in alarm.occurrenceIDs {
            guard let code = codes[id], let answer = self[code], answer.isAbout(alarmAt: alarm.memberAlarmDates?[id] ?? alarm.alarmDate) else { return nil }
            guard let end = answer.snoozedUntil else { continue }
            guard end > now else { return nil }
            ends.append(end)
        }
        return ends.min().map(AnswerEffect.snooze) ?? .stop
    }
}

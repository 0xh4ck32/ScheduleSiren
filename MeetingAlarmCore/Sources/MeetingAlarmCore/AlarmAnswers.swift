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

    public init(id: UUID = UUID(), alarmDate: Date, answeredAt: Date, snoozedUntil: Date? = nil) {
        self.id = id
        self.alarmDate = alarmDate
        self.answeredAt = answeredAt
        self.snoozedUntil = snoozedUntil
    }

    /// See `SharedPause.received(at:)`.
    func received(at date: Date) -> AlarmAnswer {
        AlarmAnswer(id: id, alarmDate: alarmDate, answeredAt: min(answeredAt, date), snoozedUntil: snoozedUntil)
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

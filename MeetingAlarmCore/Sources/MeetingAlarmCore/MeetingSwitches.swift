import Foundation

// Turning one meeting's alarm off or on, shared between a person's devices.

/// The latest choice for one meeting, made on any device.
public struct MeetingSwitch: Sendable, Hashable, Codable {
    public let id: UUID
    public let isOn: Bool
    public let changedAt: Date

    public init(id: UUID = UUID(), isOn: Bool, changedAt: Date) {
        self.id = id
        self.isOn = isOn
        self.changedAt = changedAt
    }

    /// See `SharedPause.received(at:)`.
    func received(at date: Date) -> MeetingSwitch { MeetingSwitch(id: id, isOn: isOn, changedAt: min(changedAt, date)) }

    /// The same order on every device, also for two changes at one moment.
    fileprivate func isNewer(than other: MeetingSwitch) -> Bool {
        (changedAt, id.uuidString) > (other.changedAt, other.id.uuidString)
    }
}

/// The choices for all meetings, by `MeetingCode`. Merging two versions gives
/// the same result on every device and in any order.
public struct MeetingSwitches: Sendable, Hashable, Codable {
    /// Alarms are set a week ahead, so an older choice is about the past.
    static let keeps: TimeInterval = 30 * 86400

    public private(set) var byCode: [String: MeetingSwitch] = [:]

    public init(_ byCode: [String: MeetingSwitch] = [:]) { self.byCode = byCode }

    public func received(at date: Date) -> MeetingSwitches { MeetingSwitches(byCode.mapValues { $0.received(at: date) }) }

    mutating func set(_ code: String, isOn: Bool, now: Date) -> MeetingSwitch {
        // Later than everything this device knows, even if its clock is behind.
        let date = max(now, byCode[code].map { $0.changedAt.addingTimeInterval(0.001) } ?? now)
        let new = MeetingSwitch(isOn: isOn, changedAt: date)
        byCode[code] = new
        return new
    }

    mutating func merge(_ other: MeetingSwitches, now: Date) {
        byCode.merge(other.byCode) { mine, theirs in
            // iCloud may have corrected the time of the same change.
            if mine.id == theirs.id { return mine.changedAt < theirs.changedAt ? mine : theirs }
            return theirs.isNewer(than: mine) ? theirs : mine
        }
        byCode = byCode.filter { $0.value.changedAt > now.addingTimeInterval(-Self.keeps) }
    }

    /// Whether `other` lacks a choice that is in here.
    func addsTo(_ other: MeetingSwitches) -> Bool { byCode.contains { other.byCode[$0.key]?.id != $0.value.id } }
}

extension [AgendaLine] {
    /// What to share when the person turns the alarm of `line` off or on. Two
    /// meetings with the same title and start can't be told apart elsewhere,
    /// so the other devices go silent only once both are off.
    func sharedChoice(for line: AgendaLine, isOn: Bool) -> (code: String, isOn: Bool)? {
        let code = MeetingCode.code(title: line.title, start: line.startDate)
        let leavesOneOn = contains {
            $0.id != line.id && $0.startDate == line.startDate && MeetingCode.code(title: $0.title, start: $0.startDate) == code
                && (!$0.isAlarmOffByUser || $0.isSilencedByPause)
        }
        return isOn || !leavesOneOn ? (code, isOn) : nil
    }
}

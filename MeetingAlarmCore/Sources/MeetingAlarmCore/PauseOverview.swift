import Foundation

/// What the paused message shows for each device.
public struct PauseOverview: Sendable, Hashable, Codable {
    public enum Sign: Sendable, Hashable, Codable, CaseIterable {
        /// It confirmed the pause.
        case paused
        /// It hasn't confirmed the pause.
        case mayRing
        /// The change was just made.
        case waiting
        /// It confirmed the resume.
        case ringing
        /// It hasn't confirmed the resume.
        case mayBePaused

        public var text: String {
            switch self {
            case .paused: "paused"
            case .mayRing: "may still ring"
            case .waiting: "waiting"
            case .ringing: "alarms on"
            case .mayBePaused: "may still be paused"
            }
        }
    }

    public struct Device: Sendable, Hashable, Codable, Identifiable {
        public let id: String
        public let kind: DeviceKind
        /// "iPad", or "iPad 2" for the second one.
        public let name: String
        public let sign: Sign
        /// For VoiceOver.
        public var label: String { "\(name), \(sign.text)" }
    }

    /// How long a device may take before it counts as not confirmed.
    public static let grace: TimeInterval = 60
    /// A device that may still be paused stays listed this long.
    public static let forgottenAfter: TimeInterval = 30 * 86400

    /// Empty when no other device shares pauses.
    public let devices: [Device]
    /// The device the pause was made on, if it wasn't this one.
    public let source: DeviceKind?

    /// - Parameter own: this device, as the others would see it.
    public init(state: PauseSharingState, own: SharedDevice, now: Date) {
        guard let change = state.current else {
            devices = []
            source = nil
            return
        }
        let isPaused = change.isActive(at: now)
        let others = state.others.compactMap { device in Self.sign(of: device, after: change, now: now).map { (device, $0) } }
        guard !others.isEmpty else {
            devices = []
            source = isPaused && change.source != own.kind && !(change.source == .watch && own.hasWatch) ? change.source : nil
            return
        }
        // The person is looking at this device, so it is always listed.
        let ownSign = Self.sign(of: own, after: change, now: now) ?? (isPaused ? .mayRing : .ringing)
        var signs: [(kind: DeviceKind, id: String, sign: Sign)] = []
        for (device, sign) in [(own, ownSign)] + others {
            signs.append((device.kind, device.id.uuidString, sign))
            if device.hasWatch { signs.append((.watch, device.id.uuidString + "-watch", sign)) }
        }
        let order = DeviceKind.allCases
        signs.sort { (order.firstIndex(of: $0.kind)!, $0.id) < (order.firstIndex(of: $1.kind)!, $1.id) }
        var count: [DeviceKind: Int] = [:]
        devices = signs.map { entry in
            count[entry.kind, default: 0] += 1
            let number = count[entry.kind]!
            return Device(id: entry.id, kind: entry.kind, name: number == 1 ? entry.kind.name : "\(entry.kind.name) \(number)", sign: entry.sign)
        }
        source = isPaused && change.source != own.kind && !(change.source == .watch && own.hasWatch) ? change.source : nil
    }

    /// nil when the device no longer matters.
    static func sign(of device: SharedDevice, after change: SharedPause, now: Date) -> Sign? {
        let isPaused = change.isActive(at: now)
        if device.confirmed?.id == change.id { return isPaused ? .paused : .ringing }
        let known = device.confirmed
        if isPaused {
            if let known, known.isActive(at: now), known.covers(change) { return .paused }
            guard device.alarmsUntil > now else { return nil }
            return now.timeIntervalSince(change.changedAt) < grace ? .waiting : .mayRing
        }
        let isSilent = known?.isActive(at: now) == true
        if isSilent {
            guard now.timeIntervalSince(device.seenAt) < forgottenAfter else { return nil }
        } else {
            guard device.alarmsUntil > now else { return nil }
            // It never confirmed the pause that this resume ended, but may
            // have applied it and lost the connection before saying so.
            guard !change.isPaused, change.until.map({ $0 > now }) ?? true else { return .ringing }
        }
        // Since the resume, or since the timed pause ran out.
        let since = change.isPaused ? max(change.changedAt, change.until ?? change.changedAt) : change.changedAt
        return now.timeIntervalSince(since) < grace ? .waiting : .mayBePaused
    }

    public var waits: Bool { devices.contains { $0.sign == .waiting } }

    /// Some device hasn't confirmed yet.
    public var isUnsettled: Bool { devices.contains { ![.paused, .ringing].contains($0.sign) } }

    private func names(_ sign: Sign) -> [String] { devices.filter { $0.sign == sign }.map(\.name) }

    /// Title of the card that stays after a resume; nil when all resumed.
    public var stuckTitle: String? {
        let names = names(.mayBePaused)
        return names.isEmpty ? nil : "\(names.formatted(.list(type: .and))) may still be paused"
    }

    public var stuckAdvice: String {
        names(.mayBePaused).count > 1
            ? "Open Schedule Siren on each of them to resume their alarms." : "Open Schedule Siren there to resume its alarms."
    }

    /// Which devices may still ring and what to do about it. Always shown;
    /// nil when there is no such device.
    public var ringingWarning: String? {
        let names = names(.mayRing)
        return switch names.count {
        case 0: nil
        case 1: "\(names[0]) may still ring. Open Schedule Siren there to pause it."
        default: "\(names.formatted(.list(type: .and))) may still ring. Open Schedule Siren on each of them to pause it."
        }
    }

    /// The icons in words, shown after a tap on them.
    public var explanation: String {
        var parts: [String] = []
        if let source { parts.append("Paused on your \(source.name).") }
        let waiting = names(.waiting)
        if let ringingWarning { parts.append(ringingWarning) }
        if !waiting.isEmpty { parts.append("Waiting for \(waiting.formatted(.list(type: .and))).") }
        if ringingWarning == nil, waiting.isEmpty { parts.append("All your devices are paused.") }
        return parts.joined(separator: " ")
    }
}

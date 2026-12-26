import Foundation
import MeetingAlarmCore

/// iCloud, held in memory, with other devices that the test speaks for.
actor PauseStandIn: PauseCloud {
    private(set) var pause: SharedPause?
    private(set) var devices: [UUID: SharedDevice] = [:]
    private(set) var switches = MeetingSwitches()
    private var problem: PauseCloudError?
    private var answerTime: Duration = .zero

    func fail(with problem: PauseCloudError?) { self.problem = problem }
    func answer(after time: Duration) { answerTime = time }

    /// Another device paused or resumed.
    @discardableResult
    func set(_ isPaused: Bool, until: Date? = nil, by source: DeviceKind) -> SharedPause {
        let new = SharedPause(isPaused: isPaused, until: until, changedAt: Date(), source: source)
        pause = new
        return new
    }

    /// Another device turned one meeting off or on.
    func turn(_ title: String, at start: Date, on isOn: Bool) {
        switches = MeetingSwitches([MeetingCode.code(title: title, start: start): MeetingSwitch(isOn: isOn, changedAt: Date())])
    }

    /// The person answered an alarm on another device.
    func answer(_ title: String, at start: Date, snoozedUntil: Date?) {
        switches = MeetingSwitches(switches.byCode, answers: [
            MeetingCode.code(title: title, start: start): AlarmAnswer(alarmDate: start, answeredAt: Date(), snoozedUntil: snoozedUntil)])
    }

    func receive(_ new: SharedPause) { pause = new }

    /// Another device's calendar has a new meeting.
    func find(_ title: String, at start: Date) {
        switches = MeetingSwitches(calendarChange: CalendarChange(
            changedAt: Date(), new: [MeetingCode.code(title: title, start: start)], gone: []))
    }

    /// Another device, last seen a while ago.
    func add(_ kind: DeviceKind, confirmed: SharedPause? = nil, alarms: SharedAlarms? = nil) {
        let id = UUID(), now = Date()
        devices[id] = SharedDevice(id: id, kind: kind, confirmed: confirmed, alarmsUntil: now + 6 * 86400, seenAt: now - 60, alarms: alarms)
    }

    func alarms(of kind: DeviceKind) -> SharedAlarms? { devices.values.first { $0.kind == kind }?.alarms }
    func confirmed(by kind: DeviceKind) -> SharedPause? { devices.values.first { $0.kind == kind }?.confirmed }

    func account() throws -> String {
        if let problem { throw problem }
        return "test"
    }
    func prepare() {}
    func fetch() async throws -> (pause: SharedPause?, devices: [SharedDevice], switches: MeetingSwitches) {
        try? await Task.sleep(for: answerTime)
        return (pause, Array(devices.values), switches)
    }
    func save(_ pause: SharedPause) -> Date { self.pause = pause; return Date() }
    func save(_ switches: MeetingSwitches) -> Date { self.switches = switches; return Date() }
    func save(_ device: SharedDevice) { devices[device.id] = device }
    func remove(deviceID: UUID) { devices[deviceID] = nil }
}

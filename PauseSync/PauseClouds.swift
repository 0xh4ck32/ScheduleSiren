import Foundation
import MeetingAlarmCore

enum PauseClouds {
    /// nil when this build has no iCloud container, and in tests, which must
    /// not touch anyone's iCloud.
    static func forThisApp() -> (any PauseCloud)? {
        #if DEBUG
        if CommandLine.arguments.contains("-MAPauseDevices") { return DemoPauseCloud() }
        let isTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || CommandLine.arguments.contains("-MAUITestReset") || CommandLine.arguments.contains("-MADemo")
        if isTest { return nil }
        #endif
        return (Bundle.main.object(forInfoDictionaryKey: "MACloudContainer") as? String).map(CloudKitPauseCloud.init)
    }
}

#if DEBUG
/// For the end-to-end tests and pictures (`-MAPauseDevices`): a Mac or iPhone
/// that answers at once, and an iPad that never does. With
/// `-MAPauseDevicesStuck` the iPad answers a pause, but not a resume.
/// `-MAAnswerElsewhere stop` or `snooze`: at every contact, the person has just
/// answered the alarms of all this device's meetings on another one.
actor DemoPauseCloud: PauseCloud {
    private var pause: SharedPause?
    private var own: [UUID: SharedDevice] = [:]
    private var answering: SharedDevice
    private var silent: SharedDevice
    private var switches = MeetingSwitches()
    private let isStuck = CommandLine.arguments.contains("-MAPauseDevicesStuck")

    init() {
        let now = Date(), end = now.addingTimeInterval(6 * 86400)
        #if os(macOS)
        let kind = DeviceKind.iPhone
        #else
        let kind = DeviceKind.mac
        #endif
        answering = SharedDevice(
            id: UUID(), kind: kind, hasWatch: kind == .iPhone, confirmed: nil, alarmsUntil: end, seenAt: now,
            // An iPhone without an alarm for any of the Mac's meetings.
            alarms: kind == .iPhone ? SharedAlarms(since: now.addingTimeInterval(-86400), codes: []) : nil)
        silent = SharedDevice(id: UUID(), kind: .iPad, confirmed: nil, alarmsUntil: end, seenAt: now)
    }

    func account() -> String { "demo" }
    func prepare() {}
    func fetch() -> (pause: SharedPause?, devices: [SharedDevice], switches: MeetingSwitches) {
        (pause, [answering, silent] + own.values, MeetingSwitches(switches.byCode, answers: answersElsewhere()))
    }
    private let answerElsewhere = UserDefaults.standard.string(forKey: "MAAnswerElsewhere")
    /// Later than any Snooze of the app's own, so a new alarm has to take over.
    private let snoozedUntil = Date().addingTimeInterval(1800)
    private func answersElsewhere() -> [String: AlarmAnswer] {
        guard let answerElsewhere else { return switches.answers }
        let answer = AlarmAnswer(alarmDate: Date(), answeredAt: Date(), snoozedUntil: answerElsewhere == "snooze" ? snoozedUntil : nil)
        return Dictionary(own.values.flatMap { $0.alarms?.codes ?? [] }.map { ($0, answer) }) { first, _ in first }
    }
    func save(_ pause: SharedPause) -> Date {
        // 8 seconds are left of the minute a device has to answer.
        let made = Date().addingTimeInterval(8 - PauseOverview.grace)
        self.pause = pause.received(at: made)
        answering = SharedDevice(
            id: answering.id, kind: answering.kind, hasWatch: answering.hasWatch, confirmed: self.pause,
            alarmsUntil: answering.alarmsUntil, seenAt: Date(), alarms: answering.alarms)
        if isStuck, pause.isPaused {
            silent = SharedDevice(id: silent.id, kind: silent.kind, confirmed: self.pause, alarmsUntil: silent.alarmsUntil, seenAt: Date())
        }
        return made
    }
    func save(_ switches: MeetingSwitches) -> Date { self.switches = switches; return Date() }
    func save(_ device: SharedDevice) { own[device.id] = device }
    func remove(deviceID: UUID) { own[deviceID] = nil }
}
#endif

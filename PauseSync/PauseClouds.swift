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
/// that answers at once, and an iPad that never does.
actor DemoPauseCloud: PauseCloud {
    private var pause: SharedPause?
    private var own: [UUID: SharedDevice] = [:]
    private var answering: SharedDevice
    private let silent: SharedDevice

    init() {
        let now = Date(), end = now.addingTimeInterval(6 * 86400)
        #if os(macOS)
        let kind = DeviceKind.iPhone
        #else
        let kind = DeviceKind.mac
        #endif
        answering = SharedDevice(id: UUID(), kind: kind, hasWatch: kind == .iPhone, confirmed: nil, alarmsUntil: end, seenAt: now)
        silent = SharedDevice(id: UUID(), kind: .iPad, confirmed: nil, alarmsUntil: end, seenAt: now)
    }

    func account() -> String { "demo" }
    func prepare() {}
    func fetch() -> (pause: SharedPause?, devices: [SharedDevice]) { (pause, [answering, silent] + own.values) }
    func save(_ pause: SharedPause) -> Date {
        // Past the minute a device has to answer, so tests needn't wait.
        let made = Date().addingTimeInterval(-PauseOverview.grace)
        self.pause = pause.received(at: made)
        answering = SharedDevice(
            id: answering.id, kind: answering.kind, hasWatch: answering.hasWatch, confirmed: self.pause,
            alarmsUntil: answering.alarmsUntil, seenAt: Date())
        return made
    }
    func save(_ device: SharedDevice) { own[device.id] = device }
    func remove(deviceID: UUID) { own[deviceID] = nil }
}
#endif

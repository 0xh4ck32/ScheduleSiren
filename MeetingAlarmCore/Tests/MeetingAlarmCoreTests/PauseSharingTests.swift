import Foundation
import Testing
@testable import MeetingAlarmCore

/// iCloud, held in memory. Several devices can share one.
final class FakePauseCloud: @unchecked Sendable {
    var pause: SharedPause?
    var devices: [UUID: SharedDevice] = [:]
    var switches = MeetingSwitches()
    var saves = 0
    /// Far ahead, so times stay as the devices set them.
    var now = Date(timeIntervalSinceReferenceDate: 900_000_000)

    /// One device's connection to it.
    final class Connection: PauseCloud, @unchecked Sendable {
        let cloud: FakePauseCloud
        var accountID = "a"
        var problem: PauseCloudError?
        var saveProblem: PauseCloudError?
        var seen: UUID?
        var seenSwitches = MeetingSwitches()
        var beforeSavingSwitches: (@MainActor () -> Void)?
        var prepared = 0
        var beforeFetch: (@MainActor () -> Void)?
        var beforeSave: (@MainActor () -> Void)?

        init(_ cloud: FakePauseCloud) { self.cloud = cloud }

        private func contact() throws { if let problem { throw problem } }
        func account() async throws -> String {
            if problem == .noAccount { throw PauseCloudError.noAccount }
            return accountID
        }
        func prepare() async throws { try contact(); prepared += 1 }
        func fetch() async throws -> (pause: SharedPause?, devices: [SharedDevice], switches: MeetingSwitches) {
            try contact()
            let hook = beforeFetch
            beforeFetch = nil
            await hook?()
            seen = cloud.pause?.id
            seenSwitches = cloud.switches
            return (cloud.pause, cloud.devices.values.sorted { $0.id.uuidString < $1.id.uuidString }, cloud.switches)
        }
        func save(_ pause: SharedPause) async throws -> Date {
            try contact()
            if let saveProblem { throw saveProblem }
            let hook = beforeSave
            beforeSave = nil
            await hook?()
            guard cloud.pause?.id == seen else { throw PauseCloudError.conflict }
            cloud.pause = pause.received(at: cloud.now)
            seen = pause.id
            cloud.saves += 1
            return cloud.now
        }
        func save(_ device: SharedDevice) async throws { try contact(); cloud.devices[device.id] = device; cloud.saves += 1 }
        func save(_ switches: MeetingSwitches) async throws -> Date {
            try contact()
            let hook = beforeSavingSwitches
            beforeSavingSwitches = nil
            await hook?()
            guard cloud.switches == seenSwitches else { throw PauseCloudError.conflict }
            cloud.switches = switches.received(at: cloud.now)
            seenSwitches = cloud.switches
            cloud.saves += 1
            return cloud.now
        }
        func remove(deviceID: UUID) async throws { try contact(); cloud.devices[deviceID] = nil }
    }
}

/// An app with a pause and a calendar check, as both real ones have.
@MainActor
private final class TestDevice {
    let link: FakePauseCloud.Connection
    var sharing: PauseSharing!
    var isOn = true, isReady = true, isListed = true, checkWorks = true
    var pause: SharedPause?
    var saved: Data?
    var checks = 0, redraws = 0
    var isVisible = false
    var now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let kind: DeviceKind

    init(_ cloud: FakePauseCloud, _ kind: DeviceKind) {
        link = .init(cloud)
        self.kind = kind
        start()
    }

    func start() {
        var app = PauseSharing.App(
            kind: kind, isOn: { self.isOn }, setOn: { self.isOn = $0 }, load: { self.saved }, save: { self.saved = $0 },
            apply: { self.pause = $0 }, check: { await self.check() })
        app.isReady = { self.isReady }
        app.isListed = { self.isListed }
        app.isVisible = { self.isVisible }
        app.changed = { self.redraws += 1 }
        sharing = PauseSharing(cloud: link, app: app, pace: (.milliseconds(10), .milliseconds(10)), clock: { self.now })
    }

    func check() async {
        let shared = sharing.state.current
        checks += 1
        await Task.yield()
        if checkWorks { sharing.checked(with: shared) }
        // Both apps do this after a check, also while a change is applied.
        await sharing.sync()
    }

    func set(paused: Bool, until: Date? = nil) async {
        sharing.change(isPaused: paused, until: until)
        pause = sharing.state.current
        await check()
    }

    func sign(_ kind: DeviceKind, after seconds: TimeInterval = 120) -> PauseOverview.Sign? {
        sharing.overview(now: now.addingTimeInterval(seconds)).devices.first { $0.kind == kind }?.sign
    }
}

@MainActor
struct PauseSharingTests {
    let cloud = FakePauseCloud()
    private let phone: TestDevice, mac: TestDevice

    init() async {
        phone = TestDevice(cloud, .iPhone)
        mac = TestDevice(cloud, .mac)
        await phone.check()
        await mac.check()
    }

    @Test func thePhoneSharesItsAlarmsAndTheMacNothing() async {
        let start = phone.now.addingTimeInterval(3600)
        let line = AgendaLine(
            id: "1", title: "Team sync", startDate: start, decision: .eligible, plannedAlarmDate: start, isFallbackToStart: false,
            isVerified: true, verifiedAlarmDates: [start])
        phone.sharing.found([line])
        await phone.check()
        await mac.sharing.sync()
        let shared = mac.sharing.state.others.first { $0.kind == .iPhone }?.alarms
        #expect(shared?.codes == [MeetingCode.code(title: "Team sync", start: start)])
        #expect(phone.sharing.state.others.first { $0.kind == .mac }?.alarms == nil)
        // The same again needs no further save; a lost alarm does.
        let saves = cloud.saves
        phone.sharing.found([line])
        await phone.check()
        #expect(cloud.saves == saves)
        phone.sharing.found([])
        await phone.check()
        await mac.sharing.sync()
        #expect(mac.sharing.state.others.first { $0.kind == .iPhone }?.alarms?.codes == [])
    }

    @Test func nothingIsRecordedWhileSharingIsOff() {
        phone.sharing.turn(on: false)
        phone.sharing.found([])
        #expect(phone.sharing.state.alarms == nil)
    }

    /// Saved or sent by a version that didn't know about alarms.
    @Test func olderDataStillDecodes() throws {
        let device = SharedDevice(id: UUID(), kind: .iPhone, confirmed: nil, alarmsUntil: phone.now, seenAt: phone.now)
        let data = try JSONEncoder().encode(device)
        #expect(!String(decoding: data, as: UTF8.self).contains("alarms\""))
        #expect(try JSONDecoder().decode(SharedDevice.self, from: data) == device)
        let state = PauseSharingState()
        let saved = try JSONEncoder().encode(state)
        #expect(!String(decoding: saved, as: UTF8.self).contains("alarmRecord"))
        #expect(try JSONDecoder().decode(PauseSharingState.self, from: saved) == state)
    }

    @Test func aPauseReachesTheOtherDeviceAndIsConfirmed() async {
        await phone.set(paused: true)
        #expect(phone.sign(.mac, after: 5) == .waiting && phone.sign(.mac) == .mayRing)
        await mac.sharing.sync()
        #expect(mac.pause?.isPaused == true && mac.sign(.mac) == .paused)
        await phone.sharing.sync()
        #expect(phone.sign(.mac) == .paused && phone.sign(.iPhone) == .paused)
        phone.now += 60; mac.now += 60
        await mac.set(paused: false)
        await phone.sharing.sync()
        #expect(phone.pause?.isPaused == false && phone.sharing.overview(now: phone.now).stuckTitle == nil)
    }

    /// On screen, the app asks again until every device has answered, and
    /// draws the icons again although nothing arrived.
    @Test func theOpenAppAsksAgainForMissingAnswers() async {
        phone.isVisible = true
        await phone.set(paused: true)
        let redraws = phone.redraws
        for _ in 0..<200 where phone.redraws < redraws + 3 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(phone.redraws >= redraws + 3)
        await mac.sharing.sync()
        for _ in 0..<200 where phone.sign(.mac) != .paused { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(phone.sign(.mac) == .paused)
        try? await Task.sleep(for: .milliseconds(100))
        let settled = phone.redraws
        try? await Task.sleep(for: .milliseconds(100))
        #expect(phone.redraws == settled, "Everyone answered, so it stops")
    }

    /// A phone restored from another one's backup is a device of its own.
    @Test func aRestoredBackupIsAnotherDevice() {
        var state = PauseSharingState(installation: "old")
        let id = state.deviceID
        state.use(installation: nil)
        state.use(installation: "old")
        #expect(state.deviceID == id)
        state.use(installation: "new")
        #expect(state.deviceID != id && state.current == nil)
    }

    @Test func aFailedCheckIsNotConfirmed() async {
        mac.checkWorks = false
        await phone.set(paused: true)
        await mac.sharing.sync()
        await phone.sharing.sync()
        #expect(mac.pause?.isPaused == true && phone.sign(.mac) == .mayRing)
        mac.checkWorks = true
        await mac.check()
        await phone.sharing.sync()
        #expect(phone.sign(.mac) == .paused)
    }

    @Test func offlineChangesWait() async {
        phone.link.problem = .unavailable
        await phone.set(paused: true)
        #expect(phone.pause?.isPaused == true && cloud.pause == nil)
        phone.link.problem = nil
        phone.start()
        await phone.check()
        #expect(cloud.pause?.isPaused == true)
    }

    @Test func fullStorageLeavesTheOthersUnconfirmed() async {
        await phone.sharing.sync()
        phone.link.saveProblem = .unavailable
        await phone.set(paused: true)
        #expect(phone.sign(.mac) == .mayRing && phone.pause?.isPaused == true)
    }

    @Test func twoSavesAtTheSameMoment() async {
        let other = SharedPause(isPaused: true, until: nil, changedAt: phone.now - 60, source: .mac)
        phone.link.beforeSave = { cloud.pause = other }
        await phone.set(paused: false)
        #expect(cloud.pause?.isPaused == false, "The later change wins")
        let newer = SharedPause(isPaused: true, until: nil, changedAt: phone.now + 60, source: .mac)
        phone.link.beforeSave = { cloud.pause = newer }
        await phone.set(paused: false)
        #expect(cloud.pause == newer && phone.pause == newer)
    }

    @Test func aChangeDuringASyncIsSentToo() async {
        phone.link.beforeSave = { phone.sharing.change(isPaused: false, until: nil) }
        await phone.set(paused: true)
        #expect(cloud.pause?.isPaused == false && !phone.sharing.state.isUnsent)
        phone.link.beforeFetch = { Task { await phone.set(paused: true) } }
        await phone.sharing.sync()
        await phone.sharing.sync()
        #expect(cloud.pause?.isPaused == true)
    }

    @Test func withoutAnAccountOnlyThisDevicePauses() async {
        phone.link.problem = .noAccount
        await phone.set(paused: true)
        #expect(phone.sharing.needsAccount && phone.pause?.isPaused == true && cloud.pause == nil)
        phone.link.problem = nil
        await phone.sharing.sync()
        #expect(!phone.sharing.needsAccount && cloud.pause?.isPaused == true)
    }

    @Test func anotherAccountGetsNothingOfTheFirst() async {
        await phone.set(paused: true)
        let second = FakePauseCloud()
        let moved = FakePauseCloud.Connection(second)
        moved.accountID = "b"
        let saved = phone.saved
        let sharing = PauseSharing(cloud: moved, app: .init(
            kind: .iPhone, isOn: { true }, setOn: { _ in }, load: { saved }, save: { _ in }, apply: { _ in }, check: {}))
        await sharing.sync()
        #expect(second.pause == nil && moved.prepared == 1)
    }

    @Test func switchedOffTheDevicePausesAloneAndIsNotListed() async {
        mac.sharing.turn(on: false)
        await mac.sharing.sync()
        #expect(cloud.devices.values.map(\.kind) == [.iPhone] && !mac.sharing.state.mustLeave)
        await phone.set(paused: true)
        await mac.sharing.sync()
        #expect(mac.pause == nil && phone.sharing.overview(now: phone.now).devices.isEmpty)
        await mac.set(paused: false)
        #expect(cloud.pause?.isPaused == true)
        mac.sharing.turn(on: true)
        await mac.sharing.sync()
        #expect(mac.pause?.isPaused == true && cloud.devices.count == 2)
    }

    @Test func leavingWaitsForAConnection() async {
        mac.link.problem = .unavailable
        mac.sharing.turn(on: false)
        await mac.sharing.sync()
        #expect(cloud.devices.count == 2)
        mac.link.problem = nil
        mac.start()
        await mac.sharing.sync()
        #expect(cloud.devices.count == 1)
    }

    @Test func dataDeletedByThePersonIsNotPutBack() async {
        phone.link.problem = .deletedByPerson
        await phone.sharing.sync()
        #expect(!phone.isOn)
        let saves = cloud.saves
        phone.link.problem = nil
        await phone.set(paused: true)
        #expect(cloud.saves == saves)
    }

    @Test func aSilentMacIsNotListed() async {
        mac.isListed = false
        await mac.sharing.sync()
        #expect(cloud.devices.values.map(\.kind) == [.iPhone])
    }

    @Test func nothingHappensBeforeSetup() async {
        let new = TestDevice(FakePauseCloud(), .iPad)
        new.isReady = false
        await new.sharing.sync()
        #expect(new.link.prepared == 0)
    }

    @Test func unchangedDevicesSaveOnlyTwiceADay() async {
        let saves = cloud.saves
        phone.now += 3600
        await phone.check()
        #expect(cloud.saves == saves)
        phone.now += 12 * 3600
        await phone.check()
        #expect(cloud.saves == saves + 1)
    }
}

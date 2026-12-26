import CloudKit
import Foundation
import MeetingAlarmCore
import Testing
@testable import MeetingAlarm

/// The iPhone's build of the connection to iCloud. The Mac's tests check the
/// same file there.
@Suite(.serialized) @MainActor struct PauseCloudTests {
    /// What is stored: encrypted fields only, and back to what it was.
    @Test func recordsKeepNothingReadableAndComeBackWhole() throws {
        let made = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let pause = SharedPause(isPaused: true, until: made + 3600, changedAt: made, source: .watch)
        let device = SharedDevice(id: UUID(), kind: .iPhone, hasWatch: true, confirmed: pause, alarmsUntil: made + 60, seenAt: made)
        let switches = MeetingSwitches([MeetingCode.code(title: "Fictional", start: made): MeetingSwitch(isOn: false, changedAt: made)],
            calendarChange: CalendarChange(changedAt: made, new: [MeetingCode.code(title: "New", start: made)], gone: []))
        let first = try CloudKitPauseCloud.record(for: pause)
        let records = [try CloudKitPauseCloud.record(for: device), try CloudKitPauseCloud.record(for: pause, updating: first), try CloudKitPauseCloud.record(for: switches), CKRecord(recordType: "Later")]
        #expect(records[1] === first)
        #expect(records.allSatisfy { $0.allKeys().allSatisfy { $0 == "contents" } })
        let found = CloudKitPauseCloud.read(records)
        #expect(found.pause == pause && found.devices == [device] && found.switches == switches)
        let broken = CKRecord(recordType: "Device")
        broken.encryptedValues["contents"] = Data("later".utf8)
        #expect(CloudKitPauseCloud.read([broken]).devices.isEmpty)
    }

    @Test func cloudKitErrorsAreUnderstood() {
        let cases: [(CKError.Code, PauseCloudError)] = [
            (.notAuthenticated, .noAccount), (.userDeletedZone, .deletedByPerson), (.serverRecordChanged, .conflict),
            (.unknownItem, .conflict), (.quotaExceeded, .unavailable), (.networkUnavailable, .unavailable),
        ]
        for (code, expected) in cases { #expect(CloudKitPauseCloud.translate(CKError(code)) == expected) }
        #expect(CloudKitPauseCloud.translate(CocoaError(.fileNoSuchFile)) == .unavailable)
    }

    /// What `-MAPauseDevices` shows in the end-to-end tests.
    @Test func theDemoDevicesAnswerAndStaySilent() async throws {
        let cloud = DemoPauseCloud(), own = SharedDevice(id: UUID(), kind: .iPhone, confirmed: nil, alarmsUntil: Date(), seenAt: Date())
        #expect(await cloud.account() == "demo")
        await cloud.prepare()
        try await cloud.save(own)
        let pause = SharedPause(isPaused: true, until: nil, changedAt: Date(), source: .iPhone)
        _ = await cloud.save(pause)
        let answers = await cloud.fetch().devices
        #expect(answers.first { $0.kind == .mac }?.confirmed?.id == pause.id)
        #expect(answers.contains(own) && answers.first { $0.kind == .iPad }?.confirmed == nil)
        await cloud.remove(deviceID: own.id)
        #expect(await cloud.fetch().devices.count == 2)
        #expect(PauseClouds.forThisApp() == nil, "Tests never touch iCloud")
    }
}

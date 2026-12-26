import CloudKit
import MeetingAlarmCore

/// The person's private CloudKit database. It holds the pause, the switches of
/// single meetings, how alarms were answered and one record per device, all in encrypted fields, and
/// nothing readable about meetings (PR-10).
actor CloudKitPauseCloud: PauseCloud {
    private enum RecordType { static let pause = "Pause", device = "Device", meetings = "Meetings" }
    /// JSON, so a later version can add to it without changing the published
    /// record types, which can't be undone.
    private static let field = "contents"
    /// What wakes the other devices. A device's answer wakes nobody.
    private static let subscriptions = ["pause-changes": RecordType.pause, "meeting-changes": RecordType.meetings]
    static func isAboutMeeting(_ push: [AnyHashable: Any]) -> Bool {
        CKNotification(fromRemoteNotificationDictionary: push)?.subscriptionID == "meeting-changes"
    }
    private static let zoneID = CKRecordZone.ID(zoneName: "Pauses")
    private static let pauseID = CKRecord.ID(recordName: "pause", zoneID: zoneID)
    private static let meetingsID = CKRecord.ID(recordName: "meetings", zoneID: zoneID)

    private let container: CKContainer
    private var database: CKDatabase { container.privateCloudDatabase }
    /// As last fetched. Saving it fails if another device was faster.
    private var pauseRecord: CKRecord?
    private var meetingsRecord: CKRecord?

    /// CloudKit ends an app that lacks the entitlement for `identifier`.
    init(identifier: String) { container = CKContainer(identifier: identifier) }

    func account() async throws -> String {
        try await translated {
            switch try await self.container.accountStatus() {
            case .available: try await self.container.userRecordID().recordName
            case .noAccount, .restricted: throw PauseCloudError.noAccount
            default: throw PauseCloudError.unavailable
            }
        }
    }

    func prepare() async throws {
        try await translated {
            let zones = try await self.database.modifyRecordZones(saving: [CKRecordZone(zoneID: Self.zoneID)], deleting: [])
            for result in zones.saveResults.values { _ = try result.get() }
            let subscriptions = Self.subscriptions.map { id, type in
                let subscription = CKDatabaseSubscription(subscriptionID: id)
                subscription.recordType = type
                let info = CKSubscription.NotificationInfo()
                info.shouldSendContentAvailable = true
                subscription.notificationInfo = info
                return subscription
            }
            let saved = try await self.database.modifySubscriptions(saving: subscriptions, deleting: [])
            for result in saved.saveResults.values { _ = try result.get() }
        }
    }

    func fetch() async throws -> (pause: SharedPause?, devices: [SharedDevice], switches: MeetingSwitches) {
        try await translated {
            do {
                return try await self.readZone()
            } catch let error as CKError where error.code == .zoneNotFound {
                // After a reset of the encryption keys, the old records can't
                // be read by anyone any more.
                if error.userInfo[CKErrorUserDidResetEncryptedDataKey] != nil {
                    _ = try await self.database.modifyRecordZones(saving: [], deleting: [Self.zoneID])
                }
                try await self.prepare()
                self.pauseRecord = nil
                self.meetingsRecord = nil
                return (nil, [], MeetingSwitches())
            }
        }
    }

    /// All of it each time: there are only a few records, and reading the
    /// zone needs no index.
    private func readZone() async throws -> (pause: SharedPause?, devices: [SharedDevice], switches: MeetingSwitches) {
        var records: [CKRecord] = [], token: CKServerChangeToken?
        var isMoreComing = true
        while isMoreComing {
            let changes = try await database.configuredWith(configuration: Self.configuration) { [token] in
                try await $0.recordZoneChanges(inZoneWith: Self.zoneID, since: token)
            }
            for result in changes.modificationResultsByID.values { records.append(try result.get().record) }
            token = changes.changeToken
            isMoreComing = changes.moreComing
        }
        pauseRecord = records.first { $0.recordType == RecordType.pause }
        meetingsRecord = records.first { $0.recordType == RecordType.meetings }
        return Self.read(records)
    }

    func save(_ pause: SharedPause) async throws -> Date {
        try await translated {
            let saved = try await self.save(try Self.record(for: pause, updating: self.pauseRecord), policy: .ifServerRecordUnchanged)
            self.pauseRecord = saved
            return saved.modificationDate ?? Date()
        }
    }

    func save(_ switches: MeetingSwitches) async throws -> Date {
        try await translated {
            let saved = try await self.save(try Self.record(for: switches, updating: self.meetingsRecord), policy: .ifServerRecordUnchanged)
            self.meetingsRecord = saved
            return saved.modificationDate ?? Date()
        }
    }

    func save(_ device: SharedDevice) async throws {
        try await translated {
            // Only this device writes its record, so there is no conflict.
            _ = try await self.save(try Self.record(for: device), policy: .changedKeys)
        }
    }

    func remove(deviceID: UUID) async throws {
        try await translated {
            let id = Self.recordID(deviceID)
            do {
                let result = try await self.database.modifyRecords(saving: [], deleting: [id])
                try result.deleteResults[id]?.get()
            } catch let error as CKError where [.unknownItem, .zoneNotFound, .userDeletedZone].contains(error.code) {
                // Gone already.
            }
        }
    }

    // MARK: Records

    static func record(for pause: SharedPause, updating existing: CKRecord? = nil) throws -> CKRecord {
        let record = existing ?? CKRecord(recordType: RecordType.pause, recordID: pauseID)
        record.encryptedValues[field] = try JSONEncoder().encode(pause)
        return record
    }

    static func record(for switches: MeetingSwitches, updating existing: CKRecord? = nil) throws -> CKRecord {
        let record = existing ?? CKRecord(recordType: RecordType.meetings, recordID: meetingsID)
        record.encryptedValues[field] = try JSONEncoder().encode(switches)
        return record
    }

    static func record(for device: SharedDevice) throws -> CKRecord {
        let record = CKRecord(recordType: RecordType.device, recordID: recordID(device.id))
        record.encryptedValues[field] = try JSONEncoder().encode(device)
        return record
    }

    /// Leaves out what a later version of the app may have added.
    static func read(_ records: [CKRecord]) -> (pause: SharedPause?, devices: [SharedDevice], switches: MeetingSwitches) {
        var pause: SharedPause?, devices: [SharedDevice] = [], switches = MeetingSwitches()
        for record in records {
            switch record.recordType {
            case RecordType.pause: pause = decode(SharedPause.self, from: record)?.received(at: record.modificationDate ?? Date())
            case RecordType.device: if let device = decode(SharedDevice.self, from: record) { devices.append(device) }
            case RecordType.meetings:
                switches = decode(MeetingSwitches.self, from: record)?.received(at: record.modificationDate ?? Date()) ?? switches
            default: break
            }
        }
        return (pause, devices, switches)
    }

    private static func recordID(_ device: UUID) -> CKRecord.ID { CKRecord.ID(recordName: "device-\(device.uuidString)", zoneID: zoneID) }

    private static func decode<T: Decodable>(_ type: T.Type, from record: CKRecord) -> T? {
        (record.encryptedValues[field] as Data?).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    /// A push gives the app about 30 seconds.
    private static var configuration: CKOperation.Configuration {
        let configuration = CKOperation.Configuration()
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        configuration.qualityOfService = .userInitiated
        return configuration
    }

    private func save(_ record: CKRecord, policy: CKModifyRecordsOperation.RecordSavePolicy) async throws -> CKRecord {
        let result = try await database.configuredWith(configuration: Self.configuration) {
            try await $0.modifyRecords(saving: [record], deleting: [], savePolicy: policy)
        }
        guard let saved = result.saveResults[record.recordID] else { throw PauseCloudError.unavailable }
        return try saved.get()
    }

    private func translated<T: Sendable>(_ work: () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as PauseCloudError {
            throw error
        } catch {
            AlarmLog.app.error("pause sharing: CloudKit \((error as NSError).domain, privacy: .public) \((error as NSError).code, privacy: .public)")
            throw Self.translate(error)
        }
    }

    static func translate(_ error: any Error) -> PauseCloudError {
        switch (error as? CKError)?.code {
        case .notAuthenticated: .noAccount
        case .userDeletedZone: .deletedByPerson
        // The record was changed, or removed, since the last fetch.
        case .serverRecordChanged, .unknownItem: .conflict
        default: .unavailable
        }
    }
}

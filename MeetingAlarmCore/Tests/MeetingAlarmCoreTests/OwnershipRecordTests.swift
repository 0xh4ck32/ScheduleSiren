import Foundation
import Testing
@testable import MeetingAlarmCore

// MARK: - Slice: ownership records 1-to-many (G0, widget-design §15.2.4)

// A grouped alarm maps ONE alarm → MANY occurrences (§15.2.4): the
// OwnershipRecord's occurrenceID becomes occurrenceIDs. alarmID stays the
// diff key. Legacy device data (single-occurrence records) must decode as
// one-element arrays so ownership continuity survives the upgrade
// implicitly on first save (§15.2.9).

@Test func multiMemberOwnershipRecordRoundTripsThroughJSON() {
    let records = [
        OwnershipRecord(alarmID: "alarm-1", occurrenceIDs: ["occ-a", "occ-b"], alarmDate: fixtureDate(2026, 12, 18, 14)),
        OwnershipRecord(alarmID: "alarm-2", occurrenceIDs: ["occ-c"], alarmDate: fixtureDate(2026, 12, 19, 9)),
    ]

    let data = try! JSONEncoder().encode(records)
    let decoded = try! JSONDecoder().decode([OwnershipRecord].self, from: data)

    #expect(decoded == records)
    #expect(decoded.first?.occurrenceIDs == ["occ-a", "occ-b"])
}

@Test func legacySingleOccurrenceRecordsDecodeAsOneElementArrays() {
    // Device-data migration (§15.2.4/§15.2.9): records written by older
    // builds carry "occurrenceID" (singular). They must decode — the
    // alarmID stays the diff key — with realistic pipe-containing
    // occurrence IDs (CalendarService composes "eventID|occurrenceKey").
    let date = fixtureDate(2026, 12, 18, 14)
    let legacyJSON = """
    [{"alarmID": "alarm-legacy", "occurrenceID": "occ-a|1800000000", "alarmDate": \(date.timeIntervalSinceReferenceDate)}]
    """

    let decoded = try! JSONDecoder().decode([OwnershipRecord].self, from: Data(legacyJSON.utf8))

    #expect(decoded.count == 1)
    #expect(decoded.first?.alarmID == "alarm-legacy")
    #expect(decoded.first?.occurrenceIDs == ["occ-a|1800000000"])
    #expect(decoded.first?.alarmDate == date)
}

@Test func reEncodedLegacyRecordsUseTheNewShape() {
    // After the implicit migration, saves must use the new field name —
    // the legacy key is decode-only.
    let legacyJSON = """
    [{"alarmID": "alarm-legacy", "occurrenceID": "occ-a", "alarmDate": \(fixtureDate(2026, 12, 18, 14).timeIntervalSinceReferenceDate)}]
    """
    let decoded = try! JSONDecoder().decode([OwnershipRecord].self, from: Data(legacyJSON.utf8))
    let reEncoded = try! JSONEncoder().encode(decoded)
    let json = String(data: reEncoded, encoding: .utf8)!

    #expect(json.contains("\"occurrenceIDs\""))
    #expect(!json.contains("\"occurrenceID\":"))
}

@Test func recordWithoutEitherOccurrenceFieldFailsToDecode() {
    // Contract honesty: a record missing BOTH occurrence fields is
    // corrupt, not silently empty (a failed read must never look like
    // "no alarms", FR-09).
    let corruptJSON = #" [{"alarmID": "alarm-x", "alarmDate": 0}] "#
    do {
        _ = try JSONDecoder().decode([OwnershipRecord].self, from: Data(corruptJSON.utf8))
        Issue.record("A record missing both occurrence fields must fail to decode")
    } catch {
        // Expected: corrupt records are rejected.
    }
}
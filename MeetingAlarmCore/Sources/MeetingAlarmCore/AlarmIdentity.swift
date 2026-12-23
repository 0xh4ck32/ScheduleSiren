import Foundation
import CryptoKit

/// Deterministic alarm identity (FR-12 restart safety).
///
/// Alarm identities are derived from the occurrence identity and the
/// scheduled moment, so re-planning after a crash, an interrupted refresh,
/// or a device restart yields the SAME idempotency key: re-scheduling the
/// same desired alarm cannot create a duplicate even if ownership
/// bookkeeping was lost mid-flight.
///
/// Derivation: SHA-256 over a versioned namespace string, first 16 bytes,
/// stamped as an RFC 9562 version-8 (custom) UUID with the RFC 4122
/// variant. Deterministic across launches and devices; not a random UUID.
public enum AlarmIdentity {
    private static let namespace = "com.meetingalarm.alarm-identity/v1|"
    /// §15.2.2: NEW namespace for GROUPED alarms. The v1 namespace above
    /// stays untouched for single meetings (§15.2.3 — device ownership
    /// continuity; fingerprinting singletons would mass-re-arm every
    /// existing alarm on upgrade for no benefit the directive requires).
    private static let groupNamespace = "com.meetingalarm.alarm-identity/v2|group|"

    public static func alarmID(occurrenceID: String, alarmDate: Date) -> UUID {
        let payload = namespace + occurrenceID + "|" + String(alarmDate.timeIntervalSince1970)
        return versionedUUID(SHA256.hash(data: Data(payload.utf8)))
    }

    /// Deterministic identity for a GROUP alarm (§15.2.2). Payload:
    /// group namespace + sorted member IDs + fire date + fingerprint of
    /// the presented title.
    ///
    /// Why the title fingerprint: a rename or the privacy toggle switching
    /// to the generic label changes the presented content → new identity
    /// → the group alarm re-arms showing CURRENT names (§15.3) instead of
    /// firing with stale names. Membership/date changes work the same
    /// way. Idempotency is preserved: same content → same UUID.
    ///
    /// Why length-prefixed member IDs: occurrence IDs are composed as
    /// "eventID|occurrenceKey" (CalendarService.normalize) and CAN
    /// contain "|", so a naive separator-join would let different
    /// memberships hash identically. The fingerprint goes last (it may
    /// contain arbitrary characters; everything before it is
    /// unambiguously delimited).
    public static func groupAlarmID(memberIDs: [String], alarmDate: Date, titleFingerprint: String) -> UUID {
        var payload = groupNamespace
        for id in memberIDs.sorted() {
            payload += "\(id.utf8.count):\(id)"
        }
        payload += "|" + String(alarmDate.timeIntervalSince1970) + "|" + titleFingerprint
        return versionedUUID(SHA256.hash(data: Data(payload.utf8)))
    }

    /// Identity of an alarm with user-chosen snooze, sound or join button.
    /// AlarmKit fixes those at schedule time, so a changed choice must give
    /// a new identity for the replacement path to pick it up.
    static func alarmID(base: UUID, presentation: AlarmPresentationSpec) -> UUID {
        let payload = "com.meetingalarm.alarm-identity/v3|" + base.uuidString + "|" + presentation.fingerprint
        return versionedUUID(SHA256.hash(data: Data(payload.utf8)))
    }

    /// First 16 digest bytes stamped as an RFC 9562 version-8 (custom)
    /// UUID with the RFC 4122 variant — the shared derivation tail of
    /// both the v1 and v2 identity functions. Deterministic across
    /// launches and devices; not a random UUID.
    private static func versionedUUID<D: Sequence>(_ digest: D) -> UUID where D.Element == UInt8 {
        var bytes = Array(digest.prefix(16))
        // Version 8 (custom derivation), RFC 9562 §5.8.
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        // RFC 4122/9562 variant (clock-seq MSBs = 10x).
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return bytes.withUnsafeBufferPointer { buf in
            UUID(uuid: (
                buf[0], buf[1], buf[2], buf[3], buf[4], buf[5], buf[6], buf[7],
                buf[8], buf[9], buf[10], buf[11], buf[12], buf[13], buf[14], buf[15]
            ))
        }
    }
}
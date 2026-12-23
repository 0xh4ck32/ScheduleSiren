import Foundation

/// Configuration shared by the app and its widget extensions (single source
/// of truth — must match the App Groups entitlement in both targets).
public enum MeetingAlarmShared {
    /// App Group identifier. NOTE: App Group IDs are globally unique across
    /// the Apple Developer Program — `group.com.meetingalarm.shared` was
    /// found taken by another team during device provisioning (2026-12-18),
    /// so this is the project-specific variant.
    #if os(macOS)
    /// On the Mac a group named after the team needs no registration.
    public static let appGroupID = "QRXQF4FX63.com.0xh4ck32.schedulesiren"
    #else
    public static let appGroupID = "group.com.0xh4ck32.schedulesiren"
    #endif
}
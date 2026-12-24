import os

/// Local-only structured logging (os.Logger).
///
/// SANITIZATION RULE (PR-05, enforced in review): log lines carry COUNTS,
/// opaque identifiers (alarm UUIDs, occurrence keys), durations, and
/// statuses — never meeting titles, attendee names, locations, or any
/// user calendar content. Logs never leave the device. What the
/// app may send is in `FieldReports`, separate from these (PR-09). Capture workflows live in
/// docs/TESTING.md (simulator: `simctl spawn ... log stream`; device:
/// Console/Xcode or `log collect`).
public enum AlarmLog {
    /// Reconciliation pipeline phases, actions, outcomes (core actor).
    public static let reconcile = Logger(subsystem: "com.0xh4ck32.schedulesiren", category: "reconcile")
    /// EventKit reads: counts, skips, authorization results.
    public static let eventkit = Logger(subsystem: "com.0xh4ck32.schedulesiren", category: "eventkit")
    /// AlarmKit operations: schedule/cancel/observe, capacity observations.
    public static let alarmkit = Logger(subsystem: "com.0xh4ck32.schedulesiren", category: "alarmkit")
    /// BGTaskScheduler lifecycle: registration, task start/completion,
    /// submit failures.
    public static let bg = Logger(subsystem: "com.0xh4ck32.schedulesiren", category: "bg")
    /// App-shell events: permissions, user actions, settings changes,
    /// observer detections.
    public static let app = Logger(subsystem: "com.0xh4ck32.schedulesiren", category: "app")
}
import Foundation
import MeetingAlarmCore

/// User settings. App-local (not shared): the widget learns presentation
/// from the snapshot itself (titles already suppressed there when off).
/// The Phase 4 Settings screen writes these; reconcile reads them.
final class SettingsStore {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Every key below, for the UI-test reset.
    static let allKeys = [
        "leadMinutes", "extraLeadMinutes", "usesEventAlerts", "calendarLeadMinutes", "snoozeMinutes", "soundID", "volume",
        "prefersJoinButton", "excludedKeywords", "includesTentative", "includesFreeEvents", "includesDeclined", "includesAllDay", "allDayMinute", "requiresOtherAttendees", "workingHours",
        "snapshotShowsTitles", "alarmsPaused", "pausedUntil", "selectedCalendarIDs", "onboardingCompleted",
        "lastWarning", "declinedWarnings", "offersWidgetTip", "sendsProblemReports", "problemReportsSince",
        "sharesPauses", "pauseSharing", "ringsOnThisDevice",
    ].map { "settings.\($0).v1" }

    /// The answer to "Send problem reports?" (PR-09), separate on each device.
    /// nil = not answered yet, so nothing is collected or sent. Builds up to 41
    /// sent reports without asking; only a choice made there counts here.
    var problemReportChoice: Bool? { defaults.object(forKey: "settings.sendsProblemReports.v1") as? Bool }

    var sendsProblemReports: Bool {
        get { problemReportChoice ?? false }
        set {
            defaults.set(newValue, forKey: "settings.sendsProblemReports.v1")
            defaults.set(newValue ? Date() : nil, forKey: "settings.problemReportsSince.v1")
        }
    }

    /// Nothing from before the person agreed is sent. nil = agreed in a build
    /// that didn't note when.
    var problemReportsSince: Date? { defaults.object(forKey: "settings.problemReportsSince.v1") as? Date }

    /// Off leaves the ringing to the person's other devices. The Mac has a
    /// switch of its own (`alertsOnMac`).
    var ringsOnThisDevice: Bool {
        get { defaults.object(forKey: "settings.ringsOnThisDevice.v1") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "settings.ringsOnThisDevice.v1") }
    }

    /// FR-03 advance notice in minutes (UI validates against LeadTime's
    /// range per FR-19 before writing).
    var leadMinutes: Int {
        get { defaults.object(forKey: "settings.leadMinutes.v1") as? Int ?? 0 }
        set { defaults.set(newValue, forKey: "settings.leadMinutes.v1") }
    }

    /// Further alarms for each meeting, besides `leadMinutes`.
    var extraLeadMinutes: [Int] {
        get { defaults.array(forKey: "settings.extraLeadMinutes.v1") as? [Int] ?? [] }
        set { defaults.set(newValue, forKey: "settings.extraLeadMinutes.v1") }
    }

    /// Use the alert times set on each event, when it has any.
    var usesEventAlerts: Bool {
        get { defaults.bool(forKey: "settings.usesEventAlerts.v1") }
        set { defaults.set(newValue, forKey: "settings.usesEventAlerts.v1") }
    }

    /// FR-02 lead time by calendar identifier, replacing the defaults.
    var calendarLeadMinutes: [String: Int] {
        get { defaults.dictionary(forKey: "settings.calendarLeadMinutes.v1") as? [String: Int] ?? [:] }
        set { defaults.set(newValue, forKey: "settings.calendarLeadMinutes.v1") }
    }

    static let snoozeChoices = [1, 2, 3, 5, 10, 15]

    var snoozeMinutes: Int {
        get {
            let saved = defaults.object(forKey: "settings.snoozeMinutes.v1") as? Int ?? 5
            return Self.snoozeChoices.contains(saved) ? saved : 5
        }
        set { defaults.set(newValue, forKey: "settings.snoozeMinutes.v1") }
    }

    /// New installs start with a bundled sound, because the volume can't
    /// change the system's. Whoever set up the app before volumes existed and
    /// never chose a sound keeps the system's.
    var sound: AlarmSound {
        get {
            defaults.string(forKey: "settings.soundID.v1").flatMap(AlarmSound.init)
                ?? (onboardingCompleted ? .standard : .chime)
        }
        set { defaults.set(newValue.rawValue, forKey: "settings.soundID.v1") }
    }

    /// Each device keeps its own.
    var volume: AlarmVolume {
        get { defaults.string(forKey: "settings.volume.v1").flatMap(AlarmVolume.init) ?? .medium }
        set { defaults.set(newValue.rawValue, forKey: "settings.volume.v1") }
    }

    /// Show Join instead of Snooze on alarms for meetings with a link.
    var prefersJoinButton: Bool {
        get { defaults.bool(forKey: "settings.prefersJoinButton.v1") }
        set { defaults.set(newValue, forKey: "settings.prefersJoinButton.v1") }
    }

    var requiresOtherAttendees: Bool {
        get { defaults.bool(forKey: "settings.requiresOtherAttendees.v1") }
        set { defaults.set(newValue, forKey: "settings.requiresOtherAttendees.v1") }
    }

    /// Events marked Free stay silent unless the user turns this on (owner
    /// decision 2026-12-19).
    var includesFreeEvents: Bool {
        get { defaults.bool(forKey: "settings.includesFreeEvents.v1") }
        set { defaults.set(newValue, forKey: "settings.includesFreeEvents.v1") }
    }

    /// Off unless the user turns it on, like the next one.
    var includesDeclined: Bool {
        get { defaults.bool(forKey: "settings.includesDeclined.v1") }
        set { defaults.set(newValue, forKey: "settings.includesDeclined.v1") }
    }

    var includesAllDay: Bool {
        get { defaults.bool(forKey: "settings.includesAllDay.v1") }
        set { defaults.set(newValue, forKey: "settings.includesAllDay.v1") }
    }

    /// When all-day events ring, in minutes from midnight: 9:00 at first.
    var allDayMinute: Int {
        get { defaults.object(forKey: "settings.allDayMinute.v1") as? Int ?? 9 * 60 }
        set { defaults.set(newValue, forKey: "settings.allDayMinute.v1") }
    }

    /// nil = alarms at any time, on any day.
    var workingHours: WorkingHours? {
        get {
            defaults.data(forKey: "settings.workingHours.v1")
                .flatMap { try? JSONDecoder().decode(WorkingHours.self, from: $0) }
        }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "settings.workingHours.v1") }
    }

    /// Timed pause. `alarmsPaused` is the pause without an end.
    var pausedUntil: Date? {
        get { defaults.object(forKey: "settings.pausedUntil.v1") as? Date }
        set { defaults.set(newValue, forKey: "settings.pausedUntil.v1") }
    }

    /// A pause goes to the person's other devices, and theirs comes here.
    var sharesPauses: Bool {
        get { defaults.object(forKey: "settings.sharesPauses.v1") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "settings.sharesPauses.v1") }
    }

    /// `PauseSharingState`, encoded.
    var pauseSharing: Data? {
        get { defaults.data(forKey: "settings.pauseSharing.v1") }
        set { defaults.set(newValue, forKey: "settings.pauseSharing.v1") }
    }

    /// Nothing is scheduled until the user has finished setup (PRD §3.1).
    var onboardingCompleted: Bool {
        get { defaults.bool(forKey: "settings.onboardingCompleted.v1") }
        set { defaults.set(newValue, forKey: "settings.onboardingCompleted.v1") }
    }

    /// The problem the user was last told about.
    var lastWarning: String? {
        get { defaults.string(forKey: "settings.lastWarning.v1") }
        set { defaults.set(newValue, forKey: "settings.lastWarning.v1") }
    }

    /// The user answered "Not now" to notifications about problems.
    var declinedWarnings: Bool {
        get { defaults.bool(forKey: "settings.declinedWarnings.v1") }
        set { defaults.set(newValue, forKey: "settings.declinedWarnings.v1") }
    }

    /// Setup was just finished and the tip about widgets not read yet.
    var offersWidgetTip: Bool {
        get { defaults.bool(forKey: "settings.offersWidgetTip.v1") }
        set { defaults.set(newValue, forKey: "settings.offersWidgetTip.v1") }
    }

    /// FR-04 user-configured title exclusions.
    var excludedKeywords: [String] {
        get { defaults.stringArray(forKey: "settings.excludedKeywords.v1") ?? [] }
        set { defaults.set(newValue, forKey: "settings.excludedKeywords.v1") }
    }

    /// Tentative/unanswered invitations ring unless the user turns this off
    /// (owner decision 2026-12-18).
    var includesTentativeAndUnanswered: Bool {
        get { defaults.object(forKey: "settings.includesTentative.v1") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "settings.includesTentative.v1") }
    }

    /// FR-17 / PR-04 generic-label mode for snapshots/widgets.
    var snapshotShowsTitles: Bool {
        get { defaults.object(forKey: "settings.snapshotShowsTitles.v1") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "settings.snapshotShowsTitles.v1") }
    }

    /// §6.3.6 explicit pause: reconcile cancels all owned alarms and
    /// stops requesting background refreshes while true.
    var alarmsPaused: Bool {
        get { defaults.bool(forKey: "settings.alarmsPaused.v1") }
        set { defaults.set(newValue, forKey: "settings.alarmsPaused.v1") }
    }

    /// PRD §5 calendar selection: nil = all calendars; otherwise the read
    /// is restricted to these calendar identifiers.
    var selectedCalendarIDs: [String]? {
        get {
            guard let data = defaults.data(forKey: "settings.selectedCalendarIDs.v1") else { return nil }
            return try? JSONDecoder().decode([String].self, from: data)
        }
        set {
            if let newValue {
                if let data = try? JSONEncoder().encode(newValue) {
                    defaults.set(data, forKey: "settings.selectedCalendarIDs.v1")
                }
            } else {
                defaults.removeObject(forKey: "settings.selectedCalendarIDs.v1")
            }
        }
    }

    /// FR-11 default horizon; revisit after device testing per PRD.
    var horizonDays: Int = 7

    /// Snooze, sound and the second alarm button.
    var alarmOptions: AlarmOptions {
        AlarmOptions(snoozeMinutes: snoozeMinutes, soundID: sound.soundID(at: volume), prefersJoinButton: prefersJoinButton)
    }

    /// Stored values outside the validated range are ignored rather than
    /// crashing a background refresh; with none left, core uses the start.
    func currentConfiguration() -> ReconciliationConfiguration {
        ReconciliationConfiguration(
            leads: LeadPolicy(
                defaults: ([leadMinutes] + extraLeadMinutes).compactMap { try? LeadTime(minutes: $0) },
                usesEventAlerts: usesEventAlerts,
                perCalendar: calendarLeadMinutes.compactMapValues { try? LeadTime(minutes: $0) }),
            eligibility: EligibilityPolicy(
                includesTentativeAndUnanswered: includesTentativeAndUnanswered,
                includesFreeEvents: includesFreeEvents,
                includesDeclined: includesDeclined,
                allDayMinute: includesAllDay ? allDayMinute : nil,
                excludedKeywords: excludedKeywords,
                requiresOtherAttendees: requiresOtherAttendees,
                workingHours: workingHours
            ),
            horizonDays: horizonDays,
            snapshotShowsTitles: snapshotShowsTitles,
            paused: alarmsPaused,
            pausedUntil: pausedUntil,
            calendarIDs: selectedCalendarIDs,
            alarmOptions: alarmOptions
        )
    }
}

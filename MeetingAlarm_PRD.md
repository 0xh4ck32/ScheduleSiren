# Meeting Alarm — Product Requirements Document

**Version:** 1.1  
**Date:** December 18, 2026 (v1.1 adds the Apple Watch and macOS apps and the free pricing decision)  
**Product name:** Meeting Alarm (working title; final name TBD)  
**Platforms:** Native iPhone application (iOS 26 or later), Apple Watch companion app (watchOS 26 or later), and native macOS menu bar app (macOS 26 or later). See section 13.  
**Price:** Free on every platform. No in-app purchases, subscriptions, or advertisements.  
**Audience:** Product owner, designer, and Codex implementation agent

## 1. Product vision

Never miss another meeting because a calendar notification was silent, buried, or forgotten. Automatically turn eligible calendar events into genuine iOS system alarms that sound at the start of each meeting (or at a configurable time beforehand), without requiring users to manually create alarms.

The app is designed for busy professionals with back-to-back meetings. It is not a calendar replacement, an AI assistant, or a cloud scheduling service.

**Core promise:** Real alarms. Complete privacy. No unnecessary complexity.

### Product priorities, in order

1. **Reliability:** Successfully schedule alarms, reconcile calendar changes, prevent duplicates, and make failures visible.
2. **Privacy:** Process calendar and alarm data on-device. Never transmit it to an application-controlled service or third party.
3. **Simplicity:** Minimal setup and automatic operation.
4. **Transparency:** Show what is armed, when the calendar was last checked, and what cannot be guaranteed.
5. **Efficiency:** Minimize battery drain, background execution, unnecessary storage, and refreshes.

## 2. Scope and non-goals

### MVP (first release)

- Native SwiftUI application with Calendar and AlarmKit permissions.
- Automatic alarm scheduling from selected calendars.
- Default alarm at meeting start; configurable advance notice.
- Real system alarms, stop and snooze, per-event alarm overrides.
- Meeting filters, recurrence handling, and event change reconciliation.
- Today/upcoming agenda with verified alarm status and synchronization health.
- Home Screen and Lock Screen widgets; manual refresh action where supported.
- Live Activity/countdown presentation using AlarmKit-compatible widget extension where applicable.
- One-tap opening of validated online meeting links where available.
- No accounts, ads, remote backend, AI, remote analytics, or app-controlled networking, except problem reports (PR-09).
- Physical-device reliability validation and clear documentation of iOS limitations.

### Committed platform expansion (after the iPhone MVP)

- Apple Watch companion app (watchOS 26 or later) and native macOS menu bar app (macOS 26 or later). Requirements are in section 13. Both follow the iPhone app's privacy rules and are free.

### Post-MVP candidates (not needed to prove core reliability)

- Separate meeting-end alarms and multiple advance alarms.
- Advanced rule combinations and priority-specific sounds.
- More widget layouts.
- Additional accessibility/usability and localization improvements.

### Non-goals

- In-app purchases, subscriptions, paid tiers, paywalls, or advertisements on any platform. Every feature is free.
- Creating, editing, deleting, or accepting calendar invitations.
- Provider OAuth, Microsoft Graph / Google Calendar direct integrations, remote webhook services, push notification infrastructure, or proprietary calendar synchronization.
- Reading email, meeting transcripts, or other unrelated personal data.
- Guaranteeing immediate discovery of calendar changes when iOS prevents background execution.
- Cloning an existing calendar or alarm application interface.

## 3. User journeys

### 3.1 First launch

1. Explain the value of genuine alarms and the privacy model.
2. Request EventKit calendar authorization and AlarmKit authorization in context, explaining each before presenting the system prompt.
3. End with one page that previews included/excluded events and alarm times. Alarm time, calendars and sound can be changed there, but nobody has to (owner decision 2027-01-01).
4. Default to alarms at the event start, with optional presets and a custom lead time. Every calendar starts on, and the user turns off the ones that must not ring (owner decision 2026-12-25). Calendars already chosen stay as they are.
5. "Turn on alarms" on that page enables automatic scheduling, reconciles, and leads to Today with the verified results. Nothing comes after it.
6. Later, on Today and one at a time: offer notifications about problems, ask about problem reports, and show how to add a widget. There is no test alarm (owner decision 2026-12-26).
7. Before a system prompt there is one button, "Continue", as Apple's guidelines ask.
8. If a permission is denied, show the affected feature, actionable recovery instructions, and no false success state. Allow the user to explore the app without scheduling.

EventKit requires full-access authorization to read events; there is no separate read-only API permission. Despite that permission scope, the app must never mutate the calendar database.

### 3.2 Everyday use

The user opens the app or views the widget and sees the next meeting, countdown, upcoming alarms, last successful calendar check, and any problems. In the normal case, no manual action is required. Users can disable alarms for a particular meeting, snooze an alarm, open the meeting link, or temporarily pause all meeting alarms.

### 3.3 Meeting changes

When an event moves, is canceled, accepted/declined, or changes its eligibility, the next successful calendar reconciliation updates the corresponding alarms. The app must never represent a stale calendar snapshot as live synchronization.

## 4. Functional requirements

Use the requirement IDs for implementation tasks and acceptance tests. All MVP items are required unless explicitly marked as conditional on technical feasibility.

| ID | Requirement |
|---|---|
| FR-01 | Read calendars and events already available through EventKit on the device. Support iCloud, Outlook/Exchange, Google and other providers only to the extent they are synchronized into the iOS calendar database. |
| FR-02 | Allow explicit calendar selection, with independent enablement and optional per-calendar timing preferences. Handle removed calendars and revoked access. |
| FR-03 | Default to one system alarm at the start of each eligible timed event. Support presets such as 0, 1, 5, 10, 15, 30 and 60 minutes before, plus a validated custom offset. |
| FR-04 | Exclude all-day, canceled, and declined events by default. Ignore free/availability blocks by default when reliable metadata is available; permit user-configured keyword exclusions (e.g., Focus Time, Lunch, PTO). Tentative/unanswered timed invitations are included by default (owner decision, December 18, 2026); users can turn this off in Settings to exclude them when identifiable. Do not assume ambiguous/missing provider metadata means declined. All-day events and declined invitations each have a switch in Settings, off by default (owner decision, January 1, 2027). An all-day event then rings once, on its first day, at one time for all of them (9:00 AM until changed), even if it is marked Free: calendars mark most all-day events Free. Alarm hours do not apply to it, alarm days do. Display filter policy and allow changes. |
| FR-05 | Include recurring events, moved occurrences, canceled occurrences, exceptions, overlapping meetings, and events across time zones and daylight-saving changes. Process individual occurrences, not just recurring series. |
| FR-06 | Schedule genuine one-time system alarms using AlarmKit with user authorization, including when the device is locked, Silent Mode is enabled, or Focus is active. Do not silently substitute ordinary notifications for system alarms. |
| FR-07 | Support the system Stop action and snooze when technically supported. Dismissing a meeting alarm must not modify the calendar or cause the same occurrence to be automatically rearmed. |
| FR-08 | Show meeting title (or a privacy-preserving generic label), event time, alarm time, and status. Provide a per-event override to disable or restore its alarm, change timing, and avoid overwriting that choice during reconciliation. |
| FR-09 | Present a master pause/resume control. Pause cancels app-owned upcoming alarms and stops automatic arming until resumed; verify cleanup and expose partial failures. Never alter Clock alarms or alarms belonging to other apps. |
| FR-10 | Reconcile on launch, foreground activation, EventKit change notification, relevant settings changes, manual sync, and iOS-granted background execution. Request future background refreshes appropriately; do not claim rigid polling intervals. |
| FR-11 | Maintain a rolling seven-day scheduling horizon (configurable internally after device testing). Prioritize nearest alarms if AlarmKit capacity is limited, and visibly report unscheduled events and coverage end time. |
| FR-12 | Compare desired alarms with actual AlarmKit state. Schedule missing alarms, cancel obsolete alarms, and replace changed alarms safely. Handle interrupted refresh, failures, and app/device restart without creating duplicates. Remove alarms that belong to no meeting, except test, ringing and snoozed ones. Read AlarmKit again afterwards, retry what still differs once, and report the rest. |
| FR-13 | If the scheduled time has already passed, do not generate a burst of historical alarms. For a future meeting whose advance warning was missed, arm at meeting start if there is still time; clearly record the fallback. |
| FR-14 | Provide today and upcoming agenda screens with meeting title, time, provider/calendar label, alarm time, state, next meeting countdown, filters, and per-event controls. |
| FR-15 | Report last successful calendar read and last successful alarm reconciliation separately, permission health, verified alarms, coverage end, missing/failed alarms and stale/error state. Never mark an alarm armed based solely on local intent to schedule it. While the app is closed, notify the user (with their permission) of alarms that couldn't be repaired, and when no check has succeeded for 12 hours (not between 10 PM and 8 AM). |
| FR-16 | Provide a compact Home Screen widget for the next meeting, countdown, verified alarm status/coverage, and last sync. A larger layout may show subsequent meetings. Offer a refresh action or deep link that triggers refresh in the app. |
| FR-17 | Provide a Lock Screen widget with the next meeting's time and status; hide sensitive titles by user preference. If countdown presentation is used, implement the required AlarmKit widget extension and test on physical hardware. |
| FR-18 | Provide direct meeting-link access from event details and, where supported, an alarm interaction; use App Intents and/or a deep link into the app as appropriate. Do not auto-join calls. Recognize validated HTTPS links for Teams, Zoom, Google Meet and Webex; other links require explicit safe handling. |
| FR-19 | Provide settings for calendar selection, automatic arming, offsets, exclusions, snooze, available alarm sounds and their volume (Low, Medium, High; quieter copies of the bundled sounds, because AlarmKit has no volume; each device keeps its own), event-title privacy, and widget configuration. Validate ranges and explain system constraints. |
| FR-20 | On permission changes, foreground return, or a calendar becoming unavailable, re-evaluate status. Stop arming inaccessible data, invalidate stale snapshots, and attempt to cancel affected app-owned alarms; explicitly show any unresolved cleanup. |
| FR-21 | Provide an in-app explanation of local processing and an option to reset app preferences and cached meeting data. Reset must attempt cancellation of app-owned alarms before clearing their identities; retain enough state to retry cleanup if cancellation fails. |
| FR-22 | Provide local, opt-in troubleshooting details (counts, timing and sanitized errors). No telemetry upload or automatic sharing. If user chooses to export diagnostics, preview/redact and invoke standard local sharing explicitly. |
| FR-23 | Event details show the start, end and duration, the place, the organizer and invited people with their replies, and the notes. An address opens in Apple Maps or an installed Google Maps or Waze, only after a tap. On the Mac, Google Maps opens in the browser and Waze is not offered: its link shows no address there. A link in the notes that is not a known meeting link is shown in full before it opens (PR-06). These details stay in memory: never in snapshots, logs or problem reports. Added December 25, 2026. |
| FR-24 | The same features, settings and wording on iPhone, iPad, Apple Watch and Mac, unless the platform rules one out or it makes no sense there. Differences kept on purpose: "alert" on the Mac and "alarm" elsewhere, a sidebar and Settings window on the Mac, and the Watch as a companion that asks the iPhone. |
| FR-25 | Each device can be set not to ring, without touching the others. On the iPhone this also silences the Apple Watch, and the app says so. |

### Meeting eligibility and conflicts

The app cannot reliably infer a meeting's semantic type across all providers. Define eligible events using observable EventKit metadata, selected calendar, timing and user rules; never require a video link or attendee list. The user must be able to include ordinary appointments.

For multiple eligible meetings at the same instant, preserve one logical alarm association per occurrence. Test AlarmKit's concurrent-alarm behavior; if the system cannot reliably present all of them, use a verified grouped-alarm strategy with a clear list of affected meetings. Never silently drop a meeting. Handle overlapping times and a user snoozing into another alarm.

## 5. UI and accessibility

Create an original, native Apple-platform interface, optimized for quick glances and one-handed use. Do not copy competitors.

- **Today:** Next meeting/countdown, alarm coverage, concise agenda, per-meeting toggle.
- **Upcoming:** Chronological view of the remaining scheduling horizon and status. Include an explanation for excluded events.
- **Event details:** Event time, calendar, alarm timing/status, override, and safe join action when present.
- **Settings:** Timing, calendar selection, filters, pause, privacy, permissions, widget setup.
- **Sync health:** Last calendar read and verified reconciliation, active coverage, pending issues, refresh action, and concise guidance.
- **Widget:** Show meaningful cached status including age; never imply fresh verification merely because the countdown animates.

Use native semantic colors, Dynamic Type, VoiceOver labels, sufficient contrast, large tap targets, dark/light appearances and accessibility-friendly status indicators that do not rely on color alone. Layout should adapt to compact and expanded window sizes, including foldable/large iPhone displays without requiring a proprietary device-specific API. Use realistic fictional meeting fixtures in previews and tests, not the user's actual schedule.

## 6. Reliability architecture

### 6.1 Stack

| Component | Recommended implementation |
|---|---|
| UI | SwiftUI |
| Calendar adapter | EventKit (EKEventStore), explicit full calendar access; read-only application behavior |
| Alarm adapter | AlarmKit (AlarmManager), authorization, system alarm state and actions |
| Reconciliation | Swift concurrency with a serialized coordinator and pure, testable planning functions |
| Persistence | SwiftData or a minimal local store, with protected storage and no cloud sync |
| Background refresh | BackgroundTasks (BGAppRefreshTask) |
| Widgets / countdown | WidgetKit and ActivityKit as supported |
| Shared widget state | App Groups shared container with versioned, purpose-limited snapshots |
| User actions | App Intents with least required execution context |
| Testing | Swift Testing/XCTest, XCUITest, device smoke/stress tests |

Use the latest stable SDK/toolchain available in the developer's environment; deployment target iOS 26+. Do not use private APIs or unsupported entitlements.

### 6.2 Data flow

Calendar adapter → normalized occurrences → eligibility and timing rules → desired alarm plan → serialized reconciliation → AlarmKit → verified local state → app and widget.

The app is the primary scheduler. A user interaction on a widget should trigger the appropriate supported app intent or open the app and reconcile. A widget timeline refresh may be an additional opportunity for reconciliation only if the proof of concept verifies calendar access, alarm authorization, shared identity, execution time and safe scheduling from the extension. Do not make this a core dependency. If unsupported, widgets remain read-only status views with an explicit refresh entry point.

### 6.3 Reconciliation algorithm

1. Check authorizations and user settings; abort safely if unavailable.
2. Fetch the desired horizon of events from EventKit using a successful, fresh read. Distinguish a genuine empty calendar from a failed read.
3. Normalize individual event occurrences. Do not assume eventIdentifier is permanently stable across provider resyncs. Design robust matching (calendar/source identity, provider identifier where available, occurrence date, recurrence evidence); treat ambiguous matches cautiously. Avoid deduplication by title alone.
4. Compute eligible occurrences and absolute alarm times; apply durable per-occurrence overrides, including dismissed/snoozed state.
5. Read registered AlarmKit alarms. Reconcile against app-owned alarm mappings.
6. Apply idempotent changes with serialized execution and durable bookkeeping. For a changed alarm, avoid losing the earlier schedule unnecessarily on replacement failure, while preventing duplicate delivery. A failed calendar fetch must not wipe valid alarms. Explicit pause or revoked access is a separate cleanup condition.
7. Re-read/observe AlarmKit state to verify results, checkpoint partial outcomes, and update the widget snapshot atomically.
8. Set the appropriate next background refresh request and expose last successful verification plus failures. Recover from OS expiration, cancellation, process crashes, and restart.

Store only the minimum information necessary for alarm ownership, matching, overrides, and widget presentation. Treat meeting titles and URLs as sensitive. Never include them in logs, analytics, crash metadata, or filenames. Maintain stable alarm UUIDs, event occurrence associations, schedule timestamps, state, and a bounded history of dismissed occurrences sufficient to prevent rearming; prune when safe. Protect shared data and prevent stale writes from concurrent app/extension processes.

### 6.4 Platform limitations

- AlarmKit schedules prominent system alerts that can override Silent Mode and Focus. Already-scheduled alarms are expected to persist across app termination and restart; this does not guarantee that new or changed meetings will be discovered while the app is inactive.
- EventKit change notifications can prompt a refetch while the app is executing; they are not a guaranteed wake-up service.
- BackgroundTasks execution time and cadence are determined by iOS. Do not promise a particular refresh interval or continuous calendar monitoring.
- WidgetKit's typical daily refresh budget for frequently viewed widgets is approximately 40–70, with variable timing. A visible widget does not continuously execute; a moving countdown is not a calendar refresh.
- AlarmKit may impose device-dependent resource limits, including maximumLimitReached. Do not hardcode an assumed maximum; prioritize nearest alarms, handle errors, report coverage, and retry as capacity becomes available.
- A calendar provider may also be late syncing its data into iOS. Last checked means the locally available calendar store was read, not that a provider is guaranteed current.
- If a meeting changes five minutes before it starts, and iOS grants no refresh opportunity, the alarm may remain stale or absent. Do not market guaranteed zero missed events.
- Test actual behavior of stop, snooze, overlapping alarms, widget extension countdowns, and meeting-launch actions; do not make unsupported OS behaviors release promises.
- System conditions (device powered off, permissions disabled, alarm sound/volume settings, device-management restrictions, etc.) can affect delivery; surface actionable conditions where detectable.

## 7. Privacy and security requirements

| ID | Requirement |
|---|---|
| PR-01 | No application-controlled backend, accounts, cloud storage, provider OAuth, advertising, tracking, third-party analytics, or AI. Exceptions: problem reports (PR-09) and shared pauses, meeting switches and answers to alarms in the person's own iCloud (PR-10). |
| PR-02 | Core scheduler and widgets initiate no external network requests; no dependencies requiring internet access at runtime. iOS calendar-provider sync and user-initiated opening of meeting links are separate OS/third-party operations, not transmission by the app's synchronization engine. Sharing pauses (PR-10) runs beside the scheduler, which never waits for it on iPhone and iPad and waits at most 2 seconds on the Mac. |
| PR-03 | No calendar mutation of any kind. Treat the full EventKit permission as read-only in application code; isolate the reader interface from calendar-write APIs. |
| PR-04 | Minimize and protect local data, exclude unnecessary sensitive caches from backups, keep app data out of CloudKit/iCloud except shared pauses, meeting switches and answers to alarms (PR-10), and use a generic/private title option for Lock Screen, widgets and alarms. |
| PR-05 | No sensitive content in logs or crash reports; diagnostic export must require an explicit user action. |
| PR-06 | Validate all inputs including offsets, dates, calendar selections, URL schemes/hosts, identifier mappings and serialized state. Do not automatically open arbitrary URLs embedded in an event. Use exact/approved domain matching or deliberately confirm an unfamiliar HTTPS link. |
| PR-07 | Use least-privilege permissions and review entitlements, privacy manifest, App Store privacy disclosures, required permission purpose strings and dependency licenses. |
| PR-08 | Reset/deletion operations and permission revocation must fail safely; avoid orphaned alarms or presenting stale private information. |
| PR-09 | The iPhone, iPad and Mac apps may send crashes, hangs and alarm problems to Sentry, without calendar content and only after the person agrees, on Today, in the Mac's menu or with "Send problem reports" in Settings. A report holds only what a fixed list allows. Widgets and the Watch app send nothing. Added December 24, 2026. |
| PR-10 | While "Share pauses with my devices" is on, the iPhone, iPad and Mac apps keep in the person's private CloudKit database only: the pause (on or off, its end, when and on which kind of device it was changed) and, per device, a random identifier, its kind, whether it has a Watch, the pause it confirmed, how far its alarms reach, when it was last seen and, from an iPhone or iPad, a code for each meeting it has an alarm for (`MeetingCode`, made from the title and start with SHA-256). For each meeting whose alarm the person turned off or on in the last 30 days, they also keep that code, the choice and when it was made. For a day they keep how the person answered an alarm (Stop, Join or Snooze): that code, when the alarm was due, when it was answered and until when it is snoozed, so that the same meeting's alarm goes silent on the other devices too. For a day they also keep the latest calendar change that a check found: when, and the codes of the meetings that are new and gone, so that the other devices check their own calendars at once. All of it in encrypted fields, never a readable title or time. App texts say "Only your devices can read your meetings." Meetings with the same title and start go silent on the other devices only once all of them are off. A meeting's own alarm time stays on its device. A device shows as paused only after it removed its alarms. For 1.1, added December 24, 2026. |

Do not make marketing claims of zero data collection by Apple or external calendar providers; the app itself does not collect or share calendar content. Calendar providers continue their existing iOS-managed sync. No third-party tracking SDKs are permitted.

## 8. Technical proof of concept (implementation gate)

Before expanding UI, build and deploy a minimal native app with approved Calendar and AlarmKit permissions, a basic agenda, and a test widget.

1. Read an actual test calendar and schedule a one-time alarm at an event start.
2. Test with locked screen, Silent Mode, Focus, app suspended, force quit, and reboot; record observed alarm registration and delivery.
3. Schedule a series of near-future test events and measure capacity behavior, duplicate prevention, simultaneous alarms, stop and snooze.
4. Move/cancel/create meetings from another device or a test calendar provider. Measure local calendar propagation separately from app detection/reconciliation.
5. Measure BGAppRefreshTask cadence and actual widget timeline-provider invocation with no widget, a frequently visible widget, a rarely visible widget, and widget manual refresh.
6. Verify whether an extension can read authorized calendar data and safely use AlarmKit with the same alarm ownership, including protected-data conditions. If not, keep scheduling in the main app and use a safe manual-refresh/deep-link path.
7. Test permission denial/revocation and OS background refresh disabled. Document the user-visible degraded state.
8. Run outside the Xcode debugger over at least five representative workdays. Use only fictional/non-sensitive test data and local diagnostics.

Report actual timestamps, percentiles of change-to-reconciliation latency, observed alarm delivery, missed/late and stale alarms, duplicate alarms, failures, and the conditions of each trial. Separate confirmed scheduled alarm delivery from discovery of new meetings. This gate is for evidence and design refinement, not an assertion that production reliability has already been achieved.

## 9. Testing and release acceptance criteria

Follow test-driven development for business logic. Introduce mockable calendar, alarm, clock, persistence, and refresh interfaces; dependency-inject time and time zones. Achieve at least 80% line coverage of application-owned unit-testable code, with particularly rigorous coverage of reconciliation and filtering. Configure repeatable XCUITest flows using injected fictional fixtures and document how to run them.

| Scenario | Expected result |
|---|---|
| Fresh eligible timed meeting | Exactly one confirmed alarm at event start by default. |
| Advance offset | Alarm at meeting start minus requested offset; correct fallback if advance time is already past. |
| Calendar refresh repeats | No duplicate alarms or changed overrides. |
| Meeting moved/canceled | After successful reconciliation, no obsolete alarm remains; new timing verified if eligible. |
| Recurring event exception | Changed/canceled occurrence handled without modifying unrelated occurrences. |
| Declined/all-day/focus filter | Excluded according to settings; user can adjust supported policies. |
| Same-title meetings, multiple calendars | Distinct legitimate events retained; deduplication does not collapse them by title. |
| Simultaneous / overlapping alarms | No silently lost eligible occurrence; verified behavior or explicit grouping/status. |
| Stop and snooze | No unintentional rearming; snooze behavior tested with the next overlapping event. |
| Failed calendar read | Previously valid alarms preserved; stale/error status displayed. |
| Partial scheduling error or capacity exhausted | No false armed status; closest upcoming events prioritized and gaps shown. |
| App killed during reconciliation | Restart safely repairs partial work and doesn't duplicate alarms. |
| Permission denied/revoked | No new unauthorized alarms; affected cleanup/status is explicit. |
| Pause and reset | Only app-owned alarms canceled; failures remain visible and recoverable. |
| Widget data stale | Displays last verified timestamp or warning; countdown cannot imply sync freshness. |
| Time zone or DST changes | Correct local display and absolute alarm fire time for the event. |
| Locked/Silent/Focus/suspended/reboot | Physical-device observed behavior for previously registered alarms documented. |
| Privacy | No calendar writes, sensitive logs, app-initiated outbound requests, or cloud sync. |
| Join link | Only open a validated link after deliberate user action. |
| Accessibility | VoiceOver, Dynamic Type, large/compact layouts, light/dark and sufficient contrast verified. |

### Release gates

- All MVP requirements implemented, or deviations explicitly proposed and approved.
- No outstanding critical defects involving duplicate alarms, false armed status, orphaned alarm cleanup, unauthorized disclosure, or scheduling failures that go unreported.
- Unit tests, UI tests, static analysis and dependency checks pass.
- Verify real alarms and background behavior on physical hardware; simulator results alone are insufficient.
- Track scheduling correctness, alarm delivery and synchronization latency as separate measures. Never claim a production SLA based on an unrepresentative sample.
- Review current Apple App Store requirements and privacy disclosures before submission.

## 10. Implementation sequence and Codex instructions

Use this PRD as the source of product intent. Treat suggested UI details and architecture as defaults, not permission to introduce additional product scope.

1. Inspect the existing repository and applicable AGENTS.md instructions before making changes. If empty, create a minimal SwiftUI iOS project with test targets and widget scaffolding.
2. Verify supported APIs in the installed SDK and official Apple documentation. Establish a build/test command and CI workflow. Do not invent SDK methods.
3. Implement the proof of concept first; document actual device tests and request the developer's help when physical-device access or signing is required.
4. Implement pure eligibility/timing/reconciliation planning and unit tests before production adapters.
5. Build EventKit/AlarmKit adapters, persistence, authorization flows, reconciliation and error recovery.
6. Implement primary SwiftUI screens, widgets, accessibility and user actions with UI tests.
7. Implement background refresh and test reliability using real-device traces; document limitations and any unverified feature.
8. Run privacy/security checks, device validation, localization readiness and release review.

Engineering expectations:
- Preserve a simple architecture with clear responsibilities and dependency injection; avoid unnecessary libraries or premature abstractions.
- Prefer native Apple frameworks and maintainable Swift concurrency. Keep business rules out of SwiftUI views and serialize alarm mutations.
- Follow test-driven development and use relevant installed development skills (including Superpowers if available).
- Make only necessary changes, verify builds and tests, and never claim unrun tests passed.
- Ask the owner one question at a time when a meaningful product decision is needed, with a recommendation; do not block progress on reversible choices.
- Preserve existing repository conventions and do not overwrite unrelated project files.
- Provide a README with build/run/testing, signing, permission setup, widget/background capabilities, known limitations, and a mock vs. device testing matrix.
- Before implementing remote integrations or platforms beyond iPhone, Apple Watch and Mac, obtain owner approval. Paid features are out of scope (section 2).

## 11. Decisions and open questions

**Agreed:** 100% on-device processing, tentative/unanswered meetings included by default with a user toggle to exclude them, free on all platforms with no in-app purchases, subscriptions or ads, an Apple Watch companion app (watchOS 26+) and a native macOS menu bar app (macOS 26+) that alerts only while the user is actively using the Mac, automatic genuine start-of-meeting alarms, privacy-first positioning, widget support as a possible synchronization aid, durable scheduling and honest health reporting.

**Recommended defaults, subject to owner review:** iOS 26+ native SwiftUI, seven-day horizon, explicit calendar selection, default alarm at meeting start, working name and design concept. These do not establish a price or App Store launch name.

**Validate before committing:** extension-level AlarmKit/Calendar access; real background refresh behavior; supported snooze and alarm actions; overlapping-alarm behavior; calendar provider metadata and occurrence identity; device-dependent alarm capacity.

**Decided (December 18, 2026):** The product is a free utility on iPhone, Apple Watch and Mac, with no in-app charges. Do not add StoreKit, paywalls, or purchase flows.

## 12. Official Apple implementation references

Review these APIs against the installed SDK prior to implementation:

- [AlarmKit: Scheduling an alarm](https://developer.apple.com/documentation/alarmkit/scheduling-an-alarm-with-alarmkit)
- [AlarmKit FAQ: persistence and system limits](https://developer.apple.com/forums/thread/797158)
- [EventKit: accessing the event store](https://developer.apple.com/documentation/eventkit/accessing-the-event-store)
- [EventKit: calendar change notifications](https://developer.apple.com/documentation/eventkit/updating-with-notifications)
- [BackgroundTasks: choosing background strategies](https://developer.apple.com/documentation/backgroundtasks/choosing-background-strategies-for-your-app)
- [WidgetKit: keeping a widget up to date](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date)
- [WidgetKit: adding interactivity to widgets and Live Activities](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)
- [WidgetKit: TimelineProvider](https://developer.apple.com/documentation/widgetkit/timelineprovider)

## 13. Apple Watch and macOS apps

Decided December 18, 2026. Competitor research and the parity matrix behind these requirements: "MeetingAlarm: Apple Watch and Mac apps" (project doc). Both apps share the MeetingAlarmCore package for eligibility, timing, overlap grouping, meeting link detection and widget content, and both follow sections 6.4 and 7 unchanged: no accounts, no backend, no network, no analytics, no calendar writes, and no in-app charges.

Sequence: finish the iPhone MVP gaps that the Watch reuses (snooze, Join, Live Activity), then the Watch app, then the Mac app.

### 13.1 Apple Watch companion app

**Minimum:** watchOS 26. AlarmKit is iOS-only and is not available on watchOS; the system forwards an alerting iPhone AlarmKit alarm to the paired Apple Watch. AlarmKit requires iOS 26, and iOS 26 iPhones pair with watchOS 26 watches. The iPhone remains the only scheduler.

| ID | Requirement |
|---|---|
| WR-01 | Complications for the supported watch face families showing the next meeting time, a countdown, and alarm status (armed, problem, paused). Honor the "hide titles" privacy setting. |
| WR-02 | Smart Stack widget with the next two meetings and alarm status. The iPhone Live Activity countdown appears in the Smart Stack through the system. |
| WR-03 | Today view in the app: the next meeting on a card, today's other meetings, alarm time, verified status, and last sync time. Upcoming lists the next 7 days. Meetings that won't ring are listed with the reason (FR-04). |
| WR-04 | Turn one meeting's alarm off or on, and pause or resume all alarms. The Watch sends the request to the iPhone, which reconciles; the Watch shows the change as pending until the iPhone confirms it. The same goes for one meeting's alarm time. |
| WR-05 | Join action that hands the validated meeting link to the iPhone. Do not open meeting links on the Watch. |
| WR-06 | Verify on hardware that forwarded alarms present Stop and Snooze on the Watch and that Snooze on the Watch matches the iPhone behavior (FR-07). |
| WR-07 | Show the age of the data received from the iPhone. Never show "armed" from a stale snapshot (FR-15). |
| WR-09 | A settings page that changes the iPhone's settings: ringing on the iPhone, alarm times, sound, volume, snooze, calendars, keywords, alarm hours, filters and hidden titles. The settings are asked for when the page opens and not saved on the Watch. |
| WR-10 | Alarm status with a check on request, and which devices are paused. |
| WR-11 | Shortcuts and Siri: Next Meeting, Sync, Pause and Resume, answered only when the iPhone confirmed the change. No Join: watchOS can't open a video call. |
| WR-08 | Sync only through WatchConnectivity between the paired devices. No server, iCloud, or network transfer. Send only the minimum widget-level data; the place, people and notes of one meeting only when it is opened on the Watch, which does not save them, and not while titles are hidden (FR-23). |

Not in the first Watch release: watch-only backup alarms using `WKExtendedRuntimeSession` (system Open/Stop alert, scheduling limits), custom sounds on the Watch.

### 13.2 macOS menu bar app

**Minimum:** macOS 26. AlarmKit is not available on macOS, so the Mac app reads the Mac's own calendars through EventKit and raises its own alert. It is a native SwiftUI app, not the iPhone app running on Apple silicon.

**Active-use rule:** The Mac alerts only when the user is actively using the Mac: the session is unlocked, the display is awake, and there has been recent keyboard or pointer input (within the last 5 minutes). Otherwise the Mac stays silent and records the alert as skipped; the iPhone and Apple Watch alarm is the alarm of record. This avoids double alarms without any cross-device sync. The Mac says nothing about a skipped alert if the iPhone had an alarm for that meeting, names the meeting if it had none, and otherwise says only why the Mac was silent (PR-10; an iPad stands in when there is no iPhone).

| ID | Requirement |
|---|---|
| MR-01 | Menu bar item showing the next meeting and a countdown, with title, time only, or icon only display options (privacy). |
| MR-02 | Menu bar dropdown with today's meetings, alarm status per meeting, Join, per-meeting on/off, pause all, and last calendar check. |
| MR-03 | When the active-use rule is met, show a full-screen alert at alarm time on every display, over full-screen apps, with sound, the meeting title (or generic label) and time, and Join, Snooze and Stop. |
| MR-04 | When the active-use rule is met, also post a time-sensitive local notification as a backup to the full-screen alert. When it is not met, post no alert and no sound. |
| MR-05 | One-click Join from the alert and the menu, and a global keyboard shortcut to join the next meeting. Use the same validated link rules as FR-18 and PR-06. |
| MR-06 | Settings for calendars, lead time, filters and keyword exclusions, a few bundled sounds, alert volume (Low, Medium or High as a share of the Mac's own volume, Medium at first, also offered in setup, never shared with other devices), launch at login, and which displays to cover. Calendar choice is separate from the iPhone because Mac calendars can differ. |
| MR-07 | Shortcuts actions, the same as on the iPhone: Next Meeting, Join Next Meeting, Sync Alarms Now, Pause Alarms (for a duration or until a time) and Resume Alarms. |
| MR-08 | Sync health in the menu: last calendar read, alerts scheduled, skipped alerts, and calendar or permission problems, using the FR-15 model. A problem is also a notification while no window is open. |
| MR-09 | Launch at login and live in the menu bar. Warn in the menu if launch at login is off, and explain in onboarding that a sleeping or unattended Mac does not alert and the iPhone alarm is the backstop. |
| MR-10 | No calendar writes, no network except problem reports (PR-09) and shared pauses (PR-10), no direct Google or Microsoft sign-in, and no other app data in iCloud (PR-01 to PR-04). |

# Platform Verification Record

Source of truth for "does this platform capability exist and behave as the PRD assumes?"
Verified against the **installed SDK** (Xcode 27.3, iOS 27.3 SDK, Swift 6.4.4) and
**official Apple documentation** (documentation JSON API), before writing app code.
PRD §10.2: "Verify supported APIs in the installed SDK and official Apple documentation.
Do not invent SDK methods."

Verified: 2026-12-18.

## AlarmKit (framework present in SDK; `@available(iOS 26.0, *)`)

Verified from `AlarmKit.swiftmodule/arm64e-apple-ios.swiftinterface` (iOS 27.3 SDK):

| API / behavior | Status | Notes |
|---|---|---|
| `AlarmManager.shared` singleton | ✅ verified | |
| `requestAuthorization() async throws -> AuthorizationState` | ✅ verified | States: `notDetermined`, `denied`, `authorized` |
| `authorizationState` / `authorizationUpdates` (AsyncSequence) | ✅ verified | |
| `schedule(id: UUID, configuration:) async throws -> Alarm` | ✅ verified | **We choose the alarm UUID** → stable app-owned identity (FR-12) |
| `Alarm.Schedule.fixed(Date)` | ✅ verified | One-time absolute alarm — core primitive for meeting alarms (FR-06) |
| `Alarm.Schedule.relative` (hour/minute, weekly recurrence or `.never`) | ✅ verified | Not needed for MVP one-time alarms |
| `cancel(id:)`, `stop(id:)`, `pause(id:)`, `resume(id:)`, `countdown(id:)` | ✅ verified | |
| `alarms: [Alarm]` (getter **throws**) | ✅ verified | Snapshot of all currently-registered alarms → reconciliation input (FR-12, §6.3.5) |
| `alarmUpdates: AsyncSequence<[Alarm], Never>` | ✅ verified | Full-snapshot stream; per Apple docs, an alarm absent from the stream is no longer scheduled |
| `Alarm.State`: `scheduled` / `countdown` / `paused` / `alerting` | ✅ verified | Verified-state reporting (FR-15) |
| `AlarmManager.AlarmError.maximumLimitReached` | ✅ verified | Capacity error exists; PRD §6.4 "do not hardcode a max" confirmed — handle error, prioritize, retry |
| `AlarmAttributes<Metadata>: ActivityKit.ActivityAttributes` | ✅ verified | Live Activity/countdown presentations |
| `AlarmConfiguration(countdownDuration:schedule:attributes:stopIntent:secondaryIntent:sound:)` | ✅ verified | iOS 27 adds `appEntityIdentifier:` |
| `NSAlarmKitUsageDescription` Info.plist key **required** | ✅ verified (Apple docs) | Missing/empty ⇒ app cannot schedule alarms at all |
| Countdown presentation requires an app widget extension | ✅ verified (Apple docs) | "Otherwise the system may unexpectedly dismiss alarms and fail to alert." Relevant when we add countdown (post-MVP candidate: FR-17 conditional) |
| Alarm persistence across reboot/app termination | ⏳ device test | Apple forum FAQ thread is behind a bot wall; PRD §8.2 reboot test is the evidence path |
| Alarms fire with device locked / Silent Mode / Focus | ⏳ device test | Docs state alarms override silent+focus "if necessary"; physical validation required (PRD §8.2) |
| Behavior in simulator | ⏳ empirical test | To be recorded in PoC log |

## EventKit

| API / behavior | Status | Notes |
|---|---|---|
| `requestFullAccessToEvents(withCompletion:)` (iOS 17+) | ✅ verified (SDK header `EKEventStore.h:84`) | Only full access can read events; `requestAccessToEntityType` deprecated since iOS 17 |
| No read-only read permission exists | ✅ verified (Apple docs) | PRD §3.1 note confirmed; app code must treat full access as read-only (PR-03) |
| `NSCalendarsFullAccessUsageDescription` Info.plist key required on iOS 17+ | ✅ verified (Apple docs) | Only including legacy `NSCalendarsUsageDescription` ⇒ **iOS automatically denies** the request |
| `EKEventStoreChangedNotification` | ✅ verified (SDK header) | Prompt to refetch; not a guaranteed wake-up (PRD §6.4) |
| `events(matching:predicate:)` occurrence expansion | ✅ verified (SDK header) | Handles recurrence/exceptions (§6.3.3) |
| `eventIdentifier` stability across provider resyncs | ⏳ device/PoC test | PRD §6.3.3 warns it is not permanently stable → robust matching design + PoC measurement |

## BackgroundTasks

| API / behavior | Status | Notes |
|---|---|---|
| `BGTaskScheduler.shared.submitTaskRequest(_:completionHandler:)` (async) | ✅ verified (SDK header) | Older `submit(_:error:)` deprecated |
| `BGAppRefreshTask` + `expirationHandler` + `setTaskCompleted` | ✅ verified (SDK header) | |
| `BGTaskSchedulerPermittedIdentifiers` Info.plist key required | ✅ verified (SDK header docs) | Identifier must be declared there |
| Cadence: system-decided; "up to 30 seconds of background runtime" | ✅ verified (Apple docs) | PRD §6.4 confirmed: never promise an interval; PoC §8.5 measures actual cadence |
| Submittable from extensions? | ⚠️ header note | "you may submit task requests from some extensions, only the host app…" — host app is the primary scheduler |

## WidgetKit

| API / behavior | Status | Notes |
|---|---|---|
| Budget for frequently-viewed widget: ~40–70 refreshes / 24h, variable timing | ✅ verified (Apple docs) | Matches PRD §6.4 exactly; PoC §8.5 measures real invocation |
| `TimelineProvider` / timeline reload mechanics | ✅ verified (Apple docs) | PoC measures provider invocation under visibility conditions |
| Widget extension reads App Group container | ✅ platform guarantee | Standard; protected-data conditions to be confirmed in PoC §8.6 |
| Extension-level EventKit access + AlarmKit scheduling with same ownership | ⏳ device test | PRD §8.6 / §6.2: only become a sync aid if PoC verifies it; otherwise read-only widget + deep link |

## Environment

| Item | Value |
|---|---|
| Xcode | 27.3 (build 27C47), Swift 6.4.4 |
| SDKs | iOS 27.3 device + simulator (no separate iOS 26 SDK; deployment target 26.0 builds against 27.3 SDK) |
| Simulator runtimes | iOS 26.0 (23A343), iOS 27.0, iOS 27.3 |
| Project generation | XcodeGen (`/opt/homebrew/bin/xcodegen`) |
| Signing identity | Apple Development — valid |
| Development team | `QRXQF4FX63` (from certificate OU) |
| Physical device | iPhone 17 Pro Max — registered, currently **shutdown/offline** |

## Open platform questions → PoC device protocol

These cannot be answered from docs/SDK alone; they are items in
`docs/POC_DEVICE_TEST_PROTOCOL.md`:

1. Alarm delivery under lock / Silent Mode / Focus / force-quit / reboot (PRD §8.2)
2. Alarm capacity limit behavior + simultaneous/overlapping alarms (PRD §8.3)
3. Calendar change propagation vs. app detection latency (PRD §8.4)
4. Real BGAppRefreshTask cadence + widget timeline invocation rates (PRD §8.5)
5. Extension calendar/AlarmKit access under protected data (PRD §8.6)
6. `eventIdentifier` stability across provider resync (PRD §6.3.3)
7. Degraded states: permission denied/revoked, background refresh disabled (PRD §8.7)

## Addenda verified during PoC implementation (2026-12-18, second pass)

Found while writing adapters — every one checked against the installed SDK,
not memory:

| Finding | Source | Impact |
|---|---|---|
| `BGTaskScheduler` completion-handler/async `submitTaskRequest` variants are **iOS 27.0+**; on iOS 26 the synchronous `submit(_:)` (Swift name of `submitTaskRequest:error:`, iOS 13+, deprecated only as of 27.0) is the available API | BGTaskScheduler.h lines 106–146 | BGRefreshManager uses `submit(_:)`; re-check when deployment target rises |
| `AlarmPresentation.Alert` non-deprecated init requires **iOS 26.1**; the `stopButton:` variant is the only 26.0-compatible initializer | AlarmKit.swiftinterface | Adapter branches on `#available(iOS 26.1, *)` |
| Apple's own header: EKEventStatus — "in practice, the only actionable and reliable status is canceled. Any other status should be considered informational at best." | EKEvent.h:121–128 | Adapter maps `.canceled` only; participation stays unknown→eligible until device evidence (matches FR-04 caution) |
| `EKEvent.occurrenceDate` exists for recurring-series occurrences; `eventsMatchingPredicate` is the fetch API; `predicateForEvents(withStart:endDate:calendars:)` bounds the query | EKEvent.h:141–152, EKEventStore.h:299/331 | Provisional occurrence identity = eventIdentifier + occurrence-date key; robustness deferred to PoC T4 evidence |
| No current-user participation API found on EKEvent (only `organizer`/participants) | EKEvent.h, EKParticipant.h | Declined/tentative detection must wait for device evidence of an identifiable signal; PoC excludes nothing on ambiguity |
| `EKEvent.startDate/endDate/eventIdentifier/title` import as **optionals** (null_unspecified) | EKEvent.h | Adapter skips date-less events rather than fabricating times |
| Simulator runtime behavior: app installs, launches, survives; **widget extension is embedded and launched by the system** (ExtensionKit/BoardServices logs, iOS 26.0 simulator) | simctl install/launch + log capture | Widget scaffolding verified as far as the simulator allows; AlarmKit schedule/fire remains device-only evidence |
| `Data.write(options: .atomic)` already performs temp-file+rename atomicity; `replaceItemAt(_:withItemAt:)` has opposite-direction semantics than assumed | Foundation swiftinterface + failing test | SnapshotStore uses `.atomic` write (test caught the misuse — TDD value demonstrated) |
| AlarmKit alerts take Stop plus **one** `secondaryButton` (`.countdown` or `.custom`), so Snooze and Join can't both appear on the alarm | AlarmKit.swiftinterface | Setting chooses; default Snooze |
| Snooze needs `countdownDuration.postAlert` and an `ActivityConfiguration(for: AlarmAttributes<…>)` in the widget extension | AlarmKit.swiftinterface, Apple docs | `SnoozedAlarmActivity`. ⏳ device test: re-ring and countdown |
| While an app is open, iOS plays the sound of its ringing alarm but shows no alert, so no Stop either; with another app open it shows its banner | System log and screen of iOS 26.0 simulators: iPad Pro 13", iPhone 16e, iPhone 17 Pro (2026-12-22) | `RingingAlarmScreen` shows the alarm in the app, checked by `RingingInAppUITests`. ⏳ device test |
| AlarmKit has no volume: an alarm rings at the system's alarm volume, which apps can't read or set | AlarmKit and ActivityKit swiftinterface (iOS 27.3 SDK), [answer by Apple](https://developer.apple.com/forums/thread/813519) | Low and Medium are quieter copies of the bundled sounds (`tools/generate_sounds.py`); the system sound has no level. ⏳ device test: how different they sound |
| A `secondaryIntent` also runs when the secondary button is `.countdown`, beside the system countdown; this is how the app learns of a snooze | iOS 26.0 simulator, `SnoozeUITests` (2026-12-19) | `SnoozeAlarmIntent` refreshes widgets and the Watch. ⏳ device test |
| `EKParticipant.isCurrentUser` and `participantStatus` exist (corrects the row above on participation) | EKParticipant.h | `CalendarService.participation`; ⏳ check with real accounts |
| The iOS 27.0 and 27.3 **simulators** refuse AlarmKit permission within 1 ms and show no prompt (`mobiletimerd`: "Denial for com.meetingalarm.ios to use AlarmKit"). iOS 26.0 asks normally | Simulator log, 2026-12-19 | Tests that set alarms run on iOS 26.0, which pairs with a watchOS 27.0 simulator |
| With the app's Alarms switch turned on in Settings > Apps, the iOS 27.3 iPhone Duo simulator does ring | Tried 2027-01-01 (`StoreScreenshotTests.testRingingBanner`); [same report by others](https://developer.apple.com/forums/thread/849449) | The Duo's store pictures come from the simulator |
| iOS can't open a link from an app in the background, so Join on the Watch needs Handoff unless the iPhone app is open | Apple docs; `WatchLink.answer` | ⏳ device test: Handoff from the Watch |

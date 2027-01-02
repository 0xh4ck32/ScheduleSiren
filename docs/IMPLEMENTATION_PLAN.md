# MeetingAlarm — Implementation Plan

Source of truth for product intent: `MeetingAlarm_PRD.md` (v1.0, 2026-12-18).
Platform facts: `docs/PLATFORM_VERIFICATION.md` (verified against installed SDK + Apple docs).

## Architecture

```
┌────────────────────────── App target (iOS 26+) ──────────────────────────┐
│  SwiftUI views (Today / Upcoming / Settings / Sync health)               │
│        │  reads snapshots only; business rules never in views            │
│  ReconciliationCoordinator (actor, serialized mutations)                 │
│        │  depends only on protocols below                                 │
│  ┌─────┴──────────────────────────────────────────────────────────┐      │
│  │ Adapters (thin, untestable-on-host glue):                      │      │
│  │  EventKitCalendarReader  → CalendarReading protocol            │      │
│  │  AlarmKitAlarmScheduler  → AlarmScheduling protocol            │      │
│  │  SystemClock / TimeZoneProvider                                │      │
│  │  BGRefreshManager (BGAppRefreshTask)                           │      │
│  │  SnapshotStore (App Group, versioned JSON, atomic write)       │      │
│  └────────────────────────────────────────────────────────────────┘      │
└───────────────────────────────────────────────────────────────────────────┘
            │ imports                          │ reads snapshot
┌───────────┴────────────┐        ┌────────────┴────────────┐
│ MeetingAlarmCore       │        │ Widget extension         │
│ (local SwiftPM pkg)    │        │ (WidgetKit, read-only)   │
│ PURE logic, no UIKit,  │        │ + AlarmKit Live Activity │
│ no EventKit/AlarmKit:  │        │   content (when countdown│
│ domain types, rules,   │        │   is introduced)         │
│ planners, protocols    │        └─────────────────────────┘
└────────────────────────┘
```

Key decisions (reversible; recorded here, owner may override):

- **Core as local SwiftPM package** (`MeetingAlarmCore`): pure Foundation logic,
  dependency-injected clock/timezone, tested with `swift test` on the Mac host
  (fast TDD loop) and in the iOS test target. Adapters implementing its protocols
  live in the app target where EventKit/AlarmKit are used. This directly serves
  PRD §9: "mockable calendar, alarm, clock, persistence, and refresh interfaces;
  dependency-inject time and time zones."
- **Bundle IDs**: `com.meetingalarm.ios`, widget `com.meetingalarm.ios.widget`.
  App Group `group.com.meetingalarm.shared`. Changeable before signing/launch.
- **Deployment target iOS 26.0**, Swift 6 language mode (strict concurrency).
- **Alarm identity**: we generate and persist the alarm UUID per scheduled
  occurrence (AlarmKit lets us pass `id:`), enabling idempotent reconcile,
  ownership tracking, and cleanup without scanning titles.
- **Read-only calendar discipline (PR-03)**: the app target exposes exactly one
  `CalendarReading` protocol implemented over `EKEventStore`; no EKEvent write
  API is referenced anywhere outside that adapter's type-checked boundary.
- **No networking** (until December 24, 2026; since then problem reports, PR-09): no URLSession/CFNetwork usage; privacy manifest declares
  no tracking; no third-party dependencies at all (Sentry since then, the only one; its
  licenses are in `Reporting/Acknowledgments.txt`).

## Testing infrastructure

| Layer | Tool | Run command | Speed |
|---|---|---|---|
| Core logic (rules, planners, matching) | Swift Testing via SwiftPM | `swift test` in `MeetingAlarmCore/` | seconds, host |
| App integration (adapters w/ fakes, coordinator) | Swift Testing in iOS unit-test target | `tools/test.sh` (xcodebuild, simulator) | minutes |
| Widget snapshot contract | Shared contract tests in core + app | both | — |
| UI flows (later phase) | XCUITest with injected fixtures | `tools/uitest.sh` | device/sim |

- TDD is enforced for all business logic: RED (watch it fail) → GREEN (minimal)
  → REFACTOR, vertical slices, per the test-driven-development skill.
- Platform glue (views, permission prompts, Info.plist, entitlements) is PoC
  scaffolding per PRD §8; its *behavior* gets tests as it becomes product logic.
- Coverage target ≥80% of core (PRD §9); `tools/coverage.sh` later.
- Every capability claim in UI/docs must trace to `docs/PLATFORM_VERIFICATION.md`
  or a PoC log entry. Never mark an alarm "armed" from local intent alone (FR-15).

## Phases

### Phase 0 — Scaffolding & verification gate ✅ COMPLETE 2026-12-18
- [x] Read PRD, inspect repo (empty), check environment
- [x] Verify AlarmKit/EventKit/BackgroundTasks/WidgetKit APIs vs SDK + Apple docs
- [x] Record findings (`docs/PLATFORM_VERIFICATION.md`)
- [x] Git init, XcodeGen project (app + widget + unit tests + core package)
- [x] Build green on simulator (iOS 26.0 runtime); test suites pass; `tools/test.sh` works

### Phase 1 — PoC app (PRD §8 gate) ← current
Minimal native app, **before** full UI. Uses the Phase 2 core planners with
minimal adapters (PRD §10.4 ordering: pure planning before production adapters):
- [x] Permission flow: EventKit full access + AlarmKit authorization, with status UI
- [x] Read real calendars/events (read-only), basic agenda (next 7 days)
- [x] Schedule a one-time AlarmKit alarm at a test event start (test-alarm
      button with explicit confirmation + cancel; per-event arming via reconcile)
- [x] App Group snapshot → test Home Screen widget (next meeting, verified
      status, sync age, honest stale banner)
- [x] BGAppRefreshTask registration + opportunistic submission (identifier
      declared in Info.plist) to measure cadence
- [x] Simulator validation: build green, app launches, widget extension
      embedded and system-launched (iOS 26.0 runtime, logs captured)
- [ ] `docs/POC_DEVICE_TEST_PROTOCOL.md` executed on physical device; results
      recorded with timestamps (T1–T8)
- Device status 2026-12-18: iPhone 17 Pro Max available (paired);
  signing identity + team verified. Physical-device trials T1–T8 ready to run.
- Known PoC-scope deviations (documented, deliberate): provisional occurrence
  identity (eventIdentifier+date) pending T4 evidence; participation metadata
  unmapped (no reliable current-user API found — see PLATFORM_VERIFICATION
  addenda); overrides/dismissal stores not yet wired to UI (core machinery
  tested, Phase 3 connects them); alarm titles shown in PoC build (privacy
  generic-label setting is Phase 4).

### Phase 2 — Core planning logic (strict TDD, vertical slices) ✅ COMPLETE 2026-12-18
Executed before Phase 1 per PRD §10.4 ("pure eligibility/timing/reconciliation
planning and unit tests before production adapters"). 49 tests green on host
(`swift test`) + full iOS suite green; core line coverage **98.2%** (per-file
95.8–100%) via `tools/coverage.sh` — PRD §9 target is ≥80%. Every slice was
RED (watched fail) → GREEN (minimal) → committed:

1. ✅ `MeetingOccurrence` domain type + normalization contract
2. ✅ Eligibility: all-day / canceled / declined / tentative / unanswered
   defaults, tentative+unanswered opt-in, unknown-metadata caution,
   case-insensitive keyword exclusions (FR-04) — 13 tests
3. ✅ Timing: validated lead 0–720 min, start-offset, FR-13 fallback-to-start
   (recorded) + skip (no historical burst) — 7 tests
4. ✅ Plan assembly: rolling 7-day horizon (inclusive boundary), deterministic
   nearest-first ordering, simultaneous meetings never silently dropped
   (FR-11, §4) — 6 tests
5. ✅ Reconciliation diff: schedule/cancel/keep/replace with schedule-first
   replacement semantics (FR-12), ownership-only mutations (FR-09), lost-alarm
   re-arm — 6 tests; capacity-aware nearest-first prioritization with honest
   `unscheduled` overflow (FR-11/§6.4) — 3 tests
6. ✅ Deterministic alarm identity: SHA-256-derived RFC 9562 v8 UUID from
   (occurrenceID, alarmDate) → restart-safe idempotency without duplicates — 4 tests
7. ✅ Durable overrides + dismissal history: disable / lead-override (with
   FR-13 fallback), stop ⇒ never rearmed, snooze assumption explicitly flagged
   for device verification (PoC T3), idempotent + order-preserving
   (FR-07, FR-08) — 6 tests
8. ✅ Shared snapshot contract: versioned, purpose-limited, Codable wire format,
   honest staleness, privacy title-less mode, separately reported
   last-read/last-reconcile (FR-15, FR-16, §6.3) — 4 tests
9. ⏭️ Occurrence identity/matching across provider resyncs (§6.3.3) — deferred
   until PoC T4 measures `eventIdentifier` stability; match key design must be
   evidence-based, not guessed.

### Phase 3 — Adapters & coordinator ✅ COMPLETE 2026-12-18
- [x] Core `ReconciliationCoordinator` actor + DI protocols (calendar,
      alarms, permissions, ownership, overrides, snapshot, refresh, clock —
      PRD §9): 13 host-tested scenarios (idempotency, honest aborts, lost
      alarm re-arm, capacity overflow, stopped-dismissal no-rearm, override
      rescheduling, failed-replace convergence, privacy suppression).
- [x] `DismissalDetector` (core, 5 tests): pure FR-07 stop-detection for
      the metadata-less AlarmKit stream (no `.stopped` state — verified;
      stops surface as disappearance; self-cancels excluded).
- [x] App-side protocol adapters: EventKitCalendarReader, AlarmKitAlarm
      Scheduler (observed capacity, self-cancel tracking), permissions,
      ownership/override/snapshot stores (throwing loads — corrupt data
      never looks like "no alarms"), settings store, BG refresh adapter.
- [x] `AppCoordinator` (@MainActor shell) + ContentView rebind;
      PoCCoordinator removed; BG handler + FR-07 observer wired.
- [ ] EK change notifications (EKEventStore observer → opportunistic
      refresh): DEFERRED to Phase 4 with deliberate reason — the PoC
      cadence measurement (T5) is deferred by owner decision, and building
      the notification plumbing before measuring whether BG cadence
      suffices would be speculative. Revisit with T5 evidence.
- Device sanity run of the new architecture: ownership continuity check
  (57 records must survive the store switch).

### Phase 4 — Product UI (in progress)
**Slice 1 ✅ COMPLETE 2026-12-18** — verified on simulator AND device
(real calendar data):
- [x] Tab skeleton: Today / Upcoming / Settings (PRD §5); ContentView
      (PoC screen) replaced.
- [x] Today: next-meeting card with live countdown + FR-16 honesty marker
      ("countdown is decorative", last-verified age), coverage summary,
      concise agenda (5), per-meeting alarm toggle (FR-08).
- [x] Upcoming: full chronological horizon, exclusion explanations
      (FR-04), toggles, details sheets.
- [x] Settings: lead presets + validated custom offset (FR-19), keyword
      exclusions add/remove (FR-04), tentative opt-in, generic-label
      privacy toggle (FR-17), permissions with in-context grant.
- [x] Sync health sheet: read vs. reconciliation timestamps (FR-15),
      coverage, pending issues, refresh action, honest guidance (PRD §6.4).
- [x] Event details sheet: time, alarm timing/status, durable override
      toggle; calendar-name/join-link deferral stated in UI (adapter
      doesn't expose them — not faked).
- [x] Core support (TDD): setOverride/saveOverride protocol+coordinator
      (2 tests), AgendaLine.isAlarmOffByUser distinguishing user-off from
      capacity gaps (2 test expectations) → 77 core tests.
- [x] Fictional-fixture previews for shared components (PRD §5).
**Slice 2 ✅ COMPLETE 2026-12-18** — 81 core tests; deployed to device:
- [x] Explicit pause (§6.3.6 cleanup condition): Settings toggle with
      destructive confirmation; reconcile cancels ALL owned alarms, keeps
      the agenda informative (calendar still read), stops BG-refresh
      requests; Today banner + one-tap Resume; resume re-arms the SAME
      deterministic alarm IDs (tested).
- [x] Calendar selection (PRD §5): Settings checklist over
      `EKEventStore.calendars`; nil = all calendars; empty selection is
      honest ("no alarms") — never silently falls back to all; fetch
      restricted via `predicateForEvents(calendars:)`.
- [x] Core: `ReconciliationConfiguration.paused/calendarIDs`,
      `SnapshotHealth.paused` (snapshot contract v2 — no widgets installed
      yet, so the version bump is safe; old v1 snapshots are rejected
      until the first reconcile rewrites them).
- [x] Paused agenda rows read "Paused" (not "gap") and their controls are
      locked, so a pause can't change a meeting's own choice unseen.
**Slice 3 ✅ COMPLETE 2026-12-18** — agent-drivable testing + owner UI
feedback; deployed to device for owner testing:
- [x] Owner UI decisions applied: **Today = meetings remaining today**
      only; **Alarm coverage moved to Settings** (with Sync health
      details sheet entry); test alarm moved to Settings.
- [x] Honest badge fix (found via fixture design): an already-started
      meeting reads "In progress", never "Alarm not set".
- [x] os.Logger diagnostics (`AlarmLog`, 5 categories, subsystem
      `com.meetingalarm.ios`): reconcile phases/actions/outcomes,
      EventKit counts, AlarmKit ops, BG lifecycle, user actions —
      **PR-05 sanitized** (counts/opaque IDs/statuses, never titles).
- [x] XCUITest target (`MeetingAlarmUITests`, 10 flows) + harness
      `tools/uitest.sh` (simulator boot + parallel os_log capture +
      xcresult). XCTestCase-level interruption monitor handles system
      permission alerts (default handler would deny them).
- [x] `DemoDataSeeder`: fictional fixtures, DEBUG+simulator-only
      (release/device builds contain NO calendar write path — PR-03);
      `-MAUITestReset` DEBUG-gated clean-state-per-test.
- [x] docs/TESTING.md: layers, harness usage, log capture, device-run
      constraints, known limits.
- [x] Keyword rows get explicit delete buttons (testable + better UX).
Remaining Phase 4: per-occurrence lead override UI, widget-setup
guidance, a11y audit (Dynamic Type sizes, VoiceOver pass, contrast),
day-grouped Upcoming.

### Phase 5 — Widgets & actions
Home/Lock Screen widgets from snapshot (age shown honestly), refresh deep link,
App Intents, validated meeting-link opening (FR-16..18, PR-06), AlarmKit
countdown Live Activity only if device-verified (FR-17 conditional).

**Competitive-parity slice — implemented 2026-12-18** (branch
`feature/competitive-parity`). Checked = built and tested on the host and
simulator. Ringing, snoozing and the Live Activity are **not** device-verified.

Priority 1
- [x] Snooze with countdown (1–15 min choices, default 5) on both the 26.0 and
      26.1+ alarm presentations; Live Activity with Stop and Join. Ringing and
      snoozed alarms are protected from reconciliation.
- [x] Join for Zoom / Meet / Teams / Webex: pure, exact-host HTTPS detection;
      button in meeting details and on the next-meeting card; links are read
      from the calendar when needed, never stored or logged.
- [x] Lock Screen widgets: rectangular, inline, circular.
- [x] Per-meeting lead time (presets, custom, back to default).
- [x] First-run setup (PRD §3.1); existing installs with alarms skip it.

Priority 2
- [x] Alarm sound with preview (four generated tones, `tools/generate_sounds.py`).
- [x] Up to three alarms per meeting.
- [x] Use each event's own alert times, falling back to the app's times.
- [x] Filters: other attendees, alarm hours and days, lead time by calendar.
- [x] Shortcuts: sync, pause (optionally timed), resume, next meeting.
- [x] Home Screen widgets: next meeting (small/medium), today (medium/large).

Open
- [ ] TODO device checks: snooze re-rings and shows its countdown, Join from a
      locked iPhone, each sound at full length, Siri phrases, widgets on a real
      Home/Lock Screen.
- [x] Declined, tentative and unanswered invitations follow FR-04: the reply is
      read from the user's own `EKParticipant`. Tentative and unanswered ring
      by default (owner decision; PRD FR-04 still says excluded). Unclear replies and meetings the
      user organizes still ring.
- [x] Events marked Free don't ring unless "Include events marked Free" is on
      (owner decision 2026-12-19).
- [x] The bell turns on a single event marked Free (2027-01-01,
      `superpowers/specs/2027-01-01-free-event-alarms-design.md`).
- [ ] TODO check those replies on a device with real Exchange/Google accounts
      (a simulator calendar can't hold invitations).
- [ ] TODO an alarm stopped while the app isn't running is only noticed if the
      app is launched for it (no AlarmKit history API).
- [ ] TODO reload on calendar changes (`EKEventStoreChanged`) while open.

### Phase 6 — Hardening & release prep
Pause/reset flows (FR-09, FR-21), diagnostics export (FR-22, PR-05), privacy
manifest + disclosures (PR-07), 5-workday unattended run (PRD §8.8), README,
App Store review prep.

### Ideas for later

- [ ] **An alarm for a task.** Let someone set a one-time alarm for a task in
      ClearAction, a separate task app, on iPhone and iPad. Example: a project
      manager sets an alarm for 4:45 PM, to check everything once more before a
      5 PM bid deadline. They confirm the exact time and which device rings, and
      the alarm offers **Open task**. Off unless someone turns it on.
- [ ] Before building it, decide and test on real devices: what happens when
      alarm permission is refused, how the same task never rings twice, and what
      an alarm does when its task is moved, finished or deleted, also from
      another device.
- [ ] Find out whether people want task alarms beside their meeting alarms at
      all. Reliable meeting alarms come first.

### First-run setup: still open

From the review of the first-run screens in January 2027. Setup itself was
shortened to four pages then.

- [x] **All-day and declined events** have a switch in Settings, off at first
      (FR-04). An all-day event rings at 9:00 AM until the user picks another
      time.
- [ ] **Say which events ring.** The last page of setup lists this week's events
      that won't ring, with the reason. Someone without such an event learns the
      rule only in Settings, under "Which meetings ring".
- [ ] **Mac: show where the app lives.** A picture of the bell in the menu bar,
      on the page "Your alerts".
- [ ] **iPad: narrower text.** The text of the setup pages runs across the whole
      screen, above a narrow button.
- [ ] **Birthdays calendar.** Leave it out of the list of calendars: its events
      ring only with "Include all-day events".
- [ ] **"Real alarms" appears twice:** as a point on the first page and as the
      title of the third.
- [ ] **A custom alarm time is lost without a word** if someone types it and
      doesn't tap "Set time".
- [ ] **Empty preview** in setup when the only event of the week is going on now.
- [ ] **Today, scrolled:** the meetings show through the title at the top.
      Upcoming already avoids this with `scrollEdgeEffectStyle(.hard)`.
- [ ] **Widgets without a permission** can say "No more meetings today". They
      should say that setup isn't finished.
- [ ] **System questions:** one short sentence each, and "in Silent mode"
      instead of "on silent" (`NSCalendarsFullAccessUsageDescription`,
      `NSAlarmKitUsageDescription` in `project.yml`).
- [ ] **Coming back from the Settings app:** check on a real iPhone and a real
      Mac what setup shows after access was given there.
- [ ] **Privacy policy, with the release:** it says that the app asks about
      problem reports "during setup". It now asks on Today, or in the Mac's menu.

Found while testing, not caused by the setup changes:

- `RingingInAppUITests.testStopOutsideTheApp` fails on the iOS 26.0 simulator,
  also without these changes. The alarm rings, but iOS shows only its small
  form in the Dynamic Island, without Stop and Snooze. `SnoozeUITests` passes
  when run alone and failed once on simulator clones in the same way. Find out
  why, and whether a real iPhone ever does this.

## Risks / honest limitations (from PRD §6.4, carried into design)
- No guaranteed discovery latency for calendar changes while app is inactive.
- BGAppRefreshTask cadence is OS-decided; widget budget ~40–70/day visible-widget.
- AlarmKit capacity limit is device-dependent; prioritize + report gaps.
- Provider sync latency into iOS calendar DB is outside our control.
- Physical-device validation is mandatory before any reliability claims;
  simulator results are recorded as such, never as delivery proof.

## Decision log
- 2026-12-18: Core logic in local SwiftPM package for host-speed TDD (reversible).
- 2026-12-18: Bundle IDs / App Group as above (reversible before signing).
- 2026-12-18: Alarm UUIDs generated by app, persisted per occurrence (verified
  possible: `schedule(id:configuration:)`).
- 2026-12-18: AlarmKit has room for one button beside Stop. Default is Snooze;
  Settings can make it Join for meetings with a link (Join is always in the
  app and in the snoozed-alarm Live Activity).
- 2026-12-18: Alarm IDs include sound, snooze and button choices, so changing
  one re-arms all upcoming alarms, replacement first. Upgrading re-arms once.
- 2026-12-18: A timed pause cancels only the alarms inside it. Later alarms
  stay set, so resuming never depends on the app being woken.
- 2026-12-18: Lead time precedence: this meeting > event alerts (if on) >
  calendar > default.

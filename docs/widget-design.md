# Widget Design — FR-16 (Home Screen) + FR-17 (Lock Screen)

**Status:** DESIGN ONLY — no source code, widget code, or project.yml changes are made by this document. Everything marked *proposed* is a specification for a later implementation phase.
**Source of truth:** `MeetingAlarm_PRD.md` v1.0 (FR-16, FR-17, §5, §6.2–6.4, §7, §9).
**Grounding:** verified against the current repo state (PoCWidget, MeetingAlarmCore, project.yml, Xcode 27.3 / iOS 27.3 SDK interfaces) and `docs/PLATFORM_VERIFICATION.md`, `docs/POC_DEVICE_TEST_PROTOCOL.md`.

---

> **Implemented 2026-12-18**, with these changes to the design below:
> a circular Lock Screen widget was added (§7.1); the AlarmKit Live Activity
> exists because alarms now have a snooze countdown (reverses §4.3/§7.3); the
> snapshot is v4 and lists meetings whose alarm is off or missing, each with
> its state (replaces the verified-only rule in §5.2). v3 is still readable.

## 1. Scope and PRD traceability

| PRD requirement | Verbatim anchor | Design section |
|---|---|---|
| FR-16 | "compact Home Screen widget for the next meeting, countdown, verified alarm status/coverage, and last sync. A larger layout may show subsequent meetings. Offer a refresh action or deep link that triggers refresh in the app." | §6, §8 |
| FR-17 | "Lock Screen widget with the next meeting's time and status; hide sensitive titles by user preference. If countdown presentation is used, implement the required AlarmKit widget extension and test on physical hardware." | §7, §4.3 |
| §5 (UI) | "Widget: Show meaningful cached status including age; never imply fresh verification merely because the countdown animates." | §6.4, §8.4 |
| §6.1 (Stack) | "Shared widget state: App Groups shared container with versioned, purpose-limited snapshots." | §5 |
| §6.2 (Data flow) | Widget interaction "should trigger the appropriate supported app intent or open the app and reconcile"; timeline-refresh reconciliation only if PoC-verified; "Do not make this a core dependency." | §9 |
| §6.3 (Data) | "Store only the minimum information necessary for … widget presentation. Treat meeting titles and URLs as sensitive." + "prevent stale writes from concurrent app/extension processes." | §5.3–5.5 |
| §6.4 (Limits) | WidgetKit budget ~40–70/day variable; "a moving countdown is not a calendar refresh"; test on physical hardware. | §8 |
| PR-02 / PR-04 / PR-05 | No network from widgets; generic/private title option; no sensitive content in logs. | §5.4, §6.5 |
| Owner directive 2026-12-18 (overlapping/simultaneous meetings): one alarm for 2+ overlapping meetings, alarm + widget show all meeting names | Refines PRD §4 "Meeting eligibility and conflicts" (grouped-alarm strategy chosen up front) and extends PR-04 to alarm titles | §15 (alarm-side AND widget-side) |

Since December 20, 2026 the Mac app has the two Home Screen widgets of §6 too, from the same source files. What differs there is in `docs/APPLE_WATCH_AND_MAC_PLAN.md`.

Non-goals for this design: meeting-link buttons in widgets (FR-18 is in-app), Watch/Mac companions (post-MVP), widget configuration UI beyond families (FR-19 "widget configuration" is satisfied by the standard gallery; per-widget App Intent configuration is an open question, §12).

---

## 2. Current state (verified facts this design builds on)

1. **Widget extension target exists and builds.** `project.yml` defines `MeetingAlarmWidget` (`type: app-extension`, extension point `com.apple.widgetkit-extension`, bundle `com.meetingalarm.ios.widget`, App Group entitlement `group.com.meetingalarm.ios.shared` via `MeetingAlarmShared.appGroupID`), depending on the `MeetingAlarmCore` package plus WidgetKit/SwiftUI SDKs. The app target embeds it (`dependencies: - target: MeetingAlarmWidget`).
2. **Only widget code is the Phase 0 PoC** (`MeetingAlarmWidget/PoCWidget.swift`, ~120 lines): `StaticConfiguration`, families `.systemSmall`/`.systemMedium`, reads `SyncSnapshot` from the App Group via core `SnapshotStore`, renders next-meeting title (or `"Meeting"`), start time, an `"Alarm verified"` label, a stale warning + `"Synced <age>"` when older than 6 h, and an `"Open the app to sync"` empty state. Timeline policy `.atEnd`, single entry. It is a validation artifact (PRD §8), explicitly not the production widget.
3. **The snapshot contract (v2) already carries everything FR-16/FR-17 need** (core `SyncSnapshot.swift`): `version`, `generatedAt`, `meetings: [SnapshotMeeting]` (each: `id`, `title: String?`, `meetingStart`, `alarmDate`, `alarmVerified`, `isFallbackToStart`), `verifiedAlarmCount`, `unscheduledCount`, `coverageEnd?`, `lastCalendarReadAt?`, `lastReconciliationAt?`, `health` (`.healthy / .stale / .needsAttention / .paused`).
4. **The coordinator already writes the snapshot** at the end of every successful reconcile (`Coordinator.swift` step §6.3.7), including verified-only meetings and title suppression per `ReconciliationConfiguration.snapshotShowsTitles`.
5. **The privacy preference already flows end-to-end**: `SettingsStore.snapshotShowsTitles` (app-local, `settings.snapshotShowsTitles.v1`) → `ReconciliationConfiguration` → coordinator sets `SnapshotMeeting.title = nil` when off → SettingsView toggle ("Show meeting titles in widgets") triggers an immediate reconcile. The widget's `title ?? "Meeting"` fallback is already the private-title rendering.
6. **Gaps found (this design closes them):**
   - No `WidgetCenter.reloadTimelines` / `reloadAllTimelines` call anywhere in the app — widgets only update when the OS decides (grep-verified: zero references).
   - No deep link: app `Info.plist` has no `CFBundleURLTypes`, `MeetingAlarmApp` has no `onOpenURL`, and `PoCWidget` sets no `widgetURL` — FR-16's "refresh action or deep link" is unimplemented.
   - No Lock Screen (accessory) families are supported by the PoC widget.
   - No larger layout (subsequent meetings) exists.
7. **Platform facts already verified** (`docs/PLATFORM_VERIFICATION.md`): widget extension is embedded and system-launched in the iOS 26 simulator; WidgetKit budget ~40–70 refreshes/24 h for frequently viewed widgets with variable timing; `AlarmAttributes<Metadata>: ActivityKit.ActivityAttributes` and `AlarmConfiguration(countdownDuration:...)` exist in the SDK; "Countdown presentation requires an app widget extension — otherwise the system may unexpectedly dismiss alarms and fail to alert" (Apple docs, recorded as verified); current alarms are scheduled with `countdownDuration: nil` (`AlarmService.swift`), i.e. **no countdown presentation is in use today**.
8. **Unverified (PoC protocol, deferred by owner):** T5 (real widget timeline-provider / BG cadence) and T6 (extension-level EventKit/AlarmKit access). Both gate optional behaviors below.

---

## 3. Architecture overview

```
┌──────────────────────────── App target (sole writer) ────────────────────────────┐
│  AppCoordinator.reconcile()  →  core ReconciliationCoordinator                   │
│        │                                        │                                │
│        │ (after outcome)                        ▼                                │
│        │                    SyncSnapshot (v2) written atomically                 │
│        ▼                    into App Group container via SnapshotStore           │
│  WidgetCenter.shared.reloadAllTimelines()                                       │
│  .onOpenURL("meetingalarm://refresh") → reconcile()  ← FR-16 refresh entry point │
└──────────────────────────────────────┬───────────────────────────────────────────┘
                                       │ App Group: group.com.meetingalarm.ios.shared
                                       │ file: sync-snapshot.json (atomic, versioned)
┌──────────────────────────────────────▼───────────────────────────────────────────┐
│              MeetingAlarmWidget extension target (READ-ONLY)                     │
│                                                                                  │
│  MeetingAlarmWidgetBundle (@main)                                                │
│   ├─ NextMeetingWidget      systemSmall + systemMedium        (FR-16 compact)    │
│   ├─ UpcomingMeetingsWidget systemMedium + systemLarge        (FR-16 larger)     │
│   └─ LockScreenMeetingWidget accessoryRectangular + Inline    (FR-17)            │
│                                                                                  │
│  (Deferred, conditional: AlarmCountdownActivity — ActivityConfiguration<         │
│   AlarmAttributes> for the AlarmKit countdown presentation; FR-17 + physical     │
│   hardware testing. See §4.3.)                                                   │
└──────────────────────────────────────────────────────────────────────────────────┘
```

Principles (from the PRD, non-negotiable):

- **The app is the only scheduler and the only snapshot writer.** Widgets are read-only status views by default (§6.2). Reconciliation from the extension is not a core dependency and is gated on PoC T6 evidence (§9).
- **Widgets show cached truth with its age.** They never imply fresh verification; a static or "moving" countdown is never presented as a sync event (§5, §6.4).
- **No network, ever, from the extension** (PR-02). The only outbound user action is a local deep link that opens the app.
- **Purpose-limited data**: the snapshot contains what widgets render and nothing more (§6.3).

---

## 4. Widget targets and extensions — decisions and justification

### 4.1 Decision: keep ONE extension target, replace the PoC with production widget structs

- **No new target is required** for any of the three production widgets. WidgetKit hosts multiple `Widget` structs in a single `WidgetBundle` inside one app-extension; Home Screen families (`systemSmall/Medium/Large`) and Lock Screen accessory families (`accessoryRectangular/accessoryInline/accessoryCircular`, iOS 16.1+) are all families of the same extension point. The existing `MeetingAlarmWidget` target already has the correct entitlements (App Group), dependencies (MeetingAlarmCore, WidgetKit, SwiftUI), and Info.plist (`com.apple.widgetkit-extension`).
- **PoCWidget is replaced, not extended.** Its kind (`"PoCWidget"`), display name ("Meeting Alarm (PoC)"), and single-entry `.atEnd` timeline are validation scaffolding (its comments say so). Production widgets get their own kinds and files (§10.2). Because the PoC build was only ever installed on test devices during development and never shipped, removing its kind is acceptable; anyone who placed it sees "widget unavailable" until they re-add the production widget. (Flagged as an owner confirm item, §12.) **Superseded 2026-12-18:** a widget with a removed kind ignores taps, so `NextMeetingWidget` keeps the kind `"PoCWidget"`.
- **Why not a separate widget target per surface?** Extra targets mean duplicated entitlements/plist/signing for zero capability gain; XcodeGen churn and review surface with no benefit. One bundle, three widget kinds, one snapshot reader.

### 4.2 Decision: three widget kinds

| Kind (string) | Families | PRD | Content |
|---|---|---|---|
| `NextMeetingWidget` | `.systemSmall`, `.systemMedium` | FR-16 compact | Next meeting, estimated countdown, verified status/coverage, last-sync age, health/stale banners. Deep-link tap target. |
| `UpcomingMeetingsWidget` | `.systemMedium`, `.systemLarge` | FR-16 larger ("A larger layout may show subsequent meetings") | Next 3–4 verified meetings as rows + coverage/sync footer. |
| `LockScreenMeetingWidget` | `.accessoryRectangular`, `.accessoryInline` | FR-17 | Next meeting time + status; title only when the privacy setting allows. |

`.accessoryCircular` is deliberately omitted for MVP (lowest information density; time-only circular widgets cannot honestly show "status" per FR-17). Listed as an open question (§12).

### 4.3 Decision: NO AlarmKit countdown Live Activity in MVP (FR-17 conditional is not triggered)

FR-17: *"If countdown presentation is used, implement the required AlarmKit widget extension and test on physical hardware."*

- **Countdown presentation is not used today and should not be introduced by the widget work.** Alarms are scheduled with `countdownDuration: nil` (`AlarmService.schedule`), so no AlarmKit countdown UI exists to back. The widget "countdown" required by FR-16 is a *text estimate* rendered from the cached snapshot — not a live ActivityKit/AlarmKit presentation.
- **What the conditional would require if the owner ever wants it** (recorded so the decision is explicit, not forgotten):
  1. `AlarmConfiguration.countdownDuration` set to a non-nil duration at schedule time (core `AlarmScheduling` protocol change + coordinator decision — this touches alarm scheduling, i.e. the reliability core, not just widgets).
  2. An `ActivityConfiguration<AlarmAttributes<MeetingActivityMetadata>>` view inside the widget extension (`AlarmAttributes` conforms to `ActivityKit.ActivityAttributes` — SDK-verified), because Apple's docs (recorded in PLATFORM_VERIFICATION) state countdown presentation requires an app widget extension and *"otherwise the system may unexpectedly dismiss alarms and fail to alert."*
  3. **Physical-hardware testing** (FR-17 explicit; PRD §9 release gate: "simulator results alone are insufficient"): alarm presentation with countdown, stop/snooze interactions, locked/silent/focus conditions.
- **Risk note:** introducing countdown changes alarm presentation behavior on the reliability-critical path. PRD §2 lists "Live Activity/countdown presentation using AlarmKit-compatible widget extension where applicable" as MVP-adjacent but FR-17 makes it conditional on use; `IMPLEMENTATION_PLAN.md` Phase 5 already scopes it as "only if device-verified." **Recommendation: defer.** Ship honest static widgets first; revisit the Live Activity as a separate, hardware-gated project.

---

## 5. Snapshot / data model

### 5.1 Decision: evolve the existing v2 `SyncSnapshot` — no new schema, no version bump

The v2 contract already covers every field FR-16/FR-17 renders:

| Snapshot field | Widget use | PRD anchor |
|---|---|---|
| `generatedAt` | "Synced \<age\>" + staleness computation | FR-16 "last sync", §5 |
| `meetings[0]` (`nextMeeting`) | Next-meeting time, countdown estimate, fallback note | FR-16/FR-17 |
| `meetings[i].title: String?` | Title when shown; `nil` ⇒ generic label (privacy) | FR-17, PR-04 |
| `meetings[i].alarmVerified` | "Alarm verified" badge (always `true` in current snapshots — see §5.2) | FR-15/FR-16 |
| `meetings[i].isFallbackToStart` | Optional "armed at start" honesty note | FR-13 |
| `verifiedAlarmCount` | "N alarms verified" status line | FR-16 "verified alarm status" |
| `unscheduledCount` | Gap warning ("N meetings without alarms — open app") | FR-11/FR-15 |
| `coverageEnd` | "Coverage through \<date\>" | FR-16 "coverage" |
| `lastCalendarReadAt` / `lastReconciliationAt` | Shown in the larger widget footer / details; app health screen keeps the full detail | FR-15 |
| `health` | `.paused` → "Alarms paused"; `.needsAttention` → attention banner; `.stale` → age-only presentation | §5, FR-15 |
| `version` | Reader rejects unknown versions → honest empty state | §6.3 |

**Why no v3:** adding fields now would force a version bump, and the only candidate additions (an explicit `privacyMode` flag, a per-widget audience enum) are either already encoded (`title == nil` — see §5.4) or violate purpose-limitation (§6.3: store the minimum). The snapshot is written by the app and shipped *in the same .app bundle* as the widget extension, so app/widget version skew is effectively impossible outside development; the existing reject-unknown-version path (`SnapshotStore.read()` → `nil` → "Open the app to sync") is the correct migration story for any future bump.

**Bump policy (for the record):** any incompatible contract change ⇒ bump `SyncSnapshot.currentVersion`, ship app+widget together, readers reject older/unknown versions and show the empty state until the first reconcile rewrites. This is exactly how v1→v2 was handled (Slice 2 note in IMPLEMENTATION_PLAN).

**Amendment (owner directive 2026-12-18, §15.4):** grouped alarms need one additive field — `SnapshotMeeting.alarmGroupKey: String?` — which requires a **v3 bump** when that work lands. This is the only planned schema change; everything else in this document is v2-compatible.

### 5.2 Invariant: snapshot meetings are verified-only

The coordinator builds `snapshotMeetings` from `desired ∩ verifiedIDs` (`Coordinator.swift`), so every `SnapshotMeeting.alarmVerified` is `true` by construction and `meetings` is chronological/verified. Consequences the widget design must respect:

- The widget must NOT render an "unverified" state per meeting from the snapshot (the data cannot express it); unverified/gap information surfaces only as `unscheduledCount > 0` and `health == .needsAttention`.
- `verifiedAlarmCount` can differ from `meetings.count` (e.g., alarms verified outside the desired set, or horizon-rollout timing); widgets show the count as its own fact, never as "count of listed meetings."
- If this invariant ever changes (coordinator starts writing unverified meetings), the widget contract needs a real per-meeting state enum — a v3 decision, deliberately not pre-built.

### 5.3 Atomicity and stale-write safety

- **Atomic write (exists):** `SnapshotStore.write` uses `Data.write(options: .atomic)` (temp file + rename), so extension readers never observe a partial snapshot even if the app is killed mid-write. Covered by core tests (`SnapshotStoreTests`).
- **Single-writer invariant (the actual stale-write protection):** today only the app target writes `sync-snapshot.json`; widget extensions only read. With one writer there is no lost-update/stale-overwrite problem. **This invariant is part of the widget design contract and must be stated in code comments wherever the snapshot is written or read.**
- **If extension-assisted reconciliation is ever pursued** (gated on PoC T6, §9), the writer side must additionally gain: (a) a monotonic write token (e.g., reject a write whose `generatedAt` is older than the on-disk snapshot's, or a file lock around read-modify-write), and (b) reconciliation serialized against the app's coordinator domain. Specified here so the requirement is not discovered late; **not implemented, not a core dependency.**

### 5.4 Privacy encoding in the snapshot

- `SnapshotMeeting.title == nil` means "privacy-suppressed," unambiguously: the EventKit adapter normalizes empty/missing titles to `"(No title)"` (`CalendarService.normalize`), so a real titleless meeting never produces `nil`. The widget can therefore treat `nil` as "hidden by user preference" with no heuristic.
- The privacy preference is resolved **at write time by the app** (`ReconciliationConfiguration.snapshotShowsTitles`), so the snapshot is purpose-limited per audience: when hidden, the file itself contains no titles — the extension never possesses data it must redact. This is stronger than filtering in the widget and satisfies PR-04 ("use a generic/private title option for Lock Screen, widgets and alarms") at the data layer.
- **Flow:** Settings toggle → `SettingsStore.snapshotShowsTitles` → immediate `reconcile()` (already wired in `SettingsView`) → snapshot rewritten with/without titles → app calls `reloadAllTimelines()` (new, §8.2) → widgets re-render. Toggling privacy off→on takes effect at the next reconcile; the widget never caches titles across a toggle because it re-reads the file on every timeline render.

### 5.5 Purpose-limitation checklist (what the snapshot must never grow)

No attendee lists, locations, join URLs, calendar names, provider metadata, or free-text notes. `SnapshotMeeting.id` is an opaque occurrence key (already the case). If a future widget need appears to require any of these, the answer is "app screen, not snapshot" unless the owner explicitly re-scopes §6.3.

---

## 6. FR-16 — Home Screen widgets

### 6.1 `NextMeetingWidget` (compact) — families `.systemSmall` + `.systemMedium`

This is the PoC's production successor. Layout sketches (fictional fixture data only, per PRD §5):

**systemSmall**

```
┌─────────────────────────┐
│ MEETING ALARM           │  ← caption, secondary
│ Design Sync             │  ← title (or "Meeting" when privacy-hidden)
│ 10:30                   │  ← meetingStart, title3 bold
│ Starts in ~25 min       │  ← ESTIMATE (computed at render, §6.4)
│ ✓ Alarm verified        │  ← green, icon + text (never color alone)
│ 3 alarms · thru Dec 25  │  ← verifiedAlarmCount · coverageEnd
│ ⚠ Synced 7 h ago        │  ← orange when stale (> threshold)
└─────────────────────────┘
   whole widget = widgetURL deep link (refresh entry point)
```

**systemMedium** — same facts, two columns: left = next meeting block; right = status column (verified count, coverage end, unscheduled-gap warning, last-calendar-read vs last-reconciliation age), plus a stronger stale/attention banner. Medium is also the fallback rendering when small content overflows (Dynamic Type / large accessibility sizes: truncate gracefully, never clip the age line — the age line is mandatory).

**Content state matrix (all widgets share this logic; it lives in one pure, testable function — see §10.3):**

| Condition | Rendering |
|---|---|
| No snapshot (absent/corrupt/unknown version/container missing) | "Open the app to sync" + one-line hint. Never fabricate data. |
| Nothing left today, meetings on later days (since 2026-12-19) | The next meeting under its day ("Tomorrow", "Monday", or "Sat, Dec 26" a week ahead), on the plain card, never the indigo one. Medium adds the two after it; large lists the coming days, as many rows as fit. Another day's meeting must never read as today's. |
| Nothing in the next 7 days | "No more meetings today" and "Nothing in the next 7 days" + synced age. The second line is left out when the data is old or the last check failed. Lock Screen: "No more meetings". |
| `health == .paused` | "Alarms paused" banner (pause icon + text); next meeting still shown if any; no "verified" claim. |
| `health == .needsAttention` | Attention banner "Needs attention — open app"; gaps surfaced via `unscheduledCount`. |
| `unscheduledCount > 0` | "N meeting(s) without alarms — open app" (gap honesty, FR-11/FR-15). |
| Snapshot older than staleness threshold (default 6 h, PoC value; §12) | Orange "Data may be stale" + true age. Age line ALWAYS visible regardless of staleness. |
| `next.isFallbackToStart` | Small "armed at start" note (FR-13 honesty) — medium/large layouts; omitted in small if space-constrained (the note is not a correctness claim). |
| Privacy-hidden titles | Generic label "Meeting" (never blank, never a placeholder that looks like a title). |

### 6.2 `UpcomingMeetingsWidget` (larger) — families `.systemMedium` + `.systemLarge`

FR-16: "A larger layout may show subsequent meetings."

```
┌───────────────────────────────────────────┐
│ NEXT MEETINGS                  ✓ 12 armed │
│ 10:30  Design Sync            ✓           │
│ 12:00  1:1 (Alex)              ✓           │
│ 14:30  Roadmap Review          ✓           │
│ 16:00  Customer Call (fallback)✓           │
│ ─────────────────────────────────────────  │
│ Coverage through Dec 25 · Synced 2 h ago   │
└───────────────────────────────────────────┘
```

- Rows = `meetings[0..<n]` (3 in medium, up to 5–6 in large, bounded so rows never shrink below legibility).
- Per-row check glyph = `alarmVerified` (always true per §5.2) — the glyph means "this meeting's alarm is verified in AlarmKit state," consistent with FR-15.
- Title column obeys the same privacy rule (`nil` → "Meeting").
- Footer: `coverageEnd`, `verifiedAlarmCount`, synced age; gap warning if `unscheduledCount > 0`.
- This widget is optional placement — a user who only wants the compact view installs only `NextMeetingWidget`. Both share the same reader and state logic.

### 6.3 Family mapping rationale

- `.systemSmall`/`.systemMedium` (compact): the FR-16 "compact" requirement; small is the glanceable next-meeting card, medium adds the status column. Matches the PoC's validated families, so simulator/device rendering risk is lowest.
- `.systemLarge` (larger): the natural home for the subsequent-meetings list; `.systemMedium` variant keeps the list usable for users who don't use large widgets.
- `.systemExtraLarge`/`.systemExtraLargePortrait`: **not supported in MVP** (iPad/foldable-class surfaces; PRD §2 puts companion/large-screen work post-MVP; the app already adapts its own UI via size classes — widgets get this later if needed). Recorded as a deliberate omission, not an oversight.

### 6.4 The countdown, shown honestly (FR-16 + §5 + §6.4)

Rules, in order of importance:

1. **Never render text that depends on the current time as a fixed string.** iOS redraws a widget only at timeline entries and may be late. Until 2026-12-18 the countdown was a string with entries every 5 minutes, so it said "in 5 min" right up to the start.
2. The countdown is **live system text with units** ("Starts in 2 hr, 20 min", "Starts in 24 minutes", "Starts now"), never "24:59", which reads as a time of day. It is rounded up to the minute and measures to the meeting's start. At the start, an entry moves the widget on to the next meeting.
   **The start time appears once.** An alarm at the start is only a bell. Words are added only when they say more: "Alarm 5 min before", "Alarm off", "Paused" (only a pause keeps it silent), "No alarm set".
3. **The age line is mandatory in every state** ("Checked 2 hours ago", from `generatedAt`), and also updates by itself. A widget that shows a countdown without its sync age violates §5.
4. **Never imply fresh verification from the countdown.** No "live", no pulsing/animating treatment, no "updating…" affordances. The verified badge refers to AlarmKit-verified alarm state at last reconciliation — the widget says what it knows and when it knew it.
5. This mirrors the in-app convention (`NextMeetingCard` labels its countdown "decorative (FR-16)"); the widget applies the same standard with less space: estimate + age + verified-at-reconciliation, nothing more.

### 6.5 Logging in the widget extension (PR-05)

- The extension logs **nothing containing snapshot content**. If any diagnostic logging is added (e.g., for T5 cadence measurement), it follows the existing `AlarmLog` sanitization rule: counts, kind strings, timestamps, statuses — never titles, times-of-meeting are borderline but prefer counts/ages only.
- No new log categories are introduced by widgets; T5 instrumentation (when run) reuses `AlarmLog` with a `widget` category if the owner wants provider-invocation traces.

---

## 7. FR-17 — Lock Screen widget

### 7.1 `LockScreenMeetingWidget` — families `.accessoryRectangular` + `.accessoryInline`

Accessory widgets render in the system's monochrome/tinted Lock Screen treatment — **status must be conveyed by symbol + text, never color alone** (this also satisfies §5 accessibility for the main widgets).

**accessoryRectangular** (primary):

```
┌────────────────────────────┐
│ 10:30        ✓ VERIFIED    │   ← time large; status glyph+word
│ Design Sync                │   ← title, or "Meeting" when privacy-hidden
│ Synced 2 h ago             │   ← age (tiny; omitted only if it crowds the time)
└────────────────────────────┘
```

**accessoryInline** (single line, for tight Lock Screen layouts):

```
10:30 Design Sync · alarm verified        (titles shown)
10:30 Meeting · alarm verified            (privacy-hidden)
10:30 No verified alarms                  (empty)
Alarms paused                             (paused)
```

**State handling** (mirrors §6.1 matrix, reduced to what fits):

| Condition | Rectangular | Inline |
|---|---|---|
| No snapshot | "Open app to sync" | "Open app to sync" |
| No meetings | "No verified alarms" | "No verified alarms" |
| Paused | pause glyph + "Paused" | "Alarms paused" |
| Needs attention / gaps | alert glyph + "Open app" | "Needs attention" |
| Stale (> threshold) | age shown; "stale" word if space | age only |
| Privacy-hidden | "Meeting" | "Meeting" |

- The Lock Screen widget is a **status view only** — no deep link needed (Lock Screen taps open the app by system behavior; a `widgetURL` may still be attached for consistency, harmless).
- FR-17's "next meeting's time and status" is exactly time + verified/paused/attention state; the design adds the age line because §5's honesty rule applies to all widget surfaces.

### 7.2 Private-title handling on Lock Screen

Same mechanism as §5.4 — the snapshot carries `title == nil` when the preference is off, so the Lock Screen widget renders "Meeting" (rectangular) / "Meeting" (inline). No widget-side redaction logic exists to get wrong: **the data is already minimal when it leaves the app.** This satisfies FR-17 ("hide sensitive titles by user preference") and PR-04 with one shared code path across all three widgets.

### 7.3 The AlarmKit widget extension question (FR-17 conditional) — answered

See §4.3. Summary: **not required for MVP** because countdown presentation is not used (`countdownDuration: nil`); if the owner later opts in, it requires (1) a core scheduling change, (2) an `ActivityConfiguration<AlarmAttributes>` view in this same extension target, and (3) **mandatory physical-hardware testing** per FR-17 and the PRD §9 release gate. The design explicitly does not schedule that work into the widget phases.

---

## 8. Refresh strategy

### 8.1 The honest budget (PRD §6.4, verified)

- WidgetKit's system-driven refresh budget for frequently viewed widgets is ~40–70 timelines/24 h with **variable timing**; a visible widget does not execute continuously; rarely viewed widgets get less. PoC T5 (deferred) will measure actual invocation rates for this app's widgets — until then, no cadence claims are made anywhere in UI or copy.
- Consequence: **widget freshness is primarily app-driven**, not OS-driven. The design leans on that.

### 8.2 App-driven reloads (the primary mechanism) — new app-side behavior

- After **every successful `reconcile()`** (foreground, BG task, manual, post-permission, post-settings), the app calls `WidgetCenter.shared.reloadAllTimelines()`. This covers: reconcile completion, privacy toggle, pause/resume, calendar-selection changes, lead changes — all of which already funnel through `AppCoordinator.reconcile()` or settings writes that trigger it.
- Reload is best-effort and OS-throttled (Apple may defer it); the design does not promise instant updates and the UI copy never claims them. Calling from a BG task is allowed but best-effort — same honesty.
- `reloadAllTimelines()` (not per-kind) for MVP: three kinds is few, and it avoids kind-name coupling between app and extension. Per-kind reload is a possible optimization, not a requirement.

### 8.3 Timeline policy inside the extension

Each provider returns a small, boundary-aligned timeline instead of the PoC's single `.atEnd` entry:

```
entries:
  1. now                          → current rendered state
  2. each meetingStart today      → the next meeting takes its place
  3. each alarm, end of a pause   → alarm status flip
  4. generatedAt + staleThreshold → stale-banner flip
  5. midnight                     → the new day
policy: .atEnd
```

- Entries are generated from the snapshot at provider time; no entry is scheduled beyond the next meaningful boundary. This keeps timeline size minimal (budget-friendly) while letting the widget transition correctly between renders without OS help.
- The provider **reads the App Group snapshot only** — it never triggers reconciliation, never touches EventKit/AlarmKit (§9).

### 8.4 Refresh action / deep link (FR-16 requirement)

FR-16: "Offer a refresh action or deep link that triggers refresh in the app." Design: **deep link**, the simplest mechanism that satisfies the requirement without App Intents:

- All Home Screen widgets attach `widgetURL(URL(string: "meetingalarm://refresh")!)` to their root view (tapping anywhere opens the app).
- App `Info.plist` gains a `CFBundleURLTypes` entry for scheme `meetingalarm` (proposed diff, §10.4).
- `MeetingAlarmApp` gains `.onOpenURL`: on `meetingalarm://refresh`, run `AppCoordinator.shared.reconcile()` (the normal, serialized path — permissions checked, snapshot rewritten, reloads fired). The app may also deep-link to the Sync health screen later; MVP keeps one host.
- This matches PRD §6.2: "A user interaction on a widget should trigger the appropriate supported app intent **or open the app and reconcile**." The deep-link path is the "open the app and reconcile" branch — supported today, no extension capabilities required.
- **Optional future (open question §12):** an App Intents button inside the widget (`Button(intent:)` / `AppIntentConfiguration`) for a visible "Refresh" control. It adds an App Intents surface and execution-context questions for marginal gain over tap-to-open; deferred.

### 8.5 Staleness / age display (the honesty contract)

- Threshold: **6 h default** (PoC value, owner-confirmable §12), applied as presentation policy in the widget layer (`snapshot.isStale(referenceNow:maxAge:)` already separates policy from data).
- The age line ("Synced \<relative\>") is rendered in every state of every widget (§6.1, §6.4, §7.1). Stale ⇒ additionally an orange warning. The widget never hides age to make data look fresher.
- "Last calendar read" vs "last reconciliation" distinction (FR-15) lives in the app's health screen and the larger widget footer; the compact widget shows the single synced age to stay glanceable.

---

## 9. Read-only vs reconcile-from-widget (PRD §6.2 decision)

**Default (this design): widgets are read-only status views with an explicit refresh entry point** (the §8.4 deep link). Rationale, per PRD:

1. §6.2 permits timeline-refresh reconciliation **only if** the PoC verifies extension calendar access, AlarmKit authorization, shared identity, execution time, and safe scheduling — i.e., PoC T6, which has not run (deferred by owner decision, per IMPLEMENTATION_PLAN Phase 3 note).
2. "Do not make this a core dependency" — a design where widgets depend on extension-side reconciliation would violate the PRD's reliability priority (priority #1) for a convenience feature.
3. The app already reconciles on launch/foreground/BG/manual (§6.2 triggers), and §8.2's reloads keep widgets current whenever the app runs at all. The marginal value of extension-side reconcile is low; its risk (duplicate scheduling races, protected-data failures while locked, 30 s-class execution limits in extensions) is high.

**If T6 ever verifies extension capabilities** (recorded path, not planned work): the extension could run the *same* core coordinator with shared ownership stores; required safeguards before that becomes acceptable: single-writer stale-write protection (§5.3), serialized execution against the app's coordinator domain, and honest failure reporting. Even then it remains an *aid*, never the primary scheduler.

---

## 10. Integration, migration, and proposed changes

### 10.1 What the app must write, and when (summary of existing behavior the design relies on)

- The app writes `SyncSnapshot` (v2) into the App Group container at the end of every reconcile (already implemented, `Coordinator` §6.3.7) — atomically, verified-only, title-suppressed per preference.
- **New (proposed):** after each reconcile outcome and after privacy/pause/settings changes, call `WidgetCenter.shared.reloadAllTimelines()` from `AppCoordinator` (main-actor hop). This is the only app-side change strictly required for widgets to feel current.

### 10.2 Widget target file layout (proposed, design-stage)

```
MeetingAlarmWidget/
  MeetingAlarmWidgetBundle.swift   // @main WidgetBundle: all three widgets
  SnapshotReading.swift            // App Group container lookup + SnapshotStore.read()
                                   // + staleness policy constant + state-matrix logic
                                   // (pure functions, preview-friendly)
  NextMeetingWidget.swift          // FR-16 compact (systemSmall/Medium)
  UpcomingMeetingsWidget.swift     // FR-16 larger (systemMedium/Large)
  LockScreenMeetingWidget.swift    // FR-17 (accessoryRectangular/Inline)
  (PoCWidget.swift removed — replaced by the above)
```

All three share `SnapshotReading` so the state matrix (§6.1/§7.1) exists once. Previews use fictional fixtures only (PRD §5), matching the existing preview convention in `MeetingAlarm/UI/Shared.swift`.

### 10.3 Testability notes (design-stage, for the implementer)

- The state-matrix logic (snapshot → what to show) should be a pure function over `SyncSnapshot?` + injected `now` + threshold, unit-testable on the host (Swift Testing, per PRD §9) — same pattern as the core package. Widget *views* stay thin.
- Snapshot contract tests already exist (`SnapshotStoreTests`, `SyncSnapshotTests`); the widget work adds rendering-state tests, not new contract tests, unless §5.1's "no v3" decision is revisited.

### 10.4 PROPOSED project.yml / Info.plist diffs (NOT applied — XcodeGen is the source; never edit .xcodeproj directly)

Only one change is required: the app's URL scheme for the refresh deep link.

```diff
--- a/project.yml
+++ b/project.yml
@@ MeetingAlarm target, info.properties @@
         BGTaskSchedulerPermittedIdentifiers:
           - com.meetingalarm.ios.refresh
+        CFBundleURLTypes:
+          - CFBundleURLName: com.meetingalarm.ios
+            CFBundleURLSchemes:
+              - meetingalarm
         UILaunchScreen: {}
```

- **Widget target: no project.yml changes.** Same target, same entitlements, same Info.plist (`com.apple.widgetkit-extension` already set); new widget structs and families need no manifest changes.
- **No new entitlements** (App Group already present in both targets); **no new dependencies**; **no network** (PR-02 — the URL scheme is a local app-open, not a network request).
- If the deferred AlarmKit Live Activity (§4.3) is ever approved, it lands in the same widget target — still no project.yml change (ActivityConfiguration is part of the existing WidgetKit extension point).

### 10.5 Migration

- **PoC → production:** remove `PoCWidget.swift`; add the three production widgets to the bundle. The old `"PoCWidget"` kind disappears from the gallery on test devices that installed the PoC build (never shipped; acceptable — owner confirm §12). No snapshot migration needed (v2 unchanged; same file, same schema).
- **App/widget coupling:** both ship in one `.app` bundle; users cannot version-skew them. The reject-unknown-version path covers any future schema bump during development.

---

## 11. Testing: simulator-verifiable vs physical-hardware

Per the project's PoC protocol ("simulator results are recorded but never count as alarm-delivery evidence") and PRD §9:

### Simulator-verifiable (build + UI + logic)

- All three widget kinds render correctly in every state of the §6.1/§7.1 matrix (widget gallery + previews; the iOS 26 simulator already embeds and system-launches the extension — PLATFORM_VERIFICATION).
- Snapshot read path through the App Group container from the extension (read/write, atomicity, unknown-version rejection).
- `reloadAllTimelines()` effect: reconcile in app → widget re-renders (verifiable via gallery refresh + timeline provider logs).
- Deep link: `xcrun simctl openurl booted meetingalarm://refresh` → app launches → reconcile runs → snapshot updated.
- Privacy mode: toggle off → snapshot contains no titles (file inspection + core test) → widgets render "Meeting".
- State-matrix pure-function unit tests (host, Swift Testing).
- Timeline provider entry generation (boundaries, policy) via instrumented logs.

### Physical-hardware required (cannot be claimed from simulator)

- **AlarmKit countdown Live Activity presentation** — only if §4.3 is ever approved (FR-17 explicit: "test on physical hardware"; PRD §9: simulator insufficient).
- **Lock Screen accessory widget final visual verification** on a real device (tint/monochrome rendering, size behavior across Lock Screen layouts) — simulator approximates; device confirms.
- **Real widget timeline-provider invocation cadence and BG refresh behavior** (PoC T5, deferred) — needed before any cadence claim in docs/UI.
- **Extension capabilities** (PoC T6) — only if reconcile-from-widget is ever reconsidered (§9).
- Alarm delivery itself under lock/silent/focus (existing T2 matrix; unaffected by widget work but part of the same release gate).
- **Grouped alarms (§15.3/§15.7):** one alarm firing for an overlapping block; multi-name title rendering in banner (unlocked) and full-screen (locked) presentation; truncation with 4+ long names; stop/snooze on a group alarm; upgrade transition (singletons keep alarms, overlaps re-arm into groups without duplicates). PoC protocol T3's same-instant trial becomes this verification.

---

## 12. Open questions for the owner (one at a time, per PRD §10 convention; recommendations included)

1. **Lock Screen families:** rectangular + inline (recommended, as designed) vs. also adding `.accessoryCircular`? *Recommendation: rectangular + inline for MVP; circular adds a time-only variant that can't honestly show "status."*
2. **Larger-layout families:** medium + large (recommended) vs. medium-only? *Recommendation: medium + large — large is the natural list surface; both come from the same widget struct.*
3. **Refresh action form:** deep link only (recommended for MVP, §8.4) vs. also an App Intents in-widget button? *Recommendation: deep link now; App Intents button only if users/tests show tap-to-open is unclear.*
4. **Staleness threshold:** keep 6 h (PoC value)? *Recommendation: keep 6 h; revisit after T5 cadence data exists.*
5. **PoC widget kind removal:** confirm acceptable for test devices (§10.5)? *Recommendation: yes — PoC was never shipped.*
6. **AlarmKit countdown Live Activity:** defer (recommended, §4.3) or commit to MVP with hardware testing? *Recommendation: defer — it touches alarm scheduling (reliability core) and needs physical-device validation; ship honest static widgets first.*
7. **Deep link scheme name:** `meetingalarm://` (proposed)? Any naming preference before Info.plist is finalized? *Low stakes; reversible.*
8. **Overlap grouping rule (§15.1):** confirm the chosen rule — transitive overlap clustering (half-open intervals + same-instant grouping; back-to-back meetings do NOT group; a chained block 9–10 / 9:30–10:30 / 10–11 becomes ONE alarm at 9:00). Alternative: only meetings overlapping the block's earliest start (splits chained blocks). *Recommendation: transitive clustering — matches "back-to-back meetings" reality and the owner's "overlap in time" wording.*
9. **Group fire time (§15.1):** confirm the group alarm fires at the EARLIEST member's resolved alarm moment (never later than any member's request). Alternative: fire at each member's own moment (would violate "only one alarm fires"). *Recommendation: earliest — the only rule consistent with the directive.*
10. **Alarm-title name caps (§15.3):** proposed guardrails — truncate each title to 24 chars, join at most 4 names with " · ", then "+N more". AlarmKit documents no title-length limit, so these are our own sanity caps; exact values are tuning knobs. Confirm or adjust. *Recommendation: keep as proposed; verify rendering on device (T3) before finalizing.*
11. **Private mode and alarm titles (§15.3):** PR-04's generic-title option should also apply to the ALARM presentation (group alarm shows "Meeting" instead of names when the toggle is off). Confirm this extension of the toggle's meaning (it currently governs widget snapshots only). *Recommendation: yes — PR-04 explicitly lists alarms.*
12. **Group stop semantics (§15.2.7):** stopping a group alarm records a `.stopped` dismissal for EVERY member (one stop dismisses the whole block; no member is individually rearmed). Confirm. Alternative: per-member dismissal would require re-arming the remaining members — contradicting "only one alarm fires." *Recommendation: whole-block dismissal.*
13. **Snapshot v3 for grouping (§15.4):** approve the additive `alarmGroupKey` field + version bump (recommended), or the zero-schema fallback (widgets group by equal `alarmDate`, with the rare distinct-alarm-merge imprecision). *Recommendation: v3 — the contract's strict versioning exists precisely for this.*

---

## 13. Phased implementation plan

**Phase G0 — Grouped alarms, alarm-side FIRST (owner directive 2026-12-18, §15)**
- Core (TDD, host): `AlarmGroupBuilder` clustering (§15.1 rule + worked-example fixtures), `PlannedAlarmGroup`, `groupAlarmID` identity, `OwnershipRecord` 1-to-many + legacy decode, planner-on-groups, coordinator grouping step + group-identity snapshot verification + whole-block stop dismissal.
- App: `AlarmService.schedule` joined/capped title (or generic in private mode — pending §12.11), metadata member IDs; agenda "Shares one alarm" indication.
- Snapshot v3 (`alarmGroupKey`) if §12.13 approves v3; otherwise widget-side grouping by `alarmDate` fallback.
- Verification: host unit tests + coordinator DI-fake scenarios (no hardware); **device pass required** for group fire/presentation/stop/snooze + upgrade transition (§11, PoC T3).
- Rationale for going first: the widget's grouped rows (§15.4) consume what G0 produces; building widgets against per-occurrence data would mean rework. G0 is also the only phase that touches the reliability core, so it gets the full TDD + device-treatment budget.

**Phase W1 — FR-16 compact + refresh plumbing (first widget phase, highest value)**
- Replace PoCWidget with `NextMeetingWidget` (systemSmall/Medium) sharing one state-matrix function; grouped rows per §15.4 (depends on G0).
- App-side: `reloadAllTimelines()` after reconcile; `onOpenURL` deep link + proposed `CFBundleURLTypes` diff (§10.4).
- Timeline entries per §8.3; age line + stale banner per §8.5.
- Verification: simulator (widget gallery all states incl. grouped rows, deep link via simctl, reload effect, privacy-mode rendering) + host unit tests for the state matrix. *No hardware needed.*

**Phase W2 — FR-17 Lock Screen**
- `LockScreenMeetingWidget` (accessoryRectangular + Inline), privacy rendering, state matrix reuse, grouped-row inline format.
- Verification: simulator for logic/rendering; **device pass for final Lock Screen visual** (§11). *Small hardware step.*

**Phase W3 — FR-16 larger layout**
- `UpcomingMeetingsWidget` (systemMedium/Large) with subsequent-meeting rows (grouped) + footer.
- Verification: simulator. *No hardware needed.*

**Phase W4 (conditional, separately approved) — PoC T5/T6 device measurements**
- Run the deferred protocol trials to measure widget cadence and extension capabilities; only then consider cadence claims or reconcile-from-widget (§9). *Hardware required.*

**Phase W5 (conditional, owner decision §12.6) — AlarmKit countdown Live Activity**
- Only if approved: core scheduling change + `ActivityConfiguration<AlarmAttributes>` + full physical-hardware test matrix (FR-17, PRD §9). *Hardware mandatory; touches the reliability core — treat as its own project.*

Ordering rationale: G0 lands the owner's alarm-side directive before widget work consumes it (and isolates the only reliability-core change); W1 delivers the PRD's primary widget promise plus the refresh entry point with zero new platform risk; W2/W3 are additive surfaces on the same snapshot reader; hardware-gated items are quarantined at the end so they never block the shipped widget work — except G0's device pass, which is a release gate for the grouping feature itself.

---

## 14. Risks and honest limitations (carried from PRD §6.4 into the widget contract)

- Widget updates are OS-throttled and app-driven; no freshness SLA is claimed or implied anywhere in widget copy.
- The countdown is an estimate from cached data; it is never presented as live, and the age line always accompanies it.
- Lock Screen rendering fidelity is confirmed on device, not assumed from simulator.
- No widget behavior depends on extension-side EventKit/AlarmKit access (unverified until T6).
- The snapshot remains purpose-limited: if a future widget need exceeds it, the answer is an app screen or an explicit owner re-scope of §6.3 — not snapshot bloat.
- Grouped alarms (§15) add: title-staleness on calendar rename for single-meeting alarms (pre-existing limitation), a one-time re-arm of overlapping groups on upgrade, and mandatory device verification of multi-name alarm presentation.

---

## 15. Overlapping / simultaneous meetings — grouped alarms (owner directive 2026-12-18)

**Scope flag:** this section goes beyond widgets. It designs the **alarm-side** behavior (MeetingAlarmCore + app adapters) and the **widget-side** presentation together, per the owner directive:

> 1. Only ONE alarm fires for 2+ overlapping meetings (not one per meeting).
> 2. The alarm displays the names of all overlapping meetings.
> 3. The widget shows the names of the overlapping meetings.

PRD alignment: PRD §4 ("Meeting eligibility and conflicts") already anticipated this — "if the system cannot reliably present all of them, use a verified grouped-alarm strategy with a clear list of affected meetings. Never silently drop a meeting." The owner directive **chooses the grouped strategy up front** (rather than waiting for T3 evidence that AlarmKit can't present concurrent alarms), and expectations 1–3 satisfy "clear list of affected meetings" + "never silently drop." PRD §4's "preserve one logical alarm association per occurrence" is honored: every occurrence keeps its association (ownership records map one alarm → many occurrences; agenda lines stay per-occurrence).

### 15.1 (a) Aggregation rule — decision and semantics

**Decision (owner, 2026-12-19; replaces the 2026-12-18 overlap rule): meetings share an alarm only when they are due to ring at the same moment. Overlapping meetings that ring at different moments each keep their own alarm.**

The first rule grouped meetings that overlapped, chained through each other, and rang once at the earliest. With meetings in a chain, one 10:00 alarm then covered meetings at 10:00, 10:30, 11:00 and 11:30, and a day-long event silenced a whole week. Any text below about overlapping blocks means meetings that ring together.

- The alarm moment decides, not the start: with a 10-minute lead, a 10:10 meeting rings together with a 10:00 meeting that rings at its start.
- A meeting with several alarms can share one of them and ring alone for the others. Widgets put two meetings in one row only when their next alarm is shared.
- **Pipeline placement (ordering is load-bearing):** eligibility (FR-04) → timing (FR-03/FR-13, per occurrence) → overrides/dismissals (FR-07/FR-08 — `OverrideApplicator` already removes disabled/stopped occurrences) → **grouping** → identity → diff/reconcile. Grouping therefore operates on *resolved, non-skipped* desired alarms:
  - Already-started occurrences (FR-13 skip) never join a group — no historical bursts.
  - A member the user turned off (`.disabled`) or stopped (`.stopped`) is already removed → it neither fires nor appears in the alarm title. If removing it splits the block, the remainder re-forms groups (possibly two alarms) — honest and composable with FR-08.
  - All-day/canceled/declined/excluded occurrences never reach grouping (eligibility runs first).
- **Determinism (project convention):** members are sorted by `(startDate, endDate, id)`; same input → same groups → same identities → idempotent reconciles (FR-12). Clustering is a pure function in core, host-testable without any platform import.

**Worked examples (fixtures for the unit tests):**

| Scenario | Result |
|---|---|
| A 9:00–9:30, B 9:00–10:00 (same start) | 1 group, fires 9:00 (lead 0), title "A · B" |
| A 9:00–10:00, B 10:00–11:00 (back-to-back) | 2 alarms (9:00, 10:00) |
| A 9:00–10:00, B 9:30–10:30, C 10:00–11:00 (chain) | 3 alarms (9:00, 9:30, 10:00) |
| A 9:00–10:00, B 8:00–9:00 (B ends as A starts) | 2 alarms |
| A 9:00–10:00, B 9:00–10:00, user disables B's alarm (FR-08) | 1 singleton alarm for A (B removed before grouping) |
| A 9:00–10:00, B 9:30–10:30; A cancelled | 1 singleton alarm for B at 9:30 |
| Group member already started at reconcile time (FR-13) | Skipped member excluded from group; rest groups normally |

### 15.2 (a cont.) Identity, ownership, and reconciliation changes — ALARM-SIDE (core + adapters)

Current state (verified in code): `AlarmPlanBuilder` produces one `PlannedAlarm` per occurrence; `AlarmIdentity.alarmID(occurrenceID:alarmDate:)` derives a deterministic v8 UUID per occurrence (SHA-256 over `namespace + occurrenceID + "|" + alarmDate`); `OwnershipRecord` maps `alarmID → occurrenceID` (singular); `ReconciliationPlanner` diffs per occurrence; the coordinator verifies snapshot meetings via the per-occurrence identity.

Required changes (design-level inventory — TDD per project convention, all pure logic host-testable):

1. **New core type `PlannedAlarmGroup`**: `{ members: [PlannedAlarm] (sorted), alarmDate: Date (min), presentedTitle: String, identity: UUID }`. New pure `AlarmGroupBuilder.group(desired:) -> [PlannedAlarmGroup]` implementing §15.1.
2. **New identity derivation**: `AlarmIdentity.groupAlarmID(memberIDs: [String] sorted, alarmDate: Date, titleFingerprint: String)` — SHA-256 over a NEW namespace (`com.meetingalarm.alarm-identity/v2|group|` + sorted member IDs + fire date + fingerprint of the presented title), same RFC 9562 v8 stamping. Rationale for including the title fingerprint in the identity:
   - Membership change (member cancelled/moved/added) → new identity → old group alarm cancelled via the replace path, new one scheduled (schedule-first, cancel-after — FR-12 ordering preserved, no gap, no duplicates).
   - Presented-content change (calendar rename, or the privacy toggle switching titles to generic) → new identity → the alarm is re-armed showing the CURRENT names. Without this, a renamed meeting's group alarm would fire with stale names (the identity today is membership+date only).
   - Idempotency is preserved: same content → same UUID → restart-safe (FR-12's core guarantee).
3. **Single-meeting alarms keep the existing v1 identity** (`alarmID(occurrenceID:alarmDate:)`, unchanged). Justification: device evidence shows ownership continuity matters (device test: 57→56→55 verified across architecture switches); fingerprinting singletons would mass-re-arm every existing alarm on upgrade for no benefit the owner directive requires (the directive is about overlaps). Consequence, documented honestly: single-meeting alarms keep the pre-existing "stale title on calendar rename until next identity change" limitation — out of scope for this directive.
4. **`OwnershipRecord` becomes 1-to-many**: `occurrenceID: String` → `occurrenceIDs: [String]` (decode fallback: legacy single-ID records decode as one-element arrays; ownership data on test devices migrates implicitly on first save). AlarmID remains the diff key, exactly as today.
5. **`ReconciliationPlanner` operates on desired groups** instead of per-occurrence `PlannedAlarm`s:
   - Desired group with no owned record → `.schedule`. Owned but unregistered (lost) → re-arm (`.schedule`, same deterministic ID). Owned and registered and identity matches → `.keep`. Owned record whose identity is no longer desired → `.cancel` (stale group / split block / removed member).
   - **Capacity**: one slot per GROUP registration (aggregation strictly reduces AlarmKit pressure; the ≥57-alarms device data point remains valid as an upper bound). Overflow → whole groups are `unscheduled`, nearest-first — and the coordinator maps an unscheduled group to ALL its member occurrence IDs for honest gap reporting (`unscheduledOccurrenceIDs`, AgendaLine "No alarm — gap" per member). A partial group is NEVER presented as armed (FR-11/FR-15).
6. **Coordinator pipeline**: insert grouping after `OverrideApplicator.resolve`, before `ReconciliationPlanner.plan`. Snapshot construction changes: a member is verified iff its GROUP alarm's identity is in `registeredAlarmIDs()` (the current per-occurrence `AlarmIdentity.alarmID(occurrenceID:)` verification at snapshot build time no longer applies to grouped members). `verifiedAlarmCount` counts ALARMS (a group counts once) — the widget's "N alarms verified" line stays truthful; on calendars with overlaps this number will be lower than the meeting count (semantic change, not a regression — document in release notes).
7. **FR-07 stop handling for groups**: the observer's `DismissalDetector` works on alarm IDs (unchanged). When a group alarm disappears without our cancel, the coordinator maps alarmID → ownership record → **records a `.stopped` dismissal for EVERY member occurrence** (otherwise the next reconcile would re-arm the group for the remaining members, violating "stopped ⇒ never rearm"). Design decision: one stop dismisses the whole block — the group alarm is the only alarm those members have. Flagged for owner confirmation (§12.12). Snooze is unchanged (re-fires the same alarm — T3 assumption).
8. **FR-08 toggle within a group**: disabling a member removes it before grouping (§15.1); the block re-forms (possibly splitting into two alarms). Toggling it back re-aggregates. Deterministic identities make both directions safe.
9. **Upgrade/migration behavior**: on first reconcile after this ships, existing singleton alarms are untouched (v1 identity); existing *overlapping* meetings re-arm once (old per-occurrence alarms cancelled via the normal stale-record path, new group alarms scheduled schedule-first). No duplicates, no mass re-arm, ownership continuity for singletons preserved.
10. **T3 protocol note**: PoC protocol T3 currently frames "two events at the same instant" as a strategy-CHOICE test. With the owner directive, the grouped strategy is chosen; T3's same-instant trial becomes verification of group-alarm fire/presentation/stop/snooze behavior instead.

### 15.3 (b) Alarm presentation — ALARM-SIDE (app AlarmKit adapter)

What AlarmKit actually allows (verified in the installed SDK interface + PoC evidence — no invented capabilities):

- The alarm's displayed text comes from `AlarmPresentation.Alert(title: LocalizedStringResource, …)` (iOS 26.1 init; the 26.0-compatible `stopButton:` variant already branched in `AlarmService.makeAttributes`). **No documented title-length limit exists in the SDK**; rendering is system-controlled.
- Observed presentations (device tests T1/T2): unlocked → top-of-screen banner (app name + title + time); locked → hypothesized full-screen system-alarm UI (owner decision: assume, verify later). Multi-name titles are UNTESTED in both presentations.

Design:

- **Format**: member titles joined with `" · "` in chronological order: `Design Sync · 1:1 with Alex · Roadmap Review`.
- **Length guardrails (proposal — exact values are open question §12.10):** truncate each member title to 24 characters (ellipsis), join at most 4 names, append `" +N more"` beyond that. Rationale: we cannot promise AlarmKit renders arbitrarily long titles; capping keeps the banner/full-screen presentation sane without mid-name garbage. The full, uncensored name list always remains available in the app agenda and (grouped) widget.
- **Privacy (PR-04 extended to alarms):** when the generic-title option is ON (`snapshotShowsTitles == false`), the group alarm's presented title is the generic label (`"Meeting"`) — no names. This is consistent with PR-04's "generic/private title option for Lock Screen, widgets and alarms" and flows through the title fingerprint (§15.2.2), so toggling privacy re-arms affected group alarms with the generic title on the next reconcile (the Settings toggle already triggers an immediate reconcile). Singleton alarms keep their current behavior (out of scope; see §15.2.3 limitation).
- **Metadata stays purpose-limited** (existing convention): `PoCAlarmMetadata` holds opaque occurrence keys only — for a group, the sorted member IDs. NEVER titles in metadata (they belong in the presentation attributes), never in logs (PR-05: the existing sanitized action descriptions carry opaque IDs + timestamps only; group actions log member COUNTS, not names).
- **Physical-hardware verification required (cannot be claimed from simulator):** multi-name title rendering in banner (unlocked) AND full-screen (locked) presentation; truncation behavior with 4+ long names; stop/snooze on a group alarm; a group whose members have different start times within the block. Added to the §11 device list and PoC protocol T3.

### 15.4 (c) Widget presentation — WIDGET-SIDE

**Snapshot representation — decision (revises §5.1's "no version bump" for this one addition):**

- **Recommended: snapshot v3, additive field `SnapshotMeeting.alarmGroupKey: String?`** (nil = standalone alarm). The key is the group alarm's opaque UUID string (computed in §15.2.2 — loggable per PR-05, contains no titles). Widgets then group display rows EXACTLY by alarm identity: one row per alarm, members joined. Additive and backward-compatible in spirit, but the contract's strict versioning ("bump on any incompatible change"; `SnapshotStore.read()` rejects unknown versions) makes v3 the honest choice. Bump safety precedent: v2 was bumped with "no widgets installed yet"; the PoC widget was never shipped, so no installed widget can reject v3 — first reconcile after upgrade rewrites the snapshot (v3), and until then widgets show the honest "Open the app to sync" state.
- **Fallback if the owner wants zero schema change:** widgets group rows by equal `alarmDate`. Works for the common case (same start → same alarm) but can visually merge two DISTINCT alarms that coincidentally share a fire moment (e.g., different lead overrides: A 9:00 start with 60-min lead → 8:00 alarm; B 8:00 start with 0 lead → 8:00 alarm). Rare, but the v3 key eliminates it. Recommendation stands: v3.

**Rendering (all three widget kinds share the grouping logic):**

- **Grouped rows**: meetings sharing an `alarmGroupKey` render as ONE row: time (group fire moment = earliest member's alarm date) + joined names. Compact/small widget: up to 2 names + `+N` (space-constrained; exact cap is a UI detail, open question §12.10). Medium/Large: up to 4 names + `+N more`. Lock Screen inline: one line — `10:00 Design Sync · 1:1`; rectangular: 2–3 lines.
- **Privacy mode**: when the snapshot carries no titles (all `title == nil`), a grouped row renders the generic label `"Meeting"` (one generic label for the row — count is optional and reveals no content). Same rule as single meetings (§5.4); the widget never needs to know WHY titles are absent.
- **Verified badge**: the group alarm is verified iff every member's snapshot entry says verified (they share one alarm — the coordinator's group-identity check in §15.2.6 guarantees consistency). One badge per row, same green check + text (never color alone).
- **Countdown honesty (unchanged contract, §6.4):** a grouped row shows ONE countdown to the group fire moment (the earliest member's moment), labeled decorative with the age line beside it. The widget must never imply one alarm per meeting, nor fresh verification. A moving/animating countdown for a group is exactly as "decorative" as for a single meeting.
- **Counts**: `verifiedAlarmCount` (alarms, groups count once) and `unscheduledCount` (unscheduled alarms) render as-is; the §6.1 status line "N alarms verified" remains truthful under grouping.
- **No snapshot bloat (§5.5 still holds)**: `alarmGroupKey` is an opaque correlation key; member titles (when present) are the same sensitive data already in the snapshot under the user's explicit choice; nothing new (no attendees, no URLs, no locations).

### 15.5 App agenda side effects (brief — app-side, not widget)

- Agenda rows stay per-occurrence (FR-14 unchanged). Add a subtle "Shares one alarm" indication on grouped rows (AgendaLine gains `sharesAlarmWithCount: Int` or the details sheet states it) so the user understands why one toggle affects a block — exact UI is a Phase-W1+ detail.
- Per-meeting toggle (FR-08) semantics documented in-app: turning one member's alarm off removes it from the block; if it was the only alarm for the block, the block's remaining members keep/lose their own alarms per re-grouping.

### 15.6 Change inventory (design-level; NO code written by this document)

| Side | Component | Change |
|---|---|---|
| Core (pure, host-testable) | `AlarmGroupBuilder` (new) | §15.1 clustering rule |
| Core | `PlannedAlarmGroup` (new) | members, fire date, presented title, identity |
| Core | `AlarmIdentity` | add `groupAlarmID(...)` (v2 namespace + title fingerprint); v1 untouched for singletons |
| Core | `OwnershipRecord` | `occurrenceIDs: [String]` + legacy decode fallback |
| Core | `ReconciliationPlanner` | diff on groups; capacity per group; unscheduled groups → member IDs |
| Core | `ReconciliationCoordinator` | grouping step; group-identity verification for snapshot; stop → dismiss all members |
| Core | `SyncSnapshot` v3 | additive `SnapshotMeeting.alarmGroupKey: String?` |
| App adapter | `AlarmService.schedule` | presented title = joined/capped member names (or generic in privacy mode); metadata carries member IDs |
| App | `SettingsView` privacy toggle | existing immediate-reconcile already covers re-arm via fingerprint |
| App UI | Agenda/details | "Shares one alarm" indication |
| Widget | all three kinds | group rows by `alarmGroupKey`, joined names, one badge, one decorative countdown |
| Tests | core + app + widget | §15.7 |

### 15.7 Testing plan

**Host/simulator-verifiable (TDD, pure core):**
- Clustering rule: every row of the §15.1 worked-example table + determinism (shuffled input → same groups) + zero-length/same-start + back-to-back non-grouping + chaining.
- Identity: same membership/date/content → same UUID; membership change, date change, title change, privacy toggle → different UUIDs; v1 singleton identities unchanged (golden values).
- Planner: group schedule/keep/cancel/re-arm; capacity overflow maps whole groups to unscheduled member IDs; idempotent re-runs.
- Coordinator scenarios (DI fakes): member cancelled → group replaced (schedule-first ordering asserted); member moved out of overlap → split; member disabled → regroup; stopped group alarm → dismissals for ALL members; privacy toggle → generic title re-arm; snapshot verification via group identity.
- Snapshot v3: `alarmGroupKey` round-trip; v2 rejection → honest empty state; privacy suppression of titles in grouped entries.
- Widget state matrix: grouped rows (joined names, +N caps, one badge, one countdown, generic-label mode) — pure-function tests + simulator previews with fictional fixtures.

**Physical-hardware required (added to §11 / PoC T3):**
- Group alarm fires ONCE for an overlapping block, at the earliest member's moment.
- Multi-name title rendering: banner (unlocked) and full-screen (locked); long-title truncation; 4-name cap + "+N more".
- Stop and snooze on a group alarm (stop ⇒ all members dismissed, no re-arm; snooze re-fire assumption).
- Upgrade transition on the test device: existing singletons keep their alarms (ownership continuity), overlapping meetings re-arm into groups without duplicates.

### 15.8 Open questions

Added to §12 as items 8–13 (overlap/chaining confirmation, fire-time rule, name caps, private-mode alarm titles, group-stop dismissal semantics, split-on-toggle UX).

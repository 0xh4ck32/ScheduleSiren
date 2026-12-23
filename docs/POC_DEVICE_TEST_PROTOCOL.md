# PoC Device Test Protocol (PRD §8 implementation gate)

Purpose: collect **evidence** about real platform behavior before the product UI
is built. Every trial records: timestamp, device state, observed behavior,
latency. Findings go to a private log, because they can show real meetings.

> Simulator runs are recorded but **never** count as alarm-delivery evidence
> (PRD §9: "simulator results alone are insufficient").

## Preconditions
- Physical device: iPhone 17 Pro Max (iOS 26+), signed with team `QRXQF4FX63`.
  - ⚠️ BLOCKER found 2026-12-18: `xcodebuild -allowProvisioningUpdates` reports
    "No Accounts: Add a new account in Accounts settings" — the Apple Development
    certificate is in the keychain, but Xcode has no signed-in Apple ID account,
    so automatic App ID/profile creation (needed for the App Groups capability)
    cannot run headlessly. One-time fix: open Xcode → Settings → Accounts → add
    the Apple ID (or press Run once in the Xcode GUI). After that, device
    builds/installs can be driven from the CLI.
  - Note: AlarmKit is `@available(macCatalyst, unavailable)` (SDK-verified) —
    "Designed for iPad" on Mac is NOT a substitute; physical iPhone required.
- Test calendars contain **only fictional data** (PRD §8.8): e.g. calendar
  "MeetingAlarm PoC" with events named "PoC Standup 09:00", "PoC Review 14:30"…
- A second device (or same-device second account / iCloud.com web calendar) to
  create/move/cancel events remotely (PRD §8.4).
- App installed **outside the debugger** for §8.8 runs.
- Screen recording + a notes template per trial (timestamps, not estimates).

## Trials

### T1 — Single alarm at event start (PRD §8.1)
1. Create fictional event starting in ~10 minutes.
2. App: authorize EventKit full access + AlarmKit; reconcile.
3. **Observe:** alarm appears in system alarm UI? Fires at start? Delivered with
   screen locked? Silent Mode on? Focus (Do Not Disturb) on?
4. Record: schedule→registration latency; fire-time accuracy; presentation.

### T2 — Adverse conditions matrix (PRD §8.2)
Repeat T1 alarm under each condition, one per trial:
- [ ] Screen locked at fire time
- [ ] Silent Mode (ring switch) on
- [ ] Focus / Do Not Disturb on (allow allowed-lists default)
- [ ] App suspended (home screen, not foreground)
- [ ] App force-quit (swipe away) after scheduling
- [ ] Device rebooted after scheduling
Record for each: registered? delivered? late? presentation content?

### T3 — Capacity, duplicates, simultaneity (PRD §8.3)
1. Schedule 10+ near-future test events (1-min spacing) via PoC calendar.
2. Reconcile repeatedly (pull-to-refresh ×5): **no duplicate alarms** may appear.
3. Two events at the same instant: observe simultaneous alarm behavior; record
   whether both present, grouped, or dropped → decides grouped-alarm strategy.
4. Stop action: alarm dismissed → confirm no rearm on next reconcile.
5. Snooze (if offered): snooze into an overlapping next event → record behavior.
6. Keep adding events until scheduling fails; record the error
   (`maximumLimitReached`?) and how many alarms were accepted → capacity evidence.

### T4 — Change propagation (PRD §8.4)
From a **different device** (or web iCloud calendar):
- [ ] Move event +15 min → measure: provider→iOS calendar DB latency (watch
      Events app / EKEventStoreChanged) vs. app reconcile latency (app logs).
- [ ] Cancel event → app-owned alarm must be gone after reconcile.
- [ ] Create new event → detected on next reconcile.
- [ ] Recurring series: change ONE occurrence (exception) → only that occurrence
      changes; unrelated occurrences keep alarms.
Record both latencies separately (PRD §8: "separate confirmed scheduled alarm
delivery from discovery of new meetings").

### T5 — Background cadence & widget refresh (PRD §8.5)
Instrumented build logs every BGAppRefreshTask launch and every widget
TimelineProvider invocation (with visibility state if obtainable):
- [ ] No widget installed → baseline
- [ ] Frequently visible widget (home screen, checked often)
- [ ] Rarely visible widget (second home-screen page / App Library)
- [ ] Widget manual refresh ("Reload" / app reopened)
Run ≥3 days. Record: invocations/day, inter-arrival times, execution duration,
whether reconciliation actually ran inside the task (30s budget check).

### T6 — Extension capabilities (PRD §8.6)
- [ ] Widget/App-Intents extension: can it read the authorized calendar store?
      (test build: extension attempts EKEventStore fetch, logs result)
- [ ] Can the extension call AlarmKit `schedule` with the same app ownership,
      with data protection `completeUnlessOpen`/locked device?
- [ ] App Group shared container: write from app, read from extension (and vice
      versa), including while device is locked.
Outcome decides: extension-assisted scheduling vs. read-only widget + deep link.

### T7 — Degraded states (PRD §8.7)
- [ ] Deny EventKit access → app shows honest degraded state; no alarms scheduled;
      recovery instructions visible.
- [ ] Revoke EventKit access in Settings while app has scheduled alarms →
      observe cleanup attempt + explicit unresolved-cleanup reporting.
- [ ] Deny AlarmKit authorization → no silent notification substitution; status honest.
- [ ] Disable Background App Refresh for the app → reconcile still works on
      foreground/notifications; document what stops working.

### T8 — Unattended run (PRD §8.8)
- Run the PoC build outside the debugger for **≥5 representative workdays** with
  fictional calendar data only.
- Local diagnostics only (no network, no uploads — PR-01/PR-02).
- Record: missed/late/stale alarms, duplicates, failures, and the conditions of
  each; percentiles of change→reconciliation latency where T4 data exists.

## Reporting format
```
## <date> — T<n> <title>
Device: iPhone 17 Pro Max, iOS <ver>, build <hash>
Conditions: <locked/silent/focus/…>
Steps: <actual>
Observed: <timestamps, alarm UI evidence, screenshots refs>
Latency: change→DB: <t>, DB→reconcile: <t>, reconcile→registered: <t>
Verdict: confirmed | failed | inconclusive — <reason>
Design impact: <what changes in the plan>
```
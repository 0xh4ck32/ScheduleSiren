# Testing & Diagnostics — Schedule Siren

How this project is tested end to end, and how the agent (or a human)
drives and verifies the app without manual interaction.

## Layers

| Layer | Where | Runs | Covers |
|---|---|---|---|
| Core unit tests | `MeetingAlarmCore` (SwiftPM) | `cd MeetingAlarmCore && swift test` | All planning/reconciliation logic: eligibility, timing, plan assembly, reconciliation diff, identity, capacity, overrides, dismissals, coordinator scenarios (DI fakes), pause, calendar selection. Also leads, filters, join links and widget content. Also the Mac's own alarms, menu bar text and Join choice. |
| App unit tests | `MeetingAlarmTests` (Xcode) | `xcodebuild test … -only-testing:MeetingAlarmTests` | Settings → configuration, Shortcuts wording, bundled sounds, and a render of every widget layout in every state. |
| **UI tests (agent-drivable)** | `MeetingAlarmUITests` (XCUITest) | `tools/uitest.sh` | Full app driving: launch, permissions, seeding, agenda, toggles, sheets, Settings, pause/resume, test alarm, calendar selection, first-run setup, per-meeting time, Join, second alarm, timed pause. |

## Quick check and full suite

| Command | Runs | When |
|---|---|---|
| `tools/test.sh` | Core tests, app and Mac app unit tests, and `SmokeUITests` | While building a feature |
| `tools/test.sh full` | Every test | Before each merge |

Both take a simulator UDID as a second argument (`tools/test.sh full <udid>`).
Work going on at the same time needs its own simulator, and its own build
folder through `DERIVED_DATA=/some/folder`.

The UI tests take nearly all of the time, so:

- Meetings load at launch (`-MASeedDemoData`), not through Settings.
- Wait with `appears(within:)`. `waitForExistence` takes a full second even
  when the element is already there.
- `full` runs the UI test **classes** in parallel on three simulator clones.
  Add a test to the class it fits and keep the classes about equally long.
- Add to `SmokeUITests` only what every feature could break.

Clones keep their own logs. Use `tools/uitest.sh`, which runs the UI tests
one at a time, when the app's log is needed.

`RingingInAppUITests` lets real alarms ring while the app is open. It takes
about six minutes and is skipped unless asked for. Run it after changing
anything about ringing alarms, on an iPhone and an iPad with iOS 26.0:

```
TEST_RUNNER_RING_ALARM=1 xcodebuild test -project MeetingAlarm.xcodeproj -scheme MeetingAlarm \
  -destination "platform=iOS Simulator,id=<udid>" -only-testing:MeetingAlarmUITests/RingingInAppUITests
```

## Line coverage

The target is at least 80% of the lines of every part, for unit tests and for
end-to-end tests each.

`tools/coverage.sh` measures every part and fails when one is below that.
Name parts to measure only those: `tools/coverage.sh core mac`. Unit and
end-to-end tests always run apart, because a combined run hides which of the
two covers a line. The core package and the widgets have unit tests only. The
Mac app's end-to-end tests run only when named: `tools/coverage.sh mac-e2e`.

## Late in the evening

Meetings an hour ahead are tomorrow's after 11 PM. To run the iPhone tests at
such an hour, pick a time zone where it is late now:
`TEST_RUNNER_TZ=Etc/GMT-5 tools/test.sh full` (`Etc/GMT-5` is five hours ahead
of UTC).

## When a bug is found

Ask why neither the unit tests nor the end-to-end tests caught it. Add a test
that fails on the old code, and look for the same bug on the other platforms.
Coverage doesn't answer this: a line can be covered while nothing checks what
matters about it, such as speed, permissions or looks.

## Apple Watch app

| Command | Runs | When |
|---|---|---|
| `tools/watchtest.sh` | `MeetingAlarmWatchTests` and `MeetingAlarmWatchUITests` on a pair of simulators | After changing the Watch app or `WatchLink`, and before merging such a change |

The Watch app is tested against the real iPhone app, because most of what can
go wrong is between the two. The script answers the iPhone's permission
prompts, lets an alarm ring and snoozes it, checks that the Watch keeps showing
that meeting, then drives the Watch with the fictional meetings. It creates its own pair of simulators on first use, with the iPhone on
iOS 26.0: the iOS 27 simulators refuse alarm permission without asking. Other
pairs: `tools/watchtest.sh <iphone> <watch>`.

`MeetingAlarmWatchTests` runs inside the Watch app and hands it states as if the
iPhone had sent them. Run the end-to-end tests before 11:15 PM: the
Watch shows only today, and the fictional meetings start within the hour.

The rules for what the Watch may show (`WatchState`, `WidgetContent`) are core
tests: `WatchSyncTests.swift`.

Only real devices can show these (PRD WR-05, WR-06):

- Handoff: Join on the Watch while the iPhone app is closed.
- A ringing alarm on the Watch, with Stop and Snooze.
- Complications updating while the Watch app is closed.

## Mac app

`MeetingAlarmMacTests` is part of `tools/test.sh`. It compiles the Mac app's
files instead of starting the app, runs its logic from calendar to alert with
fictional meetings, renders every screen, and presses the controls in windows
that never reach the screen (`MacScreen`). Set
`TEST_RUNNER_MAC_IMAGES=/some/folder` to keep the pictures.

To see the real app without a calendar, start a Debug build with `-MADemo`:
fictional meetings held in memory, separate settings, and Join opens nothing.
Add `-MARingSoon -MAAway -MAPauseDevices` for an alert that stays silent and that
the iPhone had no alarm for. Add `-MARingSoon` for an alert after 9 seconds, `-MAInUse` to show it although
nobody touches the Mac, and `-MAMute` for no sound. Skip setup with
`-settings.onboardingCompleted.v1 YES`. Release builds ignore the `-MA` options.

`tools/mactest.sh` runs the end-to-end tests (`MeetingAlarmMacUITests`) on
that demo. macOS asks for the password of the Mac's user first, and the tests
then move the pointer and type for some minutes: leave the Mac alone until
they end. An installed copy of the app is closed meanwhile and opened again.
`-MAReset` starts with the standard settings, `-MAShowSetup` with setup, and
`-MAMenuWindow` opens the menu in a window at once. Users never see the menu
that way: for them, a click on a widget, "All meetings" in the menu, or opening
the app again opens the window with Today and Upcoming.

Write these tests as plain, synchronous functions. In an `async` test the
waits for the screen block the main actor that the test runs on, and the run
hangs.

The desktop widgets are the iPhone's Home Screen widgets, compiled for the
Mac (`MeetingAlarmMacWidget`). `MacWidgetTests` renders them in every state and
follows a meeting from the calendar to the file the widgets read. A demo never
writes that file, so its meetings can't show up on the desktop.

Only a person at the Mac can check these (PRD MR-01 to MR-09):

- The widgets on the desktop: adding one, a click on it, and its update after
  a change in the calendar.

- The alert over another app's full-screen window.
- Sleep, the lock screen and 5 idle minutes: silent, and counted in the menu.
- The notification, Shortcuts actions and opening at login.

## Shared pauses

The rules (`PauseSharingState`, `PauseOverview`) and the exchange with iCloud
(`PauseSharing`) are tested in the core package against an iCloud held in
memory. The app tests use a stand-in too (`PauseStandIn`), so no test touches
anyone's iCloud.

`-MAPauseDevices` (Debug builds only) starts the iPhone or Mac app with two
other devices: one that confirms a pause at once, and an iPad that never does.
After 8 seconds the iPad's icon gets the bell.
With `-MAPauseDevicesStuck` as well, the iPad confirms a pause but not a resume.

One meeting's switch travels the same way (`MeetingSwitches`). The core tests
run two whole devices, with calendar and alarms, against one iCloud.

Stop, Snooze and Join travel with the switches (`AlarmAnswer`,
`AlarmAnswerTests`). `-MAPauseDevices -MAAnswerElsewhere stop` (or `snooze`)
answers every alarm on another device at each contact; `RingingInAppUITests`
uses it with real alarms. `testStopOutsideTheApp` needs a simulator that shows
the system's alarm; the iOS 26.0 ones didn't on 2026-12-25.

`CloudKitPauseCloud` itself can only be tried on signed builds with an iCloud
container (`MACloudContainer` in Info.plist). Without that key the app doesn't
share. Measured on
2026-12-24 from the Mac to an iPhone Duo: about 2 seconds, with the app in the
background and with the app ended by the system. Only real devices can show:

- That a pause wakes the closed app on another device, and how long it takes.
- That a Mac fetches the pause after sleep before it shows an alert.
- What happens without a network, and after signing out of iCloud.
- That Stop on the Lock Screen or the Watch reaches another device, and that a
  push ends an alarm that rings on a locked one.

## Driving the app yourself (agent QA)

`tools/uitest.sh [simulator-udid]` is the one-command harness:

1. Boots the pinned iPhone 17 Pro simulator (iOS 26.0) and **erases it
   by default** (shut down first — `simctl erase` refuses a booted
   device) — a denied system permission is sticky (TCC), so a fresh
   erase plus a `simctl privacy grant calendar` makes permission state
   deterministic. `ERASE=0` skips. The AlarmKit prompt (no simctl
   service exists) is handled by the suite's interruption monitor +
   direct-alert fallback.
2. Runs `xcodebuild test -only-testing:MeetingAlarmUITests`
   (results bundle: `/tmp/ma-uitest.xcresult`).
3. Extracts the app's sanitized os_log **post-hoc** from the simulator's
   persisted trace (`log show --last 30m --predicate 'subsystem ==
   "com.0xh4ck32.schedulesiren"'` → `/tmp/ma-uitest-logs.txt`). Post-hoc
   extraction is deliberate: a background `log stream` process can die
   mid-run and silently capture nothing, while the trace records
   regardless.
4. Exits with xcodebuild's status; prints the log file location.

Test hygiene built into the suite:

- **Clean state per test**: every launch passes `-MAUITestReset`, a
  DEBUG-gated in-app reset (`AppCoordinator.resetTestStateIfNeeded`)
  that clears settings, App Group ownership/overrides/dismissals, the
  shared snapshot, and cancels leftover alarms. System permissions are
  untouched (granted once, persist per app on the simulator).
- **Fictional fixtures only**: `DemoDataSeeder` writes clearly-synthetic
  "Fictional …" events relative to *now* (idempotent re-seed), at launch
  with `-MASeedDemoData` or from the button in Settings. It is
  compiled **only** for `#if DEBUG && targetEnvironment(simulator)` —
  release builds and device builds contain **no calendar write path**
  (PR-03 read-only guarantee preserved end to end). On device builds,
  seed-dependent tests `XCTSkip`; `testLaunchSmoke` still runs.
- **State restoration**: tests that mutate settings (toggle, keyword,
  pause, calendars, lead) restore the prior state so runs are
  independent.

- **First-run setup**: `-MAUITestReset` starts past it; add
  `-MAShowOnboarding` to see it.
- **Widget images**: run the app unit tests with
  `TEST_RUNNER_WIDGET_IMAGES=/some/folder` to save a PNG of each state.
  These are layout checks; real Lock Screen tinting needs a device.

### What the UI suite asserts (and why some counts are log-verified)

UI assertions are structural (badges, banners, sheets, buttons) because
numeric values shift with time-of-day. The **parallel os_log capture**
provides the numbers: reconcile summaries (`verified=… gaps=…
failures=… health=… elapsedMs=…`), per-action lines, EventKit fetch
counts, AlarmKit schedule/cancel events. Grep the log after a run:

```bash
grep -E "reconcile|done:" /tmp/ma-uitest-logs.txt | tail -20
```

### Device runs (physical iPhone)

UI tests can run on the paired iPhone:

```bash
xcodebuild test -project MeetingAlarm.xcodeproj -scheme MeetingAlarm \
  -destination 'id=<udid>' \
  -only-testing:MeetingAlarmUITests
```

Constraints (honest ones):

- The device must be **unlocked** during the run (user cooperation).
- Only `testLaunchSmoke` + permission-aware flows run meaningfully
  (no seeding on device); data-dependent tests skip.
- Device runs must not mutate user state: the suite only exercises
  read-mostly flows and restores anything it changes.
- Prefer the simulator for routine agent QA; use the device when
  hardware-specific behavior matters (AlarmKit presentation, BG cadence).

## Logging (os.Logger, sanitized)

`AlarmLog` (core, `Logging.swift`) exposes five categories under
subsystem `com.0xh4ck32.schedulesiren`:

| Category | Content |
|---|---|
| `reconcile` | Pipeline phases: config, fetched count, desired count, plan summary (schedule/cancel/replace/keep/unscheduled/capacity), per-action lines, outcome + elapsed ms |
| `eventkit` | Fetch counts (events → usable/skipped), authorization results |
| `alarmkit` | Schedule/cancel with opaque IDs + moments, capacity observations, test alarm |
| `bg` | BG task registration, system start, completion/expiration, submit failures |
| `app` | Permissions, user actions (toggle/pause/test alarm), observer detections, test reset |

**PR-05 sanitization rule** (enforced in review): log lines carry
counts, opaque identifiers (alarm UUIDs, occurrence keys), durations,
and statuses — **never** meeting titles, attendee names, locations, or
any user calendar content. Settings values that could contain user
text (keywords) are logged as counts only.

### Capturing logs

- **Simulator**: `tools/uitest.sh` captures automatically; or manually:
  ```bash
  xcrun simctl spawn booted log stream --style compact \
    --predicate 'subsystem == "com.0xh4ck32.schedulesiren"'
  ```
- **Device**: Xcode → Window → Devices → View Device Logs, or Console.app
  (select the device, filter `subsystem == "com.0xh4ck32.schedulesiren"`), or
  `xcrun devicectl device sysdiagnose` for a full bundle. Crash logs
  sync to `~/Library/Logs/CrashReporter/MobileDevice/` on the Mac.
- Log levels: `.debug` for per-action detail (visible with
  `log stream --level debug`), `.info` for milestones, `.warning`/
  `.error` for failures. Default device collection captures info+;
  use `--level debug` when troubleshooting action sequences.

### Listing the alarms on a phone

Only the app can read its alarms, so the app prints them (dates and IDs, no
titles), once before and once after a check. The check itself repairs what
differs from the calendar: it sets missing alarms and removes leftover ones.
Ringing, snoozed and test alarms stay. In the log, `repair:` counts the
alarms that had no record.

```bash
xcrun devicectl device process launch --terminate-existing --console \
  --device <UDID> com.0xh4ck32.schedulesiren -- -MAListAlarms
```

### Why a check is late

The app keeps its last 500 launches, checks, swipes and shared changes in a
text file, without meeting details. Reading it doesn't start the app, so it doesn't cause a check:

```bash
xcrun devicectl device copy from --device <UDID> \
  --domain-type appDataContainer --domain-identifier com.0xh4ck32.schedulesiren \
  --source "Library/Application Support/history.txt" --destination history.txt
```

- `check (by iOS in the background)` is the only proof of background refresh.
- `swiped away before this launch` is the usual form: iOS reports a swipe at the
  next launch, so it happened between the two lines above it. `swiped away`
  has the exact time, but iOS does not always let the app write it.
- A new launch without a swipe means that iOS ended the app, the phone was
  restarted, or the app was updated (another build number). The file can't
  tell the first two apart, or say why iOS chose not to run a check.

### Whether a pause or a meeting's switch reached the other devices

The Mac app keeps the same file, and all three write each step of a shared
change under a random ID that is the same on every device. Compare the files:

```bash
grep sharing history.txt
grep sharing ~/Library/Containers/com.0xh4ck32.schedulesiren/Data/Library/Application\ Support/history.txt
```

1. On the device where it was changed: `made here`, `applied, 18 alarms set`,
   `saved in iCloud`.
2. On each other device: `a meeting changed in iCloud` if a push arrived, then
   `received from …, made at …`, then `applied, 17 alarms set`. The line ends with
   `after a push` or `asked by itself`: while an alarm rings, an app that runs
   asks iCloud every 5 seconds, because a push can be late or lost.

For Stop and Snooze the lines say `alarm stopped` or `alarm snoozed until …`,
without `applied` on the first device. `received from iPhone` (or iPad, Mac)
says where the person answered; a Stop on the Watch counts as its iPhone, and
`another device` means an older version. Each other device then says what it did:

| Line | Meaning |
|---|---|
| `silenced here`, `snoozed here` | It worked. |
| `its alarm isn't ringing here` | The alarm is set for later, or already ended. |
| `no alarm for this meeting here` | Never set, or already stopped by the person. |
| `rings on, for another meeting or another time` | The answer didn't cover everything this alarm is for. |
| `failed, rings on` | The system refused; the problem report has the error. |
| `couldn't be applied, tries again` | The alarms couldn't be read. Written once per answer. |

The latest lines are also part of a problem report (Sentry), without the times
and IDs. The file may hold times, counts, the kind of device and the random ID
of a change, never a title, a person, a device's name or an ID that stays the
same. A new kind of line must be added to `ReportStep`, or reports leave it out.

- No `saved in iCloud`: the first device had no contact with iCloud, and says so.
- `received` without the push line before it: the push was lost or late, and
  the change came with an ordinary check.
- `no such meeting here yet`: this device's calendars have no meeting with the
  same title and start. The next check that finds one applies it.

A new, moved or deleted meeting travels as `calendar, 1 new, 0 gone`: `made here`
and `saved in iCloud` where a check found it first, `received` and then `in this
calendar too` on the others. `not in this calendar yet` means that the calendar
account hadn't delivered it after about 20 seconds, or that this device doesn't
have that calendar. No `received`, but `check (calendar changed)`: the calendar
account was faster than iCloud. How fast an account delivers, and whether
`refreshSourcesIfNecessary` helps, only real devices can show.

The files name no meeting. A live log (`log stream`, Console) shows the same
lines, marked `history:`.

## Known limits (documented, not hidden)

- Simulator AlarmKit behavior can differ from hardware (presentation,
  firing); hardware verification remains the device protocol
  (`docs/POC_DEVICE_TEST_PROTOCOL.md`), partly deferred by owner.
- XCUITest on device requires an unlocked device; there is no honest
  way around that.
- The canceled-event exclusion path cannot be synthesized in fixtures
  (`EKEvent.status` is read-only); it is unit-tested in core instead.

### The unit tests' host app shows no screen of its own

The iPhone unit tests run inside the app. Its own screen checked the real
calendar as soon as it appeared, and when that check finished it replaced
the meetings a screen test had just set. That only happened in the first
test after a fresh start, so it looked like a slow machine. In a DEBUG build
under unit tests the app now shows an empty screen instead
(`MeetingAlarmApp.launchScreen`); the screen tests draw each screen
themselves. A failed screen check names the screen and lists what it shows.


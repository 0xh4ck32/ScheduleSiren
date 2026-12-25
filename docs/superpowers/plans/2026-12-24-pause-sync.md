# Pause sync implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task by task. Steps use checkbox (`- [ ]`) syntax.

**Goal:** One pause or resume reaches every device of a person through their private CloudKit database, and each device shows which others confirmed it.

**Architecture:** `PauseSharingState` in `MeetingAlarmCore` holds every rule as plain values. `PauseSharing`, also in core, runs fetch, merge, send and confirm against the `PauseCloud` protocol. `CloudKitPauseCloud` implements that protocol for the iOS and Mac apps. `setPaused` in both app coordinators stays the only way to change a pause.

**Tech stack:** Swift 6, CloudKit, SwiftUI, Swift Testing, XCUITest. No new packages.

**Spec:** "Pause sync across devices: design for 1.1" (Claude Doc, Chris has the link).

## Global constraints

- iOS, macOS and watchOS 26.0. The Watch app gets no iCloud connection.
- iCloud holds only the pause and the device records, in encrypted fields. Never a meeting, calendar name or keyword.
- A local pause never waits for iCloud.
- A device confirms a change only after a check that succeeded with that change applied.
- Texts are for end users only, colors come from `Theme`, and a sign never relies on color alone.
- At least 80% line coverage per part, unit and end-to-end each.
- The iCloud entitlement, container and device installs wait for Chris's OK. Until then `MACloudContainer` is missing from Info.plist and sharing stays off. CloudKit crashes an app that lacks the entitlement.

## Review focus

1. An offline device ends an open-ended pause with a timed one that is over when it reconnects: it must not become paused again (Task 1).
2. A device whose clock is behind makes the newest change: that change must still win (Task 1).
3. The person signs in to another iCloud account: the old account's pause must not go there (Task 1).
4. A pause changes again while a sync is running: the second change must be sent too (Task 2).
5. The person deletes the app's data in iCloud settings: the app must not put it back (Task 2).

## Task 1: Pause rules

**Files:** create `MeetingAlarmCore/Sources/MeetingAlarmCore/PauseSharingState.swift`, `PauseOverview.swift`; test `PauseSharingStateTests.swift`, `PauseOverviewTests.swift`.

**Produces:** `SharedPause`, `DeviceKind`, `SharedDevice`, `PauseSharingState` (`change`, `receive`, `sent`, `switchAccount`), `PauseOverview(state:own:now:)`.

- [ ] Tests for every row of the design's rules table, the review focus, and pairs of pause type, age, clock and connection
- [ ] Run `swift test --filter Pause` in `MeetingAlarmCore`: fails, then passes
- [ ] Commit

## Task 2: Sync driver

**Files:** create `PauseSharing.swift` in core; test `PauseSharingTests.swift` with an in-memory `FakePauseCloud`.

**Consumes:** Task 1. **Produces:** `PauseCloud`, `PauseCloudError`, `CloudContents`, `PauseSharing` (`changed`, `sync`, `checked`, `setOn`).

- [ ] Tests: two devices, conflict on save, no account, full storage, no connection, deleted data, change during a sync
- [ ] Fails, then passes; commit

## Task 3: Background checks go on during an open-ended pause

**Files:** `Coordinator.swift` (`ReconciliationConfiguration.refreshesWhilePaused`), `CoordinatorTests.swift`. The missed-check warning stays off, as today.

- [ ] Test: with the flag a paused check requests a refresh, without it none; fails, then passes; commit

## Task 4: CloudKit and both apps

**Files:** create `PauseSync/CloudKitPauseCloud.swift`; change `AppCoordinator.swift`, `AppDelegate.swift`, `BGRefreshManager.swift`, `WatchLink.swift`, `MacCoordinator.swift`, `MeetingAlarmMacApp.swift`, `SettingsStore.swift`, `project.yml`.

- [ ] Tests on both coordinators with the stand-in: a remote pause cancels alarms and is confirmed; a local one is sent; a failed check is not confirmed
- [ ] Commit

## Task 5: Device icons, switch and "until a date"

**Files:** create `PauseSync/PauseDevicesView.swift`, `PauseSync/PauseUntilDateView.swift`; change `AlarmStatusSections.swift`, `SettingsView.swift`, `MacNotices.swift`, `MacSettingsView.swift`, `MeetingAlarmWatch/TodayView.swift`.

- [ ] Screen tests for each state in the design's picture, on iPhone and Mac
- [ ] End-to-end tests with the stand-in (`-MAPauseDevices`)
- [ ] Commit

## Task 6: Documents

- [ ] PRD PR-01, PR-02, PR-04, MR-10; `docs/TESTING.md`. The policy and the store texts go live with 1.1, not before
- [ ] Commit

## Task 7: Real devices (needs Chris's OK)

- [ ] Container, entitlements, push; the wake-up test with the app closed, locked, on battery and swiped away
- [ ] `tools/test.sh full`, `tools/watchtest.sh`, `tools/coverage.sh`

# MeetingAlarm: Apple Watch and Mac apps

December 18, 2026

## Summary

MeetingAlarm will ship an Apple Watch app and a native macOS app alongside the iPhone app. Both move from the PRD’s post-MVP list to committed roadmap items, built on the shared MeetingAlarmCore package so timing, filters and grouping behave the same everywhere.

The two apps solve different problems. On the Watch, iPhone alarms already ring on the wrist, so the job is glanceable status, complications and quick control. On the Mac, Apple offers no AlarmKit, so the job is building a reliable meeting alert ourselves, the way Mac meeting tools do: a menu bar countdown, a full-screen alert and a Join button.

The bar to clear: among the four direct iPhone competitors, only Calerto has a Mac app and none lists a Watch app. The Mac-first meeting tools (MeetingBar, In Your Face, Dato) set a higher bar on the Mac, and In Your Face is the only rival that covers iPhone, Watch and Mac in one subscription.

## Competitor landscape

No direct iPhone meeting-alarm competitor offers a Watch app, and only one ships on the Mac. The stronger Mac and Watch competition comes from Mac meeting tools that alert people before calls.

| App | Apple Watch | Mac | What they do off the iPhone | Price |
| --- | --- | --- | --- | --- |
| [In Your Face](https://apps.apple.com/us/app/meeting-reminder-in-your-face/id1476964367) | Yes | Native, macOS 14.6+ | Full-screen meeting alerts, custom alert sounds, one-tap Join (60+ services), choose calendars, accepted-only and all-day filters, menu bar list | Free, subscription $2.99–3.99/mo or $19.99–24.99/yr covers iPhone, iPad, Watch, Mac |
| [MeetingBar](https://github.com/leits/MeetingBar) | No | Native, macOS 12+ | Next meeting and countdown in the menu bar, one-click Join (50+ services), full-screen reminder for important meetings, global Join shortcut, Shortcuts and AppleScript | Free, open source |
| [Dato](https://apps.apple.com/us/app/dato/id1470584107) | No | Native, macOS 26+ | Next event in the menu bar, menu bar calendar, full-screen meeting alerts, Join from notification or a global shortcut, world clocks | $18 one-time |
| [Meeting Alarms: Calerto](https://apps.apple.com/us/app/meeting-alarms-calerto/id6747410132) | No | Native, macOS 26+ | Mac listed in compatibility; the listing describes no Mac-specific features. Join button, snooze, Live Activity on iPhone | Free, Pro $2.99/mo, $12.99/yr or $24.99 lifetime |
| [Beacon](https://apps.apple.com/us/app/beacon-calendar-alarms/id6752361800) | No | iPhone app on Apple silicon only | None beyond iPhone | Free, Premium $7.99/mo or $12.99/yr |
| [Pealo](https://apps.apple.com/us/app/calendar-alarm-clock-pealo/id6798359330) | No | iPhone app on Apple silicon only | None beyond iPhone | Free, Plus $4.99 and $24.99 tiers |
| [Event Alarm Sync](https://apps.apple.com/us/app/event-alarm-sync/id6787890517) | No | No (iPhone only) | None beyond iPhone | Free |

The common Mac pattern across In Your Face, MeetingBar and Dato is the same four things: next meeting in the menu bar, an alert you cannot miss (full screen), Join in one click or keystroke, and calendar choice. That is the parity floor for the Mac app. The full iPhone feature comparison is in [MeetingAlarm competitor comparison](https://claude.ai/artifact/5A86vaX6t99HTiMbvD7vX1).

## Feature parity targets

Each row is a feature at least one competitor ships on the Watch or Mac, or a MeetingAlarm strength carried over. “v1” means the first release of that app; “Later” means after v1.

| Feature | Who has it | Watch app | Mac app |
| --- | --- | --- | --- |
| Alarm that cannot be missed | In Your Face, MeetingBar, Dato (full screen on Mac) | v1, via iPhone AlarmKit alarm forwarded to the wrist | v1, full-screen alert window with sound |
| Snooze from the alert | Calerto, In Your Face (per review) | v1, system alert buttons | v1 |
| Join video call in one tap | In Your Face, MeetingBar, Dato, Calerto | v1, hand off to iPhone (Watch cannot run Zoom or Teams) | v1, button on alert and in menu |
| Next meeting and countdown at a glance | MeetingBar, Dato (menu bar); Calerto, Pealo (Live Activity) | v1, complications and Smart Stack widget | v1, menu bar title and countdown |
| Today’s agenda list | In Your Face, Dato | v1 | v1, menu bar dropdown |
| Alarm on or off for one meeting | Every iPhone competitor | v1 | v1 |
| Pause all alarms | Event Alarm Sync | v1 | v1 |
| Global keyboard shortcut to join | MeetingBar, Dato | Not applicable | v1 |
| Choose calendars and filters | All | Uses iPhone settings | v1, own settings (Mac calendars can differ) |
| Custom alert sounds | In Your Face, Beacon, Event Alarm Sync | Later | v1, a few bundled sounds |
| Shortcuts and AppleScript | MeetingBar | Later | v1 Shortcuts; AppleScript later |
| One subscription or purchase across devices | In Your Face | Free, no in-app charges | Free, no in-app charges |
| Verified alarm status and sync health | MeetingAlarm only | v1, status on complication and in app | v1, status in menu |
| No account, no network, no analytics | MeetingAlarm, MeetingBar, Dato | v1 | v1 |

Two things deliberately stay out, matching the iPhone app’s rules: direct Google or Microsoft sign-in (In Your Face, MeetingBar, Calerto offer it) and any calendar writes. Both apps read only what the system calendar already syncs.

## Apple Watch app

The Watch app is a companion to the iPhone, which stays the only scheduler. AlarmKit is iOS-only, but Apple forwards an alerting AlarmKit alarm to a paired Apple Watch ([AlarmKit sample docs](https://developer.apple.com/documentation/alarmkit/scheduling-an-alarm-with-alarmkit), [WWDC25 session 230](https://developer.apple.com/videos/play/wwdc2025/230/)). Apple confirmed on the [developer forums](https://developer.apple.com/forums/thread/858200) that AlarmKit is not available on watchOS. So meeting alarms already reach the wrist today; the app adds everything around them.

### Requirements

1. **Complications** for every watch face family: next meeting time, countdown, and a status mark (armed, problem, paused). Respect the iPhone “hide titles” setting.
2. **Smart Stack widget** with the next two meetings and alarm status. The iPhone Live Activity countdown also shows in the Smart Stack automatically once it ships on iPhone.
3. **Today view** in the app: today’s meetings, alarm time, verified status, last sync time.
4. **Per-meeting control**: turn one meeting’s alarm off or on; the change is sent to the iPhone, which reschedules and confirms.
5. **Pause all alarms** and resume, same as iPhone.
6. **Join**: a Join button that hands the meeting link to the iPhone (Handoff or open-on-phone), since video apps do not run on the Watch.
7. **Alarm on the wrist**: test that the forwarded alarm shows Stop and Snooze and that Snooze on the Watch matches the iPhone.
8. **Honest status**: if the Watch has not heard from the iPhone recently, show the age of the data, never a stale “armed”.

### Constraints and decisions

- **Phone-only sync.** Data moves between iPhone and Watch with WatchConnectivity over the paired link. No server, so the privacy promise holds.
- **No standalone alarms in v1.** A watch-only backup alarm (when the iPhone is out of range) would need `WKExtendedRuntimeSession` alarm sessions, which show a system Open/Stop alert and have scheduling limits. Treat it as a later experiment, not a v1 promise.
- **Minimum target**: watchOS 27 supports Series 9 and later, Ultra 2 and later, and SE 3 ([WWDC 2026 roundup](https://www.thurrott.com/apple/337148/apple-wwdc-2026-10-announcements-you-may-have-missed)). Decided: watchOS 26 is the minimum, matching the iOS 26 requirement for AlarmKit on the paired iPhone.

## macOS app

The Mac app is a standalone native SwiftUI menu bar app that reads the Mac’s own calendars and raises its own alert. AlarmKit’s documented availability is iOS only, so the Mac cannot schedule system alarms; Calerto, In Your Face, MeetingBar and Dato all solve this with their own alerts.

### Requirements

1. **Menu bar item** showing the next meeting and a countdown, with a setting for title, time only, or icon only (privacy).
2. **Menu bar dropdown** with today’s meetings, alarm status per meeting, Join buttons, per-meeting on or off, pause all, and last calendar check.
3. **Full-screen alert** at alarm time, only while the user is actively using the Mac: covers every display, plays a sound, shows title, time and Join, Snooze and Dismiss. Works over full-screen apps.
4. **Notification backup**: also post a time-sensitive local notification, so an alert still shows if the full-screen window is blocked.
5. **Join** in one click from the alert and menu, plus a global keyboard shortcut for the next meeting. Same validated link list as iPhone (Zoom, Meet, Teams, Webex).
6. **Settings**: calendars, lead time, filters and keyword exclusions, sounds, launch at login, which displays to cover.
7. **Shortcuts actions**: Next meeting, Join next meeting, Pause alarms until.
8. **Sync health**: last calendar read, alarms scheduled, and any calendar or permission problem, same model as iPhone.
9. **Desktop widgets.** *Built December 20, 2026; not yet tried on a real desktop.* Next Meeting (small, medium) and Today's Meetings (medium, large), the same as on the iPhone Home Screen. A click opens the window. They follow the setting that hides meeting titles.
10. **Window with Today and Upcoming.** *Built December 20, 2026, asked for by the owner: the Mac app should be very similar to the iPhone app.* The next meeting card and the rest of the day, the next 7 days with the week strip, and each meeting's details with its own alert and alert time. It is made of the iPhone's own views (`MeetingAlarm/UI`), which say "alert" instead of "alarm" on the Mac (`Shared/Wording.swift`). It opens from a widget, from "All meetings" in the menu, and when the app is opened again. The app is in the Dock only while the window is open.

### Constraints and decisions

- **Widgets only show what the app last saved.** The app hands them its meetings after every check, and asks macOS to update them on a change, otherwise every 30 minutes. When the app quits, they say that no alert is set. The shared App Group is named after the developer team, which needs no registration.
- **The app must be running.** Alerts come from the app itself, so it launches at login and lives in the menu bar. The menu shows a clear warning if login launch is off.
- **Sleep.** A sleeping Mac cannot alert. The iPhone alarm is the backstop; the Mac app says so in onboarding instead of promising otherwise.
- **Double alerts.** With no server or iCloud sync (PR-01, PR-04), iPhone and Mac cannot tell each other a meeting was dismissed. Decided: the Mac alerts only while the user is actively using it (unlocked, display awake, recent keyboard or pointer input). Otherwise it stays silent and the iPhone and Watch alarm is the alarm of record. While in use it alerts although the iPhone rings too; "Show alerts on this Mac" in its settings turns that off.
- **Not the iPhone app on Mac.** Running the iPhone app on Apple silicon (Beacon and Pealo’s route) gives no menu bar, no full-screen alert and no AlarmKit, so it does not meet parity.
- **Minimum target**: macOS 26, matching Calerto and Dato. macOS 27 supports Apple silicon only.

## Architecture and phasing

All three apps share the MeetingAlarmCore Swift package (eligibility, timing, overlap grouping, meeting link detection, widget content). It already builds and tests on the Mac host, so the Mac app reuses it directly. Each platform keeps its own thin adapter: AlarmKit on iPhone, a Mac alert scheduler on macOS, and a WatchConnectivity client on the Watch.

1. **iPhone launch first.** Snooze, Join and the Live Activity from the iPhone gap list come before either new app, because the Watch reuses all three.
2. **Watch v1.** *Built December 19, 2026; Handoff, the ringing alarm on the wrist and closed-app complication updates still need a check on real devices.* Complications, Smart Stack widget, Today view, per-meeting toggle, pause, Join handoff. Small, mostly display work on top of the iPhone.
3. **Mac v1.** *Built December 19, 2026; full-screen apps, sleep, Focus and opening at login still need a check by a person at the Mac.* Menu bar, full-screen alert, notification backup, Join and shortcut, settings, Shortcuts. Larger, because the Mac needs its own scheduler and reliability testing (sleep, multiple displays, Focus).
4. **Later.** Watch-only backup alarm experiment, Watch custom sounds, AppleScript, iPad.

### Decisions

- Apple Watch minimum is watchOS 26.
- The Mac alerts only while the user is actively using it.
- Everything is free on iPhone, Watch and Mac, with no in-app purchases, subscriptions or ads.
- The PRD (v1.1) now records these decisions, with Watch requirements WR-01 to WR-08 and Mac requirements MR-01 to MR-10 in its new section 13.

## Sources

Competitor App Store listings were read from cached copies dated October to December 2026; features are what the listings claim, not hands-on testing. Apple platform facts come from the [AlarmKit documentation](https://developer.apple.com/documentation/alarmkit/scheduling-an-alarm-with-alarmkit), [WWDC25 session 230](https://developer.apple.com/videos/play/wwdc2025/230/), and the [Apple developer forums](https://developer.apple.com/forums/thread/858200).

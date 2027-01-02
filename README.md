<p align="center">
  <img src="docs/images/icon.png" width="112" alt="Schedule Siren app icon">
</p>

<h1 align="center">Schedule Siren</h1>

<p align="center">
  <strong>Real alarms for the meetings in your calendar.</strong><br>
  iPhone · iPad · Apple Watch · Mac
</p>

Calendar notifications are easy to miss: one short sound, or none at all if your phone is on silent. Schedule Siren reads your calendar and sets a real alarm for each meeting. On iPhone and iPad it's a system alarm, like the ones in the Clock app, so it rings even when the device is locked or on silent. You don't have to set anything by hand, and when a meeting moves, its alarm moves too.

The app is free, with no ads and no account.

<p align="center">
  <img src="docs/images/iphone-alarm.png" width="240" alt="An alarm for a meeting ringing on the iPhone Lock Screen, with buttons to stop it or join the call">
  <img src="docs/images/iphone-today.png" width="240" alt="The Today screen on iPhone: a countdown to the next meeting and the rest of the day">
  <img src="docs/images/iphone-upcoming.png" width="240" alt="The Upcoming screen on iPhone: the meetings of the next 7 days, each with its alarm">
</p>

## What it does

- **Rings when you want.** At the start of a meeting, some time before it, or both. You can choose other times for a calendar or a single meeting.
- **Rings only for meetings that matter.** All-day events, declined invitations and events marked Free are left out unless you include them. You can also turn on the bell of a single event marked Free, and choose when all-day events ring. You can also turn off whole calendars, exclude keywords, or allow alarms only during certain hours.
- **Joins the call.** One tap opens the meeting's Zoom, Google Meet, Teams or Webex link.
- **Works across your devices.** Pause, Stop or Snooze on your iPhone, iPad or Mac, and the others follow through your own iCloud account.
- **Shows what will ring.** See the next 7 days at a glance, and why a meeting has no alarm.
- **Is there when you glance.** Widgets on iPhone, iPad and Mac, complications on Apple Watch, plus Siri and Shortcuts.

## On each device

| Device | How it works there |
|---|---|
| **iPhone and iPad** | Set system alarms for your meetings and ring by themselves. |
| **Apple Watch** | Shows your meetings and lets you change alarms, pause and adjust settings from your wrist. The iPhone sets the alarms, and the Watch rings with it. |
| **Mac** | Lives in the menu bar and shows a full-screen alert when a meeting starts, with Join, Snooze and Stop. It alerts you only while you're using the Mac. |

<p align="center">
  <img src="docs/images/mac-alert.png" width="560" alt="The full-screen meeting alert on a Mac, with buttons to join, snooze or stop">
  <img src="docs/images/watch-today.png" width="200" alt="Today's meetings on an Apple Watch">
</p>

You need iOS 26, iPadOS 26, watchOS 26 or macOS 26, or later.

## Good to know

- iOS decides when apps may check for changes in the background. If a meeting is added or moved at the last minute, open the app to be sure its alarm is right.
- The Mac stays silent while it's asleep, locked or unused for five minutes. Your iPhone is there for that.

## Privacy

Your calendar is read on your own devices and is never sent to me or anyone else. What your devices share through iCloud contains no meeting titles. If something goes wrong, the app can send a problem report without your meetings, but only if you agree, and you can change your mind.

Read the full [privacy policy](https://softwaredevelopment.io/schedule-siren/privacy/).

## Help and feedback

The [support page](https://softwaredevelopment.io/schedule-siren/support/) answers common questions and says how to reach me.

## How it's built

The apps are written in Swift and SwiftUI. They use Apple's AlarmKit for the alarms, EventKit for the calendar, CloudKit to share between devices and WidgetKit for the widgets. The code still uses the app's first name, MeetingAlarm.

| Folder | What's in it |
|---|---|
| `MeetingAlarmCore` | The rules shared by all apps: which meetings ring, when, and how alarms follow calendar changes |
| `MeetingAlarm` | The iPhone and iPad app |
| `MeetingAlarmWatch` | The Apple Watch app |
| `MeetingAlarmMac` | The Mac app |
| `MeetingAlarmWidget`, `MeetingAlarmWatchWidget`, `MeetingAlarmMacWidget` | The widgets and Watch complications |
| `PauseSync` | Sharing pauses, Stop and Snooze through iCloud |
| `Reporting` | Problem reports |
| `Shared` | Colors, wording and other pieces used by several apps |
| `docs` | Guides on [testing](docs/TESTING.md), [releasing](docs/RELEASING.md), [screenshots](docs/SCREENSHOTS.md) and [problem reports](docs/SENTRY.md), plus design notes |

## License

Schedule Siren is available under the [MIT license](LICENSE).

The iPhone, iPad and Mac apps include one library, [Sentry](https://github.com/getsentry/sentry-cocoa), for problem reports. Its license and those of the code inside it are in [Acknowledgments.txt](Reporting/Acknowledgments.txt), and in each app under Settings > Acknowledgments.

© 2026 Chris White

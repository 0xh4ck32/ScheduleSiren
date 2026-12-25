# Problem reports (Sentry)

The iPhone, iPad and Mac apps send crashes, hangs and alarm problems to the
Sentry project
[schedule-siren](https://softwaredevelopmentio.sentry.io/projects/schedule-siren/).
The code is `Reporting/ProblemReporter.swift`.

## What is sent

- **Crashes, hangs, and heavy use of the processor or disk**, with the stack
  trace. The text of a crash is removed, because it can quote anything; only
  known phrases of Swift, such as "Index out of range", stay.
- **Alarm problems**: the fixed list `AlarmProblem`, with a count and the kind
  and number of the system error. Each one is sent once per run of the app.
- With each of these: the latest steps (`history.txt` events and the counts of
  each check), app version, where this copy came from, device model, free memory, system version, language,
  region and time zone, and a random number for the installation.

Sentry is set to store no IP address and no place derived from it (Project
settings, Security & Privacy: "Prevent Storing of IP Addresses", and the rule
that removes `$user.geo.**`). Keep both on.

Never sent: meetings, calendar names, links, settings, screenshots, taps, or how
often someone uses the app. When adding a problem, keep to fixed words and
numbers. Changing what is sent also changes the privacy policy and the App
Privacy answers in App Store Connect.

The switch is "Send problem reports" in Settings, on unless turned off, and
separate on each device.

## What Sentry can't see

- **Apple Watch**: Sentry doesn't detect crashes on watchOS. Those, from users
  who share analytics with developers, are in Xcode, Organizer, Crashes.
- **Widgets**: also only in Xcode's Organizer.

## Which copy sent it

The `environment` of each report, a filter at the top of every Sentry page:

| Environment | Copy |
|---|---|
| `production` | App Store |
| `testflight` | TestFlight, and App Review |
| `direct-install` | Put on the device from this Mac |
| `development` | Debug build asked to send a test report |

`Reporting/InstallSource.swift` decides this. Builds up to 28 always said
`production`.

Hangs come only from the system (MetricKit). Sentry's own hang tracker is off:
it reported a 53-minute "hang" when iOS had suspended the app after a background
check. In direct installs the report "The OS watchdog terminated your app" is
off too, because installing a new build over a running app looks the same.

## Working with issues

```
sentry issue list softwaredevelopmentio/schedule-siren
sentry issue view <ID>
```

The CLI installs with `curl https://cli.sentry.dev/install -fsS | bash`; sign in
with `sentry auth login`. `fastlane beta` uploads the symbols that make crashes
readable. For a build installed directly, upload them by hand:

```
sentry debug-file upload softwaredevelopmentio/schedule-siren build/device/Build/Products/Release-iphoneos --wait
```

## Trying it

Debug builds, and so all tests, send nothing. To send a test report from a
Debug build, start it with `-MAReportTest problem`, or `-MAReportTest crash`
followed by another start without a crash. A debugger must not be attached.
These reports have the environment `development`.

# Problem reports (Sentry)

The iPhone, iPad and Mac apps send crashes, hangs and alarm problems to the
Sentry project
[schedule-siren](https://softwaredevelopmentio.sentry.io/projects/schedule-siren/).
Nothing is sent, and Sentry isn't started, until the person agrees. The code is
`Reporting/ProblemReporter.swift`, and `Reporting/ReportSanitizer.swift` decides
what a report may hold.

## What is sent

- **Crashes, hangs, and heavy use of the processor or disk**, with the stack
  trace. The text of a crash is removed, because it can quote anything; only
  known phrases of Swift, such as "Index out of range", stay.
- **Alarm problems**: the fixed list `AlarmProblem`, with a count and the kind
  and number of the system error. Each one is sent once per run of the app.
  For “Alarms vanished before they were due,” `count` is how many the update
  stream omitted. `alarm_readback` says whether a fresh AlarmKit registry read
  succeeded; `missing_on_readback` counts those same alarms still absent on a
  successful read. Zero means the registry still showed them, not that they
  necessarily rang. A failed read does not imply loss. If recovery still
  leaves alarms missing, the existing “Alarms are missing after a check”
  report gives that check’s remaining count.
- With each of these: the latest steps (`history.txt` events without clock times
  and IDs, and the counts of each check), app version, where this copy came
  from, device model, free memory and system version.

The sanitizer is a list of what may stay, so anything Sentry adds in a later
version is removed until someone allows it. It also removes what builds up to
41 still sent: the number of the installation, language, region, time zone,
names of views, battery and connection. Without that number, Sentry can't count
how many devices have a problem.

Sentry is set to store no IP address and no place derived from it (Project
settings, Security & Privacy: "Prevent Storing of IP Addresses", and the rule
that removes `$user.geo.**`). Keep both on. It keeps reports for 30 days, the
limit of its free plan (docs.sentry.io, checked December 26, 2026). To delete one
sooner, open its issue and choose Delete. A bigger plan keeps them longer and
changes the privacy policy.

Never sent: meetings, calendar names, links, settings, screenshots, taps, or how
often someone uses the app. When adding a problem, keep to fixed words and
numbers. Changing what is sent also changes the privacy policy and the App
Privacy answers in App Store Connect.

## Asking first

After setup, Today asks "Send problem reports?" with two equal buttons. On the
Mac, the menu asks. The question stays until it is answered. The switch "Send problem reports" in Settings changes the answer. Each device has
its own, and no answer means no. App Review Guideline 5.1.1(ii) asks for consent
also when the data is anonymous.

Someone who had turned reports off stays off. Someone who had never touched the
switch, which was on in builds up to 41, is asked.

Turning reports off removes the waiting ones before Sentry closes, because
closing sends them. A later yes covers only what happens after it. Sentry's
files are in `Caches/ProblemReports`, so that one removal gets all of them.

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

Debug builds, and so all tests, send nothing. `ProblemReporterTests` puts a
stand-in in place of the network, fills every field of an event with made-up
meeting details and reads what would have been sent. To send a test report from a
Debug build, start it with `-MAReportTest problem`, or `-MAReportTest crash`
followed by another start without a crash. A debugger must not be attached.
These reports have the environment `development`.

## Changing Sentry's version

1. Change `exactVersion` in `project.yml` and run `tools/generate_project.sh`.
2. Run `tools/acknowledgments.py`. It collects the licenses of Sentry and of the
   code inside it, which must be in every copy of the app (Settings >
   Acknowledgments). A Mac unit test fails until then.
3. Check whether the new version includes code whose license is missing in
   Sentry's `THIRD_PARTY_NOTICES.md`, as WebKit's was in 9.38.0.

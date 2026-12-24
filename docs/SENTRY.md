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
  each check), app version, device model, free memory, system version, language,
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

## Working with issues

```
sentry issue list softwaredevelopmentio/schedule-siren
sentry issue view <ID>
```

The CLI installs with `curl https://cli.sentry.dev/install -fsS | bash`; sign in
with `sentry auth login`. `fastlane beta` uploads the symbols that make crashes
readable.

## Trying it

Debug builds, and so all tests, send nothing. To send a test report from a
Debug build, start it with `-MAReportTest problem`, or `-MAReportTest crash`
followed by another start without a crash. A debugger must not be attached.
These reports have the environment `development`.

# Stop and Snooze on every device

**Why:** someone with the app on several devices has to silence each one for the
same meeting. Asked for by Chris on December 25, 2026: "implement it the best
way we can. If it works at least sometimes it will help."

## Approaches

1. **Through the iCloud record that already shares meeting switches (chosen).**
   It wakes the other devices with a push and is encrypted.
2. A record of its own: cleaner, but a new record type can't be taken back once
   it is published, and nothing would be faster.
3. Bluetooth or the local network: iOS doesn't let a closed app listen.

## Design

- `AlarmAnswer` (core): which alarm, when it was answered, and until when it is
  snoozed. Kept for a day in `MeetingSwitches`, by `MeetingCode`. The latest wins.
- Shared only when the person taps Stop, Snooze or Join. An alarm that ends by
  itself, or an alert the Mac closes after a while, silences nothing elsewhere.
- Another device applies it to alarms that ring or are snoozed there. An alarm
  that is still to come rings, so an early alarm that was stopped leaves the one
  at the start alone. Alarms for several meetings need an answer for each.
- Snooze: all devices ring again at the same time. AlarmKit only snoozes for the
  time set with the alarm; if that is more than 30 seconds off, a new alarm that
  counts down starts first and then the old one ends.
- Any failure leaves the alarm ringing.
- A lost push: the Mac asks iCloud every 5 seconds while its alert is open, and
  so does the iPhone or iPad app while it runs. After 2 minutes, every 30.
- The switch is "Share pauses with my devices", with a new note below it.
- **Watch:** it rings with its iPhone, so it needs nothing of its own.

## Limits

- iOS doesn't promise the push, and rarely wakes an app that was swiped away.
- iOS runs no code of ours when an alarm is swiped away instead of stopped.
- The other devices ring until the answer arrives, usually for some seconds.

# A new meeting reaches every device

**Why:** Chris added an event on the iPhone and tapped sync. The iPad and the
Duo showed it only after sync was tapped there too. Asked on December 26, 2026:
"Can we use iCloud to notify the other devices so they can sync right away?"

## Approaches

1. **A note in the iCloud record that shares meeting switches (chosen).** Its
   push already wakes the other devices, and no record type or field is added.
2. A record type of its own: can't be removed once published, and is no faster.
3. Sending the meeting itself: works without the calendar account, but puts
   titles and places in iCloud, and two sources could disagree.

## Design

- `CalendarChange` (core): when, and the `MeetingCode`s that are new and gone.
  It is one value in `MeetingSwitches`; the latest wins, and it goes after a day.
- Every check compares the meetings ahead with the check before. Meetings that
  only came into view because a day passed don't count, and neither does what
  another device has announced already. A moved or renamed meeting is one gone
  and one new.
- A device that gets the note checks only if its calendar lacks the change. It
  asks the calendar accounts for news (`refreshSourcesIfNecessary`), checks, and
  checks again after 2, 3, 5 and 10 seconds until the change is there. For a
  note older than 10 minutes it checks once.
- This waits outside the exchange with iCloud, so Stop and Snooze don't wait.
- The iPhone and iPad app also checks when iOS reports a changed calendar, as
  the Mac app does.
- The switch is "Share pauses with my devices".
- **Watch:** shows what its iPhone found, so it needs nothing of its own.

## Limits

- The event comes through the calendar account. If that takes longer than the
  20 seconds, a later check finds it.
- iOS doesn't promise the push, and rarely wakes an app that was swiped away.
- A changed place, note or end alone is not announced.
- A calendar chosen on one device only makes the others look in vain once.

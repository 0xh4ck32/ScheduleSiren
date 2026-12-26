# Event details

**Why:** someone who opens an event wants to know where it is, who comes, how
long it takes and what it is about, without switching to Calendar. Asked for by
Chris on December 25, 2026: address that opens in a maps app, organizer and
attendees, start, end and duration, notes.

## Approaches

1. **Extend our own details view (chosen).** One SwiftUI view already serves
   iPhone, iPad and Mac, beside the alarm controls.
2. Apple's `EKEventViewController`: complete, but only on iPhone and iPad, and it
   can't show alarm choices. It can also edit events, and the app is read-only.
3. A link to the Calendar app: nothing to build, but it takes the user away and
   there is no supported link to one event.

## Design

- `EventInfo` (core): place, people, notes. The calendar adapter fills it, and
  `MeetingOccurrence` and `AgendaLine` carry it in memory, like the join link.
  Never in snapshots, logs, history or problem reports.
- Order: title, day and time with duration, alarm card, Join, place, alarm
  choices, people, notes. The alarm controls stay where they were; parts of
  unknown length come last. A part without content isn't shown.
- **Place:** an address (found by the system's address detector, or a place with
  coordinates) opens a menu: Apple Maps, Google Maps, Waze, Copy address. The
  iPhone and iPad list only installed apps. On the Mac Google Maps opens in the
  browser, and Waze isn't listed: its link shows no address there. Anything else is plain text. A location that is only a link is left
  out when Join already opens it.
- **People:** organizer, then by reply. The reply is a symbol and a word, never
  colour alone. Rooms come last. More than 6 are folded.
- **Notes:** HTML from Google and Outlook becomes plain text. Long notes are
  folded. Links work; the app shows the whole address before it opens one that
  isn't a known meeting link (PR-06).
- **Mac menu:** a click on a meeting opens it in the window.
- **Watch:** asks the iPhone when a meeting is opened (`WatchRequest.details`) and
  keeps the answer in memory only. Nothing is sent while titles are hidden.

## Not included

Replying to invitations, editing, travel time, contact cards.

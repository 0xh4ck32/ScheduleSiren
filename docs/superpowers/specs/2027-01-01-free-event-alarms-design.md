# An alarm for a single event marked Free

**Why:** Some events are marked Free but matter now and then, such as an on-call
standup that only sometimes needs you. Until now the only way to get an alarm was
"Include events marked Free", which makes all of them ring.

## Approaches

1. **The bell every other meeting has, switched off (chosen).** One place, one
   gesture, and the choice reaches the other devices as it does now.
2. Words in the title that always ring: would ring every week.
3. A third value for the setting ("ask me"): nothing to ask that the bell
   doesn't answer.

## Design

- An event marked Free stays quiet and keeps its line with "Marked Free". If it
  hasn't started, the line also has the bell, switched off. Its details have
  "Ring an alarm" (Mac: "Show an alert").
- Turned on, it is a meeting like the others: next meeting, widgets, Join, its
  own alarm time. Turned off again, it goes back to the quiet line.
- It counts for that one occurrence, not for the series.
- Turned on, it rings outside the working hours too, and when nobody else is
  invited. All-day, canceled and declined events and excluded words still never
  ring, and a pause silences it.
- iPhone, iPad, Mac and Watch. It travels like every other bell
  (`MeetingSwitches`). An older version ignores it.
- "Include events marked Free" stays as it is, off by default.

## Decided while building

- Only turning it on counts. A personal alarm time from before the event was
  marked Free doesn't make it ring.
- The same meeting in two calendars, once marked Free: a choice from another
  device doesn't turn on the free copy when the other one rings anyway.
- During a pause without an end the bell can't be used, as for other meetings.

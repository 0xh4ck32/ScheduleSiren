# App Store pictures that show why you need the app

**Why:** The pictures in the App Store were a tour of the app. They didn't show
why someone needs it, so people scrolled past.

**Goal:** a stranger who scrolls past thinks "I need that" within two seconds.
The first three pictures carry the listing.

**Not goals:** selling an upgrade (the app is completely free), changes to the app
itself, new Watch pictures, other languages.

**It fails if** it looks like a tour again, if a caption promises what the app
doesn't do, or if Apple rejects it.

## Approaches

1. **Small scenes (chosen).** One color and one headline for each picture, and a
   small scene around real app screens. The most work, but the problem is clear at
   a glance.
2. Better captions in today's phone frames. Quick, but still a tour, and it can't
   show a moved meeting or several devices.
3. One scene running across all pictures. Striking, but changing one means
   redoing its neighbors, and each is weaker alone in search results.

## The iPhone set

| # | Headline | Line below | Scene |
|---|---|---|---|
| 1 | Missed the notification? This one rings. | A real alarm for your meetings, even in Silent mode. | The alarm ringing on the Lock Screen, large. Above it a small, pale, generic notification that is easy to miss. Deep indigo |
| 2 | Never set a meeting alarm again | Your calendar sets them for you. | Three plain calendar entries turn into the app's Today screen, each with its bell. Amber |
| 3 | Ring. Tap. You're in. | Put Join on the alarm and go straight to the call. | The alarm with its Join button, a touch point on it, and a generic video call behind. Blue |
| 4 | Meeting moved? So does the alarm. | When your calendar changes, your alarms follow. | A plain entry with 10:30 crossed out and 11:00 beside it, and the app showing the alarm at 11:00. Coral |
| 5 | Lunch doesn't ring | Choose the calendars, hours and words that count. | The day's list: Lunch quiet, the meetings around it with bells. Mint |
| 6 | Stop it on one. The others follow. | iPhone, iPad and Mac, through your own iCloud. | Stop tapped on the iPhone; iPad and Mac beside it. Violet |
| 7 | No account. No ads. No tracking. | Every feature included. Your meetings are never sent to us. | The Upcoming screen with a busy week. Dark |

## The Mac set

| # | Headline | Line below | Scene |
|---|---|---|---|
| 1 | Deep in work? You'll still make the meeting. | An alert that covers your screen, even over full-screen apps. | A display filled edge to edge by the real alert, on a desk with papers and notes around the display. Deep indigo |
| 2 | Your next meeting, always in sight | A countdown in your menu bar. | A strip of menu bar, much enlarged, with "Design Review · 12 min" and the open menu below. Amber |
| 3 | Stop hunting for the link | Join the call in one click, from any app. | A plain invitation full of text, and beside it the app's Join button with the pointer on it. Blue |
| 4 | Sharing your screen? Keep titles private. | Alerts and widgets can say just "Meeting". | The alert with the title "Meeting" in a generic shared-screen frame. Mint |
| 5 | Stop it here. It stops there too. | Mac, iPhone and iPad, through your own iCloud. | The Mac alert with the pointer on Stop, and an iPhone beside it. Violet |
| 6 | No account. No ads. No tracking. | Every feature included. Your meetings are never sent to us. | The Upcoming window. Dark |

## iPad, iPhone Duo and Watch

- iPad and iPhone Duo use the iPhone set's headlines and order, with the scenes
  laid out for their shapes.
- **iPad, picture 1 and 3:** the iPad simulator doesn't wake its Lock Screen for
  an alarm. Use the alarm banner iPadOS shows over another app
  (`docs/PLATFORM_VERIFICATION.md`), with Snooze in 1 and Join in 3. Not the
  app's own ringing screen: it always offers Join, so the line in 3 would be
  wrong there.
- **Duo, picture 1 and 3:** its simulator refuses alarm permission without
  asking, but rings once the app's Alarms switch is on in Settings (tried on
  January 1, 2027). The capture turns it on, so no screenshot from a real phone
  is needed.
- The Duo keeps its closed picture, last, with a headline of its own: "Opens up
  your whole week".
- The Watch pictures stay as they are.

## Rules for captions and scenes

- App screens are the app's own drawing, never retouched. Everything around them
  is plainly not the app: backgrounds, notes, bubbles, pointers, touch points.
- Invented meetings only, no real person's data, and no other company's name in
  captions or scenes. The app's own "Join with Zoom" buttons may appear, because
  the app says that.
- **No "free" and no price in a picture.** Apple's guideline 2.3.7 keeps prices
  out of screenshots. Pictures say "Every feature included"; the promotional text
  says free.
- **Silent mode** may be claimed: an alarm was heard on a silenced iPhone Duo on
  December 31, 2026. **Focus** stays out of pictures until it has been heard on a
  device too.
- **Seen on real devices** (December 31, 2026): Stop on one device silences the
  others (iPhone 6, Mac 5), and the Mac alert covers a full-screen app (the line
  in Mac 1).
- Devices side by side in a picture show the same time. The iPad's
  and Mac's alarms follow the time on the iPhone's, and the pages check it.
- **Other devices** "follow"; never "instantly", "always" or "everywhere". The
  listing says delivery isn't guaranteed.
- **Moved meetings:** no promise of speed. iOS decides when the app may check.
- **Join on the alarm** is a setting; Snooze is the default. So 1 shows Snooze,
  and the line in 3 says to put Join there.
- **Private titles on the Mac:** the setting covers alerts and widgets, not the
  menu bar. If picture 4 shows a menu bar, it must be set to the countdown only.
- No picture is only a settings page.
- One typeface and one page design for everything. A headline must be readable at
  the size the store shows in search results.

## How it is made

- `bundle exec fastlane screenshots` makes everything and uploads nothing.
  `only:` and `device:` make a part of it (`docs/SCREENSHOTS.md`).
- Two steps: take the raw screens (today's tests, with the extra screens below),
  then lay them on pages. The pages for **all** devices are drawn on the Mac, in
  the Mac test target, by one page type (`StorePage`).
- Extra screens: an alarm with Snooze and one with Join, Today before and after a
  move, a list with Lunch left out, and the Mac alert with its title hidden.
  They get meeting lists of their own, with the times the scenes need, such as
  12 minutes to go, 10:30 moved to 11:00, and a Lunch. The list in
  `Shared/ShowcaseMeetings.swift` stays as it is, because the Watch pictures use
  it and mark every meeting in it as ringing.
- Raw screens are kept apart from the finished pictures, so a caption can change
  without running the simulators again.
- Sizes stay as in `fastlane/screenshots.rb`: iPhone 1320 × 2868 and 1206 × 2622,
  Duo 2853 × 2007 open and 1398 × 2034 closed, iPad 2752 × 2064, Mac 2880 × 1800.
  No transparency. The checks for size, number and names get the new counts.
- `frameit`, its captions, its lane and its test are gone, as nothing uses them
  anymore.

## Texts that change with the pictures

Promotional text, at most 170 characters, which can change without a review:

- **iPhone:** Missed the notification? This one rings. Real alarms for the
  meetings in your calendar, even in Silent mode. Every feature is free: no ads,
  no subscription.
- **Mac:** Deep in work? An alert covers your screen when a meeting is due, and
  one click joins the call. Every feature is free: no ads, no subscription.

Descriptions and keywords stay as they are.

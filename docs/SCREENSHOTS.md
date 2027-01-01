# App Store pictures

`bundle exec fastlane screenshots` makes the pictures for the App Store listing
of the iPhone, iPad, Watch and Mac apps. It uploads nothing. Look at the
pictures, then `bundle exec fastlane upload_screenshots` puts them into the
listing, replacing those there. It doesn't submit the app.

| Command | Makes |
|---|---|
| `bundle exec fastlane screenshots` | All of them |
| `bundle exec fastlane screenshots only:pages` | The pages again from the screens taken last, without simulators. Enough after changing a headline or a layout |
| `bundle exec fastlane screenshots only:ios` | New iPhone and iPad screens, then the pages |
| `bundle exec fastlane screenshots only:ios device:Duo` | The same for one of `iPhone`, `Duo` or `iPad`. `screens:banner` takes only the tests with that in their name |
| `bundle exec fastlane screenshots only:watch` | Apple Watch Ultra |
| `bundle exec fastlane screenshots only:mac` | The pages; the Mac's own screens are drawn with them |

| Device | Pictures | Pixels |
|---|---|---|
| iPhone 6.9" and 6.3" | 7 each | 1320 × 2868, 1206 × 2622 |
| iPhone Duo | 7 open, 1 closed | 2853 × 2007, 1398 × 2034 |
| iPad 13" | 7 | 2752 × 2064 |
| Mac | 6 | 2880 × 1800 |
| Apple Watch Ultra | 3 | 422 × 514 |

The pictures land in `fastlane/screenshots/ios/en-US` and
`fastlane/screenshots/mac/en-US`, which git ignores. Two folders, because App
Store Connect keeps the Mac's listing apart. Both commands stop when a picture is
missing, has a size other than
[Apple's](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications),
or has transparency. The store shows them in the order of their file names.

## How it works

Except for the Watch, every picture is a page with a headline and a scene around
real screens of the app. What each page says and why, and the rules for
headlines and scenes, are in the
[design](superpowers/specs/2026-12-31-store-pictures-design.md). In short: the
app's screens are only scaled, cropped, rounded and given a shadow; the meetings
are made up; and no picture names a price.

1. **Screens:** `StoreScreenshotTests` walks the app on new simulators, which are
   deleted afterwards. They stay in `build/screenshots/raw`.
2. **Pages:** `StorePageTests` lays them out with `StorePage`, in the Mac app's
   tests. The Mac's alert, menu and windows are drawn right there. It needs a
   Retina display that is awake and unlocked, but no password, no screen
   recording permission and no free hands.

- **Meetings:** `Shared/ShowcaseMeetings.swift`, the same made-up ones
  everywhere. Debug builds only. No real calendar is read.
- **Time:** the simulators and the Mac pictures use a time zone in which it is
  between 9 and 10 AM, so clocks and meetings always fit a normal morning.
  Devices side by side show the same time: some screens have it in their file
  name, and the Mac and the iPad follow the iPhone's.
- **Ringing alarms** are real ones. The iPhone's and the iPad's ring on iOS 26.0,
  because the iOS 27 simulators refuse alarm permission without asking. The Duo
  has no older iOS, so its test turns on the app's Alarms switch in Settings. The
  iPad's Lock Screen stays dark in the simulator, so its pages show the alarm
  iPadOS lays over other apps.
- **Other screens** run on iOS 27.3 with alarms kept in memory
  (`-MASimulatedAlarms`).
- **Watch:** `WatchStoreScreenshotTests` on a new simulator. The Watch app
  shows the meetings itself (`-MASeedShowcase`), because new simulators rarely
  connect to an iPhone simulator.

When Xcode brings new simulators, update the devices at the top of
`fastlane/store_pages.rb`.

When a test fails, the `.xcresult` and `.log` files in `build/screenshots` show
what was on the screen.

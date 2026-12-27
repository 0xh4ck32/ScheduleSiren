# App Store screenshots

`bundle exec fastlane screenshots` takes the pictures for the App Store listing
of the iPhone, iPad, Watch and Mac apps. It uploads nothing. Look at the
pictures, then `bundle exec fastlane upload_screenshots` puts them into the
listing, replacing those there. It doesn't submit the app.

| Command | Takes |
|---|---|
| `bundle exec fastlane screenshots` | All of them |
| `bundle exec fastlane screenshots only:ios` | iPhone 6.9" and 6.3", iPhone Duo open and closed, iPad 13" |
| `bundle exec fastlane screenshots only:ios device:Duo` | One of those: `6.9`, `6.3`, `Duo` or `iPad` |
| `bundle exec fastlane screenshots only:watch` | Apple Watch Ultra |
| `bundle exec fastlane screenshots only:mac` | Mac |

The pictures land in `fastlane/screenshots/ios/en-US` and
`fastlane/screenshots/mac/en-US`, which git ignores. Two folders, because App
Store Connect keeps the Mac's listing apart. The command stops when a picture is
missing, has a size other than
[Apple's](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications),
or has transparency.

App Store Connect shows the pictures of a device in the order of their file
names. `SCREENSHOT_NAMES` in `fastlane/screenshots.rb` renames those that belong
elsewhere than their test says: on the iPad Upcoming comes first, on the Mac the
menu bar comes second. `upload_screenshots` stops when it finds pictures from
before such a change.

Fastlane's built-in `frameit` action adds a device frame and a title to the
Alarm, Today and Upcoming screenshots on the 6.3-inch and 6.9-inch iPhones.
It uses ImageMagick
(`brew install imagemagick`) and downloads the Fastlane device artwork on first
use. Edit the caption in `fastlane/frameit/en-US/title.strings` and the layout
in `fastlane/frameit/Framefile.json`.

`bundle exec fastlane caption_screenshots` can frame existing raw iPhone
captures without running the simulators or uploading. The resulting
`_framed.png` files replace the corresponding raw PNGs in the upload folder;
recapture with `bundle exec fastlane screenshots only:ios` to apply a later
caption change. To test the rendering locally without changing screenshots,
run `bundle exec ruby fastlane/frameit_test.rb`.

## How it works

- **Meetings:** `Shared/ShowcaseMeetings.swift`, the same made-up ones
  everywhere. Debug builds only. No real calendar is read.
- **Time:** the simulators and the Mac pictures use a time zone in which it is
  between 9 and 10 AM, so clocks and meetings always fit a normal morning.
- **iPhone and iPad:** `StoreScreenshotTests` walks the app on new simulators,
  which are deleted afterwards. The iOS 27 simulators refuse alarm permission
  without asking, so the ringing alarm is a real one on iOS 26.0, and the other
  screens run on iOS 27.3 with alarms kept in memory (`-MASimulatedAlarms`).
  The iPad has no picture of a ringing alarm: its simulator doesn't wake the
  Lock Screen for one.
- **Watch:** `WatchStoreScreenshotTests` on a new simulator. The Watch app
  shows the meetings itself (`-MASeedShowcase`), because new simulators rarely
  connect to an iPhone simulator.
- **Mac:** `MacStoreScreenshotTests` draws the app's views in windows outside
  every display. It needs a Retina display, but no password, no screen
  recording permission and no free hands.

When Xcode brings new simulators, update the devices at the top of
`fastlane/screenshots.rb`.

When a test fails, the `.xcresult` and `.log` files in `build/screenshots` show
what was on the screen.

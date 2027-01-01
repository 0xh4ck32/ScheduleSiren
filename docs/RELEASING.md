# Releasing: TestFlight and the App Store

fastlane builds, signs and uploads. It runs on the Mac that has the project's
Apple account signed in to Xcode.

## Build numbers

`project.yml` holds one version (`MARKETING_VERSION`) and one build number
(`CURRENT_PROJECT_VERSION`) for the iPhone, Watch and Mac apps and all their
widgets. Nothing else sets a number.

- The build number is a whole number that only goes up. It never starts again,
  also not for a new version: the iOS App Store would allow that, the Mac App
  Store does not
  ([TN2420](https://developer.apple.com/library/archive/technotes/tn2420/_index.html)).
- The same number means the same commit on every platform. If only one platform
  is released, the other one skips that number, which Apple allows.
- `bundle exec fastlane bump` raises it. Commit the result.
- Every release build checks that no Siri or Shortcuts text names an Apple
  product, which Apple rejects, and that each app and widget inside carries both
  numbers, and an upload stops if Apple already has that build number.

## Once

1. `bundle install`
2. In App Store Connect, create one app record for `com.0xh4ck32.schedulesiren` with both
   iOS and macOS ticked. The Watch app belongs to the iPhone app.
3. Under Users and Access, Integrations, App Store Connect API, create a Team
   Key with the App Manager role. The key file can be downloaded only once.
   Keep it in `~/.appstoreconnect/private_keys/`, never in the project.
4. Copy `fastlane/.env.example` to `fastlane/.env` and fill it in. Git ignores
   the copy.

5. Sign in to Sentry with `sentry auth login` (see [SENTRY.md](SENTRY.md)).
   `beta` sends each build's symbols there and stops if it can't.

The first upload lets Xcode create the distribution certificate and App Store
profiles in the Apple developer account.

## Commands

| Command | Does |
|---|---|
| `bundle exec fastlane check` | Builds the iPhone, Watch and Mac release versions and checks their numbers. Uploads nothing, signs nothing and needs no key |
| `bundle exec fastlane bump` | Raises the shared build number |
| `bundle exec fastlane screenshots` | Takes the App Store screenshots, see [SCREENSHOTS.md](SCREENSHOTS.md). Uploads nothing |
| `bundle exec fastlane upload_screenshots` | Replaces the screenshots in the listing by the ones taken last. Submits nothing |
| `bundle exec fastlane upload_listing_texts build:40` | Puts the texts from `fastlane/listing` into the listing and chooses that TestFlight build. Submits nothing. This and `upload_screenshots` take `only:ios` or `only:mac` for one app |
| `bundle exec fastlane beta` | Builds the iPhone app with its Watch app and the Mac app, then uploads both to TestFlight |
| `bundle exec fastlane symbols` | Sends the symbols of the current build to Sentry again. `beta` does this itself |
| `bundle exec fastlane ios beta` | Only the iPhone app with its Watch app |
| `bundle exec fastlane mac beta` | Only the Mac app |
| `bundle exec fastlane ios release build:19` | Submits a TestFlight build to App Review, after asking |
| `bundle exec fastlane mac release build:19` | The same for the Mac app |

`beta` runs only on a clean `main`. Run `tools/test.sh full` first.

`release` builds nothing again: it submits the build that testers had. After
approval, the app waits until a person presses Release in App Store Connect.
The description, What's New (`release_notes.txt`), keywords, promotional text,
support and marketing links and the reviewer notes are in `fastlane/listing`: edit them there, because
`upload_listing_texts` overwrites them in App Store Connect. The iPhone and Mac
apps each have their own `review_notes.txt`. The texts describe the next version,
so upload them and the screenshots only when that version is open for editing in
App Store Connect, never while a build is in review. Everything else,
such as the name, privacy policy link, App Privacy answers, age rating, price and
review contact, is edited in App Store Connect.

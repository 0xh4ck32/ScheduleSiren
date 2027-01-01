# App Store screenshots of every app, with made-up meetings. How it works:
# docs/SCREENSHOTS.md
require "json"

SCREENSHOTS = File.join(ROOT, "fastlane", "screenshots")
SCREENSHOT_BUILD = File.join(ROOT, "build", "screenshots")
SCREENSHOT_PREFIX = "Schedule Siren Screenshots "
SIM = "com.apple.CoreSimulator"
IPHONE_ID = APP_ID

WATCH_SCREENSHOTS = { name: "Watch Ultra", size: [422, 514], type: "Apple-Watch-Ultra-4-49mm" }.freeze
MAC_SIZE = [2880, 1800].freeze

def simctl(*args, env: {})
  out, status = Open3.capture2e(env, "xcrun", "simctl", *args)
  UI.user_error!("simctl #{args.first} failed: #{out}") unless status.success?
  out.strip
end

# A time zone in which it is between 9 and 10 AM now, so that the clock and
# the meetings always show a normal morning.
def morning_time_zone
  offset = 9 - Time.now.utc.hour
  offset += 24 if offset < -12
  offset.positive? ? "Etc/GMT-#{offset}" : "Etc/GMT+#{-offset}"
end

# A new simulator each time, so nothing old gets into a picture. It is deleted
# afterwards.
def with_simulator(type, runtime, time_zone = morning_time_zone)
  device = simctl("create", "#{SCREENSHOT_PREFIX}#{type}", "#{SIM}.SimDeviceType.#{type}", "#{SIM}.SimRuntime.#{runtime}")
  simctl("boot", device, env: { "SIMCTL_CHILD_TZ" => time_zone })
  simctl("bootstatus", device, "-b")
  if runtime.start_with?("iOS")
    simctl("status_bar", device, "override", "--dataNetwork", "wifi", "--wifiBars", "3", "--cellularMode", "active",
           "--cellularBars", "4", "--batteryState", "charged", "--batteryLevel", "100")
    simctl("privacy", device, "grant", "calendar", IPHONE_ID)
  end
  yield(device)
ensure
  if device
    Open3.capture2e("xcrun", "simctl", "shutdown", device)
    Open3.capture2e("xcrun", "simctl", "delete", device)
  end
end

def screenshot_xcodebuild(*args, scheme:, env: {}, name: "build-#{scheme}")
  FileUtils.mkdir_p(SCREENSHOT_BUILD)
  log = File.join(SCREENSHOT_BUILD, "#{name}.log")
  command = ["xcodebuild", *args, "-project", PROJECT, "-scheme", scheme, "-derivedDataPath",
             File.join(SCREENSHOT_BUILD, "DerivedData-#{scheme}"), "-quiet"]
  command += ["-enableCodeCoverage", "NO"] unless args.first == "build"
  UI.user_error!("The screenshots failed, see #{log}") unless system(env, *command, out: log, err: %i[child out])
end

# On a very busy Mac xcresulttool once stopped without a word, and worked right
# after; the pictures are in the result either way.
def export_attachments(result, folder)
  out = status = nil
  3.times do |attempt|
    sleep(5 * attempt)
    FileUtils.rm_rf(folder)
    out, status = Open3.capture2e("xcrun", "xcresulttool", "export", "attachments", "--path", result, "--output-path", folder)
    return if status.success?
  end
  UI.user_error!("No pictures in #{result} (#{status}): #{out}")
end

# Runs one test and returns its pictures by name. The result stays in the build
# folder, to see why a test failed.
def take_screenshots(device, name, scheme:, platform:, test:, env: {})
  result = File.join(SCREENSHOT_BUILD, "#{name}.xcresult")
  exported = File.join(SCREENSHOT_BUILD, "#{name}-attachments")
  FileUtils.rm_rf(result)
  screenshot_xcodebuild("test-without-building", "-destination", "platform=#{platform} Simulator,id=#{device}",
                        "-only-testing:#{test}", "-parallel-testing-enabled", "NO", "-resultBundlePath", result,
                        scheme: scheme, env: { "TEST_RUNNER_STORE_SCREENSHOTS" => "1", **env }, name: name)
  export_attachments(result, exported)
  JSON.parse(File.read(File.join(exported, "manifest.json"))).flat_map { |test_result| test_result["attachments"] }
      .filter_map do |attachment|
        picture = attachment["suggestedHumanReadableName"][/^store-(.+?)_\d/, 1]
        [picture, File.binread(File.join(exported, attachment["exportedFileName"]))] if picture
      end.to_h
end

def forget_screenshots(folder, device)
  Dir[File.join(folder, "#{device} - *.png")].each { |file| File.delete(file) }
end

def keep_screenshots(pictures, folder, device)
  FileUtils.mkdir_p(folder)
  pictures.each do |name, data|
    File.binwrite(File.join(folder, "#{device} - #{name}.png"), data)
  end
end

# Apple refuses other sizes and transparency.
def check_screenshot_image(file, sizes)
  header = File.binread(file, 26)
  size = header[16, 8].unpack("NN")
  UI.user_error!("#{file} is #{size.join(' x ')}") unless sizes.include?(size)
  UI.user_error!("#{file} has transparency") if [4, 6].include?(header.getbyte(25))
end

def check_screenshots(folder, device, sizes, count)
  files = Dir[File.join(folder, "#{device} - *.png")]
  UI.user_error!("#{device}: #{files.count} pictures instead of #{count}") unless files.count == count
  files.each { |file| check_screenshot_image(file, sizes) }
  UI.success("#{device}: #{count} pictures, #{sizes.map { |size| size.join(' x ') }.join(' and ')}")
end

def watch_screenshots
  folder = File.join(SCREENSHOTS, "ios", "en-US")
  forget_screenshots(folder, WATCH_SCREENSHOTS[:name])
  screenshot_xcodebuild("build-for-testing", "-destination", "generic/platform=watchOS Simulator", scheme: "MeetingAlarmWatch")
  with_simulator(WATCH_SCREENSHOTS[:type], "watchOS-27-3") do |watch|
    pictures = take_screenshots(watch, WATCH_SCREENSHOTS[:name], scheme: "MeetingAlarmWatch", platform: "watchOS",
                                                                 test: "MeetingAlarmWatchUITests/WatchStoreScreenshotTests")
    keep_screenshots(pictures, folder, WATCH_SCREENSHOTS[:name])
  end
  check_screenshots(folder, WATCH_SCREENSHOTS[:name], [WATCH_SCREENSHOTS[:size]], 3)
end

desc "Make the App Store pictures of all apps; uploads nothing. Only some: only:ios, only:watch, only:mac, or only:pages to draw them again without simulators"
lane :screenshots do |options|
  only = options[:only].to_s
  UI.user_error!("only: is ios, watch, mac or pages") unless ["", "ios", "watch", "mac", "pages"].include?(only)
  sh(File.join(ROOT, "tools", "generate_project.sh"))
  take_raw_screens(options[:screens].to_s, options[:device].to_s) if ["", "ios"].include?(only)
  watch_screenshots if ["", "watch"].include?(only)
  store_pages unless only == "watch"
  UI.success("The pictures are in #{SCREENSHOTS}")
end

# The listings to change: both, or the one named by only:ios or only:mac.
def listings(only)
  all = { "ios" => "ios", "mac" => "osx" }
  UI.user_error!("only: is ios or mac") unless ["", *all.keys].include?(only.to_s)
  only.to_s.empty? ? all : all.slice(only.to_s)
end

desc "Replace the screenshots in the App Store listing by the ones made last; submits nothing. Only one app: only:ios or only:mac"
lane :upload_screenshots do |options|
  chosen = listings(options[:only])
  check_store_pages
  check_screenshots(File.join(SCREENSHOTS, "ios", "en-US"), WATCH_SCREENSHOTS[:name], [WATCH_SCREENSHOTS[:size]], 3)
  connect
  chosen.each do |folder, platform|
    upload_to_app_store(
      app_identifier: APP_ID, platform: platform, app_version: version,
      screenshots_path: File.join(SCREENSHOTS, folder), overwrite_screenshots: true,
      skip_binary_upload: true, skip_metadata: true, submit_for_review: false,
      run_precheck_before_submit: false, force: true
    )
  end
end

# The texts of the listing, from fastlane/listing. Not in fastlane/metadata:
# fastlane always checks that folder and refuses one folder per platform.
# Fields without a file, such as the name, the privacy policy link and the
# review contact, stay as they are in App Store Connect.
def upload_listing(folder, platform, number)
  listing = File.join(ROOT, "fastlane", "listing")
  store_platform = platform == "osx" ? "MAC_OS" : "IOS"
  app = Spaceship::ConnectAPI::App.find(APP_ID)
  # Opens the version in App Store Connect if it isn't there yet.
  app.ensure_version!(version, platform: store_platform)
  # Apple takes changed notes only when there is a review contact.
  review = app.get_edit_app_store_version(platform: store_platform, includes: "appStoreReviewDetail").app_store_review_detail
  notes = { notes: File.read(File.join(listing, folder, "review_notes.txt")) }
  if review && review.contact_first_name.to_s.empty?
    UI.important("#{folder}: reviewer notes not updated, add the review contact in App Store Connect first")
    notes = nil
  end
  upload_to_app_store(
    app_identifier: APP_ID, platform: platform, app_version: version,
    metadata_path: File.join(listing, folder),
    # There is no sign-in, so this also turns off "Sign-in required".
    app_review_information: notes,
    # Once approved, it waits for a person to press Release.
    automatic_release: false,
    skip_binary_upload: true, skip_screenshots: true, submit_for_review: false,
    run_precheck_before_submit: false, force: true
  )
  return if number.empty?
  build = Spaceship::ConnectAPI::Build.all(app_id: app.id, version: version, build_number: number, platform: store_platform).first
  UI.user_error!("#{folder}: Apple has no build #{number}") unless build
  app.get_edit_app_store_version(platform: store_platform).select_build(build_id: build.id)
  UI.success("#{folder}: build #{number} is chosen for version #{version}")
end

desc "Put the texts in fastlane/listing into the App Store listing, and choose a build, for example build:40; submits nothing. Only one app: only:ios or only:mac"
lane :upload_listing_texts do |options|
  connect
  listings(options[:only]).each { |folder, platform| upload_listing(folder, platform, options[:build].to_s) }
end

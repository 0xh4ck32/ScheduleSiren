# App Store screenshots of every app, with made-up meetings. How it works:
# docs/SCREENSHOTS.md
require "json"
require "tmpdir"

SCREENSHOTS = File.join(ROOT, "fastlane", "screenshots")
SCREENSHOT_BUILD = File.join(ROOT, "build", "screenshots")
SCREENSHOT_PREFIX = "Schedule Siren Screenshots "
SIM = "com.apple.CoreSimulator"
IPHONE_ID = APP_ID

# The iOS 27 simulators refuse alarm permission, so the ringing alarm is
# pictured on iOS 26.0. The iPad simulator doesn't wake its Lock Screen for one.
IPHONE_SCREENSHOTS = [
  { name: "iPhone 6.9", size: [1320, 2868], screens: "iPhone-18-Pro-Max", alarm: "iPhone-17-Pro-Max" },
  { name: "iPhone 6.3", size: [1206, 2622], screens: "iPhone-18-Pro", alarm: "iPhone-17-Pro" },
  { name: "iPhone Duo", size: [2853, 2007], screens: "iPhone-Duo" },
  { name: "iPad 13", size: [2752, 2064], screens: "iPad-Pro-13-inch-M5-12GB" }
].freeze
WATCH_SCREENSHOTS = { name: "Watch Ultra", size: [422, 514], type: "Apple-Watch-Ultra-4-49mm" }.freeze
MAC_SIZE = [2880, 1800].freeze

# App Store Connect gets the pictures in the order of their file names. These
# are the ones whose place or look differs from what the tests call them.
SCREENSHOT_NAMES = {
  "iPad 13" => { "3-upcoming" => "1-upcoming" },
  "Mac" => { "4-menu" => "2-menu", "2-today" => "3-today", "3-upcoming" => "4-upcoming" }
}.freeze
CAPTIONED_SCREENSHOTS = %w[1-alarm 2-today 3-upcoming].freeze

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
def with_simulator(type, runtime)
  device = simctl("create", "#{SCREENSHOT_PREFIX}#{type}", "#{SIM}.SimDeviceType.#{type}", "#{SIM}.SimRuntime.#{runtime}")
  simctl("boot", device, env: { "SIMCTL_CHILD_TZ" => morning_time_zone })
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

# Runs one test and returns its pictures by name. The result stays in the build
# folder, to see why a test failed.
def take_screenshots(device, name, scheme:, platform:, test:)
  result = File.join(SCREENSHOT_BUILD, "#{name}.xcresult")
  exported = File.join(SCREENSHOT_BUILD, "#{name}-attachments")
  FileUtils.rm_rf([result, exported])
  screenshot_xcodebuild("test-without-building", "-destination", "platform=#{platform} Simulator,id=#{device}",
                        "-only-testing:#{test}", "-parallel-testing-enabled", "NO", "-resultBundlePath", result,
                        scheme: scheme, env: { "TEST_RUNNER_STORE_SCREENSHOTS" => "1" }, name: name)
  out, status = Open3.capture2e("xcrun", "xcresulttool", "export", "attachments", "--path", result, "--output-path", exported)
  UI.user_error!("No pictures in #{result}: #{out}") unless status.success?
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
    store_name = SCREENSHOT_NAMES.dig(device, name) || name
    File.binwrite(File.join(folder, "#{device} - #{store_name}.png"), data)
  end
end

# The two standard iPhone sizes are the ones with alarm captures.
def captioned_screenshot_names(devices)
  devices.select { |device| device[:alarm] }.flat_map do |device|
    CAPTIONED_SCREENSHOTS.map { |name| [device[:size], "#{device[:name]} - #{name}"] }
  end
end

# Wait for capture workers before invoking frameit, which changes the working
# directory while it runs.
def frame_iphone_screenshots(folder, devices)
  captures = captioned_screenshot_names(devices).filter_map do |size, name|
    raw = File.join(folder, "#{name}.png")
    framed = File.join(folder, "#{name}_framed.png")
    next if !File.exist?(raw) && File.file?(framed)

    UI.user_error!("Missing #{raw}. Run `bundle exec fastlane screenshots only:ios`.") unless File.file?(raw)
    [size, raw, framed]
  end
  return if captures.empty?

  Dir.mktmpdir do |stage|
    config = File.join(ROOT, "fastlane", "frameit")
    locale = File.basename(folder)
    FileUtils.cp(File.join(config, "Framefile.json"), stage)
    FileUtils.cp_r(File.join(config, locale), stage)
    inputs = File.join(stage, locale)
    captures.each { |_, raw, _| FileUtils.cp(raw, inputs) }
    frame_screenshots(path: stage)

    # frameit logs per-image errors and continues. Do not replace any originals
    # unless all the expected upload-sized images were actually rendered.
    captures.each do |size, _, framed|
      output = File.join(inputs, File.basename(framed))
      UI.user_error!("frameit did not create #{File.basename(framed)}") unless File.file?(output)
      check_screenshot_image(output, [size])
    end
    captures.each do |_, raw, framed|
      FileUtils.mv(File.join(inputs, File.basename(framed)), framed)
      File.delete(raw)
    end
  end
end

# Pictures from before the order or the captions changed.
def check_screenshot_names
  names = captioned_screenshot_names(IPHONE_SCREENSHOTS).map { |_, name| ["ios", "#{name}_framed"] }
  SCREENSHOT_NAMES.each { |device, new| new.each_value { |name| names << [device == "Mac" ? "mac" : "ios", "#{device} - #{name}"] } }
  missing = names.reject { |folder, name| File.exist?(File.join(SCREENSHOTS, folder, "en-US", "#{name}.png")) }
  return if missing.empty?
  UI.user_error!("Missing: #{missing.map(&:last).join(', ')}. Run `bundle exec fastlane screenshots`.")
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

def ios_screenshots(only_device)
  folder = File.join(SCREENSHOTS, "ios", "en-US")
  devices = IPHONE_SCREENSHOTS.select { |device| device[:name].downcase.include?(only_device.downcase) }
  UI.user_error!("There is no device #{only_device}") if devices.empty?
  scheme = "MeetingAlarm"
  screenshot_xcodebuild("build-for-testing", "-destination", "generic/platform=iOS Simulator", scheme: scheme)
  jobs = Queue.new
  devices.each do |device|
    forget_screenshots(folder, device[:name])
    { screens: ["iOS-27-3", "testScreens"], alarm: ["iOS-26-0", "testRingingAlarm"] }.each do |kind, (runtime, test)|
      jobs << [device[:name], device[kind], runtime, test] if device[kind]
    end
  end
  jobs.close
  # Three simulators at a time; more would slow each other down.
  workers = Array.new(3) do
    Thread.new do
      Thread.current.report_on_exception = false
      while (name, type, runtime, test = jobs.pop)
        with_simulator(type, runtime) do |simulator|
          pictures = take_screenshots(simulator, "#{name} #{test}", scheme: scheme, platform: "iOS",
                                                                    test: "MeetingAlarmUITests/StoreScreenshotTests/#{test}")
          keep_screenshots(pictures, folder, name)
        end
      end
    end
  end
  errors = workers.filter_map { |worker| worker.join && nil rescue $! }
  raise errors.first if errors.any?
  frame_iphone_screenshots(folder, devices)
  devices.each do |device|
    duo = device[:name].end_with?("Duo")
    # The Duo's fifth picture shows it closed.
    check_screenshots(folder, device[:name], duo ? [device[:size], [1398, 2034]] : [device[:size]], device[:alarm] || duo ? 5 : 4)
  end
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

def mac_screenshots
  folder = File.join(SCREENSHOTS, "mac", "en-US")
  FileUtils.rm_rf(folder)
  Dir.mktmpdir do |pictures|
    screenshot_xcodebuild("test", "-destination", "platform=macOS",
                          "-only-testing:MeetingAlarmMacTests/MacStoreScreenshotTests", scheme: "MeetingAlarmMac",
                          env: { "TEST_RUNNER_STORE_SCREENSHOTS" => pictures, "TEST_RUNNER_TZ" => morning_time_zone })
    keep_screenshots(Dir["#{pictures}/*.png"].to_h { |file| [File.basename(file, ".png"), File.binread(file)] }, folder, "Mac")
  end
  check_screenshots(folder, "Mac", [MAC_SIZE], 4)
end

desc "Take the App Store screenshots of all apps; uploads nothing. Only some: only:ios, only:watch or only:mac"
lane :screenshots do |options|
  only = options[:only].to_s
  UI.user_error!("only: is ios, watch or mac") unless ["", "ios", "watch", "mac"].include?(only)
  sh(File.join(ROOT, "tools", "generate_project.sh"))
  ios_screenshots(options[:device].to_s) if ["", "ios"].include?(only)
  watch_screenshots if ["", "watch"].include?(only)
  mac_screenshots if ["", "mac"].include?(only)
  UI.success("The screenshots are in #{SCREENSHOTS}")
end

desc "Use frameit to caption existing iPhone Alarm, Today and Upcoming screenshots; uploads nothing"
lane :caption_screenshots do
  frame_iphone_screenshots(File.join(SCREENSHOTS, "ios", "en-US"), IPHONE_SCREENSHOTS)
end

desc "Replace the screenshots in the App Store listing by the ones taken last; submits nothing"
lane :upload_screenshots do
  counts = { "ios" => 22, "mac" => 4 }
  counts.each do |folder, count|
    found = Dir[File.join(SCREENSHOTS, folder, "en-US", "*.png")].count
    UI.user_error!("#{folder}: #{found} pictures instead of #{count}. Run `bundle exec fastlane screenshots`.") unless found == count
  end
  check_screenshot_names
  connect
  { "ios" => "ios", "mac" => "osx" }.each do |folder, platform|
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

desc "Put the texts in fastlane/listing into the App Store listing, and choose a build, for example build:40; submits nothing"
lane :upload_listing_texts do |options|
  connect
  { "ios" => "ios", "mac" => "osx" }.each { |folder, platform| upload_listing(folder, platform, options[:build].to_s) }
end

# The App Store pictures as pages with a headline and a scene around real app
# screens (docs/superpowers/specs/2026-12-31-store-pictures-design.md). First
# the screens, then the pages, so a caption can change without simulators.
STORE_RAW = File.join(SCREENSHOT_BUILD, "raw")
# The folder, the sizes and the number of pages.
STORE_PAGES = {
  "iPhone 6.9" => ["ios", [[1320, 2868]], 7],
  "iPhone 6.3" => ["ios", [[1206, 2622]], 7],
  # The last one shows it closed.
  "iPhone Duo" => ["ios", [[2853, 2007], [1398, 2034]], 8],
  "iPad 13" => ["ios", [[2752, 2064]], 7],
  "Mac" => ["mac", [MAC_SIZE], 6]
}.freeze

# [runtime, simulator, tests]. The iOS 27 simulators refuse alarm permission;
# testRingingBanner turns it on in Settings, which the Duo needs.
STORE_RAW_JOBS = {
  "iPhone 6.9" => [
    ["iOS-26-0", "iPhone-17-Pro-Max", %w[testRingingAlarm testRingingAlarmWithJoin]],
    ["iOS-27-3", "iPhone-18-Pro-Max", %w[testPitchScreens]]
  ],
  "iPhone Duo" => [["iOS-27-3", "iPhone-Duo", %w[testPitchScreens testRingingBanner testRingingBannerWithJoin]]],
  "iPad 13" => [
    ["iOS-27-3", "iPad-Pro-13-inch-M5-12GB", %w[testPitchScreens]],
    ["iOS-26-0", "iPad-Pro-13-inch-M5-12GB", %w[testRingingBanner testRingingBannerWithJoin]],
    ["iOS-26-0", "iPad-Pro-13-inch-M5-12GB", %w[testRingingInTheApp]]
  ]
}.freeze

# When the iPhone's alarm rang, in minutes after midnight. Its full screen
# comes when it likes, the iPad's at any minute, so the iPad follows.
def raw_alarm_minute
  file = Dir[File.join(STORE_RAW, "iPhone 6.9 - 1-alarm-*.png")].first || UI.user_error!("First the iPhone's alarm: screens:ringingalarm")
  hours, minutes = file[/(\d+)\.png\z/, 1].to_i.divmod(100)
  (hours * 60) + minutes
end

# A clock that reaches `minute` in six minutes; until then the simulator starts.
def time_zone_before(minute)
  now = Time.now.utc
  ahead = minute - 6 - (now.hour * 60) - now.min
  ahead += 1440 if ahead < -720
  format("GMT%s%02d%02d", ahead.negative? ? "-" : "+", *ahead.abs.divmod(60))
end

def take_raw_screens(only = "", device = "")
  scheme = "MeetingAlarm"
  screenshot_xcodebuild("build-for-testing", "-destination", "generic/platform=iOS Simulator", scheme: scheme)
  wanted = STORE_RAW_JOBS.flat_map { |name, jobs| jobs.map { |job| [name, *job] } }
                         .select { |name, *, tests| name.match?(/#{device}/i) && tests.any? { |test| test.match?(/#{only}/i) } }
  # Two simulators at a time at most.
  wanted.each_slice(2) do |pair|
    threads = pair.map do |name, runtime, type, tests|
      Thread.new do
        Thread.current.report_on_exception = false
        minute = raw_alarm_minute if tests.include?("testRingingInTheApp")
        with_simulator(type, runtime, minute ? time_zone_before(minute) : morning_time_zone) do |simulator|
          tests.each do |test|
            pictures = take_screenshots(simulator, "#{name} #{test}", scheme: scheme, platform: "iOS",
                                                                      test: "MeetingAlarmUITests/StoreScreenshotTests/#{test}",
                                                                      env: { "TEST_RUNNER_STORE_ALARM_MINUTE" => minute.to_s })
            UI.user_error!("#{test} took no picture") if pictures.empty?
            # Some names contain a time; only the last one counts.
            forget_timed_screens(name, pictures.keys)
            keep_screenshots(pictures, STORE_RAW, name)
          end
        end
      end
    end
    errors = threads.filter_map { |thread| thread.join && nil rescue $! }
    raise errors.first if errors.any?
  end
end

def forget_timed_screens(name, pictures)
  pictures.filter_map { |picture| picture[/\A(.+)-\d{3,4}\z/, 1] }
          .each { |screen| Dir[File.join(STORE_RAW, "#{name} - #{screen}-*.png")].each { |file| File.delete(file) } }
end

# Draws the pages of all devices from the screens taken last.
def store_pages
  drawn = File.join(SCREENSHOT_BUILD, "pages")
  FileUtils.rm_rf(drawn)
  FileUtils.mkdir_p(drawn)
  # macOS draws windows completely only while the display is awake.
  awake = spawn("caffeinate", "-u", "-t", "900")
  screenshot_xcodebuild("test", "-destination", "platform=macOS", "-only-testing:MeetingAlarmMacTests/StorePageTests",
                        scheme: "MeetingAlarmMac",
                        env: { "TEST_RUNNER_STORE_PAGES" => drawn, "TEST_RUNNER_STORE_RAW" => STORE_RAW, "TEST_RUNNER_TZ" => morning_time_zone })
  STORE_PAGES.each { |device, (_, sizes, count)| check_screenshots(drawn, device, sizes, count) }
  # Only now, so that the last good ones stay if something is missing. The
  # Watch's pictures aren't pages.
  %w[ios mac].each do |folder|
    store = File.join(SCREENSHOTS, folder, "en-US")
    FileUtils.mkdir_p(store)
    Dir[File.join(store, "*.png")].each { |file| File.delete(file) unless File.basename(file).start_with?(WATCH_SCREENSHOTS[:name]) }
  end
  STORE_PAGES.each do |device, (folder, *)|
    Dir[File.join(drawn, "#{device} - *.png")].each { |file| FileUtils.cp(file, File.join(SCREENSHOTS, folder, "en-US")) }
  end
ensure
  Process.kill("TERM", awake) && Process.wait(awake) if awake
end

def check_store_pages
  STORE_PAGES.each { |device, (folder, sizes, count)| check_screenshots(File.join(SCREENSHOTS, folder, "en-US"), device, sizes, count) }
end

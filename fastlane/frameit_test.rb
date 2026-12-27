# From the repo root: bundle exec ruby fastlane/frameit_test.rb
require "fastlane"
require "fileutils"
require "tmpdir"

Fastlane.load_actions
fastfile = Fastlane::FastFile.new(File.expand_path("Fastfile", __dir__))
fastfile.parse('lane :test_frameit do |options|; frame_iphone_screenshots(options[:folder], IPHONE_SCREENSHOTS); end')

Dir.mktmpdir do |tmp|
  folder = File.join(tmp, "en-US")
  FileUtils.mkdir_p(folder)
  sizes = { "iPhone 6.9" => [1320, 2868], "iPhone 6.3" => [1206, 2622] }
  captioned = %w[1-alarm 2-today 3-upcoming]
  sizes.each do |device, size|
    raw = File.join(folder, "#{device} - 1-alarm.png")
    abort "Could not create screenshot fixture" unless system("magick", "-size", size.join("x"), "xc:#334455", "PNG24:#{raw}")
    captioned.drop(1).each { |name| FileUtils.cp(raw, File.join(folder, "#{device} - #{name}.png")) }
  end
  control = File.join(folder, "iPhone 6.9 - 4-meeting.png")
  FileUtils.cp(File.join(folder, "iPhone 6.9 - 1-alarm.png"), control)
  untouched = File.binread(control)

  fastfile.runner.execute(:test_frameit, nil, { folder: folder })
  sizes.each do |device, size|
    captioned.each do |name|
      raw = File.join(folder, "#{device} - #{name}.png")
      framed = File.join(folder, "#{device} - #{name}_framed.png")
      abort "Expected a framed replacement for #{device} - #{name}" unless File.file?(framed) && !File.exist?(raw)
      header = File.binread(framed, 26)
      abort "Incorrect dimensions for #{framed}" unless header[16, 8].unpack("NN") == size
      abort "Unexpected alpha channel for #{framed}" if [4, 6].include?(header.getbyte(25))
      colors = IO.popen(["magick", framed, "-crop", "#{size.first}x#{size.last / 9}+0+0", "+repage", "-format", "%k", "info:"], &:read)
      abort "Expected title pixels above the image for #{framed}" unless $?.success? && colors.to_i > 2
    end
  end
  abort "An uncaptioned screenshot changed" unless File.binread(control) == untouched
  fastfile.runner.execute(:test_frameit, nil, { folder: folder })
  puts "Both iPhone sizes have opaque, correctly sized title images; unrelated screenshots are unchanged."
end

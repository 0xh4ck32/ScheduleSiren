import AppKit
import MeetingAlarmCore
import SwiftUI
import Testing
import Vision

/// The App Store pages (docs/superpowers/specs/2026-12-31-store-pictures-design.md),
/// made by `bundle exec fastlane store_pages`. The phone's screens come from
/// the simulators, the Mac's are drawn here.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["STORE_PAGES"] != nil)) @MainActor
struct StorePageTests {
    private static let amber = 0xFFC83D, night = 0x15132F
    private typealias P = StorePage

    // MARK: - iPhone

    @Test func phoneRings() throws {
        let screen = try rawTimed("1-alarm").0, page = P(.phone, from: 0x2B2296, to: 0x7466F5, light: [(CGPoint(x: 220, y: 640), 0x8F83FF)])
        let end = page.headline("Missed the\nnotification?\nThis one rings.", "A real alarm for your meetings,\neven in Silent mode.", top: 42, titleSize: 54, lineSize: 23)
        #expect(end < 284)
        let width: CGFloat = 284, frame = CGRect(x: 220 - width / 2, y: 325, width: width, height: width * CGFloat(screen.height) / CGFloat(screen.width))
        #expect(frame.maxY < 950, "The alarm is cut off")
        page.waves(around: frame.insetBy(dx: -8, dy: -8), radius: width * 0.14 + 8, step: 10, P.color(Self.amber))
        page.phone(screen, x: frame.minX, y: frame.minY, width: width)
        // The one that is easy to miss: small, pale, and not the app's.
        let note = CGRect(x: 30, y: 374, width: 246, height: 48)
        page.shadowed(P.rounded(note, 15), P.color(0xB9B7CC), height: 0.3)
        page.fill(P.rounded(CGRect(x: note.minX + 10, y: note.minY + 10, width: 28, height: 28), 7), P.color(0xFFFFFF, 0.5))
        page.write(P.text("Design Review", 14, .semibold, P.color(0x45435C)), note.minX + 48, note.minY + 7)
        page.write(P.text("Starting now", 13, .regular, P.color(0x5E5C74)), note.minX + 48, note.minY + 24)
        try save("iPhone 6.9 - 1-rings", page)
    }

    @Test func phoneSetsAlarms() throws {
        let (screen, first) = try rawTimed("today")
        let page = P(.phone, from: 0xFFB81F, to: 0xFFDB7A, ink: Self.night)
        let end = page.headline("Never set a\nmeeting alarm\nagain", "Your calendar sets them for you.", top: 46, titleSize: 54, lineSize: 23)
        #expect(end < 290)
        page.phone(screen, x: 50, y: 452, width: 340)
        // Plain entries, as any calendar has them.
        for (index, entry) in [("Design Review", 0, 0x2F7BE8), ("1:1 with Alex", 90, 0x1FA971), ("Customer Call", 180, 0xE0555A)].enumerated() {
            let frame = CGRect(x: 24, y: 292 + CGFloat(index) * 54, width: 392, height: 47)
            page.shadowed(P.rounded(frame, 11), .white, height: 0.35)
            page.fill(P.rounded(CGRect(x: frame.minX + 9, y: frame.minY + 8, width: 5, height: 31), 2.5), P.color(entry.2))
            page.write(P.text(entry.0, 20, .semibold, P.color(0x1B1B2A)), frame.minX + 25, frame.minY + 11)
            let time = P.text(Self.clock(first + entry.1), 18, .medium, P.color(0x6A6880))
            page.write(time, frame.maxX - 16 - time.size().width, frame.minY + 12)
        }
        try save("iPhone 6.9 - 2-sets", page)
    }

    @Test func phoneJoins() throws {
        let screen = try rawTimed("alarm-join").0, ratio = CGFloat(screen.height) / CGFloat(screen.width)
        let page = P(.phone, from: 0x0A4BDB, to: 0x3FA9FF, light: [(CGPoint(x: 60, y: 900), 0x1B2FC0)])
        let end = page.headline("Ring. Tap.\nYou\u{2019}re in.", "Put Join on the alarm and\ngo straight to the call.", top: 48, titleSize: 64, lineSize: 24)
        #expect(end < 296)
        let alarm = page.phone(screen, x: 18, y: 330, width: 252)
        let call = CGRect(x: 258, y: 452, width: 244, height: 244 * ratio)
        page.phone(call) { videoCall(on: page, call) }
        page.touch(CGPoint(x: alarm.minX + alarm.width * 0.24, y: alarm.minY + alarm.height * 0.805), radius: 15)
        try save("iPhone 6.9 - 3-join", page)
    }

    @Test func phoneFollowsTheCalendar() throws {
        let (screen, first) = try rawTimed("details")
        let page = P(.phone, from: 0xFF5A4E, to: 0xFF9A7A, light: [(CGPoint(x: 400, y: 880), 0xF0407A)])
        let end = page.headline("Meeting moved?\nSo does the\nalarm.", "When your calendar changes,\nyour alarms follow.", top: 46, titleSize: 51, lineSize: 23)
        #expect(end < 296)
        page.phone(screen, x: 32, y: 448, width: 376)
        // A plain entry with the new time in it, two hours later.
        let entry = CGRect(x: 24, y: 312, width: 392, height: 112)
        page.turned(-2, entry) {
            page.shadowed(P.rounded(entry, 16), .white, height: 0.45)
            page.fill(P.rounded(CGRect(x: entry.minX + 12, y: entry.minY + 14, width: 6, height: 84), 3), P.color(0xE0555A))
            page.write(P.text("Customer Call", 25, .bold, P.color(0x1B1B2A)), entry.minX + 32, entry.minY + 16)
            let old = P.text(Self.clock(first + 60), 23, .medium, P.color(0x8B899C)), y = entry.minY + 62, x = entry.minX + 32
            page.write(old, x, y)
            page.fill(P.rounded(CGRect(x: x - 4, y: y + old.size().height / 2, width: old.size().width + 8, height: 3), 1.5), P.color(0xE03A3E))
            page.symbol("arrow.right", center: CGPoint(x: x + old.size().width + 34, y: y + 14), height: 17, P.color(0x1B1B2A))
            page.write(P.text(Self.clock(first + 180), 27, .heavy, P.color(0x1B1B2A)), x + old.size().width + 60, y - 3)
        }
        try save("iPhone 6.9 - 4-moves", page)
    }

    @Test func phoneSkipsLunch() throws {
        let screen = try raw("lunch"), page = P(.phone, from: 0x5BDDB6, to: 0xBDF6E2, ink: Self.night)
        let end = page.headline("Lunch\ndoesn\u{2019}t ring", "Choose the calendars, hours\nand words that count.", top: 48, titleSize: 66, lineSize: 24)
        #expect(end < 272)
        let phone = page.phone(screen, x: 40, y: 304, width: 360), scale = phone.width / CGFloat(screen.width)
        // The app's own row, enlarged where it is.
        let row = try skippedRow(screen), picture = try #require(screen.cropping(to: row)), width: CGFloat = 424
        let size = CGSize(width: width, height: width * row.height / row.width)
        page.picture(picture, CGRect(x: 220 - width / 2, y: phone.minY + row.midY * scale - size.height / 2, width: width, height: size.height), radius: 14)
        try save("iPhone 6.9 - 5-skips", page)
    }

    @Test func phoneStopsTheOthers() throws {
        let (screen, time) = try rawTimed("1-alarm")
        let mac = try alert(CGSize(width: 1040, height: 650), at: time), pad = try rawPad("alarm-app")
        let clock = "\(time / 60):\(String(format: "%02d", time % 60))"
        #expect(try words(pad).contains { $0.0.contains(clock + "\u{2013}") || $0.0.contains(clock + "-") }, "The iPad's alarm isn't at \(clock)")
        let page = P(.phone, from: 0x6A1FC2, to: 0xC36BFF, light: [(CGPoint(x: 380, y: 700), 0xD78CFF)])
        let end = page.headline("Stop it on one.\nThe others\nfollow.", "iPhone, iPad and Mac,\nthrough your own iCloud.", top: 46, titleSize: 56, lineSize: 23)
        #expect(end < 300)
        let display = CGRect(x: 92, y: 328, width: 330, height: 206.25)
        page.display(mac, display)
        let tablet = CGRect(x: 240, y: 640, width: 182, height: 182 * CGFloat(pad.height) / CGFloat(pad.width))
        page.display(pad, tablet)
        stopped(on: page, CGPoint(x: 354, y: display.minY), 18)
        stopped(on: page, CGPoint(x: tablet.midX, y: tablet.minY), 18)
        let phone = page.phone(screen, x: 22, y: 510, width: 198)
        page.touch(CGPoint(x: phone.minX + phone.width * 0.76, y: phone.minY + phone.height * 0.93), radius: 14)
        try save("iPhone 6.9 - 6-stop", page)
    }

    @Test func phoneKeepsToItself() throws {
        let page = P(.phone, from: 0x0C0B1E, to: 0x2A2656, light: [(CGPoint(x: 220, y: 700), 0x4B3FB0)])
        let end = page.headline("No account.\nNo ads.\nNo tracking.", "Every feature included. Your\nmeetings are never sent to us.", top: 46, titleSize: 62, lineSize: 24)
        #expect(end < 324)
        page.phone(try raw("upcoming"), x: 44, y: 352, width: 352)
        try save("iPhone 6.9 - 7-private", page)
    }

    // MARK: - iPad and iPhone Duo

    /// The open Duo is as wide as an iPad, so they share their pages.
    enum Wide: String, CaseIterable {
        case pad = "iPad 13", duo = "iPhone Duo"
        var format: StorePage.Format { self == .pad ? .pad : .duo }
        var corner: CGFloat { self == .pad ? 0.018 : 0.045 }
    }

    /// The alarm as iOS lays it over other apps, without what is behind it.
    private func banner(_ name: String, _ device: Wide) throws -> CGImage {
        let screen = try rawTimed(name, of: device.rawValue).0, k = CGFloat(screen.width) / 1000
        switch device {
        case .pad: return try #require(screen.cropping(to: CGRect(x: 319.6 * k, y: 7 * k, width: 360.8 * k, height: 57.4 * k).integral))
        case .duo: return try #require(cutOutBanner(screen, row: Int(62 * k)), "No banner")
        }
    }

    private func lay(_ banner: CGImage, on page: StorePage, _ device: Wide, top: CGFloat, width: CGFloat) -> CGRect {
        let height = width * CGFloat(banner.height) / CGFloat(banner.width), frame = CGRect(x: 688 - width / 2, y: top, width: width, height: height)
        page.picture(banner, frame, radius: device == .pad ? width * 0.036 : height / 2)
        return frame
    }

    /// A screen, or whatever `draw` puts there.
    private func tablet(on page: StorePage, _ device: Wide, _ frame: CGRect, _ draw: () -> Void) {
        let edge = frame.width * 0.014, corner = frame.width * device.corner
        page.shadowed(P.rounded(frame.insetBy(dx: -edge - 2, dy: -edge - 2), corner + edge + 2), P.color(0x77758A))
        page.fill(P.rounded(frame.insetBy(dx: -edge, dy: -edge), corner + edge), P.color(0x0B0B10))
        page.context.saveGState()
        page.context.addPath(P.rounded(frame, corner))
        page.context.clip()
        draw()
        page.context.restoreGState()
    }

    private func tablet(on page: StorePage, _ device: Wide, _ screen: CGImage, x: CGFloat, y: CGFloat, width: CGFloat) -> CGRect {
        let frame = CGRect(x: x, y: y, width: width, height: width * CGFloat(screen.height) / CGFloat(screen.width))
        tablet(on: page, device, frame) { page.flat(screen, frame) }
        return frame
    }

    @Test(arguments: Wide.allCases) func wideRings(_ device: Wide) throws {
        let page = P(device.format, from: 0x2B2296, to: 0x7466F5, light: [(CGPoint(x: 688, y: 620), 0x8F83FF)])
        let end = page.headline("Missed the notification?\nThis one rings.", "A real alarm for your meetings, even in Silent mode.", top: 40, titleSize: 84, lineSize: 34)
        #expect(end < 312)
        // Some document that someone is deep in.
        let screen = CGRect(x: 168, y: 400, width: 1040, height: 780)
        tablet(on: page, device, screen) {
            page.fill(CGPath(rect: screen, transform: nil), P.color(0xE9E8F0))
            let sheet = CGRect(x: screen.minX + 130, y: screen.minY + 70, width: screen.width - 260, height: 800)
            page.fill(CGPath(rect: sheet, transform: nil), .white)
            page.write(P.text("Launch plan", 40, .bold, P.color(0x2A2A3A)), sheet.minX + 60, sheet.minY + 130)
            for index in 0..<12 {
                let width = (sheet.width - 120) * [1, 0.94, 0.98, 0.55][index % 4]
                page.fill(P.rounded(CGRect(x: sheet.minX + 60, y: sheet.minY + 205 + CGFloat(index) * 36, width: width, height: 12), 6), P.color(0xD5D4DE))
            }
        }
        let image = try banner("banner", device), width: CGFloat = device == .pad ? 880 : 700
        let frame = CGRect(x: 688 - width / 2, y: 350, width: width, height: width * CGFloat(image.height) / CGFloat(image.width))
        page.waves(around: frame, radius: device == .pad ? width * 0.036 : frame.height / 2, step: 13, P.color(Self.amber))
        _ = lay(image, on: page, device, top: frame.minY, width: width)
        // The one that is easy to miss.
        let note = CGRect(x: 872, y: frame.maxY + 76, width: 300, height: 62)
        page.shadowed(P.rounded(note, 18), P.color(0xC9C7D8), height: 0.3)
        page.fill(P.rounded(CGRect(x: note.minX + 13, y: note.minY + 13, width: 36, height: 36), 9), P.color(0xFFFFFF, 0.6))
        page.write(P.text("Design Review", 18, .semibold, P.color(0x45435C)), note.minX + 62, note.minY + 9)
        page.write(P.text("Starting now", 16, .regular, P.color(0x5E5C74)), note.minX + 62, note.minY + 32)
        try save("\(device.rawValue) - 1-rings", page)
    }

    @Test(arguments: Wide.allCases) func wideSetsAlarms(_ device: Wide) throws {
        let (screen, first) = try rawTimed("today", of: device.rawValue)
        let page = P(device.format, from: 0xFFB81F, to: 0xFFDB7A, ink: Self.night)
        let end = page.headline("Never set a meeting\nalarm again", "Your calendar sets them for you.", top: 40, titleSize: 84, lineSize: 34)
        #expect(end < 312)
        _ = tablet(on: page, device, screen, x: 168, y: 448, width: 1040)
        for (index, entry) in [("Design Review", 0, 0x2F7BE8), ("1:1 with Alex", 90, 0x1FA971), ("Customer Call", 180, 0xE0555A)].enumerated() {
            let frame = CGRect(x: 66 + CGFloat(index) * 420, y: 338, width: 404, height: 84)
            page.shadowed(P.rounded(frame, 16), .white, height: 0.45)
            page.fill(P.rounded(CGRect(x: frame.minX + 14, y: frame.minY + 14, width: 7, height: 56), 3.5), P.color(entry.2))
            page.write(P.text(entry.0, 27, .semibold, P.color(0x1B1B2A)), frame.minX + 36, frame.minY + 25)
            let time = P.text(Self.clock(first + entry.1), 24, .medium, P.color(0x6A6880))
            page.write(time, frame.maxX - 22 - time.size().width, frame.minY + 27)
        }
        try save("\(device.rawValue) - 2-sets", page)
    }

    @Test(arguments: Wide.allCases) func wideJoins(_ device: Wide) throws {
        let page = P(device.format, from: 0x0A4BDB, to: 0x3FA9FF, light: [(CGPoint(x: 200, y: 900), 0x1B2FC0)])
        let end = page.headline("Ring. Tap. You\u{2019}re in.", "Put Join on the alarm and go straight to the call.", top: 56, titleSize: 100, lineSize: 36)
        #expect(end < 290)
        let screen = CGRect(x: 168, y: 390, width: 1040, height: 780)
        tablet(on: page, device, screen) {
            page.fill(CGPath(rect: screen, transform: nil), P.color(0x10131F))
            let gap: CGFloat = 14, width = (screen.width - 3 * gap) / 2, top = screen.minY + 130
            for (index, colors) in Self.people.enumerated() {
                person(on: page, CGRect(x: screen.minX + gap + CGFloat(index % 2) * (width + gap), y: top + CGFloat(index / 2) * (330 + gap), width: width, height: 330),
                       colors, head: 0.12)
            }
        }
        let image = try banner("banner-join", device)
        let frame = lay(image, on: page, device, top: 326, width: device == .pad ? 940 : 780)
        // Join is the first of the two round buttons.
        page.touch(CGPoint(x: frame.minX + frame.width * (device == .pad ? 0.806 : 0.733), y: frame.maxY - frame.height * 0.2), radius: 22)
        try save("\(device.rawValue) - 3-join", page)
    }

    @Test(arguments: Wide.allCases) func wideFollowsTheCalendar(_ device: Wide) throws {
        let (screen, first) = try rawTimed("details", of: device.rawValue)
        let page = P(device.format, from: 0xFF5A4E, to: 0xFF9A7A, light: [(CGPoint(x: 1200, y: 880), 0xF0407A)])
        let end = page.headline("Meeting moved?\nSo does the alarm.", "When your calendar changes, your alarms follow.", top: 40, titleSize: 84, lineSize: 34)
        #expect(end < 312)
        // Lower on the iPad, or the entry would cover half of "Upcoming".
        _ = tablet(on: page, device, screen, x: 168, y: device == .pad ? 462 : 420, width: 1040)
        let entry = CGRect(x: 40, y: 330, width: 560, height: 168)
        page.turned(-2, entry) {
            page.shadowed(P.rounded(entry, 24), .white, height: 0.5)
            page.fill(P.rounded(CGRect(x: entry.minX + 20, y: entry.minY + 22, width: 9, height: 124), 4.5), P.color(0xE0555A))
            page.write(P.text("Customer Call", 37, .bold, P.color(0x1B1B2A)), entry.minX + 50, entry.minY + 24)
            let old = P.text(Self.clock(first + 60), 34, .medium, P.color(0x8B899C)), y = entry.minY + 92, x = entry.minX + 50
            page.write(old, x, y)
            page.fill(P.rounded(CGRect(x: x - 6, y: y + old.size().height / 2, width: old.size().width + 12, height: 4.5), 2), P.color(0xE03A3E))
            page.symbol("arrow.right", center: CGPoint(x: x + old.size().width + 46, y: y + 21), height: 25, P.color(0x1B1B2A))
            page.write(P.text(Self.clock(first + 180), 40, .heavy, P.color(0x1B1B2A)), x + old.size().width + 82, y - 4)
        }
        try save("\(device.rawValue) - 4-moves", page)
    }

    @Test(arguments: Wide.allCases) func wideSkipsLunch(_ device: Wide) throws {
        let screen = try raw("lunch", of: device.rawValue), page = P(device.format, from: 0x5BDDB6, to: 0xBDF6E2, ink: Self.night)
        let end = page.headline("Lunch doesn\u{2019}t ring", "Choose the calendars, hours and words that count.", top: 56, titleSize: 104, lineSize: 36)
        #expect(end < 290)
        let frame = tablet(on: page, device, screen, x: 138, y: 330, width: 1100), scale = frame.width / CGFloat(screen.width)
        // The app's own row, enlarged over the list.
        let word = try #require(words(screen).first { $0.0.contains("Skipped") }, "Nothing is skipped").1, w = CGFloat(screen.width)
        let row = (device == .pad
            ? CGRect(x: w * 0.0155, y: word.midY - w * 0.0155, width: w * 0.292, height: w * 0.031)
            : CGRect(x: w * 0.022, y: word.midY - w * 0.024, width: w * 0.416, height: w * 0.048)).integral
        let picture = try #require(screen.cropping(to: row)), width: CGFloat = 860, height = width * row.height / row.width
        page.picture(picture, CGRect(x: 60, y: frame.minY + row.midY * scale - height / 2, width: width, height: height), radius: 24)
        try save("\(device.rawValue) - 5-skips", page)
    }

    /// The devices beside it show a meeting that starts at `time`.
    private func expectMeeting(on screen: CGImage, at time: Int) throws {
        let clock = "\(time / 60):\(String(format: "%02d", time % 60))"
        #expect(try words(screen).contains { $0.0.contains(clock + "\u{2013}") || $0.0.contains(clock + "-") }, "The meeting on the screen isn't at \(clock)")
    }

    /// The iPad with the iPhone and the Mac; the Duo is an iPhone itself.
    @Test(arguments: Wide.allCases) func wideStopsTheOthers(_ device: Wide) throws {
        let page = P(device.format, from: 0x6A1FC2, to: 0xC36BFF, light: [(CGPoint(x: 1180, y: 700), 0xD78CFF)])
        let end = page.headline("Stop it on one.\nThe others follow.", "iPhone, iPad and Mac, through your own iCloud.", top: 40, titleSize: 84, lineSize: 34)
        #expect(end < 312)
        switch device {
        case .pad:
            let (phone, time) = try rawTimed("1-alarm"), pad = try raw("alarm-app", of: device.rawValue)
            try expectMeeting(on: pad, at: time)
            let display = CGRect(x: 720, y: 350, width: 590, height: 368.75)
            page.display(try alert(CGSize(width: 1040, height: 650), at: time), display)
            let other = page.phone(phone, x: 1060, y: 560, width: 206)
            stopped(on: page, CGPoint(x: 870, y: display.minY), 27)
            stopped(on: page, CGPoint(x: other.midX, y: other.minY + 8), 27)
            let own = tablet(on: page, device, pad, x: 96, y: 346, width: 560)
            page.touch(CGPoint(x: own.minX + own.width * 0.6, y: own.minY + own.height * 0.641), radius: 22)
        case .duo:
            let (own, time) = try rawTimed("banner", of: device.rawValue)
            try expectMeeting(on: own, at: time)
            let display = CGRect(x: 800, y: 380, width: 530, height: 331.25)
            page.display(try alert(CGSize(width: 1040, height: 650), at: time), display)
            stopped(on: page, CGPoint(x: display.midX + 40, y: display.minY), 28)
            let frame = tablet(on: page, device, own, x: 56, y: 400, width: 700)
            page.touch(CGPoint(x: frame.minX + frame.width * 0.53, y: frame.minY + frame.height * 0.76), radius: 22)
        }
        try save("\(device.rawValue) - 6-stop", page)
    }

    @Test(arguments: Wide.allCases) func wideKeepsToItself(_ device: Wide) throws {
        let page = P(device.format, from: 0x0C0B1E, to: 0x2A2656, light: [(CGPoint(x: 688, y: 760), 0x4B3FB0)])
        let end = page.headline("No account. No ads.\nNo tracking.", "Every feature included. Your meetings are never sent to us.", top: 40, titleSize: 84, lineSize: 34)
        #expect(end < 312)
        _ = tablet(on: page, device, try raw("upcoming", of: device.rawValue), x: 148, y: 350, width: 1080)
        try save("\(device.rawValue) - 7-private", page)
    }

    @Test func closedDuo() throws {
        let screen = try raw("closed", of: Wide.duo.rawValue), page = P(.closedDuo, from: 0xFFB81F, to: 0xFFDB7A, ink: Self.night)
        let end = page.headline("Opens up your\nwhole week", "Folded, it shows your day.", top: 28, titleSize: 50, lineSize: 21)
        #expect(end < 190)
        _ = tablet(on: page, .duo, screen, x: 60, y: 206, width: 320)
        try save("iPhone Duo - 8-closed", page)
    }

    // MARK: - Mac

    @Test func macCoversTheScreen() throws {
        let image = try alert(CGSize(width: 1120, height: 700)), page = P(.mac, from: 0x3A2FB5, to: 0x8A78FF, light: [(CGPoint(x: 720, y: 640), 0xA597FF)])
        page.headline("Deep in work?\nYou\u{2019}ll still make the meeting.", "An alert that covers your screen, even over full-screen apps.", top: 26, titleSize: 76, lineSize: 32)
        let screen = CGRect(x: 250, y: 322, width: 940, height: 587.5)
        page.waves(around: screen.insetBy(dx: -13, dy: -13), radius: 25, step: 15, P.color(Self.amber))
        paper(on: page, CGRect(x: 22, y: 410, width: 330, height: 430), turned: -9, "Launch plan", lines: 11)
        paper(on: page, CGRect(x: 1096, y: 392, width: 330, height: 430), turned: 8, "Budget", lines: 11, titleInset: 190)
        let sticky = CGRect(x: 48, y: 690, width: 168, height: 160)
        page.turned(6, sticky) {
            page.shadowed(CGPath(rect: sticky, transform: nil), P.color(0xFFE27A), height: 0.4)
            P.text("Finish\ndraft by\nnoon!", 31, .semibold, P.color(0x4A3A00), leading: 0.98).draw(in: sticky.insetBy(dx: 20, dy: 18))
        }
        page.display(image, screen)
        try save("Mac - 1-covers", page)
    }

    @Test func macMenuBar() async throws {
        let rig = Rig(calendar: ShowcaseCalendar())
        rig.app.readLoginItem = { true }
        await rig.app.check()
        let menu = MenuView(coordinator: rig.app).background(Theme.card), k = 2.45
        let size = CGSize(width: 360, height: NSHostingView(rootView: menu).fittingSize.height)
        let image = try cg(MacDrawing.capture(menu, size: size, scale: 4))
        let label = MenuBarLabel(coordinator: rig.app).font(.system(size: 13, weight: .medium)).foregroundStyle(.black).fixedSize()
        let labelSize = NSHostingView(rootView: label).fittingSize
        let bar = try cg(MacDrawing.capture(label, size: labelSize, scale: 8))

        let page = P(.mac, from: 0xFFB81F, to: 0xFFDB7A, ink: Self.night)
        page.headline("Your next meeting, always in sight", "A countdown in your menu bar.", top: 44, titleSize: 78, lineSize: 32)
        // The top of a screen, enlarged.
        let screen = CGRect(x: 90, y: 254, width: 1420, height: 800)
        page.shadowed(P.rounded(screen.insetBy(dx: -14, dy: -14), 34), P.color(0x0B0B10))
        page.context.saveGState()
        page.context.addPath(P.rounded(screen, 22))
        page.context.clip()
        NSGradient(starting: P.color(0x2D2A7E), ending: P.color(0x8F7BEA))!.draw(in: screen, angle: 60)
        let strip = CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: 92)
        page.fill(CGPath(rect: strip, transform: nil), P.color(0xFFFFFF, 0.82))
        let b = 3.3, item = CGRect(x: 330, y: strip.midY - labelSize.height * b / 2, width: labelSize.width * b, height: labelSize.height * b)
        page.fill(P.rounded(item.insetBy(dx: -18, dy: -6), 14), P.color(0x000000, 0.12))
        page.flat(bar, item)
        let clock = P.text(Date().formatted(.dateTime.weekday(.abbreviated).hour().minute()), 13 * b, .medium, .black)
        page.write(clock, 1400 - clock.size().width, strip.midY - clock.size().height / 2)
        page.context.restoreGState()
        page.picture(image, CGRect(x: item.minX - 18, y: strip.maxY + 12, width: size.width * k, height: size.height * k), radius: 30)
        try save("Mac - 2-menu", page)
    }

    @Test func macJoins() async throws {
        let rig = Rig(calendar: ShowcaseCalendar())
        await rig.app.check()
        let lines = Array((rig.app.outcome?.lines ?? []).prefix(1)), line = try #require(lines.first)
        let card = NextMeetingCard(lines: lines, onToggleAlarm: { _, _ in }, onJoin: { _ in }).frame(width: 320)
        let size = NSHostingView(rootView: card).fittingSize, k = 1.95
        let image = try cg(MacDrawing.capture(card, size: size, scale: 4))

        let page = P(.mac, from: 0x0A4BDB, to: 0x3FA9FF, light: [(CGPoint(x: 1200, y: 800), 0x1B2FC0)])
        page.headline("Stop hunting for the link", "Join the call in one click, from any app.", top: 44, titleSize: 84, lineSize: 32)
        // An invitation as people get them: the link is somewhere in it.
        let mail = CGRect(x: 52, y: 246, width: 770, height: 700)
        page.shadowed(P.rounded(mail, 18), .white)
        page.write(P.text("Invitation: Design Review", 32, .bold, P.color(0x1B2430)), mail.minX + 42, mail.minY + 34)
        page.write(P.text("Today, \(line.startDate.formatted(.dateTime.hour().minute()))", 22, .medium, P.color(0x667085)), mail.minX + 42, mail.minY + 78)
        let small = """
        Hi all, a quick reminder about the design review. Please look at the latest sketches before we start and add your notes to the shared document, so that we can go through them in order.

        Agenda: open points from last week, the new start page, colors, next steps. If you can't make it, send your comments by noon.

        To take part, open example.com/j/5550100123?k=Zm9yLXRlc3Rpbmctb25seQ and wait to be let in. Meeting ID 555 010 0123. Passcode 014 220. By phone: +1 (555) 010-0199, then the meeting ID and the pound key.

        This invitation was sent to everybody in the project. Please don't forward it. To change your answer, open the event in your calendar.
        """
        P.text(small, 21, .regular, P.color(0x7C8596), leading: 1.2).draw(in: CGRect(x: mail.minX + 42, y: mail.minY + 128, width: 646, height: 560))
        let frame = CGRect(x: 764, y: 296, width: size.width * k, height: size.height * k)
        page.picture(image, frame, radius: 28 * k)
        page.pointer(CGPoint(x: frame.minX + frame.width * 0.74, y: frame.maxY - 46 * k), scale: 3)
        try save("Mac - 3-join", page)
    }

    @Test func macKeepsTitlesPrivate() throws {
        let image = try alert(title: AlarmTitleComposer.genericTitle, CGSize(width: 960, height: 600))
        let page = P(.mac, from: 0x5BDDB6, to: 0xBDF6E2, ink: Self.night)
        page.headline("Sharing your screen?\nKeep titles private.", "Alerts and widgets can say just \u{201C}Meeting\u{201D}.", top: 26, titleSize: 76, lineSize: 32)
        // A call of no particular app, with the alert on the shared screen.
        let call = CGRect(x: 110, y: 290, width: 1220, height: 680)
        page.shadowed(P.rounded(call, 24), P.color(0x171A26))
        let notice = P.text("You\u{2019}re sharing your screen", 21, .semibold, .white)
        let pill = CGRect(x: call.minX + 24, y: call.minY + 16, width: notice.size().width + 58, height: 42)
        page.fill(P.rounded(pill, 21), P.color(0xD93A4A))
        page.fill(CGPath(ellipseIn: CGRect(x: pill.minX + 18, y: pill.midY - 6, width: 12, height: 12), transform: nil), .white)
        page.write(notice, pill.minX + 40, pill.midY - notice.size().height / 2)
        let shared = CGRect(x: call.minX + 24, y: call.minY + 74, width: 940, height: 587.5)
        page.clipped(image, shared, radius: 12)
        for (index, colors) in Self.people.prefix(3).enumerated() {
            let tile = CGRect(x: shared.maxX + 18, y: shared.minY + CGFloat(index) * 188, width: call.maxX - shared.maxX - 42, height: 174)
            person(on: page, tile, colors, head: 0.17)
        }
        try save("Mac - 4-private", page)
    }

    @Test func macStopsTheOthers() throws {
        let (phone, time) = try rawTimed("1-alarm"), image = try alert(CGSize(width: 1000, height: 625), at: time)
        let page = P(.mac, from: 0x6A1FC2, to: 0xC36BFF, light: [(CGPoint(x: 1180, y: 700), 0xD78CFF)])
        page.headline("Stop it here. It stops there too.", "Mac, iPhone and iPad, through your own iCloud.", top: 48, titleSize: 84, lineSize: 32)
        let screen = CGRect(x: 72, y: 262, width: 952, height: 595)
        page.display(image, screen)
        // Where Stop is on the alert.
        page.pointer(CGPoint(x: screen.minX + screen.width * 0.672, y: screen.minY + screen.height * 0.808), scale: 3)
        let other = page.phone(phone, x: 1062, y: 250, width: 286)
        stopped(on: page, CGPoint(x: other.midX, y: other.minY + 4), 28)
        try save("Mac - 5-stop", page)
    }

    @Test func macKeepsToItself() async throws {
        let rig = Rig(calendar: ShowcaseCalendar())
        rig.app.readLoginItem = { true }
        await rig.app.check()
        let image = try await cg(MacDrawing.captureWindow(MainView(coordinator: rig.app, page: .upcoming), size: CGSize(width: 1060, height: 640)))
        let page = P(.mac, from: 0x0C0B1E, to: 0x2A2656, light: [(CGPoint(x: 720, y: 760), 0x4B3FB0)])
        page.headline("No account. No ads. No tracking.", "Every feature included. Your meetings are never sent to us.", top: 48, titleSize: 84, lineSize: 32)
        let width: CGFloat = 1180
        page.shadowed(P.rounded(CGRect(x: 720 - width / 2, y: 264, width: width, height: 700).insetBy(dx: 2, dy: 2), 26))
        page.flat(image, CGRect(x: 720 - width / 2, y: 264, width: width, height: width * CGFloat(image.height) / CGFloat(image.width)))
        try save("Mac - 6-private-app", page)
    }

    // MARK: - Things around the app

    /// The Mac's alert, filling a screen.
    /// It is always starting now, and `time` is what the clock says,
    /// in minutes after midnight.
    private func alert(title: String? = nil, _ size: CGSize, at time: Int = 10 * 60) throws -> CGImage {
        let usual = ProcessInfo.processInfo.environment["TZ"]
        var ahead = time - Int(Date().timeIntervalSince1970) % 86_400 / 60
        if ahead < -720 { ahead += 1440 } else if ahead > 720 { ahead -= 1440 }
        setenv("TZ", String(format: "GMT%@%02d%02d", ahead < 0 ? "-" : "+", abs(ahead) / 60, abs(ahead) % 60), 1)
        NSTimeZone.resetSystemTimeZone()
        defer {
            if let usual { setenv("TZ", usual, 1) } else { unsetenv("TZ") }
            NSTimeZone.resetSystemTimeZone()
        }
        let meeting = ShowcaseMeeting.ringing(in: 0)
        let alert = ActiveAlert(id: "a", meetings: [.init(
            id: "1", title: title ?? meeting.title, start: meeting.start, end: meeting.start + TimeInterval(meeting.minutes * 60),
            link: MeetingLinkDetector.link(eventURL: meeting.link, location: nil, notes: nil))], now: meeting.start)
        return try cg(MacDrawing.capture(AlertContent(alerts: [alert], snoozeMinutes: 5), size: size))
    }

    /// On the edge of a device that follows, so that nobody takes it for a
    /// part of its screen.
    private func stopped(on page: StorePage, _ center: CGPoint, _ size: CGFloat) {
        let word = P.text("Stopped", size, .bold, .white), height = size * 1.9, width = word.size().width + height * 1.35
        let frame = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        page.shadowed(P.rounded(frame, height / 2), P.color(0x12A150), height: 0.5)
        page.symbol("checkmark", center: CGPoint(x: frame.minX + height * 0.6, y: center.y), height: size * 0.75, .white)
        page.write(word, frame.minX + height * 0.95, center.y - word.size().height / 2)
    }

    private static let people = [(0xFF9A76, 0xE85D75), (0x6ED3B5, 0x1E8F86), (0xFFD36B, 0xEF9A2D), (0xA89BFF, 0x5B4FE0)]

    private func person(on page: StorePage, _ tile: CGRect, _ colors: (Int, Int), head: CGFloat) {
        page.context.saveGState()
        page.context.addPath(P.rounded(tile, 16))
        page.context.clip()
        NSGradient(starting: P.color(colors.0), ending: P.color(colors.1))!.draw(in: tile, angle: 90)
        let middle = CGPoint(x: tile.midX, y: tile.minY + tile.height * 0.44), head = tile.width * head
        page.fill(CGPath(ellipseIn: CGRect(x: middle.x - head, y: middle.y - head, width: 2 * head, height: 2 * head), transform: nil), P.color(0xFFFFFF, 0.9))
        page.fill(CGPath(ellipseIn: CGRect(x: middle.x - 2 * head, y: middle.y + 1.35 * head, width: 4 * head, height: 5 * head), transform: nil), P.color(0xFFFFFF, 0.9))
        page.context.restoreGState()
    }

    private func paper(on page: StorePage, _ frame: CGRect, turned degrees: CGFloat, _ title: String, lines: Int, titleInset: CGFloat = 30) {
        page.turned(degrees, frame) {
            page.shadowed(P.rounded(frame, 5), P.color(0xFBFAF6), height: 0.6)
            page.write(P.text(title, 30, .bold, P.color(0x2A2A3A)), frame.minX + titleInset, frame.minY + 28)
            for index in 0..<lines {
                let width = (frame.width - 60) * [1, 0.92, 0.97, 0.6][index % 4]
                page.fill(P.rounded(CGRect(x: frame.minX + 30, y: frame.minY + 88 + CGFloat(index) * 29, width: width, height: 9), 4.5), P.color(0xC9C8D4))
            }
        }
    }

    /// A video call of no particular app, filling a phone.
    private func videoCall(on page: StorePage, _ frame: CGRect) {
        page.fill(CGPath(rect: frame, transform: nil), P.color(0x10131F))
        let gap: CGFloat = 8, width = (frame.width - 3 * gap) / 2, height = frame.height * 0.37, top = frame.minY + frame.width * 0.16
        for (index, colors) in Self.people.enumerated() {
            person(on: page, CGRect(x: frame.minX + gap + CGFloat(index % 2) * (width + gap), y: top + CGFloat(index / 2) * (height + gap), width: width, height: height),
                   colors, head: 0.2)
        }
        let y = top + 2 * (height + gap) + 24
        for (x, name, color) in [(-52.0, "mic.fill", 0x3A4058), (0, "video.fill", 0x3A4058), (52, "phone.down.fill", 0xE5484D)] {
            let center = CGPoint(x: frame.midX + x, y: y)
            page.fill(CGPath(ellipseIn: CGRect(x: center.x - 19, y: center.y - 19, width: 38, height: 38), transform: nil), P.color(color))
            page.symbol(name, center: center, height: name == "mic.fill" ? 18 : 12, .white)
        }
    }

    // MARK: - Files

    private func cg(_ image: NSImage) throws -> CGImage {
        let bitmap = image.representations.first as? NSBitmapImageRep, drawn = bitmap?.cgImage
        return try #require(drawn ?? image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    private func raw(_ name: String, of device: String = "iPhone 6.9") throws -> CGImage {
        try image(at: rawFolder().appending(path: "\(device) - \(name).png"))
    }

    private func rawPad(_ name: String) throws -> CGImage { try image(at: rawFolder().appending(path: "iPad 13 - \(name).png")) }

    /// A screen, and the time in its name in minutes after midnight: when the
    /// alarm rang, or when the first meeting of the day starts.
    private func rawTimed(_ name: String, of device: String = "iPhone 6.9") throws -> (CGImage, Int) {
        let prefix = "\(device) - \(name)-", folder = try rawFolder()
        let file = try #require(FileManager.default.contentsOfDirectory(atPath: folder.path).first {
            $0.hasPrefix(prefix) && Int($0.dropFirst(prefix.count).dropLast(4)) != nil
        }, "No picture \(name)")
        let time = try #require(Int(file.dropFirst(prefix.count).dropLast(4)))
        return (try image(at: folder.appending(path: file)), time / 100 * 60 + time % 100)
    }

    /// The words on a picture, each with its frame in pixels from the top left.
    private func words(_ image: CGImage) throws -> [(String, CGRect)] {
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        let width = CGFloat(image.width), height = CGFloat(image.height)
        return (request.results ?? []).compactMap { found in
            guard let text = found.topCandidates(1).first?.string else { return nil }
            let box = found.boundingBox
            return (text, CGRect(x: box.minX * width, y: (1 - box.maxY) * height, width: box.width * width, height: box.height * height))
        }
    }

    /// The list's row of the meeting that doesn't ring, in pixels.
    private func skippedRow(_ screen: CGImage) throws -> CGRect {
        let word = try #require(words(screen).first { $0.0.contains("Skipped") }, "Nothing is skipped")
        let width = CGFloat(screen.width), height = width * 0.108
        return CGRect(x: width * 0.05, y: word.1.midY - height / 2, width: width * 0.9, height: height).integral
    }

    private func rawFolder() throws -> URL { URL(filePath: try #require(ProcessInfo.processInfo.environment["STORE_RAW"])) }

    private func image(at url: URL) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil), "Missing \(url.lastPathComponent)")
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private static func clock(_ minutes: Int) -> String {
        let hour = minutes / 60
        return "\((hour + 11) % 12 + 1):\(String(format: "%02d", minutes % 60)) \(hour < 12 ? "AM" : "PM")"
    }

    private func save(_ name: String, _ page: StorePage) throws {
        let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["STORE_PAGES"]))
        try #require(page.png()).write(to: folder.appending(path: "\(name).png"))
        // The smaller iPhone has the same shape.
        if page.format == .phone {
            let small = try #require(page.png(width: 1206, height: 2622))
            try small.write(to: folder.appending(path: name.replacing("6.9", with: "6.3") + ".png"))
        }
    }
}

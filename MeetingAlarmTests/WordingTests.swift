import Foundation
import MeetingAlarmCore
import SwiftUI
import Testing
#if os(iOS)
@testable import MeetingAlarm
#endif

/// Words, symbols and colours that the iPhone and Mac apps share.
@Test @MainActor func everyStatusHasItsOwnSymbol() {
    let states: [AlarmStatus] = [
        .snoozed(until: Date()), .verified, .active, .offByUser, .paused, .planned, .alreadyStarted, .gap, .excluded(.allDay),
    ]
    #expect(Set(states.map(\.symbol)).count == states.count, "Colour is never the only sign")
    #expect(states.filter(\.willRing) == Array(states.prefix(3)))
    // Two copies of a light/dark colour are never equal; what they show is.
    func shown(_ color: Color) -> Color.Resolved { color.resolve(in: EnvironmentValues()) }
    #expect(shown(AlarmStatus.gap.color) == shown(Theme.warning))
    #expect(shown(AlarmStatus.verified.color) == shown(Theme.verified))
    #expect(shown(AlarmStatus.paused.color) == shown(Theme.secondaryText))
}

@Test func everyReasonForSilenceIsExplained() {
    let reasons: [ExclusionReason] = [
        .allDay, .canceled, .keywordExcluded("lunch"), .declinedInvitation, .tentativeInvitation, .unansweredInvitation,
        .markedFree, .noOtherAttendees, .outsideWorkingHours, .nonWorkingDay,
    ]
    #expect(Set(reasons.map(\.displayText)).count == reasons.count)
    #expect(ExclusionReason.keywordExcluded("lunch").rowText == "Skipped by keyword")
    #expect(ExclusionReason.allDay.rowText == "All-day")
}

@Test func theNextMeetingIsSpokenWithoutItsTitleWhenTitlesAreHidden() {
    let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    func line(_ hours: Double) -> AgendaLine {
        AgendaLine(id: "a", title: "Fictional", startDate: now.addingTimeInterval(hours * 3600), decision: .eligible,
                   plannedAlarmDate: nil, isFallbackToStart: false, isVerified: false)
    }
    #expect(NextMeeting.describe(line(1), showsTitle: true, now: now).hasPrefix("Fictional starts at"))
    #expect(NextMeeting.describe(line(24), showsTitle: false, now: now).hasPrefix("Your next meeting starts on"))
    #expect(NextMeeting.next(in: [line(24), line(1), line(-1)], now: now) == line(1))
}

@Test func thePrivacyPolicyIsASecureWebPage() {
    #expect(privacyPolicyURL.scheme == "https")
    #expect(privacyPolicyURL.path().hasSuffix("/privacy/"))
}

// MARK: - Contrast

private typealias RGB = (red: Double, green: Double, blue: Double, alpha: Double)

/// What a colour shows in light or dark, and on iOS also inside a sheet.
private func shown(_ color: Color, dark: Bool, inSheet: Bool) -> RGB {
    var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
    #if os(macOS)
    NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
        NSColor(color).usingColorSpace(.sRGB)!.getRed(&r, green: &g, blue: &b, alpha: &a)
    }
    #else
    let traits = UITraitCollection {
        $0.userInterfaceStyle = dark ? .dark : .light
        $0.userInterfaceLevel = inSheet ? .elevated : .base
    }
    UIColor(color).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
    #endif
    return (r, g, b, a)
}

/// WCAG relative luminance.
private func luminance(_ c: RGB) -> Double {
    func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    return 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
}

@Test(arguments: [false, true], [false, true])
func everyColourStandsOutFromWhatIsBehindIt(dark: Bool, inSheet: Bool) {
    let card = shown(Theme.card, dark: dark, inSheet: inSheet)
    /// iOS fills are see-through: they show the card behind them.
    func solid(_ color: Color) -> RGB {
        let c = shown(color, dark: dark, inSheet: inSheet)
        func mix(_ top: Double, _ under: Double) -> Double { top * c.alpha + under * (1 - c.alpha) }
        return (mix(c.red, card.red), mix(c.green, card.green), mix(c.blue, card.blue), 1)
    }
    func contrast(_ a: Color, _ b: Color) -> Double {
        let (x, y) = (luminance(solid(a)), luminance(solid(b)))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    let texts = [("verified", Theme.verified), ("warning", Theme.warning), ("secondaryText", Theme.secondaryText), ("accent", Theme.accent)]
    let fields = [("card", Theme.card), ("page", Theme.page), ("quietFill", Theme.quietFill), ("selectedRow", Theme.selectedRow)]
    for (text, color) in texts {
        for (field, behind) in fields {
            #expect(contrast(color, behind) >= 4.5, "\(text) on \(field)")
        }
    }
    let onFields = [
        ("white on switchOn", Color.white, Theme.switchOn), ("white on armedField", .white, Theme.armedField),
        ("armedSecondary", Theme.armedSecondary, Theme.armedField), ("amber", Theme.amber, Theme.armedField),
        ("white on warningField", .white, Theme.warningField),
    ]
    for (name, text, field) in onFields { #expect(contrast(text, field) >= 4.5, "\(name)") }
    #expect(contrast(Theme.switchOn, Theme.card) >= 3, "A switch that is on")
    #expect(contrast(Theme.switchOn, Theme.page) >= 3, "The picked day in the week strip")
}

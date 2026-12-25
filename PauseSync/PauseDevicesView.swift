import MeetingAlarmCore
import SwiftUI

/// The person's devices, each with a sign for what it confirmed. A tap
/// explains the signs in words.
struct PauseDevicesView: View {
    let overview: PauseOverview
    /// After a resume the words are always there.
    var explains = true
    @State private var isExplained = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                ForEach(overview.devices) { device in
                    if explains {
                        Button { isExplained.toggle() } label: { PauseDeviceIcon(device: device) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(device.label)
                    } else {
                        PauseDeviceIcon(device: device)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(device.label)
                    }
                }
            }
            .padding(.leading, -8)
            if explains, isExplained {
                Text(overview.explanation)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct PauseDeviceIcon: View {
    let device: PauseOverview.Device

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 25)) // fixed: the badge sits on it
            .foregroundStyle(isWarning ? Theme.warning : Theme.secondaryText)
            .opacity(device.sign == .waiting ? 0.4 : 1)
            .frame(width: 44, height: 44)
            .overlay(alignment: .topTrailing) {
                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.card)
                        .frame(width: 18, height: 18)
                        .background(isWarning ? Theme.warning : Theme.secondaryText, in: Circle())
                        .overlay(Circle().stroke(Theme.card, lineWidth: 2))
                        .offset(x: 3, y: -2)
                }
            }
            .contentShape(Rectangle())
    }

    private var isWarning: Bool { device.sign == .mayRing }

    private var symbol: String {
        switch device.kind {
        case .iPhone: "iphone"
        case .watch: "applewatch"
        case .iPad: "ipad"
        case .mac: "macbook"
        }
    }

    private var badge: String? {
        switch device.sign {
        case .paused, .mayBePaused: "pause.fill"
        case .mayRing: "bell.fill"
        case .waiting, .ringing: nil
        }
    }
}

/// The switch, or what it needs.
struct SharePausesToggle: View {
    let sharing: PauseSharing
    // Passed in: SwiftUI doesn't notice changes inside `sharing`.
    let needsAccount: Bool
    let isOn: Bool
    /// After the switch was turned: contact iCloud.
    let changed: () -> Void

    #if os(macOS)
    private static let note = "This Mac can then also tell which meetings had an alarm on your iPhone."
    #else
    private static let note = "Your Mac can then also tell which meetings have an alarm on this device."
    #endif

    var body: some View {
        if needsAccount {
            Text("Sign in to iCloud to share pauses").foregroundStyle(Theme.secondaryText)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Share pauses with my devices", isOn: Binding(
                    get: { isOn }, set: { sharing.turn(on: $0); changed() }))
                    .tint(Theme.switchOn)
                Text("Meetings you turn off or on are shared too. \(Self.note)").font(.footnote).foregroundStyle(Theme.secondaryText)
            }
        }
    }
}

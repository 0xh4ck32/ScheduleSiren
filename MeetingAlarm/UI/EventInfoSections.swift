import MeetingAlarmCore
import SwiftUI

// What the calendar says about the event, in the details list of the iPhone,
// iPad and Mac. A part without content isn't shown.

/// Where it is. An address opens in the maps app the user picks.
struct PlaceSection: View {
    let place: EventPlace
    let apps: [MapsApp]
    let open: (URL) -> Void

    var body: some View {
        Section {
            if place.isOnMap {
                Menu { choices } label: {
                    PlaceLabel(name: place.name, detail: place.detail, isOnMap: true)
                }
                .buttonStyle(.plain)
                #if os(macOS)
                .menuStyle(.button)
                .menuIndicator(.hidden)
                // Without this, VoiceOver finds no name: the label has parts.
                .accessibilityRepresentation {
                    Menu(place.text) { choices }.accessibilityHint("Opens it in a maps app")
                }
                #else
                .accessibilityLabel(place.text)
                .accessibilityHint("Opens it in a maps app")
                #endif
            } else {
                PlaceLabel(name: place.name, detail: place.detail, isOnMap: false)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private var choices: some View {
        ForEach(apps) { app in
            if let url = app.url(for: place) {
                Button("Open in \(app.name)") { open(url) }
            }
        }
        Divider()
        Button("Copy address", systemImage: "doc.on.doc") { Self.copy(place.text) }
    }

    private static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

private struct PlaceLabel: View {
    let name: String
    let detail: String?
    let isOnMap: Bool
    @ScaledMetric private var iconWidth: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Between two icons, the largest text would break inside words.
    private var showsIcons: Bool { !typeSize.isAccessibilitySize }

    var body: some View {
        HStack(spacing: 12) {
            if showsIcons {
                Image(systemName: isOnMap ? "mappin.and.ellipse" : "door.left.hand.open")
                    .foregroundStyle(isOnMap ? Theme.accent : Theme.secondaryText)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(isOnMap ? Theme.accent : Color.primary)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Theme.secondaryText) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if isOnMap, showsIcons {
                Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }
}

/// The organizer and everyone invited, with their replies.
struct PeopleSection: View {
    let people: [EventPerson]
    @State private var showsAll = false

    private static let limit = 6
    /// Folding one person away would save nothing.
    private var isFolded: Bool { !showsAll && people.count > Self.limit + 1 }

    var body: some View {
        Section("People") {
            // Two people can share a name, so the position tells them apart.
            ForEach(Array((isFolded ? Array(people.prefix(Self.limit)) : people).enumerated()), id: \.offset) { _, person in
                PersonRow(person: person)
            }
            if isFolded {
                Button("Show all \(people.count)") { showsAll = true }
                    .foregroundStyle(Theme.accent)
                    #if os(macOS)
                    .buttonStyle(.plain)
                    #endif
            }
        }
    }
}

private struct PersonRow: View {
    let person: EventPerson
    @ScaledMetric private var iconWidth: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Side by side, the largest text would break inside words.
        let texts = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            texts {
                Text(person.isYou ? "\(person.name) (you)" : person.name)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !person.role.isEmpty { Text(person.role).font(.subheadline).foregroundStyle(Theme.secondaryText) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        if person.isRoom { return "door.left.hand.closed" }
        if person.isOrganizer { return "person.crop.circle.fill" }
        return switch person.reply {
        case .accepted: "checkmark.circle.fill"
        case .tentative: "questionmark.circle.fill"
        case .waiting: "circle.dashed"
        case .declined: "xmark.circle.fill"
        case nil: "person.crop.circle"
        }
    }

    private var color: Color {
        if person.isOrganizer { return Theme.accent }
        return switch person.reply {
        case .accepted where !person.isRoom: Theme.verified
        case .tentative: Theme.warning
        default: Theme.secondaryText
        }
    }
}

/// The notes, folded when long. A link that isn't a known meeting link is
/// shown in full before it opens: invitations can come from anyone (PR-06).
struct NotesSection: View {
    let notes: String
    let open: (URL) -> Void
    @State private var showsAll = false
    @State private var unknownLink: URL?

    private var isLong: Bool { notes.count > 400 || notes.count(where: \.isNewline) > 8 }

    var body: some View {
        Section("Notes") {
            Text(Self.linked(notes))
                .lineLimit(isLong && !showsAll ? 8 : nil)
                .textSelection(.enabled)
                .tint(Theme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.openURL, OpenURLAction { url in
                    if EventNotes.isKnown(url) { open(url) } else { unknownLink = url }
                    return .handled
                })
                .alert("Open this link?", isPresented: Binding(get: { unknownLink != nil }, set: { if !$0 { unknownLink = nil } }),
                       presenting: unknownLink) { url in
                    Button("Open") { open(url) }
                    Button("Cancel", role: .cancel) {}
                } message: { url in
                    Text(url.absoluteString)
                }
            if isLong {
                Button(showsAll ? "Show less" : "Show more") { showsAll.toggle() }
                    .foregroundStyle(Theme.accent)
                    #if os(macOS)
                    .buttonStyle(.plain)
                    #endif
            }
        }
    }

    static func linked(_ notes: String) -> AttributedString {
        var text = AttributedString(notes)
        for (range, url) in EventNotes.links(in: notes) {
            if let range = Range(range, in: text) { text[range].link = url }
        }
        return text
    }
}

// Previews use FICTIONAL people and places (PRD §5).
#Preview("Event info, fictional") {
    List {
        PlaceSection(place: EventPlace(location: "Example Office\n200 Example Street, Springfield, IL 62701")!, apps: MapsApp.allCases) { _ in }
        PeopleSection(people: [.init(name: "Alex Example", isOrganizer: true), .init(name: "Sam Sample", reply: .accepted)])
        NotesSection(notes: "Read https://example.com/plan first.") { _ in }
    }
}

import Foundation

/// What the calendar says about an event besides its title and times: where it
/// is, who comes and its notes. Sensitive: held in memory only, never logged,
/// never in a snapshot or a problem report.
public struct EventInfo: Sendable, Hashable, Codable {
    public let place: EventPlace?
    /// Organizer first, rooms last.
    public let people: [EventPerson]
    /// Plain text; nil when there is nothing to read.
    public let notes: String?

    public init(place: EventPlace? = nil, people: [EventPerson] = [], notes: String? = nil) {
        self.place = place
        self.people = EventPerson.sorted(people)
        self.notes = notes.flatMap(EventNotes.plainText)
    }

    public var isEmpty: Bool { place == nil && people.isEmpty && notes == nil }

    /// A message to the Watch may have 64 KB, and long notes are not for
    /// reading there.
    public var shortened: EventInfo {
        EventInfo(
            place: place, people: Array(people.prefix(30)),
            notes: notes.map { $0.count > 1500 ? $0.prefix(1500) + "…" : $0 })
    }
}

// MARK: - Place

public struct EventPlace: Sendable, Hashable, Codable {
    public struct Coordinate: Sendable, Hashable, Codable {
        public let latitude: Double
        public let longitude: Double

        public init?(latitude: Double, longitude: Double) {
            guard (-90...90).contains(latitude), (-180...180).contains(longitude),
                  latitude != 0 || longitude != 0 else { return nil }
            self.latitude = latitude
            self.longitude = longitude
        }

        /// Plain decimals: Swift prints 0.00005 as 5e-05. Six are 10 cm.
        var text: String {
            let plain = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX"))
                .precision(.fractionLength(0...6)).grouping(.never)
            return "\(latitude.formatted(plain)),\(longitude.formatted(plain))"
        }
    }

    /// The name, or the whole location when it has one line.
    public let name: String
    /// The lines below the name.
    public let detail: String?
    public let coordinate: Coordinate?
    /// The part that the system recognizes as an address.
    public let address: String?

    /// nil without a text, and when the location is just a link: Join or the
    /// notes have it.
    public init?(location: String?, coordinate: Coordinate? = nil) {
        let lines = (location ?? "").split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return nil }
        let text = lines.joined(separator: "\n")
        if lines.count == 1, !first.contains(" "), let scheme = URL(string: first)?.scheme?.lowercased(),
           ["http", "https"].contains(scheme) { return nil }
        name = first
        detail = lines.count > 1 ? lines.dropFirst().joined(separator: ", ") : nil
        self.coordinate = coordinate
        address = Self.address(in: text)
    }

    /// Whether a maps app can find it.
    public var isOnMap: Bool { coordinate != nil || address != nil }

    /// One line, for copying.
    public var text: String { [name, detail].compactMap { $0 }.joined(separator: ", ") }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.address.rawValue)

    private static func address(in text: String) -> String? {
        let match = detector?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        return match.flatMap { Range($0.range, in: text) }
            .map { text[$0].split(whereSeparator: \.isNewline).joined(separator: ", ") }
    }
}

/// The maps apps an address can be opened in.
public enum MapsApp: String, Sendable, CaseIterable, Identifiable {
    case apple, google, waze

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .apple: "Apple Maps"
        case .google: "Google Maps"
        case .waze: "Waze"
        }
    }

    /// Tells whether the app is installed; nil for the one that always is.
    /// These schemes are listed in the iPhone app's Info.plist.
    public var installedCheck: URL? {
        switch self {
        case .apple: nil
        case .google: URL(string: "comgooglemaps://")
        case .waze: URL(string: "waze://")
        }
    }

    /// nil when the place isn't on a map. Google Maps and Waze take web
    /// links, which open the app where there is one and the browser elsewhere.
    public func url(for place: EventPlace) -> URL? {
        guard let search = place.address ?? place.coordinate?.text else { return nil }
        switch self {
        case .apple:
            // With a coordinate, `q` is only the pin's name.
            guard let coordinate = place.coordinate else { return Self.url("maps://", ["q": search]) }
            return Self.url("maps://", ["q": place.name, "ll": coordinate.text])
        case .google:
            return Self.url("https://www.google.com/maps/search/", ["api": "1", "query": search])
        case .waze:
            // The address first: Waze shows no address for a coordinate. It
            // doesn't start to navigate; that is for the user to tap.
            return Self.url("https://waze.com/ul", [place.address == nil ? "ll" : "q": search])
        }
    }

    private static func url(_ base: String, _ query: KeyValuePairs<String, String>) -> URL? {
        var parts = URLComponents(string: base)
        parts?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        // A plain "+" would arrive as a space.
        let encoded = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = encoded
        return parts?.url
    }
}

// MARK: - People

public struct EventPerson: Sendable, Hashable, Codable {
    public enum Reply: String, Sendable, Hashable, Codable {
        case accepted, tentative, waiting, declined
    }

    public let name: String
    /// nil when the calendar doesn't say.
    public let reply: Reply?
    public let isOrganizer: Bool
    public let isYou: Bool
    /// A room or equipment.
    public let isRoom: Bool

    public init(name: String, reply: Reply? = nil, isOrganizer: Bool = false, isYou: Bool = false, isRoom: Bool = false) {
        self.name = name
        self.reply = reply
        self.isOrganizer = isOrganizer
        self.isYou = isYou
        self.isRoom = isRoom
    }

    /// The organizer, a room, or the reply; empty when the calendar doesn't say.
    public var role: String {
        if isOrganizer { return "Organizer" }
        if isRoom { return reply == .declined ? "Declined" : "Room" }
        return switch reply {
        case .accepted: "Accepted"
        case .tentative: "Maybe"
        case .waiting: "No reply"
        case .declined: "Declined"
        case nil: ""
        }
    }

    static func sorted(_ people: [EventPerson]) -> [EventPerson] {
        func rank(_ person: EventPerson) -> Int {
            if person.isOrganizer { return 0 }
            if person.isRoom { return 6 }
            return switch person.reply {
            case .accepted: 1
            case .tentative: 2
            case .waiting: 3
            case nil: 4
            case .declined: 5
            }
        }
        return people.enumerated().sorted { a, b in
            let (first, second) = (rank(a.element), rank(b.element))
            if first != second { return first < second }
            let order = a.element.name.localizedStandardCompare(b.element.name)
            return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
        }.map(\.element)
    }
}

// MARK: - Notes

public enum EventNotes {
    /// Google and Outlook can store notes as HTML. nil when nothing is left.
    public static func plainText(_ notes: String) -> String? {
        var text = notes.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.contains(/(?i)<(br|p|div|span|a|b|i|u|ul|ol|li|html|table|strong|em|h[1-6])(\s[^>]*)?\/?>/) {
            text = text
                .replacing(/(?is)<(style|script|head)\b.*?<\/\1>/, with: "")
                // The address behind a link's words must stay visible.
                .replacing(/(?is)<a\s[^>]*?href\s*=\s*["']([^"']*)["'][^>]*>(.*?)<\/a>/) { match in
                    let (address, words) = (String(match.1), String(match.2))
                    return words.contains(address) || !address.lowercased().hasPrefix("http") ? words : "\(words) (\(address))"
                }
                .replacing(/(?i)<li(\s[^>]*)?>/, with: "\n• ")
                .replacing(/(?i)<br\s*\/?>|<\/(p|div|h[1-6]|tr|ul|ol)>/, with: "\n")
                .replacing(/<\/?[a-zA-Z!][^>]*>/, with: "")
            for (entity, character) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&")] {
                text = text.replacingOccurrences(of: entity, with: character)
            }
        }
        text = text
            .replacing(/[ \t\u{00A0}]+\n/, with: "\n")
            .replacing(/\n{3,}/, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The web links in a text, for showing them as links.
    public static func links(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        return (detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []).compactMap { match in
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil,
                  let range = Range(match.range, in: text) else { return nil }
            return (range, url)
        }
    }

    /// A known meeting link opens at once. Any other is shown in full first,
    /// because an invitation can come from anyone (PR-06).
    public static func isKnown(_ url: URL) -> Bool { MeetingLinkDetector.validate(url.absoluteString) != nil }
}

// MARK: - Time

public enum EventTime {
    /// "3:00 – 4:00 PM (1 hr)"; the end's day too when it is another one.
    public static func text(start: Date, end: Date?) -> String {
        guard let end, end > start else { return start.formatted(date: .omitted, time: .shortened) }
        return "\((start..<end).formatted(.interval.hour().minute())) (\(duration(from: start, to: end)))"
    }

    /// "Thursday, December 25", or the first and last day of an all-day event.
    public static func day(start: Date, end: Date?, isAllDay: Bool, calendar: Calendar = .current) -> String {
        let style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        // All-day events end at the last second of a day or at midnight after it.
        if isAllDay, let end, case let last = end.addingTimeInterval(-1), last > start, !calendar.isDate(last, inSameDayAs: start) {
            return "\(start.formatted(style)) – \(last.formatted(style))"
        }
        return start.formatted(style)
    }

    static func duration(from start: Date, to end: Date) -> String {
        let minutes = (end.timeIntervalSince(start) / 60).rounded()
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.days, .hours, .minutes], width: .abbreviated))
    }
}

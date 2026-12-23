import Foundation

/// A join link that passed validation (FR-18, PR-06). Sensitive content:
/// held in memory only, never logged and never written to disk.
public struct MeetingLink: Sendable, Hashable {
    public enum Provider: String, Sendable, Hashable {
        case zoom, googleMeet, teams, webex
    }

    public let url: URL
    public let provider: Provider
}

/// Finds a join link for a supported provider in a calendar event.
///
/// PR-06: HTTPS only, no credentials, no unusual port, approved domains
/// matched on the parsed host (never by substring), and a path that really
/// is a meeting. Anything else is ignored rather than offered to the user.
public enum MeetingLinkDetector {
    /// The event's own URL wins over its location, which wins over notes.
    public static func link(eventURL: String?, location: String?, notes: String?) -> MeetingLink? {
        for text in [eventURL, location, notes] {
            guard let text else { continue }
            for candidate in urls(in: text) {
                if let link = validate(candidate) { return link }
            }
        }
        return nil
    }

    static func validate(_ text: String, unwrapping: Bool = true) -> MeetingLink? {
        guard let parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443,
              let host = parts.host?.lowercased(),
              let url = parts.url
        else { return nil }

        // Outlook rewrites links in invitations. The wrapper itself is never
        // opened: only its target, and only if that passes the same checks.
        if unwrapping, host.hasSuffix(".safelinks.protection.outlook.com") {
            return parts.queryItems?.first { $0.name == "url" }?.value
                .flatMap { validate($0, unwrapping: false) }
        }
        return provider(host: host, path: parts.path).map { MeetingLink(url: url, provider: $0) }
    }

    private static func provider(host: String, path: String) -> MeetingLink.Provider? {
        func isDomain(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        func starts(_ prefixes: String...) -> Bool {
            prefixes.contains { path.hasPrefix($0) && path.count > $0.count }
        }

        // Zoom and Webex give each company its own subdomain.
        if isDomain("zoom.us") || isDomain("zoomgov.com") {
            return starts("/j/", "/my/", "/s/", "/w/", "/wc/") ? .zoom : nil
        }
        if isDomain("webex.com") {
            return starts("/meet/", "/join/") || path.hasSuffix("/j.php") ? .webex : nil
        }
        switch host {
        case "meet.google.com":
            let isCode = path.wholeMatch(of: /\/[a-z]{3}-[a-z]{4}-[a-z]{3}/) != nil
            return isCode || starts("/lookup/") ? .googleMeet : nil
        case "teams.microsoft.com", "gov.teams.microsoft.us", "dod.teams.microsoft.us":
            return starts("/l/meetup-join/", "/meet/") ? .teams : nil
        case "teams.live.com":
            return starts("/meet/") ? .teams : nil
        default:
            return nil
        }
    }

    private static func urls(in text: String) -> [String] {
        text.matches(of: /(?i)https:\/\/[^\s<>"'\\^`{|}\[\]]+/).map { match in
            var url = String(match.output).replacingOccurrences(of: "&amp;", with: "&")
            while let last = url.last, ".,;:!?)".contains(last) { url.removeLast() }
            return url
        }
    }
}

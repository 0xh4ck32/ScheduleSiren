import Foundation

/// The iPhone's settings as its Watch app shows them. Sent only when the
/// person opens the settings there, and not saved on the Watch.
public struct WatchSettings: Sendable, Hashable, Codable {
    public struct Choice: Sendable, Hashable, Codable, Identifiable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public struct Calendar: Sendable, Hashable, Codable, Identifiable {
        public let id: String
        public let name: String
        public let account: String
        public let rings: Bool
        /// Its own alarm time; nil follows the others.
        public let leadMinutes: Int?

        public init(id: String, name: String, account: String, rings: Bool, leadMinutes: Int?) {
            self.id = id
            self.name = name
            self.account = account
            self.rings = rings
            self.leadMinutes = leadMinutes
        }
    }

    public var ringsOnPhone = true
    public var leadMinutes = 0
    public var extraLeadMinutes: [Int] = []
    public var usesEventAlerts = false
    public var soundID = ""
    public var sounds: [Choice] = []
    public var volumeID = ""
    /// Empty for a sound whose volume can't be set.
    public var volumes: [Choice] = []
    public var snoozeMinutes = 5
    public var snoozeChoices: [Int] = []
    public var prefersJoinButton = false
    public var showsTitles = true
    public var usesAllCalendars = true
    public var calendars: [Calendar] = []
    public var workingHours: WorkingHours?
    public var requiresOtherAttendees = false
    public var includesTentative = true
    public var includesFreeEvents = false
    /// nil from an iPhone app that can't do this yet, like the next two.
    public var includesDeclined: Bool?
    public var includesAllDay: Bool?
    public var allDayMinute: Int?
    public var keywords: [String] = []

    public init() {}
}

/// One change at a time, so that the Watch never writes back settings that
/// were changed on the iPhone in the meantime.
public enum WatchSettingChange: Sendable, Hashable, Codable {
    case ringsOnPhone(Bool)
    case leadMinutes(Int)
    case extraLeadMinutes([Int])
    case usesEventAlerts(Bool)
    case sound(id: String)
    case volume(id: String)
    case snoozeMinutes(Int)
    case prefersJoinButton(Bool)
    case showsTitles(Bool)
    case allCalendars(Bool)
    case calendar(id: String, rings: Bool)
    case calendarLead(id: String, minutes: Int?)
    case workingHours(WorkingHours?)
    case requiresOtherAttendees(Bool)
    case includesTentative(Bool)
    case includesFreeEvents(Bool)
    case includesDeclined(Bool)
    case includesAllDay(Bool)
    case allDayMinute(Int)
    case addKeyword(String)
    case removeKeyword(String)
}

extension WatchSettings {
    /// What the settings will be once the iPhone has made this change.
    public func applying(_ change: WatchSettingChange) -> WatchSettings {
        var new = self
        switch change {
        case .ringsOnPhone(let isOn): new.ringsOnPhone = isOn
        case .leadMinutes(let minutes): new.leadMinutes = minutes
        case .extraLeadMinutes(let minutes): new.extraLeadMinutes = minutes
        case .usesEventAlerts(let isOn): new.usesEventAlerts = isOn
        case .sound(let id): new.soundID = id
        case .volume(let id): new.volumeID = id
        case .snoozeMinutes(let minutes): new.snoozeMinutes = minutes
        case .prefersJoinButton(let isOn): new.prefersJoinButton = isOn
        case .showsTitles(let isOn): new.showsTitles = isOn
        case .allCalendars(let isOn): new.usesAllCalendars = isOn
        case .calendar(let id, let rings):
            new.calendars = calendars.map {
                $0.id == id ? Calendar(id: id, name: $0.name, account: $0.account, rings: rings, leadMinutes: $0.leadMinutes) : $0
            }
        case .calendarLead(let id, let minutes):
            new.calendars = calendars.map {
                $0.id == id ? Calendar(id: id, name: $0.name, account: $0.account, rings: $0.rings, leadMinutes: minutes) : $0
            }
        case .workingHours(let hours): new.workingHours = hours
        case .requiresOtherAttendees(let isOn): new.requiresOtherAttendees = isOn
        case .includesTentative(let isOn): new.includesTentative = isOn
        case .includesFreeEvents(let isOn): new.includesFreeEvents = isOn
        case .includesDeclined(let isOn): new.includesDeclined = isOn
        case .includesAllDay(let isOn): new.includesAllDay = isOn
        case .allDayMinute(let minute): new.allDayMinute = minute
        case .addKeyword(let keyword): new.keywords.append(keyword)
        case .removeKeyword(let keyword): new.keywords.removeAll { $0 == keyword }
        }
        return new
    }
}

extension [Int] {
    /// The second (0) or third (1) alarm changed; nil turns it off, and the
    /// third one then becomes the second.
    public func replacingLead(at index: Int, with minutes: Int?) -> [Int] {
        var new = self
        if new.indices.contains(index) { new.remove(at: index) }
        if let minutes { new.insert(minutes, at: Swift.min(index, new.count)) }
        return new
    }
}

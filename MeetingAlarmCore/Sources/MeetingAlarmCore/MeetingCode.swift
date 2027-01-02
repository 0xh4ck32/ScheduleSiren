import CryptoKit
import Foundation

/// Stands for a meeting on all of a person's devices. Event identifiers differ
/// between devices, so it is made from the title and the start. It doesn't show
/// them, but someone who has it can try likely titles and times until one
/// fits. So it isn't anonymous: it goes only into encrypted iCloud fields and
/// never into logs or reports.
public enum MeetingCode {
    public static func code(title: String, start: Date) -> String {
        let text = "com.0xh4ck32.schedulesiren.meeting-code/v1|\(Int(start.timeIntervalSince1970.rounded()))|"
            + title.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        return Data(SHA256.hash(data: Data(text.utf8)).prefix(9)).base64EncodedString()
    }

    /// All-day events can ring at a different time on each device, so for
    /// them only the day counts.
    static func code(title: String, start: Date, isAllDay: Bool) -> String {
        code(title: title, start: isAllDay ? Calendar.current.startOfDay(for: start) : start)
    }
}

extension MeetingOccurrence {
    var code: String { MeetingCode.code(title: title, start: startDate, isAllDay: isAllDay) }
}

extension AgendaLine {
    public var code: String { MeetingCode.code(title: title, start: startDate, isAllDay: isAllDay) }
}

import Foundation
import UserNotifications
#if os(iOS)
@testable import MeetingAlarm
#endif

/// Holds what the system would show or keep for later.
final class WarningStandIn: WarningCenter, @unchecked Sendable {
    var pending: [String: UNNotificationRequest] = [:]
    var delivered: [String: UNNotificationRequest] = [:]
    var posted = 0

    func add(_ request: UNNotificationRequest, withCompletionHandler completionHandler: (@Sendable ((any Error)?) -> Void)?) {
        defer { completionHandler?(nil) }
        if request.trigger == nil {
            delivered[request.identifier] = request
            posted += 1
        } else {
            pending[request.identifier] = request
        }
    }
    func removePendingNotificationRequests(withIdentifiers ids: [String]) { ids.forEach { pending[$0] = nil } }
    func removeDeliveredNotifications(withIdentifiers ids: [String]) { ids.forEach { delivered[$0] = nil } }
}

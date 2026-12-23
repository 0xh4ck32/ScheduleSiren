import SwiftUI
import WidgetKit

@main
struct MeetingAlarmWidgetBundle: WidgetBundle {
    var body: some Widget {
        NextMeetingWidget()
        UpcomingMeetingsWidget()
        LockScreenMeetingWidget()
        SnoozedAlarmActivity()
    }
}

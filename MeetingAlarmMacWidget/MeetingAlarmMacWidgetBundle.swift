import SwiftUI
import WidgetKit

@main
struct MeetingAlarmMacWidgetBundle: WidgetBundle {
    var body: some Widget {
        NextMeetingWidget()
        UpcomingMeetingsWidget()
    }
}

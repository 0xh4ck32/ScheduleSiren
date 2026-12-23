import MeetingAlarmCore
import SwiftUI
import WidgetKit

/// Complications and Smart Stack widgets (WR-01, WR-02). The next-meeting
/// layouts are the ones from the iPhone Lock Screen.
@main
struct MeetingAlarmWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        LockScreenMeetingWidget()
        NextTwoMeetingsWidget()
    }
}

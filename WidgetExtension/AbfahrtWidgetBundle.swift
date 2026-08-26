import SwiftUI
import WidgetKit

@main
struct AbfahrtWidgetBundle: WidgetBundle {
    var body: some Widget {
        DepartureBoardWidget()
        DepartureLiveActivityWidget()
        DepartureAlarmLiveActivityWidget()
    }
}


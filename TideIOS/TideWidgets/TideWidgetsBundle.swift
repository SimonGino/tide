import SwiftUI
import WidgetKit

@main
struct TideWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TideLockScreenWidget()
        TideHomeSummaryWidget()
    }
}

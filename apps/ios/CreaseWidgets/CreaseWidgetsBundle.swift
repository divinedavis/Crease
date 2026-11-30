import AppIntents
import SwiftUI
import WidgetKit

@main
struct CreaseWidgetsBundle: WidgetBundle {
    var body: some Widget {
        CurrentOrderWidget()
        OrderLiveActivityWidget()
        if #available(iOS 18.0, *) {
            CurrentOrderControl()
        }
    }
}

/// Control Center / Lock Screen / Action button: opens Crease on the current
/// order (iOS 18 and later).
@available(iOS 18.0, *)
struct CurrentOrderControl: ControlWidget {
    static let kind = "com.divinedavis.crease.current-order-control"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenCurrentOrderIntent()) {
                Label("Crease Order", systemImage: "bag")
            }
        }
        .displayName("Crease Order")
        .description("Opens Crease on the order you have in progress.")
    }
}

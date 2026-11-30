import AppIntents
import Foundation

/// "Open my Crease order": opens the app on the current order (the one the
/// widget shows), or on Activity when nothing is in progress.
///
/// Compiled into the app and the widget extension, because the Control Center
/// control runs it from the extension; `openAppWhenRun` makes the system bring
/// the app forward and perform it there, where the handler is installed.
struct OpenCurrentOrderIntent: AppIntent {
    static let title: LocalizedStringResource = "Open My Current Order"
    static let description = IntentDescription("Opens Crease on the order you have in progress.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OrderLinkRequests.post(.current)
        return .result()
    }
}

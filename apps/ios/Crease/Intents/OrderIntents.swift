import AppIntents
import Foundation

/// "What's the status of my Crease order?" — answered without opening the app.
///
/// With no order named, it answers for the current one (OrderGlance's pick).
/// Reads only the signed-in customer's own orders; signed out, it says so and
/// nothing else.
struct CheckOrderStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Order Status"
    static let description = IntentDescription("Tells you where your Crease order is.")

    @Parameter(title: "Order")
    var order: OrderEntity?

    static var parameterSummary: some ParameterSummary { Summary("Check the status of \(\.$order)") }

    init() {}
    init(order: OrderEntity?) { self.order = order }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let said = await Self.answer(for: order?.id)
        return .result(value: said, dialog: "\(said)")
    }

    @MainActor
    static func answer(for id: UUID?) async -> String {
        guard let orders = await OrderDirectory.orders(refresh: true) else {
            return "Sign in to Crease to see your orders."
        }
        return answer(for: id, in: orders)
    }

    static func answer(for id: UUID?, in orders: [Order]) -> String {
        if let id {
            guard let order = OrderDirectory.owned([id], in: orders).first else {
                return "I couldn't find that order."
            }
            return order.spokenStatus
        }
        guard let current = OrderGlance.currentOrder(in: orders) else {
            return "You have no Crease orders in progress."
        }
        let others = orders.filter { $0.status.isActive && $0.status != .draft && $0.id != current.id }.count
        let more = others == 0 ? "" : " You have \(others) other order\(others == 1 ? "" : "s") in progress."
        return current.spokenStatus + more
    }
}

/// Opens one order in the app. Also what Spotlight runs when an indexed
/// order is tapped (OpenIntent over OrderEntity).
struct OpenOrderIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Order"
    static let description = IntentDescription("Opens one of your Crease orders.")

    @Parameter(title: "Order", requestValueDialog: "Which order?")
    var target: OrderEntity

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$target)") }

    init() {}
    init(target: OrderEntity) { self.target = target }

    @MainActor
    func perform() async throws -> some IntentResult {
        // The entity came through OrderEntityQuery, so it is this customer's;
        // MainTabView checks the id against the live list again before
        // opening anything.
        PushRouter.shared.open(.order(target.id))
        return .result()
    }
}

/// Phrases that work with no setup.
struct CreaseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CheckOrderStatusIntent(),
            phrases: [
                "Where's my \(.applicationName) order",
                "Check my \(.applicationName) order",
                "\(.applicationName) order status",
                "Is my \(.applicationName) laundry ready",
            ],
            shortTitle: "Order Status",
            systemImageName: "shippingbox"
        )
        AppShortcut(
            intent: OpenCurrentOrderIntent(),
            phrases: [
                "Open my \(.applicationName) order",
                "Show my \(.applicationName) order",
            ],
            shortTitle: "Current Order",
            systemImageName: "bag"
        )
        AppShortcut(
            intent: OpenOrderIntent(),
            phrases: [
                "Open \(\.$target) in \(.applicationName)",
            ],
            shortTitle: "Open an Order",
            systemImageName: "list.bullet.rectangle.portrait"
        )
        AppShortcut(
            intent: BookUsualPickupIntent(),
            phrases: [
                "Book my usual \(.applicationName) pickup",
                "Schedule my \(.applicationName) pickup",
                "Reorder my \(.applicationName) laundry",
            ],
            shortTitle: "Book My Usual",
            systemImageName: "arrow.clockwise.circle"
        )
    }
}

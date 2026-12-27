import AppIntents
import Foundation

/// A delivery time tapped on the "Your clothes are ready" card.
///
/// Compiled into the app and the widget extension because the card draws the
/// button; a LiveActivityIntent always runs in the app's own process, where
/// `DeliveryBooking.handler` is installed at launch. The phone must be
/// unlocked: a card is readable by whoever holds it, and this sends a courier.
struct BookDeliveryIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Book This Delivery Time"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Order") var orderId: String
    @Parameter(title: "Start") var start: Int
    @Parameter(title: "End") var end: Int

    init() {}

    init(orderId: UUID, slot: DeliverySlot) {
        self.orderId = orderId.uuidString
        start = slot.start
        end = slot.end
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: orderId) {
            await DeliveryBooking.handler?(id, start, end)
        }
        return .result()
    }
}

@MainActor
enum DeliveryBooking {
    static var handler: ((UUID, _ start: Int, _ end: Int) async -> Void)?
}

import AppIntents
import CoreSpotlight
import Foundation

/// One of the signed-in customer's orders, for Siri, Shortcuts and Spotlight.
///
/// There is no Apple App Intents schema for laundry or orders (none in the
/// iOS 27 SDK either), so this is a plain AppEntity. On iOS 18 and later it is
/// also an IndexedEntity, so Spotlight finds orders and receipts by code, shop
/// or status (see OrderSpotlight).
struct OrderEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Order"
    static let defaultQuery = OrderEntityQuery()

    let id: UUID
    /// "A7C219", the code on every order card and notification.
    @Property(title: "Code")
    var shortCode: String
    /// "Out for delivery", as the order card words it.
    @Property(title: "Status")
    var statusTitle: String
    let statusDetail: String
    let shopName: String?
    let placedAt: Date
    let isActive: Bool
    /// The final total, once the order is delivered: what makes it a receipt.
    let receiptTotal: String?

    init(_ order: Order) {
        id = order.id
        statusDetail = order.statusDetail
        shopName = order.cleaner?.name
        placedAt = order.createdAt
        isActive = order.status.isActive
        receiptTotal = order.status == .delivered ? order.totalCents?.asMoney : nil
        // The @Property values last: setting a wrapped value needs every
        // stored constant in place first.
        shortCode = order.shortCode
        statusTitle = order.statusTitle
    }

    var displayRepresentation: DisplayRepresentation {
        let subtitle = [statusTitle, shopName].compactMap { $0 }.joined(separator: " · ")
        return DisplayRepresentation(
            title: "Order \(shortCode)",
            subtitle: "\(subtitle)",
            image: .init(systemName: isActive ? "shippingbox" : "checkmark.seal")
        )
    }
}

struct OrderEntityQuery: EntityStringQuery {
    /// Only this customer's orders; an id that is not theirs resolves to
    /// nothing (OrderDirectory.owned).
    @MainActor
    func entities(for identifiers: [OrderEntity.ID]) async throws -> [OrderEntity] {
        guard let orders = await OrderDirectory.orders() else { return [] }
        return OrderDirectory.owned(identifiers, in: orders).map(OrderEntity.init)
    }

    /// Code, shop or status, case and accents ignored: "A7C", "fulton", "ready".
    @MainActor
    func entities(matching string: String) async throws -> [OrderEntity] {
        guard let orders = await OrderDirectory.orders() else { return [] }
        return OrderSearch.matching(string, in: orders).map(OrderEntity.init)
    }

    /// Orders in progress first, then the most recent finished ones.
    @MainActor
    func suggestedEntities() async throws -> [OrderEntity] {
        guard let orders = await OrderDirectory.orders() else { return [] }
        return OrderSearch.suggested(orders).map(OrderEntity.init)
    }
}

enum OrderSearch {
    static let maxSuggested = 10
    static let maxQueryLength = 100

    static func suggested(_ orders: [Order]) -> [Order] {
        let sorted = orders.filter { $0.status != .draft }.sorted { $0.createdAt > $1.createdAt }
        let active = sorted.filter { $0.status.isActive }
        let past = sorted.filter { !$0.status.isActive }
        return Array((active + past).prefix(maxSuggested))
    }

    static func matching(_ text: String, in orders: [Order]) -> [Order] {
        let q = normalized(text)
        guard !q.isEmpty, q.count <= maxQueryLength else { return [] }
        return suggested(orders).filter { order in
            [order.shortCode, order.statusTitle, order.cleaner?.name ?? ""]
                .map(normalized)
                .contains { $0.contains(q) }
        }
    }

    static func normalized(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: Spotlight (iOS 18+)

@available(iOS 18.0, *)
extension OrderEntity: IndexedEntity {
    var attributeSet: CSSearchableItemAttributeSet {
        let set = defaultAttributeSet
        set.title = "Crease order \(shortCode)"
        let what = receiptTotal.map { "Receipt · \($0)" } ?? statusTitle
        set.contentDescription = [what, shopName, placedAt.formatted(date: .abbreviated, time: .omitted)]
            .compactMap { $0 }
            .joined(separator: " · ")
        set.keywords = ["Crease", "laundry", "dry cleaning", "order", shortCode]
            + (receiptTotal == nil ? [] : ["receipt"])
            + (shopName.map { [$0] } ?? [])
        return set
    }
}

/// Spotlight's copy of the customer's orders and receipts.
///
/// Rebuilt from the order list whenever what would be indexed changes, and
/// removed whole on sign-out, account deletion or when the app lock is
/// turned on (search results are visible without unlocking Crease).
@MainActor
enum OrderSpotlight {
    private static var indexedSignature: Int?
    /// Index work runs one job at a time, in order, so a sign-out's delete can
    /// never be overtaken by an index job queued just before it.
    private static var lastJob: Task<Void, Never>?

    static func index(_ orders: [Order]) {
        guard #available(iOS 18.0, *) else { return }
        let entities = OrderSearch.suggested(orders).map(OrderEntity.init)
        let signature = entities.map { "\($0.id)|\($0.statusTitle)|\($0.receiptTotal ?? "")" }.hashValue
        guard signature != indexedSignature else { return }
        indexedSignature = signature
        enqueue {
            let index = CSSearchableIndex.default()
            try? await index.deleteAppEntities(ofType: OrderEntity.self)
            try? await index.indexAppEntities(entities)
        }
    }

    static func clear() {
        indexedSignature = nil
        guard #available(iOS 18.0, *) else { return }
        enqueue { try? await CSSearchableIndex.default().deleteAppEntities(ofType: OrderEntity.self) }
    }

    private static func enqueue(_ job: @escaping @Sendable () async -> Void) {
        let previous = lastJob
        lastJob = Task {
            await previous?.value
            await job()
        }
    }
}

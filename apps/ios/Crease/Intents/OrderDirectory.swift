import Foundation

/// Where Siri, Shortcuts and Spotlight get the signed-in customer's orders.
///
/// An intent can run while Crease is open (the live `OrderStore`, which RLS
/// already scoped to this customer) or with the app in the background or not
/// running at all, in which case the last order list this customer's own
/// session fetched is read from `OrderCache`. Nobody signed in means no orders,
/// never somebody else's: the customer id is forgotten on sign-out, and the
/// cache is keyed and cleared per customer.
@MainActor
enum OrderDirectory {
    private weak static var store: OrderStore?
    private static let customerKey = "intents.signedInCustomer"

    static func customerSignedIn(_ store: OrderStore, userId: UUID) {
        self.store = store
        UserDefaults.standard.set(userId.uuidString, forKey: customerKey)
    }

    static func customerSignedOut() {
        store = nil
        UserDefaults.standard.removeObject(forKey: customerKey)
    }

    static var isSignedIn: Bool {
        store != nil || UserDefaults.standard.string(forKey: customerKey) != nil
    }

    /// The customer's orders, newest first, or nil when nobody is signed in.
    ///
    /// `refresh` asks the live store for a fresh list first (a Siri status
    /// question deserves the current answer, and the realtime socket is shut
    /// while the app is in the background); a failed fetch keeps the old list.
    static func orders(refresh: Bool = false) async -> [Order]? {
        if let store {
            if refresh { await store.loadOrders() }
            return store.orders
        }
        guard let raw = UserDefaults.standard.string(forKey: customerKey),
              let userId = UUID(uuidString: raw)
        else { return nil }
        return OrderCache.load(for: userId)?.orders ?? []
    }

    /// Only ids that are this customer's own orders survive. Anything else —
    /// a guessed id, another account's order, an order that has aged out of
    /// the list — resolves to nothing.
    nonisolated static func owned(_ ids: [UUID], in orders: [Order]) -> [Order] {
        ids.compactMap { id in orders.first { $0.id == id } }
    }
}

extension OrderGlance {
    /// The order the widget, the control and "open my current order" mean.
    ///
    /// One waiting on the customer comes first (approve a recount, pick a
    /// delivery time), then one with a courier on the road, then the newest
    /// other order in progress. Drafts are left out: a draft is a checkout
    /// that never paid, not an order anyone is working on.
    static func currentOrder(in orders: [Order]) -> Order? {
        let open = orders
            .filter { $0.status.isActive && $0.status != .draft }
            .sorted { $0.createdAt > $1.createdAt }
        let needsAction = { (o: Order) in o.status == .awaitingApproval || o.needsReturnScheduling }
        return open.first(where: needsAction)
            ?? open.first(where: { $0.status.hasCourierEnRoute })
            ?? open.first
    }

    /// The glance for this customer's orders.
    static func make(from orders: [Order], now: Date = Date()) -> OrderGlance {
        guard let order = currentOrder(in: orders) else { return .nothingInProgress(at: now) }
        let others = orders.filter { $0.status.isActive && $0.status != .draft && $0.id != order.id }.count
        return OrderGlance(
            kind: .order,
            orderId: order.id,
            shortCode: order.shortCode,
            title: order.statusTitle,
            detail: order.statusDetail,
            shopName: order.cleaner?.name,
            step: order.status.stepIndex,
            stepLabels: order.journeySteps,
            needsAction: order.status == .awaitingApproval || order.needsReturnScheduling,
            othersInProgress: others,
            updatedAt: now
        )
    }
}

extension Order {
    /// One sentence about this order, for Siri to say and Shortcuts to show.
    /// Status words only: no address, price or courier details, because Siri
    /// may answer out loud.
    var spokenStatus: String {
        var parts = ["Order \(shortCode): \(statusTitle)."]
        let detail = statusDetail
        if !detail.isEmpty { parts.append(detail) }
        return parts.joined(separator: " ")
    }
}

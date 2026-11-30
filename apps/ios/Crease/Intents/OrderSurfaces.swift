import ActivityKit
import AppIntents
import Foundation
import OSLog
import WidgetKit

private let log = Logger(subsystem: "com.divinedavis.crease", category: "surfaces")

/// Everything outside the app that shows the customer's orders — the Home
/// Screen widget, the Live Activity, Spotlight, Siri — kept in step with the
/// order list, and emptied the moment nobody is signed in.
///
/// One rule for all of them: with the app lock on, order details stay inside
/// the app. The widget says "Crease is locked", no Live Activity is shown and
/// Spotlight holds nothing, because each of those is readable without Face ID.
@MainActor
enum OrderSurfaces {
    /// The order list changed (load, refresh, realtime) or the lock changed.
    static func sync(_ orders: [Order], appLockOn: Bool) {
        let glance = appLockOn ? OrderGlance.locked() : OrderGlance.make(from: orders)
        if OrderGlanceStore.write(glance) {
            WidgetCenter.shared.reloadTimelines(ofKind: OrderGlanceStore.widgetKind)
        }
        if appLockOn {
            OrderSpotlight.clear()
        } else {
            OrderSpotlight.index(orders)
        }
        OrderLiveActivities.sync(appLockOn ? [] : orders)
        let ids = Set(OrderSearch.suggested(orders).map(\.id))
        if ids != shortcutIds {
            shortcutIds = ids
            // "Open <order> in Crease" offers the customer's own orders.
            CreaseShortcuts.updateAppShortcutParameters()
        }
    }

    private static var shortcutIds: Set<UUID> = []

    /// Sign-out, account deletion, or a session that could not be restored.
    static func customerSignedOut() {
        OrderDirectory.customerSignedOut()
        OrderGlanceStore.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: OrderGlanceStore.widgetKind)
        OrderSpotlight.clear()
        OrderLiveActivities.endAll()
        shortcutIds = []
        CreaseShortcuts.updateAppShortcutParameters()
    }
}

/// Which courier trip, if any, an order's Live Activity describes.
enum LiveOrderPolicy {
    /// The card for an order right now: nil when there is no trip to show.
    ///
    /// A card exists only while a courier has the bag (or is on the way to
    /// it), plus one last update as the trip ends. Days at the shop are not a
    /// Live Activity: iOS ends any after 8 hours, and "being cleaned" is not
    /// something anyone watches on a Lock Screen.
    static func state(for order: Order) -> OrderActivityAttributes.ContentState? {
        let step = order.status.stepIndex ?? 0
        switch order.status {
        case .pickupDispatched, .inTransitToCleaner:
            return .init(leg: .pickup, title: order.statusTitle, detail: order.statusDetail, step: step, finished: false)
        case .returnDispatched, .inTransitToCustomer:
            return .init(leg: .delivery, title: order.statusTitle, detail: order.statusDetail, step: step, finished: false)
        default:
            return nil
        }
    }

    /// The last word on a trip that has just ended, or nil to remove the card
    /// at once (cancelled, failed, or an order that is no longer there).
    static func finalState(for order: Order?, leg: OrderActivityAttributes.ContentState.Leg) -> OrderActivityAttributes.ContentState? {
        guard let order else { return nil }
        switch (leg, order.status) {
        case (.pickup, .atCleaner), (.pickup, .awaitingApproval), (.pickup, .cleaning), (.pickup, .ready):
            return .init(leg: .pickup, title: "At \(order.cleaner?.name ?? "the cleaner")",
                         detail: "Your bag reached the shop.", step: order.status.stepIndex ?? 1, finished: true)
        case (.delivery, .delivered):
            return .init(leg: .delivery, title: "Delivered", detail: "Your order is back home.", step: 4, finished: true)
        default:
            return nil
        }
    }

    static func attributes(for order: Order) -> OrderActivityAttributes {
        OrderActivityAttributes(orderId: order.id, shortCode: order.shortCode,
                                shopName: order.cleaner?.name ?? "Your cleaner", stepLabels: order.journeySteps)
    }

    /// At most this many cards at once; a customer with more trips under way
    /// sees the newest.
    static let maxCards = 2
}

/// Starts, moves and ends the order Live Activities from the order list.
///
/// Local only: the app starts and updates them while it is running, from the
/// realtime order updates it already receives. Nothing is sent by the server
/// yet (no push token is requested), so a card does not move while Crease is
/// suspended — follow-up: push-to-start and push updates from the dispatcher.
@MainActor
enum OrderLiveActivities {
    typealias Card = ActivityKit.Activity<OrderActivityAttributes>

    static func sync(_ orders: [Order]) {
        let byId = Dictionary(orders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var shown = Set<UUID>()
        // An ended card waiting out its dismissal is left alone.
        for card in Card.activities where card.activityState == .active || card.activityState == .stale {
            let id = card.attributes.orderId
            let order = byId[id]
            if let order, let state = LiveOrderPolicy.state(for: order) {
                shown.insert(id)
                if state != card.content.state {
                    Task { await card.update(ActivityContent(state: state, staleDate: nil)) }
                }
            } else if let final = LiveOrderPolicy.finalState(for: order, leg: card.content.state.leg) {
                Task {
                    await card.end(ActivityContent(state: final, staleDate: nil),
                                   dismissalPolicy: .after(Date().addingTimeInterval(15 * 60)))
                }
            } else {
                Task { await card.end(nil, dismissalPolicy: .immediate) }
            }
        }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let wanted = orders
            .filter { LiveOrderPolicy.state(for: $0) != nil }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(LiveOrderPolicy.maxCards)
        for order in wanted where !shown.contains(order.id) {
            guard let state = LiveOrderPolicy.state(for: order) else { continue }
            do {
                // Starts only while the app is in the foreground; that is the
                // only time this runs from a fresh order list anyway.
                _ = try Card.request(attributes: LiveOrderPolicy.attributes(for: order),
                                     content: ActivityContent(state: state, staleDate: nil),
                                     pushType: nil)
            } catch {
                log.error("Live Activity not started: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    static func endAll() {
        for card in Card.activities {
            Task { await card.end(nil, dismissalPolicy: .immediate) }
        }
    }
}

#if DEBUG
/// UI tests only (-uiTestCourierTrip): the newest order in progress, shown as
/// out for delivery, so the Live Activity and the widget can be tested with
/// the seeded demo customer. Nothing is written anywhere but the surfaces.
enum UITestTrip {
    static func puttingNewestOnTheRoad(_ orders: [Order]) -> [Order] {
        guard let target = orders.filter({ $0.status.isActive && $0.status != .draft })
            .max(by: { $0.createdAt < $1.createdAt }) else { return orders }
        return orders.map { $0.id == target.id ? (onTheRoad($0) ?? $0) : $0 }
    }

    private static func onTheRoad(_ order: Order) -> Order? {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        guard let data = try? encoder.encode(order),
              var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        json["status"] = OrderStatus.inTransitToCustomer.rawValue
        guard let edited = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? decoder.decode(Order.self, from: edited)
    }
}
#endif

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
        OrderLivePush.allow(!appLockOn)
        if appLockOn { OrderLiveActivities.endAll() } else { OrderLiveActivities.sync(orders) }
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
        OrderLivePush.customerSignedOut()
        shortcutIds = []
        CreaseShortcuts.updateAppShortcutParameters()
    }
}

/// What an order's Live Activity says. The dispatcher has the same rules in
/// TypeScript (services/dispatch/src/liveActivity.ts, cardFor) for the updates
/// it sends while the app is closed; keep the two saying the same thing.
enum LiveOrderPolicy {
    typealias State = OrderActivityAttributes.ContentState

    /// How far along a courier trip each leg status is.
    static let stages: [String: Double] = [
        "pending": 0.05, "dispatching": 0.05, "courier_assigned": 0.15, "en_route_to_pickup": 0.3,
        "at_pickup": 0.5, "picked_up": 0.58, "en_route_to_dropoff": 0.75, "at_dropoff": 0.95, "delivered": 1,
    ]

    /// iOS ends a card after 8 hours; an order ready longer has had its turn.
    private static let readyCard: TimeInterval = 8 * 3600

    /// The card for an order right now: nil when nothing is worth one. Days at
    /// the shop are not: iOS ends any card after 8 hours, and "being cleaned"
    /// is not something anyone watches on a Lock Screen.
    static func card(for order: Order, now: Date = Date()) -> State? {
        let shop = order.cleaner?.name ?? "your cleaner"
        let wantsPickup = [.pickupDispatched, .inTransitToCleaner].contains(order.status)
        let legs = (order.deliveryLegs ?? []).filter { $0.isPickup == wantsPickup }
        let leg = (legs.first(where: \.isLive) ?? legs.last)?.status ?? "pending"
        let stage = stages[leg] ?? 0.05
        // Booked with the carrier ahead of time: nobody is on the way yet.
        func waiting(_ start: Date?) -> Bool {
            stage < 0.3 && (start?.timeIntervalSince(now) ?? 0) > 3600
        }

        switch order.status {
        case .pickupDispatched:
            if waiting(order.pickupWindowStart) { return nil }
            if leg == "at_pickup" {
                return State(leg: .pickup, title: "Your driver is here", detail: order.pickupSpot?.meetText ?? "Time to hand over your bag",
                             step: 0, finished: false, stage: stage)
            }
            return State(leg: .pickup, title: stage < 0.15 ? "Finding your driver" : "Driver on the way",
                         detail: stage < 0.15 ? "Have your bag ready" : order.pickupSpot?.meetText ?? "Have your bag ready", step: 0, finished: false, stage: stage)
        case .inTransitToCleaner:
            return State(leg: .pickup, title: "Bag picked up", detail: "On its way to \(shop)",
                         step: 0, finished: false, stage: max(stage, 0.58))
        case .atCleaner, .awaitingApproval, .cleaning:
            return State(leg: .pickup, title: "At \(shop)", detail: "Your bag reached the shop",
                         step: 1, finished: true, stage: 1)
        case .ready:
            guard !order.isPickupOnly, let readyAt = order.readyAt,
                  now.timeIntervalSince(readyAt) <= readyCard else { return nil }
            return State(leg: .ready, title: "Your clothes are ready", detail: "Pick a delivery time",
                         step: 3, finished: false, slots: DeliverySlots.next(from: now))
        case .returnDispatched:
            if waiting(order.returnWindowStart), let start = order.returnWindowStart {
                return booked(DeliverySlots.slot(start: start, end: order.returnWindowEnd, now: now), shop: shop)
            }
            return State(leg: .delivery, title: "Collecting your clothes", detail: "Your driver is headed to \(shop)",
                         step: 3, finished: false, stage: stage)
        case .inTransitToCustomer:
            if leg == "at_dropoff" {
                return State(leg: .delivery, title: order.returnSpot == nil ? "Your driver is outside" : "Your driver is here",
                             detail: order.returnSpot?.meetText ?? "Your clothes are at the door",
                             step: 3, finished: false, stage: stage)
            }
            return State(leg: .delivery, title: "Out for delivery", detail: order.returnSpot?.meetText ?? "On the way to your door",
                         step: 3, finished: false, stage: max(stage, 0.58))
        case .delivered:
            return State(leg: .delivery, title: "Delivered", detail: "Your clothes are home",
                         step: 4, finished: true, stage: 1)
        case .draft, .scheduled, .cancelled, .failed:
            return nil
        }
    }

    static func booked(_ slot: DeliverySlot, shop: String) -> State {
        State(leg: .ready, title: "Delivery booked", detail: "We'll bring your clothes from \(shop)",
              step: 3, finished: true, slots: [slot], booked: true)
    }

    /// A card worth starting or keeping, as opposed to one saying goodbye.
    static func state(for order: Order, now: Date = Date()) -> State? {
        card(for: order, now: now).flatMap { $0.finished ? nil : $0 }
    }

    static func content(_ state: State) -> ActivityContent<State> {
        // Past the first window the offers are wrong, and the card drops them.
        let stale = state.leg == .ready && !state.finished
            ? state.slots.first.map { Date(timeIntervalSince1970: TimeInterval($0.end)) } : nil
        return ActivityContent(state: state, staleDate: stale)
    }

    static func attributes(for order: Order) -> OrderActivityAttributes {
        OrderActivityAttributes(orderId: order.id, shortCode: order.shortCode,
                                shopName: order.cleaner?.name ?? "Your cleaner", stepLabels: order.journeySteps)
    }

    /// At most this many cards at once: couriers on the road first, then newest.
    static let maxCards = 2
}

/// The app's three delivery windows (ScheduleReturnView), as the card offers
/// them. New York hours whatever the phone's clock says: that is where the
/// door is.
enum DeliverySlots {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        return c
    }()

    private static let windows: [(from: Int, to: Int, sky: String, hours: String, today: String)] = [
        (9, 12, "morning", "9 AM–12 PM", "This morning"),
        (12, 17, "afternoon", "12–5 PM", "This afternoon"),
        (17, 20, "evening", "5–8 PM", "Tonight"),
    ]

    /// The next three windows with at least an hour left in them.
    static func next(from now: Date) -> [DeliverySlot] {
        var out: [DeliverySlot] = []
        for offset in 0..<3 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            for w in windows where out.count < 3 {
                guard let start = calendar.date(bySettingHour: w.from, minute: 0, second: 0, of: day),
                      let end = calendar.date(bySettingHour: w.to, minute: 0, second: 0, of: day),
                      end.timeIntervalSince(now) >= 3600 else { continue }
                out.append(slot(start: start, end: end, now: now))
            }
        }
        return out
    }

    static func slot(start: Date, end: Date?, now: Date) -> DeliverySlot {
        let hour = calendar.component(.hour, from: start)
        let w = windows[hour < 12 ? 0 : hour < 17 ? 1 : 2]
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: start)).day ?? 0
        let day = days <= 0 ? w.today : days == 1 ? "Tomorrow"
            : calendar.weekdaySymbols[calendar.component(.weekday, from: start) - 1]
        return DeliverySlot(start: Int(start.timeIntervalSince1970),
                            end: Int((end ?? start.addingTimeInterval(7200)).timeIntervalSince1970),
                            day: day, hours: w.hours, sky: w.sky)
    }
}

/// Starts, moves and ends the order Live Activities from the order list while
/// the app is running. While it is not, the dispatcher does (OrderLivePush).
@MainActor
enum OrderLiveActivities {
    typealias Card = ActivityKit.Activity<OrderActivityAttributes>

    static func sync(_ orders: [Order]) {
        let byId = Dictionary(orders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var shown = Set<UUID>()
        // An ended card waiting out its dismissal is left alone.
        for card in Card.activities where card.activityState == .active || card.activityState == .stale {
            // Not in this list: a cached list can be older than a card the
            // dispatcher started. The dispatcher ends it.
            guard let order = byId[card.attributes.orderId] else { continue }
            guard let state = LiveOrderPolicy.card(for: order) else {
                Task { await card.end(nil, dismissalPolicy: .immediate) }
                continue
            }
            // The app and the dispatcher can each start one for a new order.
            guard shown.insert(order.id).inserted else {
                Task { await card.end(nil, dismissalPolicy: .immediate) }
                continue
            }
            if state.finished {
                Task { await end(card, saying: state) }
            } else if state != card.content.state {
                Task { await card.update(LiveOrderPolicy.content(state)) }
            }
        }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let wanted = orders
            .compactMap { order in LiveOrderPolicy.state(for: order).map { (order, $0) } }
            .sorted { a, b in
                let road = (a.1.leg != .ready, b.1.leg != .ready)
                return road.0 == road.1 ? a.0.createdAt > b.0.createdAt : road.0
            }
            .prefix(LiveOrderPolicy.maxCards)
        for (order, state) in wanted where !shown.contains(order.id) {
            do {
                // Starts only while the app is in the foreground; that is the
                // only time this runs from a fresh order list anyway.
                let card = try Card.request(attributes: LiveOrderPolicy.attributes(for: order),
                                            content: LiveOrderPolicy.content(state), pushType: .token)
                OrderLivePush.follow(card)
            } catch {
                log.error("Live Activity not started: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    static func end(_ card: Card, saying state: LiveOrderPolicy.State) async {
        await card.end(ActivityContent(state: state, staleDate: nil),
                       dismissalPolicy: .after(Date().addingTimeInterval(15 * 60)))
    }

    static func endAll() {
        for card in Card.activities {
            Task { await card.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// A time tapped on the "clothes ready" card. Runs in the background with
    /// the app possibly not on screen, so the card itself carries the answer.
    static func book(orderId: UUID, start: Int, end: Int) async {
        // By the time offered, not just the order: a finished card for the same
        // order can still be on the Lock Screen beside this one.
        func offered(_ card: Card) -> DeliverySlot? {
            guard card.attributes.orderId == orderId, !card.content.state.finished else { return nil }
            return card.content.state.slots.first { $0.start == start && $0.end == end }
        }
        guard let card = Card.activities.first(where: { offered($0) != nil }), let slot = offered(card) else {
            log.error("a delivery time was tapped on a card that no longer offers it")
            return
        }
        struct Window: Encodable { let start: Date; let end: Date }
        let from = Date(timeIntervalSince1970: TimeInterval(start))
        do {
            #if DEBUG
            // A made-up trip on the demo customer's real order: never book it.
            if UITestTrip.isOn { throw CancellationError() }
            #endif
            guard let token = await OrderLivePush.accessToken() else { throw CancellationError() }
            _ = try await DispatchAPI(accessToken: token).post(
                "/v1/me/orders/\(orderId.uuidString.lowercased())/dispatch-return",
                body: Window(start: from, end: Date(timeIntervalSince1970: TimeInterval(end))),
                as: DispatchAPI.Ack.self)
        } catch {
            log.error("delivery not booked from the card: \(error.localizedDescription, privacy: .public)")
            // Not an order of theirs any more: no time will ever book, so the
            // card goes rather than asking them to try another.
            if (error as? DispatchAPI.Failure)?.isNotFound == true {
                await card.end(nil, dismissalPolicy: .immediate)
                return
            }
            var state = card.content.state
            state.title = "That time didn't book"
            state.detail = "Try another, or tap to open Crease"
            await card.update(LiveOrderPolicy.content(state))
            return
        }
        // A window already open sends a driver now; the trip takes over the
        // card. A later one is the last thing this card has to say.
        if from.timeIntervalSinceNow <= 3600 {
            await card.update(LiveOrderPolicy.content(.init(
                leg: .delivery, title: "Collecting your clothes",
                detail: "Your driver is headed to \(card.attributes.shopName)", step: 3, finished: false, stage: 0.05)))
        } else {
            await Self.end(card, saying: LiveOrderPolicy.booked(slot, shop: card.attributes.shopName))
        }
        _ = await OrderDirectory.orders(refresh: true)
    }
}

#if DEBUG
/// UI tests only (-uiTestCourierTrip): the newest order in progress, shown as
/// out for delivery (or as -uiTestTripStatus / -uiTestTripLeg say), so the Live Activity and the widget can be tested with
/// the seeded demo customer. Nothing is written anywhere but the surfaces.
enum UITestTrip {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-uiTestCourierTrip") }

    static func puttingNewestOnTheRoad(_ orders: [Order]) -> [Order] {
        guard let target = orders.filter({ $0.status.isActive && $0.status != .draft })
            .max(by: { $0.createdAt < $1.createdAt }) else { return orders }
        // One card at a time: another order that is really ready would stack its
        // own on top of the one under test.
        return orders.filter { $0.id == target.id || $0.status != .ready }
            .map { $0.id == target.id ? (onTheRoad($0) ?? $0) : $0 }
    }

    private static func onTheRoad(_ order: Order) -> Order? {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        guard let data = try? encoder.encode(order),
              var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let defaults = UserDefaults.standard   // launch arguments land here
        let status = defaults.string(forKey: "uiTestTripStatus") ?? OrderStatus.inTransitToCustomer.rawValue
        json["status"] = status
        json["service_tier"] = "round_trip"
        json["ready_at"] = try? JSONSerialization.jsonObject(with: encoder.encode(Date()), options: .fragmentsAllowed)
        for key in ["pickup_window_start", "return_window_start"] { json[key] = nil }
        if let leg = defaults.string(forKey: "uiTestTripLeg") {
            json["delivery_legs"] = [["id": UUID().uuidString, "status": leg, "provider": "mock",
                                      "leg": status.contains("pickup") || status.contains("cleaner") ? "pickup" : "return"]]
        }
        guard let edited = try? JSONSerialization.data(withJSONObject: json) else { return nil }
        return try? decoder.decode(Order.self, from: edited)
    }
}
#endif

import ActivityKit
import Foundation

/// The App Group the app and its widget extension share. Registered with Apple
/// for team CG89RY4W6R alongside com.divinedavis.crease and
/// com.divinedavis.crease.widgets.
enum CreaseGroup {
    static let id = "group.com.divinedavis.crease"
}

/// What the Home Screen widget shows: the customer's current order, reduced
/// to the words already on the order card.
///
/// Written by the app into the App Group, read by the widget. Deliberately
/// thin, because anything in the shared container can be read by the widget
/// process and sits in a file outside the app's own sandbox: no address, no
/// door notes, no courier name or phone, no PIN, no price, no customer id.
/// Removed on sign-out, account deletion and when the app lock is turned on.
struct OrderGlance: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// An order in progress, described below.
        case order
        /// Signed in, nothing in progress.
        case none
        /// The app lock is on: order details stay inside the app.
        case locked
    }

    var kind: Kind
    var orderId: UUID?
    var shortCode: String?
    /// "Out for delivery", as the order card words it.
    var title: String
    var detail: String
    var shopName: String?
    /// 0...4 on the journey track (4 = delivered); nil off the track.
    var step: Int?
    var stepLabels: [String]
    /// The customer owes a choice: approve a recount, or pick a delivery time.
    var needsAction: Bool
    /// Other orders in progress besides this one.
    var othersInProgress: Int
    var updatedAt: Date

    static func nothingInProgress(at date: Date = Date()) -> OrderGlance {
        OrderGlance(kind: .none, orderId: nil, shortCode: nil, title: "No orders in progress",
                    detail: "Book a pickup and we'll collect from your door.", shopName: nil, step: nil,
                    stepLabels: [], needsAction: false, othersInProgress: 0, updatedAt: date)
    }

    static func locked(at date: Date = Date()) -> OrderGlance {
        OrderGlance(kind: .locked, orderId: nil, shortCode: nil, title: "Crease is locked",
                    detail: "Open Crease to see your order.", shopName: nil, step: nil,
                    stepLabels: [], needsAction: false, othersInProgress: 0, updatedAt: date)
    }

    /// Where a tap on the widget goes.
    var link: OrderLink {
        switch kind {
        case .order: orderId.map(OrderLink.order) ?? .current
        case .none: .book
        case .locked: .current
        }
    }
}

/// The glance on disk in the App Group container.
enum OrderGlanceStore {
    static let widgetKind = "CurrentOrderWidget"

    private static var file: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: CreaseGroup.id)?
            .appendingPathComponent("current-order.json")
    }

    /// Nil when nobody is signed in on this phone (or the app has not run).
    static func read() -> OrderGlance? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(OrderGlance.self, from: data)
    }

    /// Returns whether what is on disk changed, so the caller reloads the
    /// widget only when there is something new to draw.
    @discardableResult
    static func write(_ glance: OrderGlance) -> Bool {
        guard let file else { return false }
        if let old = read(), old.sameContent(as: glance) { return false }
        guard let data = try? JSONEncoder().encode(glance) else { return false }
        // Readable by the widget after the phone's first unlock, encrypted at
        // rest, like the app's own order cache.
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return true
    }

    static func clear() {
        guard let file else { return }
        try? FileManager.default.removeItem(at: file)
    }
}

extension OrderGlance {
    /// Equal apart from when it was written.
    func sameContent(as other: OrderGlance) -> Bool {
        var a = self, b = other
        a.updatedAt = .distantPast
        b.updatedAt = .distantPast
        return a == b
    }
}

/// A delivery window offered on the "clothes ready" card. Whole epoch seconds,
/// not Date: the server writes this too, and a push payload's Date is seconds
/// since 2001.
struct DeliverySlot: Codable, Hashable, Sendable {
    var start: Int
    var end: Int
    /// "Tonight", "Tomorrow", "Wednesday".
    var day: String
    /// "5–8 PM".
    var hours: String
    /// "morning", "afternoon" or "evening": which sky the button wears.
    var sky: String
}

/// The Live Activity for an order: a courier trip, or clothes waiting for a
/// delivery time. On the Lock Screen and in the Dynamic Island.
///
/// Moved by the app while it is open (OrderLiveActivities) and by the
/// dispatcher over APNs while it is not (services/dispatch/src/liveActivity.ts,
/// whose CardState is this ContentState field for field: change both).
///
/// Same privacy line as OrderGlance: no address, courier name, phone or PIN —
/// a Lock Screen is readable by whoever holds the phone.
struct OrderActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Which part of the journey this is.
        enum Leg: String, Codable, Hashable {
            case pickup, ready, delivery
        }

        var leg: Leg
        var title: String
        var detail: String
        /// 0...4 on the journey track.
        var step: Int
        /// The last word on this part (at the shop, booked, delivered); the
        /// card is leaving.
        var finished: Bool
        /// 0...1 along the courier's trip; half way is the handover.
        var stage: Double = 0
        /// Delivery times to choose from, or the one booked.
        var slots: [DeliverySlot] = []
        var booked: Bool = false
    }

    var orderId: UUID
    var shortCode: String
    var shopName: String
    var stepLabels: [String]
}

import Foundation
import Testing
@testable import Crease

/// The logic behind the widget, the Live Activity, the crease:// links, Siri
/// and Spotlight: which order each of them means, what they may say, and that
/// an order that is not the customer's never resolves.
@Suite struct OrderSurfacesTests {
    static let shop = Cleaner(id: UUID(), name: "Fulton Cleaners", phone: "+15555550201", line1: nil,
                              city: "Brooklyn", state: "NY", turnaroundHours: 48, lat: nil, lng: nil)

    static func order(_ status: OrderStatus, code: String = "A7C219", age: TimeInterval = 0,
                      readyAt: Date? = nil, tier: String = "round_trip", total: Int? = nil,
                      pickupAt: Date = Date(), returnAt: Date? = nil, leg: String? = nil) -> Order {
        let pickup = [OrderStatus.pickupDispatched, .inTransitToCleaner].contains(status)
        let legs = leg.map { [DeliveryLeg(id: UUID(), leg: pickup ? "pickup" : "return", status: $0, provider: "mock",
                                          courierName: "Sam Rider", courierPhone: nil, courierVehicle: nil, trackingUrl: nil,
                                          dropoffPincode: "4411", pickedUpAt: nil, completedAt: nil)] }
        return Order(
            id: UUID(), shortCode: code, status: status, serviceTier: tier,
            estimateSubtotalCents: 2000, subtotalCents: total, totalCents: total,
            deliveryFeeCents: 2995, serviceFeeCents: 0,
            pickupWindowStart: pickupAt, pickupWindowEnd: Date(),
            returnWindowStart: returnAt, returnWindowEnd: nil, estimatedReadyAt: nil, readyAt: readyAt,
            customerNotes: "Buzz 4B", cleanerNotes: nil, customerItemCount: nil, cleanerItemCount: nil,
            createdAt: Date().addingTimeInterval(-age), cleaner: shop, address: nil,
            orderItems: nil, deliveryLegs: legs
        )
    }

    // MARK: Links

    @Test func linksRoundTrip() {
        let id = UUID()
        for link in [OrderLink.order(id), .current, .book] {
            #expect(OrderLink(url: link.url) == link)
        }
    }

    @Test func linksRefuseAnythingElse() {
        let refused = [
            "https://creasenyc.com/order/\(UUID())", "crease://order/not-a-uuid", "crease://order",
            "crease://auth-callback", "crease://order/\(UUID())/cancel", "crease://book/now",
            "crease://order/" + String(repeating: "a", count: 200),
        ]
        for raw in refused {
            #expect(OrderLink(url: URL(string: raw)!) == nil, "\(raw)")
        }
    }

    // MARK: The current order

    @Test func anOrderWaitingOnTheCustomerComesFirst() {
        let enRoute = Self.order(.inTransitToCustomer, code: "ROUTE1")
        let approval = Self.order(.awaitingApproval, code: "APPR01", age: 3600)
        #expect(OrderGlance.currentOrder(in: [enRoute, approval])?.shortCode == "APPR01")
    }

    @Test func thenACourierOnTheRoadThenTheNewest() {
        let cleaning = Self.order(.cleaning, code: "CLEAN1")
        let enRoute = Self.order(.pickupDispatched, code: "ROUTE1", age: 3600)
        #expect(OrderGlance.currentOrder(in: [cleaning, enRoute])?.shortCode == "ROUTE1")
        let older = Self.order(.cleaning, code: "OLDER1", age: 7200)
        #expect(OrderGlance.currentOrder(in: [older, cleaning])?.shortCode == "CLEAN1")
    }

    @Test func draftsAndFinishedOrdersAreNeverCurrent() {
        let orders = [Self.order(.draft), Self.order(.delivered), Self.order(.cancelled)]
        #expect(OrderGlance.currentOrder(in: orders) == nil)
        #expect(OrderGlance.make(from: orders).kind == .none)
    }

    @Test func theGlanceCarriesNoAddressPriceOrCourier() throws {
        let order = Self.order(.inTransitToCustomer, total: 4250)
        let glance = OrderGlance.make(from: [order, Self.order(.cleaning, code: "OTHER1")],
                                      now: Date(timeIntervalSinceReferenceDate: 0))
        #expect(glance.kind == .order)
        #expect(glance.shortCode == "A7C219")
        #expect(glance.title == "Out for delivery")
        #expect(glance.step == 3)
        #expect(glance.othersInProgress == 1)
        #expect(glance.link == .order(order.id))
        let json = String(decoding: try JSONEncoder().encode(glance), as: UTF8.self)
        for secret in ["Buzz 4B", "42.50", "5555550201", "Brooklyn"] {
            #expect(!json.contains(secret), "the shared file must not hold \(secret)")
        }
    }

    @Test func aLockedOrEmptyGlanceLinksSomewhereSafe() {
        #expect(OrderGlance.locked().link == .current)
        #expect(OrderGlance.nothingInProgress().link == .book)
        #expect(OrderGlance.locked().shortCode == nil)
    }

    @Test func rewritingTheSameGlanceIsNotAChange() {
        let a = OrderGlance.make(from: [Self.order(.cleaning)], now: Date())
        var b = a
        b.updatedAt = Date().addingTimeInterval(60)
        #expect(a.sameContent(as: b))
        b.title = "Ready for delivery"
        #expect(!a.sameContent(as: b))
    }

    // MARK: Live Activity

    @Test func aCardOnlyWhenSomethingIsHappening() {
        #expect(LiveOrderPolicy.state(for: Self.order(.pickupDispatched))?.leg == .pickup)
        #expect(LiveOrderPolicy.state(for: Self.order(.inTransitToCleaner))?.leg == .pickup)
        #expect(LiveOrderPolicy.state(for: Self.order(.returnDispatched))?.leg == .delivery)
        #expect(LiveOrderPolicy.state(for: Self.order(.inTransitToCustomer))?.step == 3)
        for status: OrderStatus in [.draft, .scheduled, .atCleaner, .awaitingApproval, .cleaning,
                                    .delivered, .cancelled, .failed] {
            #expect(LiveOrderPolicy.state(for: Self.order(status)) == nil, "\(status)")
        }
    }

    @Test func aTripEndsWithOneLastWordOrNone() {
        let atShop = LiveOrderPolicy.card(for: Self.order(.atCleaner))
        #expect(atShop?.finished == true)
        #expect(atShop?.title == "At Fulton Cleaners")
        #expect(LiveOrderPolicy.card(for: Self.order(.delivered))?.step == 4)
        #expect(LiveOrderPolicy.card(for: Self.order(.cancelled)) == nil)
        #expect(LiveOrderPolicy.card(for: Self.order(.failed)) == nil)
    }

    @Test func theCourierMovesTheCardForward() {
        let trip: [(OrderStatus, String)] = [(.pickupDispatched, "dispatching"), (.pickupDispatched, "courier_assigned"),
                                             (.pickupDispatched, "at_pickup"), (.inTransitToCleaner, "picked_up"),
                                             (.inTransitToCleaner, "at_dropoff")]
        let cards = trip.compactMap { LiveOrderPolicy.state(for: Self.order($0.0, leg: $0.1)) }
        #expect(cards.count == trip.count)
        #expect(cards.map(\.stage) == cards.map(\.stage).sorted())
        #expect(cards[0].title == "Finding your driver")
        #expect(cards[2].title == "Your driver is here")
        #expect(LiveOrderPolicy.state(for: Self.order(.inTransitToCustomer, leg: "at_dropoff"))?.title == "Your driver is outside")
    }

    @Test func aTripBookedAheadWaitsForItsDriver() {
        let tomorrow = Date().addingTimeInterval(86400)
        #expect(LiveOrderPolicy.card(for: Self.order(.pickupDispatched, pickupAt: tomorrow, leg: "dispatching")) == nil)
        #expect(LiveOrderPolicy.card(for: Self.order(.pickupDispatched, pickupAt: tomorrow, leg: "en_route_to_pickup")) != nil)
        let booked = LiveOrderPolicy.card(for: Self.order(.returnDispatched, returnAt: tomorrow, leg: "dispatching"))
        #expect(booked?.booked == true && booked?.finished == true)
        #expect(booked?.slots.first?.day == "Tomorrow")
    }

    @Test func readyClothesOfferThreeTimesForEightHours() {
        let now = Date(timeIntervalSince1970: 1_798_470_000)   // Mon Dec 28 2026, 10 AM in New York
        let ready = Self.order(.ready, readyAt: now.addingTimeInterval(-60))
        #expect(LiveOrderPolicy.state(for: ready, now: now)?.slots.map(\.day) == ["This morning", "This afternoon", "Tonight"])
        #expect(LiveOrderPolicy.state(for: Self.order(.ready, readyAt: now, tier: "pickup_only"), now: now) == nil)
        #expect(LiveOrderPolicy.state(for: ready, now: now.addingTimeInterval(9 * 3600)) == nil)
        // 7:30 PM: tonight has under an hour left.
        let evening = DeliverySlots.next(from: now.addingTimeInterval(9.5 * 3600))
        #expect(evening.map(\.day) == ["Tomorrow", "Tomorrow", "Tomorrow"])
        #expect(evening.first?.start == 1_798_552_800)   // Tuesday 9 AM
    }

    /// What services/dispatch/src/liveActivity.ts sends must decode here, or
    /// the card silently stops moving.
    @Test func theServersPayloadDecodes() throws {
        let json = #"{"finished":false,"slots":[{"start":1798552800,"end":1798563600,"day":"Tomorrow","hours":"9 AM–12 PM","sky":"morning"}],"booked":false,"leg":"ready","title":"Your clothes are ready","detail":"Pick a delivery time","step":3,"stage":0}"#
        let state = try JSONDecoder().decode(OrderActivityAttributes.ContentState.self, from: Data(json.utf8))
        #expect(state.leg == .ready && state.slots.first?.sky == "morning")
        let who = #"{"orderId":"11111111-1111-1111-1111-111111111111","shortCode":"A7C219","shopName":"Fulton Cleaners","stepLabels":["Pickup"]}"#
        #expect(try JSONDecoder().decode(OrderActivityAttributes.self, from: Data(who.utf8)).shortCode == "A7C219")
    }

    @Test func theCardNamesNoCourierAddressOrPin() throws {
        let state = LiveOrderPolicy.state(for: Self.order(.inTransitToCustomer, leg: "at_dropoff"))
        let json = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
        for secret in ["Sam Rider", "4411", "Buzz 4B", "Brooklyn"] { #expect(!json.contains(secret)) }
    }

    @Test func theCardStateHoldsNothingThatDrifts() {
        // Identical input, identical state: nothing in it ticks on its own.
        let order = Self.order(.inTransitToCustomer)
        #expect(LiveOrderPolicy.state(for: order) == LiveOrderPolicy.state(for: order))
    }

    // MARK: Siri

    @Test func statusAnswersNameTheCurrentOrder() {
        let orders = [Self.order(.cleaning, code: "B4E80D"), Self.order(.scheduled, code: "A7C219", age: 60)]
        let said = CheckOrderStatusIntent.answer(for: nil, in: orders)
        #expect(said == "Order B4E80D: Being cleaned. The shop will tell you when it's done. You have 1 other order in progress.")
        #expect(CheckOrderStatusIntent.answer(for: nil, in: []) == "You have no Crease orders in progress.")
    }

    @Test func aStatusQuestionAboutSomeoneElsesOrderFindsNothing() {
        let mine = Self.order(.cleaning)
        #expect(CheckOrderStatusIntent.answer(for: UUID(), in: [mine]) == "I couldn't find that order.")
        #expect(CheckOrderStatusIntent.answer(for: mine.id, in: [mine]).hasPrefix("Order A7C219"))
    }

    @Test func onlyOwnIdsResolve() {
        let mine = [Self.order(.cleaning), Self.order(.delivered)]
        #expect(OrderDirectory.owned([UUID(), mine[1].id], in: mine).map(\.id) == [mine[1].id])
        #expect(OrderDirectory.owned([UUID()], in: mine).isEmpty)
    }

    @Test func spokenStatusNeverSaysMoney() {
        let order = Self.order(.delivered, total: 4250)
        #expect(!order.spokenStatus.contains("$"))
    }

    // MARK: Search / Spotlight

    @Test func ordersAreFoundByCodeShopOrStatus() {
        let orders = [Self.order(.cleaning, code: "B4E80D"), Self.order(.delivered, code: "C1F53A", age: 60)]
        #expect(OrderSearch.matching("b4e", in: orders).map(\.shortCode) == ["B4E80D"])
        #expect(OrderSearch.matching("fulton", in: orders).count == 2)
        #expect(OrderSearch.matching("delivered", in: orders).map(\.shortCode) == ["C1F53A"])
        #expect(OrderSearch.matching("  ", in: orders).isEmpty)
        #expect(OrderSearch.matching(String(repeating: "x", count: 500), in: orders).isEmpty)
    }

    @Test func suggestionsPutOrdersInProgressFirstAndSkipDrafts() {
        let past = Self.order(.delivered, code: "PAST01")
        let draft = Self.order(.draft, code: "DRAFT1")
        let live = Self.order(.cleaning, code: "LIVE01", age: 9999)
        #expect(OrderSearch.suggested([past, draft, live]).map(\.shortCode) == ["LIVE01", "PAST01"])
    }

    @Test func aDeliveredOrderIsIndexedAsAReceipt() {
        let receipt = OrderEntity(Self.order(.delivered, total: 4250))
        #expect(receipt.receiptTotal != nil)
        #expect(OrderEntity(Self.order(.cleaning, total: 4250)).receiptTotal == nil)
        if #available(iOS 18.0, *) {
            let set = receipt.attributeSet
            #expect(set.title == "Crease order A7C219")
            #expect(set.contentDescription?.hasPrefix("Receipt · ") == true)
            #expect(set.keywords?.contains("receipt") == true)
            #expect(set.contentDescription?.contains("Buzz") == false)
        }
    }
}

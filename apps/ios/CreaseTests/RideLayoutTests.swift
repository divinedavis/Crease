import CoreLocation
import XCTest
@testable import Crease

/// The pieces of the ride-hailing redesign (2026-10-08) that are logic rather
/// than layout: Rebook.
final class RideLayoutTests: XCTestCase {
    private let cleaner = Cleaner(id: UUID(), name: "Fulton Cleaners", phone: nil, line1: nil,
                                  city: "Brooklyn", state: "NY", turnaroundHours: 48, lat: nil, lng: nil)

    private func order(address: Address?, items: [OrderItem]?) -> Order {
        Order(
            id: UUID(), shortCode: "CR", status: .delivered, serviceTier: "round_trip",
            estimateSubtotalCents: 2000, subtotalCents: nil, totalCents: nil,
            deliveryFeeCents: 2995, serviceFeeCents: 0,
            pickupWindowStart: Date(), pickupWindowEnd: Date(),
            returnWindowStart: nil, returnWindowEnd: nil, estimatedReadyAt: nil, readyAt: nil,
            customerNotes: nil, cleanerNotes: nil, customerItemCount: nil, cleanerItemCount: nil,
            createdAt: Date(), cleaner: cleaner, address: address,
            orderItems: items, deliveryLegs: nil
        )
    }

    func testRebookCarriesTheShopAndTheBag() throws {
        let address = try XCTUnwrap(RideLayoutTests.address())
        let items = [
            OrderItem(id: UUID(), label: "Shirt", quantity: 3, unitPriceCents: 349),
            OrderItem(id: UUID(), label: "Shirt", quantity: 1, unitPriceCents: 349),
            OrderItem(id: UUID(), label: "Suit", quantity: 1, unitPriceCents: 1599),
        ]
        let usual = try XCTUnwrap(UsualOrder.rebook(order(address: address, items: items)))
        XCTAssertEqual(usual.cleanerId, cleaner.id)
        XCTAssertEqual(usual.address.id, address.id)
        XCTAssertEqual(usual.lines["Shirt"], 4, "repeated lines are summed")
        XCTAssertEqual(usual.lines["Suit"], 1)
    }

    func testRebookNeedsSomethingToRepeat() throws {
        let address = try XCTUnwrap(RideLayoutTests.address())
        XCTAssertNil(UsualOrder.rebook(order(address: address, items: [])))
        XCTAssertNil(UsualOrder.rebook(order(address: address, items: nil)))
        XCTAssertNil(UsualOrder.rebook(order(address: nil, items: [OrderItem(id: UUID(), label: "Shirt", quantity: 1, unitPriceCents: 349)])))
    }

    /// Decoded the way the store gets it, so the test does not depend on the
    /// shape of Address's memberwise initialiser.
    private static func address() -> Address? {
        let json = """
        {"id":"\(UUID().uuidString)","user_id":"\(UUID().uuidString)","label":"Home","line1":"251 DeKalb Ave",
         "city":"Brooklyn","state":"NY","postal_code":"11205","lat":40.6890,"lng":-73.9650}
        """
        return try? JSONDecoder().decode(Address.self, from: Data(json.utf8))
    }
}

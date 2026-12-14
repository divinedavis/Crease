import CoreLocation
import Testing
@testable import Crease

/// Checkout's "Now" card and the booking map's driver tag (owner, 2026-12-14:
/// "show average wait times for that area for instant pickup").
struct PickupWaitTests {
    let door = PinPoint(CLLocationCoordinate2D(latitude: 40.6896, longitude: -73.9707))
    let elsewhere = PinPoint(CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060))

    @Test func theAreaWaitWinsOnceKnownForThisDoor() {
        let area = OrderStore.AreaWait(point: door, minutes: 15)
        #expect(OrderStore.waitMinutes(area: area, at: door, tierEstimate: 30) == 15)
    }

    @Test func tooFewTripsNearbyKeepsTheTierEstimate() {
        let area = OrderStore.AreaWait(point: door, minutes: nil)
        #expect(OrderStore.waitMinutes(area: area, at: door, tierEstimate: 30) == 30)
        #expect(OrderStore.waitMinutes(area: nil, at: door, tierEstimate: 20) == 20)
    }

    @Test func anotherDoorsWaitIsNotThisOnes() {
        let area = OrderStore.AreaWait(point: elsewhere, minutes: 10)
        #expect(OrderStore.waitMinutes(area: area, at: door, tierEstimate: 30) == 30)
    }

    @Test func aTierWithNoDriverToTheDoorHasNoWait() {
        let area = OrderStore.AreaWait(point: door, minutes: 15)
        #expect(OrderStore.waitMinutes(area: area, at: door, tierEstimate: nil) == nil)
    }
}

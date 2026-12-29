import CoreLocation
import Foundation
import MapKit
import Testing
@testable import Crease

/// Meeting the driver across the street (owner, 2026-12-28): offered only when
/// it saves real time, and never allowed to become the home address.
struct MeetingSpotTests {
    private let door = CLLocationCoordinate2D(latitude: 40.68140, longitude: -73.96663)
    private let shop = CLLocationCoordinate2D(latitude: 40.68359, longitude: -73.96671)

    /// A street running east past the door, 10 m north of it.
    private var street: [CLLocationCoordinate2D] {
        [.init(latitude: door.latitude + 0.00009, longitude: door.longitude),
         .init(latitude: door.latitude + 0.00009, longitude: door.longitude + 0.001), shop]
    }

    private func find(doorSeconds: Double, acrossSeconds: Double, walk: Double = 55, toShop: Bool = true,
                      address: (String, String)? = ("546 Clinton Ave", "11238")) async -> MeetingTip? {
        let door = door, street = street
        return await MeetingSpotFinder.find(door: door, shop: shop, toShop: toShop, directions: { from, to, walking in
            if walking { return .init(seconds: walk, path: [from, to]) }
            let end = toShop ? from : to
            let atDoor = MKMapPoint(end).distance(to: MKMapPoint(door)) < 1
            // Only the far (north) side is quicker.
            let quick = !atDoor && end.latitude > door.latitude
            return .init(seconds: quick ? acrossSeconds : doorSeconds, path: toShop ? street : street.reversed())
        }, street: { _ in address })
    }

    @Test func crossingIsOfferedWhenItSavesMinutes() async throws {
        let tip = try #require(await find(doorSeconds: 352, acrossSeconds: 161))
        #expect(tip.doorMinutes == 6 && tip.spotMinutes == 3 && tip.savedMinutes == 3 && tip.walkMinutes == 1)
        #expect(tip.spot.line1 == "546 Clinton Ave")
        #expect(tip.spot.lat > door.latitude, "across the street, not behind the building")
        let away = MKMapPoint(tip.spot.coordinate).distance(to: MKMapPoint(door))
        #expect(away > 25 && away < MeetingSpotFinder.maxMeters)
    }

    @Test func theDriveHomeIsComparedTheSameWay() async throws {
        let tip = try #require(await find(doorSeconds: 300, acrossSeconds: 120, toShop: false))
        #expect(tip.savedMinutes == 3)
    }

    @Test func nothingIsOfferedWhenTheDoorIsAsGood() async {
        #expect(await find(doorSeconds: 352, acrossSeconds: 300) == nil, "under two minutes saved")
        #expect(await find(doorSeconds: 140, acrossSeconds: 20) == nil, "a drive that short is left alone")
        #expect(await find(doorSeconds: 352, acrossSeconds: 161, walk: 400) == nil, "too far to walk")
        #expect(await find(doorSeconds: 300, acrossSeconds: 170, walk: 149) == nil, "the walk costs more than it saves")
        #expect(await find(doorSeconds: 352, acrossSeconds: 161, address: nil) == nil, "no house number to send a driver to")
    }

    @Test func aDrivewayDoesNotDecideWhichWayTheStreetRuns() {
        var path = street
        path.insert(.init(latitude: door.latitude, longitude: door.longitude), at: 0)   // 10 m stub due north
        let points = MeetingSpotFinder.candidates(door: door, path: path)
        #expect(points.count == 2)
        #expect(points[0].latitude > door.latitude && abs(points[0].longitude - door.longitude) < 0.00005)
        #expect(MeetingSpotFinder.candidates(door: door, path: []).isEmpty)
    }

    @Test func theDriverIsSentToTheSpotAndTheAddressStaysTheDoor() {
        var address = ResolvedAddress(line1: "854 Atlantic Ave", city: "Brooklyn", state: "NY", postalCode: "11238", coordinate: door)
        #expect(address.meetingPoint.latitude == door.latitude)
        address.spot = MeetingSpot(lat: 40.6817, lng: -73.9665, line1: "546 Clinton Ave", postalCode: "11238")
        #expect(address.meetingPoint.latitude == 40.6817)
        #expect(address.coordinate.latitude == door.latitude && address.line1 == "854 Atlantic Ave")
    }

    /// Leaving the key out would keep a spot they changed their mind about.
    @Test func choosingTheDoorIsSentAsAnExplicitNull() throws {
        let body = String(decoding: try JSONEncoder().encode(PickupSpotBody(pickupSpot: nil)), as: UTF8.self)
        #expect(body == #"{"pickupSpot":null}"#)
        let spot = MeetingSpot(lat: 1, lng: 2, line1: "1 A St", postalCode: "11238")
        let json = String(decoding: try JSONEncoder().encode(PickupSpotBody(pickupSpot: spot)), as: UTF8.self)
        #expect(json.contains(#""postal_code":"11238""#), "the server's spelling")
    }
}

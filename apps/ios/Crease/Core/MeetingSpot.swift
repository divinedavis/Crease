import CoreLocation
import Foundation
import MapKit

/// Where to meet the driver on one trip, when it is not the customer's door.
///
/// The JSON is the server's (services/dispatch/src/meetingSpot.ts), which
/// checks the point is a short walk from the address before using it.
struct MeetingSpot: Codable, Hashable {
    let lat: Double
    let lng: Double
    let line1: String
    let postalCode: String

    enum CodingKeys: String, CodingKey {
        case lat, lng, line1
        case postalCode = "postal_code"
    }

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    /// The live cards' line; the server says the same (liveActivity.ts).
    var meetText: String { "Meet at \(line1)" }
}

/// The payment request's body. An explicit null means "my door": leaving the
/// key out would keep a spot the customer has since changed their mind about.
struct PickupSpotBody: Encodable {
    let pickupSpot: MeetingSpot?
    enum CodingKeys: String, CodingKey { case pickupSpot }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(pickupSpot, forKey: .pickupSpot)
    }
}

/// "Cross the street, save 3 minutes": the two routes side by side.
struct MeetingTip: Equatable {
    /// The door this was worked out for.
    let door: CLLocationCoordinate2D
    let spot: MeetingSpot
    let doorSeconds: Double
    let spotSeconds: Double
    let walkSeconds: Double
    let doorRoute: [CLLocationCoordinate2D]
    let spotRoute: [CLLocationCoordinate2D]
    let walk: [CLLocationCoordinate2D]

    var doorMinutes: Int { Self.minutes(doorSeconds) }
    var spotMinutes: Int { Self.minutes(spotSeconds) }
    var walkMinutes: Int { Self.minutes(walkSeconds) }
    /// The difference between the two numbers on screen, so they always add up.
    var savedMinutes: Int { doorMinutes - spotMinutes }

    static func minutes(_ seconds: Double) -> Int { max(1, Int((seconds / 60).rounded())) }

    /// Worth asking somebody to walk for: two minutes or more off the drive,
    /// a walk of a couple of minutes at most, and a drive that shrinks by more
    /// than the walk costs. Anything less and the door is the better answer.
    var isWorthIt: Bool {
        savedMinutes >= 2 && doorSeconds - spotSeconds >= 90
            && walkSeconds <= 150 && doorSeconds - spotSeconds > walkSeconds
    }

    static func == (a: MeetingTip, b: MeetingTip) -> Bool {
        a.spot == b.spot && a.doorSeconds == b.doorSeconds && a.spotSeconds == b.spotSeconds
            && a.door.latitude == b.door.latitude && a.door.longitude == b.door.longitude
    }
}

/// Looks across the street for a quicker place to meet the driver (owner,
/// 2026-12-28, after "Ride apps should tell you when to cross the road").
///
/// The drive compared is door to shop (or shop to door): no driver exists yet
/// when this is asked, so that is the only trip anybody can time. Apple's
/// routes know divided avenues and one-way streets, which is what makes one
/// side minutes slower than the other.
enum MeetingSpotFinder {
    struct Trip {
        let seconds: Double
        let path: [CLLocationCoordinate2D]
    }
    typealias Directions = (_ from: CLLocationCoordinate2D, _ to: CLLocationCoordinate2D, _ walking: Bool) async -> Trip?
    /// The street address at a point, or nil when it has no house number: a
    /// driver cannot be sent to a stretch of road.
    typealias Street = (_ at: CLLocationCoordinate2D) async -> (line1: String, postalCode: String)?

    /// The server refuses past 150 m; well inside it.
    static let maxMeters: Double = 120

    static func find(
        door: CLLocationCoordinate2D,
        shop: CLLocationCoordinate2D,
        toShop: Bool,
        directions: Directions = appleDirections,
        street: Street = appleStreet
    ) async -> MeetingTip? {
        func drive(_ point: CLLocationCoordinate2D) async -> Trip? {
            toShop ? await directions(point, shop, false) : await directions(shop, point, false)
        }
        #if DEBUG
        MeetingTipTestData.start()
        #endif
        guard let fromDoor = await drive(door), !Task.isCancelled else { return nil }
        // Two minutes cannot come off a drive that short.
        guard fromDoor.seconds >= 150 else { return nil }

        var best: (point: CLLocationCoordinate2D, trip: Trip)?
        for point in candidates(door: door, path: toShop ? fromDoor.path : fromDoor.path.reversed()) {
            guard let trip = await drive(point), !Task.isCancelled else { continue }
            if trip.seconds < (best?.trip.seconds ?? fromDoor.seconds) { best = (point, trip) }
        }
        guard let best, fromDoor.seconds - best.trip.seconds >= 90,
              let walk = await directions(door, best.point, true),
              !Task.isCancelled,
              let address = await street(best.point), !Task.isCancelled
        else { return nil }

        let tip = MeetingTip(
            door: door,
            spot: MeetingSpot(lat: best.point.latitude, lng: best.point.longitude,
                              line1: address.line1, postalCode: address.postalCode),
            doorSeconds: fromDoor.seconds, spotSeconds: best.trip.seconds, walkSeconds: walk.seconds,
            doorRoute: fromDoor.path, spotRoute: best.trip.path,
            // Door to spot, whatever the ends the walking route snapped to.
            walk: [door] + walk.path.dropFirst().dropLast() + [best.point]
        )
        return tip.isWorthIt ? tip : nil
    }

    /// The points worth asking about: straight across the door's street, and
    /// the same distance the other way (a door on a corner, or one whose drive
    /// starts from the street behind). `path` starts at the door.
    static func candidates(door: CLLocationCoordinate2D, path: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        guard path.count > 1 else { return [] }
        let perMeter = MKMapPointsPerMeterAtLatitude(door.latitude)
        let points = path.map(MKMapPoint.init), at = MKMapPoint(door)
        // The first real stretch of street: a route can begin with a few
        // metres of driveway pointing anywhere.
        let first = zip(points, points.dropFirst()).first { $0.0.distance(to: $0.1) >= 25 }
        guard let (a, b) = first else { return [] }
        let length = hypot(b.x - a.x, b.y - a.y)
        let normal = (x: -(b.y - a.y) / length, y: (b.x - a.x) / length)
        // How far the door sits from the middle of that street, and which side.
        let offset = ((at.x - a.x) * normal.x + (at.y - a.y) * normal.y) / perMeter
        let side: Double = offset < 0 ? -1 : 1
        let across = min(abs(offset) + 24, 60)
        return [-side * across, side * 35].map { meters in
            MKMapPoint(x: at.x + normal.x * meters * perMeter, y: at.y + normal.y * meters * perMeter).coordinate
        }
    }

    static let appleDirections: Directions = { from, to, walking in
        #if DEBUG
        if MeetingTipTestData.isOn { return MeetingTipTestData.trip(from: from, to: to, walking: walking) }
        #endif
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to))
        request.transportType = walking ? .walking : .automobile
        guard let route = try? await MKDirections(request: request).calculate().routes.first else { return nil }
        var path = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: route.polyline.pointCount)
        route.polyline.getCoordinates(&path, range: NSRange(location: 0, length: path.count))
        return Trip(seconds: route.expectedTravelTime, path: path)
    }

    static let appleStreet: Street = { point in
        #if DEBUG
        if MeetingTipTestData.isOn { return ("546 Clinton Ave", "11238") }
        #endif
        let found = try? await CLGeocoder()
            .reverseGeocodeLocation(CLLocation(latitude: point.latitude, longitude: point.longitude)).first
        guard let number = found?.subThoroughfare, let name = found?.thoroughfare,
              let zip = found?.postalCode, zip.count >= 5 else { return nil }
        // "854–856": the courier gets the first door.
        let first = number.prefix { $0.isNumber || $0.isLetter }
        return first.isEmpty ? nil : ("\(first) \(name)", String(zip.prefix(5)))
    }
}

#if DEBUG
/// UI tests only (-uiTestMeetingTip): fixed routes, because the real saving
/// depends on the traffic at the moment the test runs. The first drive of
/// a search (the door's) is slow; the ones after it are quick.
enum MeetingTipTestData {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-uiTestMeetingTip") }
    nonisolated(unsafe) private static var askedDoor = false
    static func start() { askedDoor = false }

    static func trip(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, walking: Bool) -> MeetingSpotFinder.Trip {
        if walking { return .init(seconds: 55, path: [from, to]) }
        let isSlow = !askedDoor
        askedDoor = true
        let bend = CLLocationCoordinate2D(latitude: from.latitude, longitude: from.longitude + 0.002)
        let turn = CLLocationCoordinate2D(latitude: to.latitude, longitude: from.longitude + 0.002)
        return isSlow
            ? .init(seconds: 352, path: [from, bend, turn, to])
            : .init(seconds: 161, path: [from, .init(latitude: to.latitude, longitude: from.longitude), to])
    }
}
#endif

import CoreLocation
import Testing
@testable import Crease

/// The booking map's route with its corners rounded (owner, 2026-12-10) and the car that
/// rides along it.
struct RouteSmoothingTests {
    /// An L: 200 east, then 200 south (screen points, y down).
    let elbow = [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 200)]

    @Test func aCornerBecomesACurveThatKeepsBothEnds() {
        let round = RouteSmoothing.rounded(elbow, corner: 60)
        #expect(round.first == elbow.first)
        #expect(round.last == elbow.last)
        #expect(!round.contains(CGPoint(x: 200, y: 0)), "the sharp corner itself is gone")
        #expect(round.count == 2 + RouteSmoothing.curveSteps + 1)
        // The curve starts 60 back along the first street and ends 60 down the second.
        #expect(round[1] == CGPoint(x: 140, y: 0))
        #expect(round[round.count - 2] == CGPoint(x: 200, y: 60))
        // Every point of the curve stays inside the corner it cuts.
        for p in round.dropFirst().dropLast() {
            #expect(p.x >= 140 - 1e-9 && p.x <= 200 + 1e-9 && p.y >= -1e-9 && p.y <= 60 + 1e-9)
        }
    }

    @Test func aShortBlockIsNeverCutPastItsMiddle() {
        // A 40-long jog: two corners, each cut back at most 20 along it, so they do not overlap.
        let jog = [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 40), CGPoint(x: 400, y: 40)]
        let round = RouteSmoothing.rounded(jog, corner: 60)
        let ys = round.filter { $0.x == 200 }.map(\.y)
        #expect(ys.allSatisfy { $0 == 20 }, "both curves meet at the block's midpoint")
        #expect(zip(round, round.dropFirst()).allSatisfy { $0.x <= $1.x + 1e-9 }, "the line never doubles back")
    }

    @Test func jitterAlongAStraightRunIsDropped() {
        let wobble = [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 1), CGPoint(x: 100, y: -1), CGPoint(x: 150, y: 0)]
        #expect(RouteSmoothing.simplified(wobble, tolerance: 4) == [wobble[0], wobble[3]])
        #expect(RouteSmoothing.simplified(elbow, tolerance: 4) == elbow, "a real turn stays")
    }

    @Test func aRealRouteKeepsItsEndsAndGainsCurves() {
        // Two Manhattan blocks: up an avenue, then across a street.
        let route = [
            CLLocationCoordinate2D(latitude: 40.7580, longitude: -73.9855),
            CLLocationCoordinate2D(latitude: 40.7600, longitude: -73.9840),
            CLLocationCoordinate2D(latitude: 40.7590, longitude: -73.9815),
        ]
        let smooth = RouteSmoothing.smoothed(route)
        #expect(abs(smooth[0].latitude - route[0].latitude) < 1e-9 && abs(smooth[0].longitude - route[0].longitude) < 1e-9)
        #expect(abs(smooth.last!.latitude - route[2].latitude) < 1e-9 && abs(smooth.last!.longitude - route[2].longitude) < 1e-9)
        #expect(smooth.count > route.count)
        // A straight fallback (no directions) is left alone.
        #expect(RouteSmoothing.smoothed(Array(route.prefix(2))).count == 2)
    }

    @Test func theCarSitsOnTheLineAndFacesAlongIt() throws {
        let start = try #require(RouteCar.place(along: elbow, at: 0))
        #expect(start.point == elbow[0])
        #expect(abs(start.heading.degrees) < 1e-9, "heading east")
        let end = try #require(RouteCar.place(along: elbow, at: 1))
        #expect(end.point == elbow[2])
        #expect(abs(end.heading.degrees - 90) < 1e-9, "heading down the screen")
        let quarter = try #require(RouteCar.place(along: elbow, at: 0.25))
        #expect(quarter.point == CGPoint(x: 100, y: 0))
        #expect(RouteCar.place(along: [elbow[0]], at: 0.5) == nil)
    }
}

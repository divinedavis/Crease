import Testing
@testable import Crease

/// The booking map's Comet streak (owner's pick, 2026-12-02): a short lit stretch runs
/// door to shop, leaves the line past the shop, rests, and goes again.
struct RouteCometTests {
    @Test func nothingIsLitBeforeTheCameraHasFramedTheTrip() {
        #expect(RouteComet.window(at: -1) == (0, 0))
        #expect(RouteComet.window(at: 0) == (0, 0))
    }

    @Test func theStreakLeavesTheDoorAndIsShort() {
        let early = RouteComet.window(at: 0.4)
        #expect(early.from == 0 && early.to > 0)
        let middle = RouteComet.window(at: RouteComet.crossing / 2)
        #expect(abs((middle.to - middle.from) - RouteComet.length) < 1e-9, "a fixed-length streak mid-route")
        #expect(middle.from > 0 && middle.to < 1)
    }

    @Test func itRunsOffPastTheShopThenRests() {
        let late = RouteComet.window(at: RouteComet.crossing - 0.01)
        #expect(late.to == 1 && late.from > 0.9, "the tail is leaving the line at the shop")
        let resting = RouteComet.window(at: RouteComet.crossing + 0.2)
        #expect(resting.from >= resting.to, "plain line between passes")
    }

    @Test func itLoops() {
        let first = RouteComet.window(at: 0.7)
        let second = RouteComet.window(at: 0.7 + RouteComet.period)
        #expect(abs(first.from - second.from) < 1e-9 && abs(first.to - second.to) < 1e-9)
    }

    @Test func theStreakOnlyMovesForward() {
        var last = -1.0
        for i in 1..<160 {
            let head = RouteComet.window(at: Double(i) * 0.01).to
            #expect(head >= last)
            last = head
        }
    }

    @Test func theCarRidesTheHeadAndFadesAtTheShop() throws {
        #expect(RouteComet.car(at: 0) == nil, "no car before the camera has framed the trip")
        let leaving = try #require(RouteComet.car(at: 0.01))
        #expect(leaving.opacity < 1, "fades in at the door")
        let middle = try #require(RouteComet.car(at: RouteComet.crossing / 2))
        #expect(abs(middle.fraction - RouteComet.window(at: RouteComet.crossing / 2).to) < 1e-9)
        #expect(middle.opacity == 1)
        let arriving = try #require(RouteComet.car(at: RouteComet.crossing - 0.01))
        #expect(arriving.fraction == 1, "stops at the shop")
        #expect(arriving.opacity < 0.2, "and fades there")
        #expect(RouteComet.car(at: RouteComet.crossing + 0.2) == nil, "gone while the line rests")
    }
}

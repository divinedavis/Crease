import Testing
import UIKit
@testable import Crease

/// The Pleat splash: the word, then the drawn mark, which lands on the Home
/// bar's logo (owner, 2026-11-23; word-first since 2026-11-29). The launch screen and the
/// splash must share one colour or the hand-off flashes, and the drawing must
/// finish before the splash is allowed to lift.
struct SplashTests {
    @Test func theLaunchScreenUsesTheSplashColour() throws {
        let launch = try #require(Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any])
        #expect(launch["UIColorName"] as? String == "SplashBackground")
        #expect(UIColor(named: "SplashBackground") != nil)
    }

    @Test func theSplashIsCreamInLightAndNearBlackInDark() throws {
        let colour = try #require(UIColor(named: "SplashBackground"))
        let light = colour.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let dark = colour.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        light.getRed(&r, green: &g, blue: &b, alpha: &a)
        #expect(r > 0.95 && g > 0.9 && b > 0.88)
        dark.getRed(&r, green: &g, blue: &b, alpha: &a)
        #expect(r < 0.15 && g < 0.15 && b < 0.15)
    }

    @Test func thePleatMatchesTheIcon() {
        // The icon's zigzag: three folds, alternating 62 and 38 on its canvas.
        #expect(PleatStroke.points.count == 6)
        #expect(PleatStroke.points.map(\.y) == [62, 38, 62, 38, 62, 38])
        let path = PleatStroke().path(in: CGRect(x: 0, y: 0, width: 150, height: 150))
        #expect(abs(path.boundingRect.minX - 27) < 0.01)
        #expect(abs(path.boundingRect.maxX - 117) < 0.01)
    }

    @Test func theDrawingFinishesBeforeTheSplashCanLift() {
        // The word shows first; the pleat draws from 0.95 s and its press
        // line is out by 1.8 s; the flight may start at 1.95 s.
        #expect(SplashView.introLength >= 1.8)
        #expect(SplashView.introLength <= 2.0)
    }

    @Test func theMarkFliesOntoTheHeaderLogo() throws {
        // The splash mark's 150-pt square mid-screen, and the Home bar's
        // 56-pt logo square where it has settled under the cream.
        let mark = CGRect(x: 126, y: 362, width: 150, height: 150)
        let header = CGRect(x: 173, y: 66, width: 56, height: 56)
        let flight = try #require(SplashView.flight(from: mark, to: header))
        #expect(abs(flight.offset.width - (201 - 201)) < 0.001)
        #expect(abs(flight.offset.height - (94 - 437)) < 0.001)
        #expect(abs(flight.scale - 56.0 / 150.0) < 0.0001)
        // The cream shrinks to a strip just below the pleat's ink, not the
        // empty bottom of its square.
        #expect(abs(flight.stripBottom - (66 + 56 * 0.755 + 14)) < 0.001)
    }

    @Test func theHeaderLogoIsTheSplashMarkScaled() {
        // Same canvas, same proportions: a 150-pt splash mark scaled by
        // 56/150 lands stroke-for-stroke on the bar's.
        #expect(SplashView.markSize == 150)
        #expect(PleatLogo.square == 56)
    }

    @Test func noFlightBeforeEitherMarkIsMeasured() {
        #expect(SplashView.flight(from: .zero, to: CGRect(x: 0, y: 0, width: 56, height: 56)) == nil)
        #expect(SplashView.flight(from: CGRect(x: 0, y: 0, width: 150, height: 150), to: .zero) == nil)
    }
}


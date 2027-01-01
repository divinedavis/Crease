import Foundation
import Testing
import UIKit
@testable import Crease

/// The day's first launch: the courier picks up a bag and rides to a door
/// (owner, 2026-12-31). It costs about five seconds, so when it plays matters
/// as much as how it looks.
struct CourierSplashTests {
    private func defaults() throws -> UserDefaults {
        let name = "courier-splash-\(UUID().uuidString)"
        return try #require(UserDefaults(suiteName: name))
    }

    @Test func itPlaysOnceADay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 8)))
        #expect(CourierSplash.isDue(lastPlayed: nil, now: morning, calendar: calendar))
        #expect(!CourierSplash.isDue(lastPlayed: morning, now: morning.addingTimeInterval(15 * 3600), calendar: calendar))
        // Midnight, not twenty-four hours.
        #expect(CourierSplash.isDue(lastPlayed: morning, now: morning.addingTimeInterval(17 * 3600), calendar: calendar))
    }

    @Test func playingItUsesUpTheDay() throws {
        let store = try defaults()
        #expect(CourierSplash.shouldPlay(defaults: store, arguments: []))
        CourierSplash.markPlayed(defaults: store)
        #expect(!CourierSplash.shouldPlay(defaults: store, arguments: []))
    }

    @Test func uiTestsGetTheShortSplashUnlessTheyAsk() throws {
        let store = try defaults()
        #expect(!CourierSplash.shouldPlay(defaults: store, arguments: ["-uiTestSignedOut"]))
        #expect(CourierSplash.shouldPlay(defaults: store, arguments: ["-uiTestSignedOut", "-uiTestCourierSplash"]))
    }

    @Test func everyPictureShips() {
        for name in ["courier", "bag", "shop", "house"] {
            #expect(UIImage(named: "Splash/\(name)") != nil, "Assets › Splash is missing \(name)")
        }
    }

    @Test func theBagIsOnBoardBeforeTheyRide() {
        #expect(CourierSplash.hopStart + CourierSplash.hopLength < CourierSplash.rideStart)
    }

    @Test func theStreetIsGoneBeforeTheMarkFlies() {
        #expect(CourierSplash.wordOutStart < CourierSplash.drawStart)
        #expect(CourierSplash.streetOutStart + CourierSplash.streetOutLength <= CourierSplash.introLength)
        #expect(CourierSplash.pressStart + 0.3 <= CourierSplash.introLength)
        #expect(CourierSplash.introLength <= 4)
    }

    @Test func theBlockSlidesAlongTheStreet() {
        // Off the slope by even a little and the houses drift over the kerb.
        let travel = Street.travel(Street.ride)
        #expect(abs(travel.height / travel.width - Street.slope) < 0.0001)
        #expect(travel.width < 0)
    }

    @Test func theRoadEndsUnderTheFade() {
        // Seen on the first build: a wedge of road showing beside the word.
        let foot = Street.buildingLine + Street.roadDepth
        #expect(Street.y(foot, at: Street.designWidth) <= Street.sceneHeight)
        #expect(Street.y(foot, at: 0) >= Street.fadeEnd)
    }

    @Test(arguments: [CGSize(width: 375, height: 667), CGSize(width: 390, height: 844),
                      CGSize(width: 402, height: 874), CGSize(width: 440, height: 956)])
    func theMarkAndTheLineUnderTheWordFitEveryIPhone(_ screen: CGSize) {
        let centre = Street.markCentre * Street.scale(for: screen.width)
        #expect(centre + SplashView.markSize / 2 < screen.height)
    }
}

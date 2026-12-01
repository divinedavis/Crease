import Foundation
import Testing
@testable import Crease

/// Home's "Headline" layout (owner, 2026-11-30): the greeting follows the
/// clock, and the speed claim never appears without its qualifier.
struct HomeHeadlineTests {
    private func at(_ hour: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: hour, minute: 30))!
    }

    private var newYork: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    @Test(arguments: [
        (5, "Good morning"), (11, "Good morning"),
        (12, "Good afternoon"), (16, "Good afternoon"),
        (17, "Good evening"), (23, "Good evening"), (0, "Good evening"), (4, "Good evening"),
    ])
    func theGreetingFollowsTheClock(hour: Int, expected: String) {
        #expect(OrdersView.greeting(at: at(hour), calendar: newYork) == expected)
    }

    @Test func theHoursClaimCarriesItsQualifier() {
        #expect(OrdersView.headline.contains("hours"))
        #expect(OrdersView.factsFootnote.hasPrefix("*At select shops"))
        #expect(OrdersView.factsFootnote.contains("Dry cleaning takes about 2 days"))
    }
}

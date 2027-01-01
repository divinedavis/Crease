import Foundation
import Testing
@testable import Crease

/// The booking sheet's sum and words (owner, 2026-12-31: "show the sum and
/// calculations behind the prices. Make it simple").
struct BookingSheetTests {
    private func item(_ label: String, cents: Int, kind: String = "dry_clean", pound: Bool = false, floor: Double = 0) -> ServiceItem {
        ServiceItem(id: UUID(), code: label, label: label, unitPriceCents: cents,
                    serviceType: kind, unit: pound ? "pound" : "piece", minimumUnits: floor)
    }
    private var wash: ServiceItem { item("Wash & fold", cents: 200, kind: "wash_fold", pound: true, floor: 10) }
    private func option(_ id: String) throws -> ServiceOption { try #require(ServiceOption.all.first { $0.id == id }) }

    @Test func theSumIsWrittenOut() {
        let rows = ServicePricing.math([(wash, 10)], trip: "Round trip", tripCents: 2995)
        #expect(rows.map(\.label) == ["10 lb × $2.00", "Round trip"])
        #expect(rows.map(\.cents) == [2000, 2995])
    }

    @Test func aBagUnderTheFloorSaysItIsTheMinimum() {
        let rows = ServicePricing.math([(wash, 6)], trip: "Round trip", tripCents: 2995)
        #expect(rows[0].label == "10 lb minimum × $2.00")
        #expect(rows[0].cents == 2000)
    }

    @Test func piecesAreNamed() {
        let rows = ServicePricing.math([(item("Shirt", cents: 349), 3)], trip: "Pickup only", tripCents: 1695)
        #expect(rows[0].label == "Shirt, 3 × $3.49")
        #expect(rows[0].cents == 1047)
    }

    @Test(arguments: 0...9)
    func theRowsAlwaysAddUpToTheTotal(_ count: Int) {
        let lines = (0..<count).map { (item: item("Item \($0)", cents: 300 + $0 * 37), entered: Double($0 + 1)) }
        let rows = ServicePricing.math(lines, trip: "Round trip", tripCents: 2995)
        #expect(rows.reduce(0) { $0 + $1.cents } == ServicePricing.subtotalCents(lines) + 2995)
        #expect(rows.count <= 5, "a long bag is gathered, so the sum stays short")
    }

    @Test func steppingSkipsTheWeightsThatBillTheSame() {
        #expect(ServicePricing.steppedUp(wash, from: 0) == 10)
        #expect(ServicePricing.steppedUp(wash, from: 10) == 11)
        #expect(ServicePricing.steppedDown(wash, from: 11) == 10)
        #expect(ServicePricing.steppedDown(wash, from: 10) == 0)
        #expect(ServicePricing.steppedUp(wash, from: 200) == 200)
        let shirt = item("Shirt", cents: 349)
        #expect(ServicePricing.steppedUp(shirt, from: 0) == 1)
        #expect(ServicePricing.steppedDown(shirt, from: 1) == 0)
    }

    @Test func onlyOneRowIsEverOpen() {
        #expect(BookingPanel.toggled(nil, .math) == .math)
        #expect(BookingPanel.toggled(.math, .laundry) == .laundry)
        #expect(BookingPanel.toggled(.laundry, .laundry) == nil)
    }

    @Test func aReturnNeverClaimsToCoverTheCleaning() throws {
        // It did until 2026-12-31: "One payment covers their cleaning", on a
        // $16.95 order that carries no cleaning at all.
        let home = try option("return_only")
        let words = BookingCopy.footnote(kind: .washFold, option: home)
        #expect(words.contains("ride home"))
        #expect(!words.contains("covers their cleaning"))
        #expect(BookingCopy.headline(kind: .washFold, option: home, hasItems: false) == "Return only")
    }

    @Test func theFootnoteMatchesHowTheShopCounts() throws {
        let trip = try option("round_trip")
        #expect(BookingCopy.footnote(kind: .washFold, option: trip).contains("weighs"))
        #expect(BookingCopy.footnote(kind: .dryClean, option: trip).contains("counts"))
    }

    @Test func anEmptyBagIsNotQuotedAsTheWholePrice() throws {
        let trip = try option("round_trip")
        #expect(BookingCopy.headline(kind: .dryClean, option: trip, hasItems: false) == "Round trip, before cleaning")
        #expect(BookingCopy.headline(kind: .washFold, option: trip, hasItems: true) == "Wash & fold, round trip")
    }

    @Test func theBagIsNamedInAFewWords() {
        let shirt = item("Shirt", cents: 349)
        #expect(BookingCopy.bag([]) == "Choose")
        #expect(BookingCopy.bag([(wash, 10)]) == "10 lb")
        #expect(BookingCopy.bag([(shirt, 1)]) == "1 item")
        #expect(BookingCopy.bag([(shirt, 2), (shirt, 3)]) == "5 items")
    }
}

import SwiftUI
import Testing
@testable import Crease

/// The address search where the typed letters line up in a column (owner,
/// 2026-12-30): how each suggestion is split around what was typed.
struct LinedUpSearchTests {
    private func rows(_ titles: [String], _ query: String) -> [LinedUpRow] {
        LinedUpRow.lining(up: titles.map { (title: $0, subtitle: "Brooklyn, NY, United States") }, with: query)
    }

    @Test func eachStreetIsSplitAroundTheTypedLetters() {
        let found = rows(["S Portland Ave", "Kingsland Ave", "Highland Park"], "land")
        #expect(found.map(\.pre) == ["S Port", "Kings", "High"])
        #expect(found.map(\.match) == ["land", "land", "land"])
        #expect(found.map(\.post) == [" Ave", " Ave", " Park"])
    }

    @Test func theStreetKeepsItsOwnCapitals() {
        let found = rows(["Greene Ave", "Ft Greene Pl"], "green")
        #expect(found.map(\.match) == ["Green", "Green"])
        #expect(found.allSatisfy { $0.pre + $0.match + $0.post == $0.title })
    }

    @Test func aHouseNumberLinesUpAtTheStartOfEveryRow() {
        let found = rows(["854 Atlantic Ave", "854 Atkins Ave"], "854 at")
        #expect(found.allSatisfy { $0.pre.isEmpty && $0.match == "854 At" })
        #expect(rows(["854 Atlantic Ave"], "854 ").first?.match == "854", "the space just typed is not a mismatch")
    }

    @Test func theStartOfAWordBeatsTheMiddleOfOne() {
        #expect(rows(["85 Dustin St"], "st").first?.pre == "85 Dustin ")
        #expect(rows(["Kingston Ave"], "st").first?.pre == "King", "the middle when that is all there is")
    }

    @Test func aStreetWithoutTheTypedLettersIsLeftOut() {
        #expect(rows(["854 Atlantic Ave", "854 Flatbush Ave"], "854 a").map(\.title) == ["854 Atlantic Ave"])
    }

    /// Lining up the rest would hide the answer MapKit thinks is right.
    @Test func whenTheBestSuggestionDoesNotMatchThePlainListShows() {
        #expect(rows(["Fulton St", "Fulton Street Mall"], "Fulton Street").isEmpty)
        #expect(rows(["Fulton St"], "  ").isEmpty)
        #expect(rows([], "ful").isEmpty)
    }

    @Test func theSameSuggestionTwiceIsOneRow() {
        #expect(rows(["Clinton Ave", "Clinton Ave"], "clin").count == 1)
    }

    @Test func thePlaceNamesTheStateOnlyOutsideNewYork() {
        func place(_ subtitle: String) -> String? {
            LinedUpRow.lining(up: [(title: "Clinton St", subtitle: subtitle)], with: "cl").first?.place
        }
        #expect(place("Brooklyn, NY, United States") == "Brooklyn")
        #expect(place("Brooklyn, New York, NY, United States") == "Brooklyn")
        #expect(place("Hoboken, NJ, United States") == "Hoboken, NJ")
        #expect(place("United States") == "")
    }

    @Test func theColumnFitsTheTypedLettersAndTheStreetsSpellingOfThem() {
        #expect(UIFont(name: SearchColumn.fontName, size: 18) != nil, "the column is measured in the font it is drawn in")
        let column = SearchColumn(fontSize: 18)
        let found = rows(["Greene Ave"], "green")
        let width = column.columnWidth(query: "green", rows: found)
        #expect(width == max(column.width("green"), column.width("Green")) + SearchColumn.inset * 2)
        #expect(column.columnWidth(query: "greene", rows: []) > column.columnWidth(query: "gre", rows: []))
    }

    /// Build 81 stopped at `.xLarge`, and the owner's phone is one step above.
    @Test func everyOrdinaryTextSizeLinesUp() {
        for size in DynamicTypeSize.allCases {
            #expect((size <= SearchColumn.largestTextSize) == !size.isAccessibilitySize, "\(size)")
        }
    }

    @Test func theLettersStopGrowingSoLongStreetsStillFit() {
        #expect(SearchColumn(fontSize: 18).fontSize == 18)
        #expect(SearchColumn(fontSize: 30).fontSize == SearchColumn.largestFontSize)
    }
}

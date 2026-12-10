import Testing
@testable import Crease

/// Swiping in from the left edge on full-screen steps (booking, checkout).
struct EdgeSwipeBackTests {
    @Test func goesBackPastAThirdOrOnAFlick() {
        #expect(EdgeSwipeBack.goesBack(dragged: 140, flungTo: 140, width: 390))
        #expect(EdgeSwipeBack.goesBack(dragged: 40, flungTo: 220, width: 390), "a quick flick")
        #expect(!EdgeSwipeBack.goesBack(dragged: 100, flungTo: 120, width: 390), "a short drag settles back")
    }
}

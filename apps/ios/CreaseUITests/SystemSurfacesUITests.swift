import XCTest

/// The order outside the app: the Live Activity in the Dynamic Island and on
/// the Lock Screen, and the Home Screen widget, read off SpringBoard.
///
/// Here rather than in the iOS 27 target: none of it needs iOS 27, and the
/// iOS 27.1 runtime's only iPhone (the iPhone Duo) has no Dynamic Island,
/// while the ship's iPhone 17 Pro does.
///
/// The demo customer has no order with a courier on the road, so the app is
/// launched with -uiTestCourierTrip (DEBUG only), which shows its newest order
/// as out for delivery on these surfaces. Assertions are on text only the
/// card or widget has (a demo order code, "4/4", "Out for delivery"), never on
/// "Crease": the app icon behind the island would match that with no card.
final class SystemSurfacesUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    /// scripts/seed-marketing.mjs's demo orders. The widget gallery's sample
    /// uses CR0000, so a demo code on screen means real data was drawn.
    private let demoCodes = "label CONTAINS 'A7C219' OR label CONTAINS 'B4E80D' OR label CONTAINS 'C1F53A'"

    override func setUp() {
        continueAfterFailure = false
        // "Allow Live Activities from Crease?" sits on the Lock Screen card.
        addUIInterruptionMonitor(withDescription: "system dialog") { alert in
            for label in ["Allow", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
    }

    private func launchOnTheRoad() -> XCUIApplication {
        let app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        app.launchArguments += ["-uiTestAccessToken", env["UITEST_ACCESS_TOKEN"] ?? "",
                                "-uiTestRefreshToken", env["UITEST_REFRESH_TOKEN"] ?? "",
                                "-uiTestCourierTrip"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 30))
        sleep(4)   // orders load, the card starts, the widget file is written
        return app
    }

    private func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    private func onSpringboard(_ predicate: String) -> XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: predicate)).firstMatch
    }

    func testTheTripShowsInTheDynamicIslandAndOnTheLockScreen() {
        _ = launchOnTheRoad()
        XCUIDevice.shared.press(.home)
        // Compact island: "Return" leading, the step ("4/4") trailing, whose
        // accessibility label is the status.
        let island = onSpringboard("label == 'Out for delivery' OR label == '4/4'")
        XCTAssertTrue(island.waitForExistence(timeout: 10), "the trip should be in the Dynamic Island")
        shot("dynamic-island-compact")

        // Expanded: a long press on the island (~32 pt down).
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.037)).press(forDuration: 1.2)
        XCTAssertTrue(onSpringboard(demoCodes).waitForExistence(timeout: 5), "the expanded island names the order")
        shot("dynamic-island-expanded")
        XCUIDevice.shared.press(.home)
        sleep(1)

        // Lock Screen (a simulator-only private selector; skipped if gone).
        let lock = NSSelectorFromString("pressLockButton")
        guard XCUIDevice.shared.responds(to: lock) else { return }
        XCUIDevice.shared.perform(lock)
        sleep(2)
        XCUIDevice.shared.perform(lock)   // wake to the Lock Screen
        let card = onSpringboard("label CONTAINS 'Out for delivery'")
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the trip should be on the Lock Screen")
        shot("lock-screen")
        XCUIDevice.shared.press(.home)
    }

    /// The current-order widget is offered in the gallery and, once placed,
    /// draws the customer's real order.
    func testTheCurrentOrderWidgetShowsTheOrder() throws {
        _ = launchOnTheRoad()
        XCUIDevice.shared.press(.home)
        sleep(1)
        // Edit mode from an empty spot, then the widget gallery.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 1.5)
        if springboard.buttons["Edit"].waitForExistence(timeout: 3) { springboard.buttons["Edit"].tap() }
        if springboard.buttons["Add Widget"].waitForExistence(timeout: 3) { springboard.buttons["Add Widget"].tap() }
        let search = springboard.searchFields.firstMatch
        try XCTSkipUnless(search.waitForExistence(timeout: 8), "the widget gallery did not open on this simulator")
        search.tap()
        search.typeText("Crease")
        let crease = springboard.descendants(matching: .any).matching(NSPredicate(format: "label == 'Crease'")).element(boundBy: 0)
        XCTAssertTrue(crease.waitForExistence(timeout: 8), "Crease should offer a widget")
        crease.tap()
        // Labelled " Add Widget": the plus symbol counts as a leading character.
        let add = springboard.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        shot("widget-gallery")
        add.tap()
        sleep(2)
        if springboard.buttons["Done"].waitForExistence(timeout: 3) { springboard.buttons["Done"].tap() }
        sleep(2)
        let widget = onSpringboard(demoCodes)
        XCTAssertTrue(widget.waitForExistence(timeout: 10), "the placed widget should show the customer's order")
        shot("home-screen-widget")
    }
}

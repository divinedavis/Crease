import XCTest

/// The order outside the app: the Live Activity in the Dynamic Island and on
/// the Lock Screen, and the Home Screen widget, read off SpringBoard.
///
/// The demo customer has no order with a courier on the road, so the app is
/// launched with -uiTestCourierTrip (DEBUG only), which shows its newest order
/// as out for delivery on these surfaces. Assertions are on text only the
/// card or widget has ("4/4", "Out for delivery"), never on "Crease": the app
/// icon behind the island would match that with no card at all.
final class SystemSurfacesUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launchOnTheRoad() -> XCUIApplication {
        let app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        app.launchArguments += ["-uiTestAccessToken", env["UITEST_ACCESS_TOKEN"] ?? "",
                                "-uiTestRefreshToken", env["UITEST_REFRESH_TOKEN"] ?? "",
                                "-uiTestCourierTrip"]
        app.launch()
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 30))
        sleep(4)   // orders load, the card starts
        return app
    }

    @MainActor
    private func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    private func springboardText(_ predicate: String) -> XCUIElement {
        springboard.descendants(matching: .any).matching(NSPredicate(format: predicate)).firstMatch
    }

    @MainActor
    func testTheTripShowsInTheDynamicIslandAndOnTheLockScreen() {
        _ = launchOnTheRoad()
        XCUIDevice.shared.press(.home)
        // Compact island: "Return" leading, the step ("4/4") trailing, whose
        // accessibility label is the status.
        let island = springboardText("label == 'Out for delivery' OR label == '4/4'")
        XCTAssertTrue(island.waitForExistence(timeout: 10), "the trip should be in the Dynamic Island")
        shot("dynamic-island-compact")

        // Expanded: a long press on the island.
        let screen = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.037))
        screen.press(forDuration: 1.0)
        sleep(1)
        shot("dynamic-island-expanded")
        XCUIDevice.shared.press(.home)
        sleep(1)

        // Lock Screen (private selector, simulator only; skipped if missing).
        let lock = NSSelectorFromString("pressLockButton")
        guard XCUIDevice.shared.responds(to: lock) else { return }
        XCUIDevice.shared.perform(lock)
        sleep(2)
        XCUIDevice.shared.perform(lock)   // wake to the Lock Screen
        sleep(2)
        let card = springboardText("label CONTAINS 'Out for delivery'")
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the trip should be on the Lock Screen")
        shot("lock-screen")
        XCUIDevice.shared.press(.home)
    }

    /// The current-order widget is offered in the gallery and draws the order.
    @MainActor
    func testTheCurrentOrderWidgetShowsTheOrder() throws {
        _ = launchOnTheRoad()
        XCUIDevice.shared.press(.home)
        sleep(1)
        // Edit mode from an empty spot, then the widget gallery.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 1.5)
        let edit = springboard.buttons["Edit"]
        if edit.waitForExistence(timeout: 3) {
            edit.tap()
            let add = springboard.buttons["Add Widget"]
            if add.waitForExistence(timeout: 3) { add.tap() }
        }
        let search = springboard.searchFields.firstMatch
        try XCTSkipUnless(search.waitForExistence(timeout: 8), "widget gallery did not open on this simulator")
        search.tap()
        search.typeText("Crease")
        let crease = springboard.descendants(matching: .any).matching(NSPredicate(format: "label == 'Crease'")).element(boundBy: 0)
        XCTAssertTrue(crease.waitForExistence(timeout: 8), "Crease should offer a widget")
        crease.tap()
        sleep(1)
        shot("widget-gallery")
        let addWidget = springboard.buttons["Add Widget"]
        XCTAssertTrue(addWidget.waitForExistence(timeout: 5))
        addWidget.tap()
        sleep(1)
        XCUIDevice.shared.press(.home)   // leave edit mode
        sleep(2)
        let widget = springboardText("label CONTAINS 'Out for delivery'")
        XCTAssertTrue(widget.waitForExistence(timeout: 10), "the widget should show the order")
        shot("home-screen-widget")
    }
}

import AppIntentsTesting
import XCTest

/// Siri, Shortcuts and Spotlight intents, run through Apple's AppIntentsTesting
/// (Xcode 27, iOS 27 simulators and devices) against the app launched here.
///
/// Own target (CreaseIntentUITests, scheme CreaseIntents) and iOS 27 only:
/// AppIntentsTesting needs AppIntentsTypeSupport, which iOS 26 does not have,
/// so a test bundle that links it cannot even load there — in Velo Maps' main
/// UI-test target it stopped every UI test on the iOS 26.4 simulator. Run by
/// scripts/ios-gates.sh's intents stage on an iOS 27.1 simulator.
///
/// Signed in as the seeded demo customer (scripts/seed-marketing.mjs: orders
/// A7C219 scheduled, B4E80D cleaning, C1F53A ready), with the same minted
/// session the main UI tests use. Every query runs under that session, so
/// these exercise the real RLS path.
final class AppIntentsUITests: XCTestCase {
    static let bundleID = "com.divinedavis.crease"
    static let demoCodes = ["A7C219", "B4E80D", "C1F53A"]

    private var defs: IntentDefinitions { IntentDefinitions(bundleIdentifier: Self.bundleID) }

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(signedIn: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        if signedIn {
            let env = ProcessInfo.processInfo.environment
            let access = env["UITEST_ACCESS_TOKEN"] ?? "", refresh = env["UITEST_REFRESH_TOKEN"] ?? ""
            XCTAssertFalse(access.isEmpty, "UITEST_ACCESS_TOKEN not set — run scripts/ios-gates.sh intents")
            app.launchArguments += ["-uiTestAccessToken", access, "-uiTestRefreshToken", refresh]
        } else {
            app.launchArguments += ["-uiTestSignedOut"]
        }
        app.launch()
        if signedIn {
            XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 30), "Home should load")
            // The order list arrives a moment after Home draws.
            sleep(3)
        } else {
            XCTAssertTrue(app.buttons["Continue with email"].waitForExistence(timeout: 20), "sign-in should show")
        }
        return app
    }

    @MainActor
    private func demoOrder(_ code: String) async throws -> AnyAppEntity {
        let found = try await defs.entities["OrderEntity"].entities(matching: code)
        let order = try XCTUnwrap(found.first, "demo order \(code) missing — run scripts/seed-marketing.mjs")
        XCTAssertEqual(found.count, 1)
        return order
    }

    /// "Where's my Crease order?" answers for the current order without
    /// opening anything, and says nothing beyond the status words.
    @MainActor
    func testCheckOrderStatusAnswersForTheCurrentOrder() async throws {
        _ = launch(signedIn: true)
        let result = try await defs.intents["CheckOrderStatusIntent"].makeIntent().run()
        let said = try result.value.as(String.self)
        XCTAssertTrue(said.hasPrefix("Order "), said)
        XCTAssertTrue(Self.demoCodes.contains { said.contains($0) }, "should name a demo order: \(said)")
        XCTAssertFalse(said.contains("$"), "no prices spoken: \(said)")
    }

    @MainActor
    func testCheckOrderStatusForANamedOrder() async throws {
        _ = launch(signedIn: true)
        let order = try await demoOrder("B4E80D")
        let result = try await defs.intents["CheckOrderStatusIntent"].makeIntent(order: order).run()
        XCTAssertEqual(try result.value.as(String.self), "Order B4E80D: Being cleaned. The shop will tell you when it's done.")
    }

    /// The query returns this customer's orders and nothing else: a made-up
    /// id resolves to nothing.
    @MainActor
    func testOrderQueryOnlyKnowsTheCustomersOwnOrders() async throws {
        _ = launch(signedIn: true)
        let orders = defs.entities["OrderEntity"]
        let suggested = try await orders.suggestedEntities()
        XCTAssertGreaterThanOrEqual(suggested.count, 3, "the three demo orders")
        let order = try await demoOrder("A7C219")
        XCTAssertEqual(try order.shortCode.as(String.self), "A7C219")
        let stranger = try await orders.entities(identifiers: [UUID().uuidString])
        XCTAssertTrue(stranger.isEmpty, "an id that is not this customer's must resolve to nothing")
    }

    /// Spotlight's "Open" for an order, and "Open <order> in Crease".
    @MainActor
    func testOpenOrderIntentOpensThatOrder() async throws {
        let app = launch(signedIn: true)
        let order = try await demoOrder("C1F53A")
        try await defs.intents["OpenOrderIntent"].makeIntent(target: order).run()
        let code = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'C1F53A'")).firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 15), "the order's detail screen should open")
    }

    /// The Control Center control's intent opens the current order.
    @MainActor
    func testOpenCurrentOrderIntentOpensAnOrder() async throws {
        let app = launch(signedIn: true)
        try await defs.intents["OpenCurrentOrderIntent"].makeIntent().run()
        let anyCode = NSPredicate(format: "label CONTAINS 'A7C219' OR label CONTAINS 'B4E80D' OR label CONTAINS 'C1F53A'")
        XCTAssertTrue(app.staticTexts.matching(anyCode).firstMatch.waitForExistence(timeout: 15),
                      "an order's detail screen should open")
        XCTAssertTrue(app.navigationBars.buttons["Activity"].exists || app.tabBars.buttons["Activity"].isSelected,
                      "on the Activity tab")
    }

    /// Spotlight finds the customer's orders by code (iOS 27's
    /// AppEntityDefinition.spotlightQuery over the IndexedEntity donations).
    @MainActor
    func testSpotlightFindsAnOrderByItsCode() async throws {
        _ = launch(signedIn: true)
        var hits: [AnyAppEntity] = []
        // Indexing is asynchronous; give it a few seconds.
        for _ in 0..<10 where hits.isEmpty {
            hits = try await defs.entities["OrderEntity"].spotlightQuery("A7C219")
            if hits.isEmpty { try await Task.sleep(for: .seconds(1)) }
        }
        XCTAssertFalse(hits.isEmpty, "Spotlight should hold order A7C219")
    }

    /// Signed out, the intents know nothing.
    @MainActor
    func testSignedOutIntentsRevealNothing() async throws {
        _ = launch(signedIn: false)
        let result = try await defs.intents["CheckOrderStatusIntent"].makeIntent().run()
        XCTAssertEqual(try result.value.as(String.self), "Sign in to Crease to see your orders.")
        let suggested = try await defs.entities["OrderEntity"].suggestedEntities()
        XCTAssertTrue(suggested.isEmpty, "no orders offered when nobody is signed in")
    }
}

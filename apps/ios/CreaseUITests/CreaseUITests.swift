import XCTest

/// UI tests for the customer app.
///
/// Signed-in screens are reached by injecting a real session minted by
/// scripts/ios-session.mjs (DEBUG-only launch arguments), because neither
/// Apple sign-in nor an emailed code can complete inside a simulator. The
/// session is genuine, so every query below still runs through RLS — these
/// tests exercise the real data path, not a stub.
final class CreaseUITests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false

        // Dismiss system alerts that would otherwise swallow taps. A stale
        // "Save Password?" left by another app's run on the same simulator is
        // enough to fail an unrelated test, and the failure looks like the
        // screen under test never appeared.
        addUIInterruptionMonitor(withDescription: "system dialog") { alert in
            for label in ["Not Now", "Cancel", "Don't Allow", "Allow", "OK", "Continue"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
    }

    private func launch(signedIn: Bool, walletEmpty: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += extra
        // Stand in for a device with no card in Wallet. The simulators ship
        // with one, and a card can only be added or removed through Wallet's
        // own UI, so the state App Review reviews from is otherwise untestable.
        if walletEmpty { app.launchArguments += ["-uiTestWalletEmpty"] }
        if !signedIn {
            // Explicit, because the keychain session survives reinstall and
            // would otherwise carry over from a signed-in test.
            app.launchArguments += ["-uiTestSignedOut"]
        }
        if signedIn {
            let access = ProcessInfo.processInfo.environment["UITEST_ACCESS_TOKEN"] ?? ""
            let refresh = ProcessInfo.processInfo.environment["UITEST_REFRESH_TOKEN"] ?? ""
            XCTAssertFalse(access.isEmpty, "UITEST_ACCESS_TOKEN not set — run scripts/ios-test.sh")
            app.launchArguments += [
                "-uiTestAccessToken", access,
                "-uiTestRefreshToken", refresh,
            ]
        }
        app.launch()
        return app
    }

    /// The full price list, with its photo tools: the Laundry row opens in the
    /// booking sheet, and the list is one tap further.
    private func openOrderSheet(in app: XCUIApplication) -> Bool {
        let row = app.buttons["option-laundry"]
        guard row.waitForExistence(timeout: 15) else { return false }
        let all = app.buttons["all-items"]
        if !all.exists { row.tap() }
        guard all.waitForExistence(timeout: 5) else { return false }
        // Enabled once the shop's prices have arrived.
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: all)], timeout: 15)
        all.tap()
        return app.navigationBars["Your order"].waitForExistence(timeout: 10)
    }

    /// Put something in the bag, which booking now requires.
    ///
    /// Checkout used to be reachable with nothing selected, which sent the shop
    /// a bag it could not quote and held only the courier fee against a bill
    /// nobody had named. The flow asks first now, so every test that reaches a
    /// price has to answer.
    @discardableResult
    private func pickFirstGarment(in app: XCUIApplication) -> Bool {
        guard openOrderSheet(in: app) else { return false }

        // The steppers carry no label of their own, so the increment is reached
        // through the row it sits in.
        let plus = app.buttons.matching(NSPredicate(format: "label == 'Increment'")).firstMatch
        guard plus.waitForExistence(timeout: 5) else {
            app.buttons["Done"].tap()
            return false
        }
        plus.tap()
        app.buttons["Done"].tap()
        return true
    }

    /// Find a button whether it is in the app or inside a presented sheet.
    ///
    /// confirmationDialog puts its buttons under the sheet, and a cancel-role
    /// button can land in either place depending on presentation. Checking
    /// `.exists` on one and falling back without waiting races the animation
    /// and reports a button that is simply not on screen *yet* as missing.
    private func button(_ label: String, in app: XCUIApplication, timeout: TimeInterval = 6) -> XCUIElement? {
        let candidates = [app.sheets.buttons[label], app.alerts.buttons[label], app.buttons[label]]
        for candidate in candidates where candidate.waitForExistence(timeout: timeout / 3) {
            return candidate
        }
        return nil
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The launch splash is decoration over the real screen. It has to lift by
    /// itself — no tap, no timeout the customer notices — and leave nothing
    /// behind that swallows the first touch on the sign-in buttons.
    func testTheSplashLiftsOnItsOwn() {
        let app = launch(signedIn: false)
        // Merged into one accessibility element, so it is not a static text.
        // Not asserted present: on a signed-out launch the mark draws itself
        // and lifts after about two seconds, and `launch()` can block for
        // longer than that.
        let mark = app.descendants(matching: .any).matching(identifier: "splash.wordmark").firstMatch
        let gone = NSPredicate(format: "exists == false")
        let lifted = XCTNSPredicateExpectation(predicate: gone, object: mark)
        XCTAssertEqual(XCTWaiter().wait(for: [lifted], timeout: 6), .completed,
                       "the splash is still up six seconds after launch")
        let apple = [app.buttons["Continue with Apple"], app.buttons["Sign in with Apple"]]
            .first { $0.waitForExistence(timeout: 3) }
        XCTAssertTrue(apple?.isHittable == true, "something is still covering the sign-in screen")
    }

    /// The day's first launch plays the courier scene, about five seconds. It
    /// too has to end by itself and give the screen back.
    func testTheCourierSplashPlaysAndLifts() {
        let app = launch(signedIn: false, extra: ["-uiTestCourierSplash"])
        let mark = app.descendants(matching: .any).matching(identifier: "splash.wordmark").firstMatch
        let lifted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: mark)
        XCTAssertEqual(XCTWaiter().wait(for: [lifted], timeout: 10), .completed, "the courier splash never lifted")
        let browse = app.buttons["Browse without an account"]
        XCTAssertTrue(browse.waitForExistence(timeout: 5))
        XCTAssertTrue(browse.isHittable, "something is still covering the sign-in screen")
        browse.tap()
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 10))
    }

    /// Opened from a link (a widget, a Live Activity, a notification), the
    /// courier scene is cut short. Cutting it must not strand the splash.
    func testALinkCutsTheCourierSplashShort() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSignedOut", "-uiTestCourierSplash"]
        app.open(try XCTUnwrap(URL(string: "crease://book")))
        let mark = app.descendants(matching: .any).matching(identifier: "splash.wordmark").firstMatch
        let lifted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: mark)
        XCTAssertEqual(XCTWaiter().wait(for: [lifted], timeout: 10), .completed, "the cut-short splash never lifted")
        let apple = app.buttons["Continue with Apple"]
        XCTAssertTrue(apple.waitForExistence(timeout: 5))
        XCTAssertTrue(apple.isHittable, "something is still covering the sign-in screen")
    }

    func testSignInOffersAllThreeDoors() {
        let app = launch(signedIn: false)

        XCTAssertTrue(app.staticTexts["Crease"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Back in hours, not days."].exists,
                      "the sign-in screen leads with the turnaround")
        XCTAssertTrue(app.buttons["Continue with Apple"].exists
                      || app.buttons["Sign in with Apple"].exists,
                      "Apple is the primary sign-in and must be present")
        XCTAssertTrue(app.buttons["Continue with Google"].exists,
                      "Google is the one-tap alternative, so it must be present")
        XCTAssertTrue(app.buttons["Continue with email"].exists,
                      "email is the fallback for a customer neither provider fits")
        let fact = NSPredicate(format: "label BEGINSWITH 'Picked up within 3 miles'")
        XCTAssertTrue(app.staticTexts.matching(fact).firstMatch.exists || app.otherElements.matching(fact).firstMatch.exists,
                      "the sign-in screen says what Crease does before asking for anything")
        // "Back in hours" is true only at some shops, so the screen has to say so.
        XCTAssertTrue(app.staticTexts["*At select shops. Dry cleaning takes about 2 days."].exists,
                      "the hours claim carries its qualifier")
        // Everything fits without scrolling at the default text size: the
        // last line sits above the bottom of the screen.
        let footnote = app.staticTexts["*At select shops. Dry cleaning takes about 2 days."]
        XCTAssertLessThanOrEqual(footnote.frame.maxY, app.windows.firstMatch.frame.maxY,
                                 "the sign-in screen runs off the bottom")

        // The common case is still one decision — which button. Fields belong
        // in the sheet, not on this screen.
        XCTAssertEqual(app.textFields.count, 0, "the sign-in screen itself takes no typed input")

        attach(app, "sign-in")
    }

    /// The email sheet asks for a password and never for a code from an inbox.
    ///
    /// The absence is the point of the test: a confirmation link or an emailed
    /// six-digit code puts a mail app between someone and their first order,
    /// and re-introducing one is the specific regression worth catching. The
    /// Supabase project auto-confirms, so signing up here lands in the app.
    func testEmailSheetTakesAPasswordAndSendsNobodyToTheirInbox() {
        let app = launch(signedIn: false)

        let emailButton = app.buttons["Continue with email"]
        XCTAssertTrue(emailButton.waitForExistence(timeout: 10))
        emailButton.tap()

        XCTAssertTrue(app.textFields["Email"].waitForExistence(timeout: 5),
                      "the sheet opens on sign-in, which needs an address")
        XCTAssertTrue(app.secureTextFields["Password"].exists,
                      "the email path is password-based, not a mailed code")
        XCTAssertTrue(app.buttons["Sign In"].exists)

        attach(app, "email-sign-in")

        // Same sheet, flipped in place: two more fields, no second screen.
        app.buttons["Don't have an account? Sign up"].tap()
        XCTAssertTrue(app.textFields["Full name"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["Confirm password"].exists)
        XCTAssertTrue(app.buttons["Create Account"].exists)

        // Phrases that promise a trip, not the word "inbox" on its own — the
        // sign-in screen behind the sheet says there is nothing to confirm in
        // one, and that line is the promise being kept.
        let inboxCopy = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] 'check your' OR label CONTAINS[c] 'we sent' OR label CONTAINS[c] 'verification' OR label CONTAINS[c] 'confirmation link' OR label CONTAINS[c] 'confirm your email'")
        )
        XCTAssertEqual(inboxCopy.count, 0,
                       "nothing here may send the customer to their inbox to finish signing up")

        attach(app, "email-sign-up")

        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Continue with email"].waitForExistence(timeout: 5),
                      "cancelling returns to the sign-in screen")
    }

    /// Nothing may interrupt the order list on arrival. The Face ID lock was
    /// briefly offered here in an alert and pulled the same day; this is the
    /// regression test for its absence, and it guards the next prompt anyone
    /// is tempted to put between opening the app and booking a pickup.
    func testNothingIsPromptedOnArrivingAtTheOrderList() {
        let app = launch(signedIn: true)
        XCTAssertTrue(
            app.navigationBars["Crease"].waitForExistence(timeout: 20),
            "signed-in customer should land on the order list"
        )
        XCTAssertFalse(
            app.alerts.element(boundBy: 0).waitForExistence(timeout: 5),
            "arriving at the order list must not raise an alert, got \(app.alerts.element(boundBy: 0).label)"
        )
    }

    /// The privacy cover has to come back down.
    ///
    /// It is an opaque window the app raises over itself whenever it stops
    /// being frontmost, and it used to be lowered on a SwiftUI `scenePhase`
    /// change — a signal another window in front of the app can stop
    /// delivering. When that happened the customer was left staring at a black
    /// screen with a padlock and no way out but backgrounding the app.
    ///
    /// Asserting the cover is absent, rather than that the app is visible: the
    /// cover is its own window, so everything beneath it stays in the
    /// accessibility tree and a plain existence check passes while the screen
    /// is black.
    func testTheAppIsNotCoveredAfterReturningFromTheBackground() {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))

        let cover = app.descendants(matching: .any)["privacy-cover"]

        // Twice: the report was of an intermittent cover, and the first resume
        // can succeed on a window the second one then leaves behind.
        for pass in 1...2 {
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertTrue(
                app.buttons["Book a pickup"].waitForExistence(timeout: 15),
                "the order list did not come back after resume \(pass)"
            )
            XCTAssertFalse(
                cover.waitForExistence(timeout: 3),
                "the privacy cover is still up after resume \(pass) — the app is a black screen"
            )
        }
        attach(app, "after-resume")
    }

    /// Home is for booking; orders are listed on Activity only (owner,
    /// 2026-10-10 — the ready and draft cards used to fill Home).
    func testOrdersAreOnActivityNotHome() {
        let app = launch(signedIn: true)

        XCTAssertTrue(
            app.navigationBars["Crease"].waitForExistence(timeout: 20),
            "signed-in customer should land on Home"
        )
        XCTAssertTrue(app.buttons["Book a pickup"].exists)
        sleep(3)   // let the orders load, so their absence means something
        XCTAssertEqual(app.buttons.matching(identifier: "order-card").count, 0,
                       "Home should not list orders")
        attach(app, "home")

        app.openActivity()
        XCTAssertTrue(app.buttons.matching(identifier: "order-card").firstMatch.waitForExistence(timeout: 15),
                      "the seeded orders should be on Activity — run scripts/seed.mjs first")
        attach(app, "orders-list")
    }

    /// Home fits on one screen with no scrolling, and the driver-ETA card,
    /// the saved-place rows and the "For you" row are gone (owner,
    /// 2026-11-22). Every remaining button must be tappable where it lands.
    func testHomeFitsOnOneScreenWithoutTheRemovedRows() {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.buttons["Book a pickup"].waitForExistence(timeout: 20))
        sleep(3)   // addresses and orders loaded, so their rows would be drawn by now

        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'A driver in about'")).firstMatch.exists,
                       "the driver-ETA card was removed")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Book from '")).firstMatch.exists,
                       "the saved-place rows were removed")
        XCTAssertFalse(app.staticTexts["For you"].exists, "the For you row was removed")
        XCTAssertFalse(app.buttons["Learn more"].exists, "the promo card was replaced by the headline (2026-11-30)")

        // The Headline layout (owner, 2026-11-30): the speed claim, its
        // qualifier, and the facts that open the service area.
        XCTAssertTrue(app.staticTexts["Laundry back in hours, not days."].isHittable)
        XCTAssertTrue(app.staticTexts["*At select shops. Dry cleaning takes about 2 days."].isHittable,
                      "hours is only true at some shops, so the qualifier is always on screen")
        for label in ["Book a pickup", "Schedule a pickup for later",
                      "Book Dry cleaning", "Book Wash & fold", "Book Press only", "home.facts"] {
            XCTAssertTrue(app.buttons[label].isHittable, "\(label) should be on screen without scrolling")
        }
        app.buttons["home.facts"].tap()
        XCTAssertTrue(app.navigationBars["Service area"].waitForExistence(timeout: 5), "the facts open the service area")
        app.buttons["Done"].tap()
        attach(app, "home-one-screen")
    }

    /// The search bar and the service row sit at the bottom, directly above
    /// the tab bar, with the headline's facts above them (owner, 2026-11-23,
    /// 2026-11-30).
    func testSearchAndServicesSitAboveTheTabBar() {
        let app = launch(signedIn: true)
        let search = app.buttons["Book a pickup"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        sleep(2)   // let the splash settle and the stagger finish

        let facts = app.buttons["home.facts"]
        let service = app.buttons["Book Wash & fold"]
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(facts.exists && service.exists && bar.exists)

        XCTAssertLessThan(facts.frame.maxY, search.frame.minY, "the facts are above the search bar")
        XCTAssertLessThan(search.frame.maxY, service.frame.minY, "the services are under the search bar")
        XCTAssertLessThan(service.frame.maxY, bar.frame.minY, "the services sit above the tab bar")
        XCTAssertLessThan(bar.frame.minY - service.frame.maxY, 80, "the services sit directly above the tab bar")
        attach(app, "home-search-at-bottom")
    }

    /// Tapping the search bar flies it up into the address field while Home
    /// parts around it ("Part", owner, 2026-11-23). The field must take typing
    /// once it lands, and Home must be whole again after Cancel.
    func testTheSearchBarBecomesTheAddressFieldAndHomeComesBackWhole() {
        let app = launch(signedIn: true)
        let search = app.buttons["Book a pickup"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        sleep(2)   // past the splash, so the tap lands on Home as a person's would
        search.tap()

        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let field = app.textFields["Street address"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(field.isHittable, "the real field takes over once the bar lands")
        XCTAssertLessThan(field.frame.minY, app.frame.height / 3, "the field sits at the top")
        field.tap()   // focus can land a beat late on a cold simulator
        field.typeText("Fulton")
        XCTAssertEqual(field.value as? String, "Fulton")
        attach(app, "search-landed")

        app.buttons["Cancel"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        for label in ["Book a pickup", "Book Wash & fold", "home.facts"] {
            XCTAssertTrue(app.buttons[label].isHittable, "\(label) should be back in place on Home")
        }
    }

    /// From the Order step, a swipe in from the left edge goes back one step
    /// to the address screen, and so does Back (owner, 2026-11-22). The
    /// suggestions and the home address all fit above the keyboard.
    func testSwipingBackFromTheOrderStepReturnsToTheAddress() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))

        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        // Tap first: on a cold simulator the field's focus can land a beat
        // after the screen appears, and typeText refuses an unfocused field.
        let field = app.textFields["Street address"]
        field.tap()
        field.typeText("251 Dek")
        sleep(3)   // MapKit's suggestions arrive asynchronously
        let suggestions = app.buttons.matching(identifier: "address-suggestion")
        XCTAssertLessThanOrEqual(suggestions.count, 5)
        // Every row clears the keyboard (owner, 2026-12-14: "We need to fit
        // one more suggestion here"), Home under the streets included.
        if suggestions.count > 0, app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(suggestions.element(boundBy: suggestions.count - 1).frame.maxY, home.frame.minY + 1,
                                     "Home sits under the streets while typing")
            XCTAssertLessThanOrEqual(home.frame.maxY, app.keyboards.firstMatch.frame.minY + 1,
                                     "and above the keyboard")
        }
        XCTAssertTrue(home.isHittable)
        attach(app, "address-lined-up-number")
        home.tap()

        let change = app.buttons.containing(.staticText, identifier: "Change").firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 15), "the Order step should open")
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.45))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45)))
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10),
                      "swiping in from the left edge should return to the address step")

        home.tap()
        XCTAssertTrue(change.waitForExistence(timeout: 15))
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10),
                      "Back should also return to the address step, not to Home")
        app.buttons["Cancel"].tap()
    }

    /// The typed letters line up in a column through every suggestion (owner,
    /// 2026-12-30). What Apple returns decides the rows, so this checks what
    /// must hold for any of them, then the way back to the plain list.
    func testTheTypedLettersLineUpInTheSuggestions() {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        let field = app.textFields["Street address"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let start = field.frame.minX
        field.tap()
        field.typeText("green")
        let suggestions = app.buttons.matching(identifier: "address-suggestion")
        XCTAssertTrue(suggestions.firstMatch.waitForExistence(timeout: 15))
        sleep(2)
        attach(app, "lined-up-green")
        XCTAssertGreaterThan(field.frame.minX, start + 40, "the typed text moves over to the column")
        XCTAssertGreaterThan(suggestions.count, 1)
        for i in 0..<suggestions.count {
            XCTAssertTrue(suggestions.element(boundBy: i).label.localizedCaseInsensitiveContains("green"),
                          suggestions.element(boundBy: i).label)
        }

        app.buttons["Clear"].tap()
        XCTAssertTrue(app.staticTexts["Where we collect"].waitForExistence(timeout: 5)
                      || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Where we collect'")).firstMatch.exists)
        XCTAssertEqual(suggestions.count, 0)
        field.typeText("land")
        XCTAssertTrue(suggestions.firstMatch.waitForExistence(timeout: 15))
        sleep(2)
        attach(app, "lined-up-land")

        // Spelled out where Apple abbreviates: nothing lines up, and the
        // right street must still be offered.
        app.buttons["Clear"].tap()
        field.typeText("900 Fulton Street")
        let fulton = suggestions.matching(NSPredicate(format: "label CONTAINS '900 Fulton St'")).firstMatch
        XCTAssertTrue(fulton.waitForExistence(timeout: 15))
        sleep(1)
        attach(app, "lined-up-fallback")
        fulton.tap()
        XCTAssertTrue(app.staticTexts["Set your pickup point"].waitForExistence(timeout: 15))
    }

    /// The owner's phone uses a larger text size, where build 81 quietly kept
    /// the old list (2026-12-30). The top of the ordinary slider too.
    func testTheTypedLettersLineUpAtLargerTextSizes() {
        for size in ["XXL", "XXXL"] {
            let app = launch(signedIn: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"])
            let book = app.buttons["Book a pickup"]
            XCTAssertTrue(book.waitForExistence(timeout: 20))
            book.tap()
            let field = app.textFields["Street address"]
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            let start = field.frame.minX
            field.tap()
            let suggestions = app.buttons.matching(identifier: "address-suggestion")
            for typed in ["475", "land", "washington"] {
                field.typeText(typed)
                XCTAssertTrue(suggestions.firstMatch.waitForExistence(timeout: 15), "\(typed) at \(size)")
                sleep(2)
                attach(app, "lined-up-\(size)-\(typed)")
                XCTAssertGreaterThan(field.frame.minX, start + 40, "\(typed) lines up at \(size)")
                app.buttons["Clear"].tap()
            }
            app.terminate()
        }
    }

    /// The orders have to survive a re-render of the root view.
    ///
    /// `RootView.body` used to build `OrderStore(client:)` inline, so every
    /// re-render made a second, empty store and injected it over the one
    /// `OrdersView`'s `.task` had already filled — and `.task` did not re-run,
    /// because the view's identity had not changed. `appActive` flips on the
    /// first `didBecomeActive` after launch and again on every resume, so a
    /// customer with three orders saw an empty list until they pulled to
    /// refresh. It is also how the App Store capture photographed the demo
    /// account as empty.
    ///
    /// Backgrounding and resuming is the cheapest way to force that re-render
    /// from a test. Asserting on an order's own status line rather than on the
    /// screen's chrome: the navigation bar and the Book button are there in the
    /// empty state too, so only the list content can tell the two apart.
    func testTheOrderListSurvivesAResume() {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.openActivity()

        let anyOrder = app.staticTexts.matching(
            NSPredicate(format: "label IN {'Ready for delivery', 'Being cleaned', 'Pickup scheduled'}")
        ).firstMatch
        XCTAssertTrue(anyOrder.waitForExistence(timeout: 20),
                      "no orders to begin with — run scripts/seed-marketing.mjs first")

        XCUIDevice.shared.press(.home)
        app.activate()

        XCTAssertTrue(anyOrder.waitForExistence(timeout: 15),
                      "the order list emptied on resume — the store was rebuilt under the view")
        XCTAssertFalse(app.staticTexts["You have no upcoming pickups"].exists,
                       "the empty state is showing for an account that has orders")
        attach(app, "orders-after-resume")
    }

    func testOrderDetailShowsTheJourney() {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.openActivity()

        // Open whichever order is at the top of the list.
        let firstCard = app.buttons.matching(identifier: "order-card").firstMatch
        guard firstCard.waitForExistence(timeout: 10) else {
            XCTFail("no orders to open — run scripts/seed.mjs first")
            return
        }
        firstCard.tap()

        XCTAssertTrue(
            app.staticTexts["What they counted"].waitForExistence(timeout: 10)
                || app.otherElements.matching(identifier: "Progress").count > 0
                || app.scrollViews.firstMatch.exists,
            "order detail should render"
        )
        attach(app, "order-detail")
    }

    /// A finished order opens as a ticket: the order on the front, the receipt
    /// on the back, turned over by "View receipt" (owner, 2026-12-09).
    func testAFinishedOrderOpensAsATicketThatFlipsToItsReceipt() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.openActivity()

        // A row under "Past": every past order is delivered or cancelled in
        // the seeded data, and only those open as the ticket.
        let finished = app.buttons.matching(identifier: "past-order-row").firstMatch
        for _ in 0..<6 where !(finished.exists && finished.isHittable) { app.swipeUp() }
        guard finished.waitForExistence(timeout: 5) else {
            throw XCTSkip("no past order to open; run scripts/seed.mjs")
        }
        finished.tap()

        let flip = app.buttons["order-ticket-flip"]
        XCTAssertTrue(flip.waitForExistence(timeout: 10), "a finished order should open as the ticket")
        XCTAssertFalse(app.staticTexts["Receipt"].exists, "the receipt starts face down")
        XCTAssertEqual(flip.label, "View receipt")
        attach(app, "ticket-front")

        flip.tap()
        XCTAssertTrue(app.staticTexts["Receipt"].waitForExistence(timeout: 5), "the back is the receipt")
        XCTAssertEqual(app.buttons["order-ticket-flip"].label, "View order")
        attach(app, "ticket-back")

        app.buttons["order-ticket-flip"].tap()
        XCTAssertTrue(app.buttons["order-ticket-flip"].waitForExistence(timeout: 5))
        let back = app.buttons["order-ticket-flip"]
        let deadline = Date().addingTimeInterval(5)
        while back.label != "View receipt" && Date() < deadline { usleep(200_000) }
        XCTAssertEqual(back.label, "View receipt", "flipping again returns to the order")
        let hidden = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.staticTexts["Receipt"])
        wait(for: [hidden], timeout: 5)
    }

    /// The widget, Live Activity and control open orders with crease:// links.
    /// "current" opens the customer's current order; an id that is not one of
    /// their orders opens nothing, and nothing crashes on a malformed link.
    func testOrderLinksOpenOnlyTheCustomersOwnOrders() {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        sleep(3)   // let the orders load

        // Someone else's (or a made-up) order: the app stays where it was.
        app.open(URL(string: "crease://order/\(UUID().uuidString.lowercased())")!)
        app.open(URL(string: "crease://order/not-an-order")!)
        sleep(2)
        XCTAssertTrue(app.buttons["Book a pickup"].exists, "an unknown order id must not navigate anywhere")
        XCTAssertEqual(app.state, .runningForeground)

        app.open(URL(string: "crease://order/current")!)
        let codes = NSPredicate(format: "label CONTAINS 'A7C219' OR label CONTAINS 'B4E80D' OR label CONTAINS 'C1F53A'")
        XCTAssertTrue(app.staticTexts.matching(codes).firstMatch.waitForExistence(timeout: 15),
                      "crease://order/current should open the current order's detail")
        attach(app, "order-link-current")
    }

    /// The address row has to name the legs the order actually bought.
    ///
    /// Real order 9864CA was `pickup_only` — one courier, to the shop, and the
    /// customer collects — and the screen still headed its address "Pickup &
    /// delivery", promising a driver who was never paid for.
    func testTheAddressRowNamesOnlyTheLegsTheOrderBought() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.openActivity()

        let card = app.buttons.matching(identifier: "order-card").containing(
            NSPredicate(format: "label CONTAINS[c] 'cleaner' OR label CONTAINS[c] 'Pickup scheduled'")
        ).firstMatch
        guard card.waitForExistence(timeout: 10) else {
            throw XCTSkip("no seeded order to open — run scripts/seed.mjs first")
        }
        card.tap()
        sleep(3)

        let labels = app.staticTexts.allElementsBoundByIndex.map(\.label)
        let onScreen = labels.prefix(16).joined(separator: " | ")
        guard let tier = labels.first(where: {
            ["Round trip", "Pickup only", "Return only"].contains($0)
        }) else {
            return XCTFail("the detail screen should say which service was bought: \(onScreen)")
        }

        // An order with no address on file draws no row at all, which is not
        // this test's business.
        let heads = ["Pickup & delivery", "Pickup address", "Delivery address"]
        guard let shown = labels.first(where: { heads.contains($0) }) else {
            throw XCTSkip("this order has no address row: \(onScreen)")
        }
        let expected = switch tier {
        case "Pickup only": "Pickup address"
        case "Return only": "Delivery address"
        default: "Pickup & delivery"
        }
        XCTAssertEqual(shown, expected, "a \(tier) order headed its address \"\(shown)\"")
        attach(app, "detail-service-tier")
    }

    /// A courier who finished has to leave something on the screen.
    ///
    /// The courier card describes the live leg only, so on order 2232C4 — whose
    /// pickup leg was driven all the way to `delivered` — the entire journey
    /// was represented by one green segment and no words.
    func testACompletedPickupIsReportedOnTheDetailScreen() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.openActivity()

        // Matched on the at-the-cleaner wording specifically: a bag that is at
        // the shop got there somehow, and on every tier but return-only a
        // courier is what took it.
        let card = app.buttons.containing(
            NSPredicate(format: "label CONTAINS[c] 'counting your items'")
        ).firstMatch
        guard card.waitForExistence(timeout: 10) else {
            throw XCTSkip("no order sitting at the cleaner to open. Cards: "
                + app.buttons.allElementsBoundByIndex.prefix(8).map(\.label)
                    .joined(separator: " ||| "))
        }
        card.tap()
        sleep(3)

        let labels = app.staticTexts.allElementsBoundByIndex.map(\.label)
        let onScreen = labels.prefix(20).joined(separator: " | ")
        guard !labels.contains("Return only") else {
            throw XCTSkip("return-only: the customer carried it in, no courier to report")
        }

        XCTAssertTrue(
            labels.contains(where: { $0.hasPrefix("Dropped off at") }),
            "a bag at the shop was delivered there by a driver, and the screen should say so: \(onScreen)"
        )
        attach(app, "completed-leg-detail")
    }

    func testBookingFlowStartsFromTheAddressEntry() {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))

        // The entry point is a search-looking button at the top, not a bar at
        // the bottom — the flow now starts where the eye lands.
        let entry = app.buttons["Book a pickup"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "home should offer a way to book")
        // Do NOT app.tap() to prime the interruption monitor: that taps the
        // centre of the screen, which lands on an order card and navigates
        // away, and the resulting failure claims the button does not exist.
        entry.tap()

        // Screenshot before asserting, so a failure shows what actually
        // appeared rather than only that something did not.
        sleep(3)
        attach(app, "after-tap")
        if !app.navigationBars["Pickup address"].waitForExistence(timeout: 10) {
            XCTFail("address entry did not present. On screen: "
                    + app.navigationBars.allElementsBoundByIndex.map(\.identifier).joined(separator: ",")
                    + " | buttons: "
                    + app.buttons.allElementsBoundByIndex.prefix(8).map(\.identifier).joined(separator: ","))
        }
        XCTAssertTrue(app.textFields["Street address"].exists,
                      "the keyboard target must be present and focused")
        attach(app, "address-entry")
        // The soft-card redesign (2026-11-06) numbers the booking: ① Address,
        // ② Order, ③ Checkout. The current step's name is what VoiceOver reads.
        XCTAssertTrue(app.staticTexts["Address"].exists, "the booking should open on step 1, Address")

        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 10),
                      "cancelling returns home rather than stranding the flow")
    }

    // MARK: - Flows that shipped without coverage

    func testCleanerCanBeChanged() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))

        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))

        // The saved home address is the fast path into booking.
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()

        // The app picks a default, the customer overrides it. Before this
        // existed the nearest shop was silently imposed.
        let row = app.buttons["option-cleaner"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "cleaner must be changeable")
        row.tap()
        let shop = app.buttons.matching(NSPredicate(format: "label CONTAINS 'turnaround'")).firstMatch
        XCTAssertTrue(shop.waitForExistence(timeout: 5), "the shops open in the sheet")
        attach(app, "cleaner-in-sheet")
        shop.tap()
        XCTAssertTrue(shop.waitForNonExistence(timeout: 5), "choosing one closes the row")
    }

    /// The customer picks the service, then says what is in the bag.
    ///
    /// The booking screen used to collect a bare piece count and send an
    /// estimate of zero, so the shop learned what was coming only by opening
    /// the bag, and the hold was too small for any real cleaning bill. Both
    /// halves are asserted here: that the shop's own prices are on screen, and
    /// that laundry is offered by the pound with its minimum spelled out.
    /// The order sheet, simplified (owner, 2026-11-23: "simplify this entire
    /// view", "less words"): all three services fit without scrolling, the
    /// long explanations are gone, and there is one Done.
    func testTheOrderSheetIsShortAndFits() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()
        XCTAssertTrue(openOrderSheet(in: app), "the booking screen must offer the service and its price list")

        let window = app.windows.firstMatch.frame
        for name in ["Dry cleaning", "Wash & fold", "Press only"] {
            let tab = app.buttons[name]
            XCTAssertTrue(tab.waitForExistence(timeout: 5), "\(name) tab missing")
            XCTAssertTrue(window.contains(tab.frame), "\(name) runs off the screen")
        }
        for gone in ["Quick add", "About how much laundry?"] {
            XCTAssertFalse(app.staticTexts[gone].exists, "\(gone) should be gone")
        }
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Runs on your iPhone'")).firstMatch.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Done").count, 1, "one Done, in the total bar")
        attach(app, "order-sheet-simplified")
        app.buttons["Done"].tap()
    }

    func testTheCustomerPicksAServiceAndSeesTheShopsPrices() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))

        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))

        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()

        XCTAssertTrue(openOrderSheet(in: app), "the booking screen must offer the service and its price list")

        // Laundry is what Crease sells: by weight, with a floor the customer
        // has to be told about before the bag is weighed rather than after.
        // Dry cleaning is deliberately absent — no shop has published a price
        // list for it, and offering a service nobody can quote is how an order
        // reaches a counter as a question.
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS '/ lb'")).firstMatch.waitForExistence(timeout: 5),
            "laundry must be priced by the pound"
        )
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'minimum'")).firstMatch.exists,
            "the weight minimum is the most surprising number in laundry pricing — say it"
        )
        attach(app, "service-menu-wash-fold")

        app.buttons["Done"].tap()
    }

    /// A weighed service opens at the shop's floor, not at nothing.
    ///
    /// Laundry is sold with a minimum, and under that minimum every weight
    /// bills the same — so a line sitting at "—" showed $0.00 for an order that
    /// could not cost less than the floor, and asked the customer to tap the
    /// stepper ten times before the screen said anything true. The prefilled
    /// floor is the first number that is both honest and useful, and this is
    /// the assertion that keeps it there.
    func testAWeighedServiceOpensAtTheShopsMinimum() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))

        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()

        XCTAssertTrue(openOrderSheet(in: app), "the booking screen must offer the service and its price list")

        guard app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'minimum'")).firstMatch
            .waitForExistence(timeout: 5) else {
            app.buttons["Done"].tap()
            throw XCTSkip("this shop sells nothing with a weight floor; nothing to prefill")
        }

        // Read off the running total rather than the stepper: what matters is
        // that the sheet opens quoting the real opening price of this bag.
        //
        // The total is one combined accessibility element, and which type it
        // reports as is not ours to decide — so both are asked, by type.
        // `descendants(matching: .any)` would find it either way and re-snapshot
        // the entire application on every retry doing it, which turned a
        // 25-second test into an eight-minute one.
        let quoted = NSPredicate(format: "label BEGINSWITH 'Estimated cleaning'")
        // Since the soft-card redesign (2026-11-06) the total is the black bar
        // that also closes the sheet, so it reports as a button.
        let estimate = [app.buttons.matching(quoted), app.staticTexts.matching(quoted), app.otherElements.matching(quoted)]
            .map(\.firstMatch)
            .first { $0.waitForExistence(timeout: 5) }
        guard let estimate else { return XCTFail("the sheet must total the bag") }
        XCTAssertFalse(
            estimate.label.contains("$0.00"),
            "a weighed service has to open at its minimum, not at nothing"
        )
        attach(app, "service-menu-opens-at-minimum")

        app.buttons["Done"].tap()
    }

    /// A phone number, once given, is still there next time.
    ///
    /// It is saved to the profile rather than to the order precisely so it is
    /// asked for once — and the write went out with no WHERE clause, which
    /// PostgREST refuses outright (21000), so every number anyone typed came
    /// back "Couldn't save that number" and the row read "Add a phone number"
    /// forever. Asserted after leaving the screen and coming back, because
    /// in-memory state would have passed this while nothing was stored.
    func testAContactNumberIsRememberedAfterLeavingCheckout() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()

        guard pickFirstGarment(in: app) else {
            throw XCTSkip("this shop published no price list; run scripts/seed.mjs")
        }
        let proceed = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'"))
            .firstMatch
        XCTAssertTrue(proceed.waitForExistence(timeout: 15))
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Checkout"].waitForExistence(timeout: 10))

        // A 555-01xx number: reserved for fiction, so a test account that ends
        // up in a carrier's hands dials nobody real.
        let typed = "5555550142"
        let shown = "(555) 555-0142"

        let phoneRow = app.buttons
            .matching(NSPredicate(format: "label CONTAINS 'phone number' OR label CONTAINS '(555)'"))
            .firstMatch
        XCTAssertTrue(phoneRow.waitForExistence(timeout: 10), "checkout must ask for a contact number")
        phoneRow.tap()
        XCTAssertTrue(app.navigationBars["Phone number"].waitForExistence(timeout: 5))

        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        // Whatever is already stored has to go, or the new digits land on the
        // end of it and the save is refused for length. Deleted character by
        // character rather than through Select All, which a number pad does not
        // offer.
        if let existing = field.value as? String, !existing.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
        }
        field.typeText(typed)
        app.buttons["Save"].tap()

        let saved = app.buttons
            .matching(NSPredicate(format: "label CONTAINS %@", shown)).firstMatch
        XCTAssertTrue(
            saved.waitForExistence(timeout: 10),
            "the number has to come back from the server, not just out of the sheet"
        )

        // Leave checkout entirely and come back: the row is rebuilt from a
        // fresh fetch, which is the half that was broken.
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(proceed.waitForExistence(timeout: 10))
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Checkout"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            saved.waitForExistence(timeout: 10),
            "a saved contact number must survive leaving the screen"
        )
        attach(app, "checkout-remembers-phone")
    }

    /// Looking at the laundry prices must not empty the bag.
    ///
    /// An order carries one service type, and that was enforced by clearing
    /// every count the moment somebody tapped another tab — so three counted
    /// shirts vanished for the crime of checking what wash & fold costs, with
    /// no warning and no way back.
    func testSwitchingServiceTabsKeepsWhatWasAlreadyCounted() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))

        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()

        guard pickFirstGarment(in: app) else {
            throw XCTSkip("this shop published no price list; run scripts/seed.mjs")
        }

        // Whatever the first garment came to, the booking screen is now
        // carrying it.
        let priced = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'"))
            .firstMatch
        XCTAssertTrue(priced.waitForExistence(timeout: 10), "the count should have produced a price")
        let before = priced.label

        // Go and look at the other service, then come back.
        XCTAssertTrue(openOrderSheet(in: app))
        let other = app.buttons["Press only"]
        guard other.waitForExistence(timeout: 4) else {
            app.buttons["Done"].tap()
            throw XCTSkip("this shop sells one service; nothing to switch between")
        }
        other.tap()
        app.buttons["Wash & fold"].tap()
        attach(app, "after-tab-switch")
        app.buttons["Done"].tap()

        XCTAssertTrue(priced.waitForExistence(timeout: 10))
        XCTAssertEqual(priced.label, before, "the bag was emptied by looking at another tab")
    }

    func testBookingQuotesOnlyTheDriverEta() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))

        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded")
        }
        home.tap()

        XCTAssertTrue(app.buttons["option-delivery"].waitForExistence(timeout: 15))
        app.buttons["option-delivery"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Round trip'")).firstMatch.waitForExistence(timeout: 5))

        // Guards a claim the app used to make and cannot support: no estimate
        // here may describe the whole cycle, because the cleaning duration is
        // the shop's to state and it has not been asked yet.
        let allText = app.staticTexts.allElementsBoundByIndex.map(\.label)
        for label in allText where label.contains("min") {
            XCTAssertTrue(
                label.lowercased().contains("driver"),
                "'\(label)' quotes a duration that is not the driver's arrival"
            )
        }
        attach(app, "tiers")
    }

    /// The booking sheet (owner, 2026-12-31): the sum behind the price, and
    /// every choice made without leaving it.
    func testTheSumIsShownAndEveryChoiceIsMadeInTheSheet() throws {
        let app = launch(signedIn: true)
        try openBooking(in: app)
        let total = app.descendants(matching: .any).matching(identifier: "booking-total").firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 15))

        app.buttons["option-laundry"].tap()
        let wash = app.buttons["kind-wash_fold"]
        XCTAssertTrue(wash.waitForExistence(timeout: 5))
        wash.tap()
        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More '")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), "the weight changes here")
        let before = total.label
        attach(app, "booking-laundry-open")
        more.tap()
        XCTAssertNotEqual(wait(for: total, toLeave: before), before, "a pound more moves the total")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Less '")).firstMatch.tap()
        XCTAssertEqual(wait(for: total, toLeave: total.label, timeout: 2), before, "and a pound less puts it back")

        app.buttons["option-delivery"].tap()
        let pickupOnly = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pickup only'")).firstMatch
        XCTAssertTrue(pickupOnly.waitForExistence(timeout: 5))
        XCTAssertFalse(more.exists, "one row open at a time")
        attach(app, "booking-delivery-open")
        pickupOnly.tap()
        XCTAssertTrue(pickupOnly.waitForNonExistence(timeout: 5), "choosing closes the row")
        XCTAssertTrue(app.buttons["option-delivery"].label.contains("Pickup only"))

        app.buttons["see-the-math"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' lb × $'")).firstMatch.waitForExistence(timeout: 5),
                      "the sum says pounds times price")
        attach(app, "booking-math-open")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'")).firstMatch.isHittable)
    }

    /// The owner's phone runs XXL text: everything still reachable there.
    func testTheBookingSheetFitsAtALargerTextSize() throws {
        let app = launch(signedIn: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXL"])
        try openBooking(in: app)
        attach(app, "booking-xxl")
        for id in ["see-the-math", "option-cleaner", "option-laundry", "option-delivery"] {
            XCTAssertTrue(app.buttons[id].isHittable, "\(id) is off the screen")
        }
        for (id, shot) in [("see-the-math", "math"), ("option-laundry", "laundry"), ("option-delivery", "delivery")] {
            app.buttons[id].tap()
            sleep(1)
            attach(app, "booking-xxl-\(shot)")
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Continue' OR label BEGINSWITH 'Choose what'")).firstMatch.isHittable,
                          "the button went off the screen with \(shot) open")
            XCTAssertTrue(app.buttons["trip-from"].isHittable, "the trip bar was covered with \(shot) open")
            if shot == "delivery" {
                XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pickup only'")).firstMatch.isHittable,
                              "all three trips should show without scrolling")
            }
            if app.buttons[id].isHittable { app.buttons[id].tap() }
        }
    }

    /// At the largest accessibility size the choices scroll and the button
    /// stays put.
    func testTheBookingSheetWorksAtTheLargestTextSize() throws {
        let app = launch(signedIn: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        try openBooking(in: app)
        attach(app, "booking-ax5")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Continue' OR label BEGINSWITH 'Choose what'")).firstMatch.isHittable)
        let delivery = app.buttons["option-delivery"]
        for _ in 0..<4 where !delivery.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(delivery.isHittable, "the last row can be scrolled to")
        attach(app, "booking-ax5-scrolled")
    }

    private func openBooking(in app: XCUIApplication) throws {
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else { throw XCTSkip("no saved address seeded; run scripts/seed.mjs") }
        home.tap()
        XCTAssertTrue(app.buttons["option-delivery"].waitForExistence(timeout: 15))
        sleep(1)   // the sheet rises into place
    }

    /// The element's label once it is no longer `old`, or `old` if it stays.
    private func wait(for element: XCUIElement, toLeave old: String, timeout: TimeInterval = 5) -> String {
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", old), object: element)], timeout: timeout)
        return element.label
    }

    /// The trip bar over the booking map (owner, 2026-12-10): the door opens the
    /// address search, the shop opens the cleaner list, and backing out of either
    /// leaves the booking as it was.
    func testTheTripBarChangesEitherEndOfTheTrip() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded")
        }
        home.tap()
        XCTAssertTrue(app.buttons["option-delivery"].waitForExistence(timeout: 15))
        for second in 1...4 {
            _ = app.staticTexts["no-such-element"].waitForExistence(timeout: 1)
            attach(app, "map-\(second)")
        }

        let to = app.buttons["trip-to"]
        XCTAssertTrue(to.waitForExistence(timeout: 5))
        XCTAssertTrue(to.label.hasPrefix("To "), to.label)
        to.tap()
        XCTAssertTrue(app.navigationBars["Choose a cleaner"].waitForExistence(timeout: 5))
        app.navigationBars["Choose a cleaner"].buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["option-delivery"].waitForExistence(timeout: 5))

        let from = app.buttons["trip-from"]
        XCTAssertTrue(from.label.hasPrefix("From "), from.label)
        from.tap()
        XCTAssertTrue(app.textFields["Where from?"].waitForExistence(timeout: 5))
        attach(app, "trip-from-search")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["option-delivery"].waitForExistence(timeout: 5), "back on the booking, nothing lost")
        XCTAssertTrue(app.buttons["trip-from"].exists)
    }

    /// The whole point of the booking screen: it takes money.
    ///
    /// The sheet used to be handed to SwiftUI as state and presented by
    /// `.paymentSheet(isPresented:)` from inside a `.background { if let
    /// sheet ... }`, so the presenter was installed in the same update that
    /// already had the binding true. There was no false→true edge left to
    /// observe, nothing appeared, and the customer sat on the booking screen
    /// forever. Nothing about that shows up in a build log or a unit test —
    /// only driving the button does.
    func testBookingPresentsThePaymentSheet() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))

        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()

        // Before the price list arrives there is nothing to quote; once it has,
        // laundry opens at the shop's minimum. Either way, never a Continue
        // without a price on it.
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND NOT label CONTAINS '$'")).firstMatch.exists,
            "an unpriced bag must not reach checkout"
        )
        guard pickFirstGarment(in: app) else {
            throw XCTSkip("this shop published no price list; run scripts/seed.mjs")
        }

        // "Book a pickup" opened this flow; the continue button carries the
        // whole price, which is what tells the two apart.
        let proceed = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'"))
            .firstMatch
        XCTAssertTrue(proceed.waitForExistence(timeout: 15), "booking must offer a priced continue button")
        proceed.tap()

        // The bill, before any money moves. One charge covers the cleaning and
        // the couriers, so both have to be on screen before the card is taken.
        // The title is a static text, not a navigation bar: the screen draws
        // its own header so the total can sit as high as possible, above
        // whatever height Stripe decides its sheet should be.
        XCTAssertTrue(app.staticTexts["Checkout"].waitForExistence(timeout: 10),
                      "continuing must reach an itemised checkout, not a charge")
        let pay = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Place Order' AND label CONTAINS '$'"))
            .firstMatch
        XCTAssertTrue(pay.waitForExistence(timeout: 5), "checkout must offer a priced place-order button")
        attach(app, "checkout")
        pay.tap()

        // Stripe mints the intent and loads the sheet over the network, so this
        // is slow by nature. It either arrives or the flow is dead — which is
        // precisely the failure being guarded.
        // Stripe's own button, which still says "Pay $" — the app's button is
        // the one that now says "Place Order".
        let payButton = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Pay $'"))
            .firstMatch
        let appeared = payButton.waitForExistence(timeout: 45)
            || app.textFields["Card number"].waitForExistence(timeout: 5)
            || app.staticTexts["Card information"].waitForExistence(timeout: 5)
        attach(app, "payment-sheet")

        // Stripe's sheet grows from the bottom by an amount only Stripe decides,
        // so the bill lives at the top of a screen of its own. It has to still
        // be readable with the sheet up — that is the whole reason checkout is
        // not a card floating over the map.
        XCTAssertTrue(
            app.staticTexts["TOTAL"].waitForExistence(timeout: 10),
            "the itemised total must be visible behind the payment sheet"
        )
        XCTAssertTrue(
            app.staticTexts["Delivery Fee"].exists,
            "the bill must name the transport line, not just a total"
        )

        XCTAssertTrue(
            appeared,
            "payment sheet never presented. Buttons: "
                + app.buttons.allElementsBoundByIndex.prefix(10).map(\.label).joined(separator: " | ")
                + " · texts: "
                + app.staticTexts.allElementsBoundByIndex.prefix(10).map(\.label).joined(separator: " | ")
        )
    }

    /// Checkout is where the order is finished, not just read.
    ///
    /// It used to be a receipt: every choice on it — the tier, the door, the
    /// bag, the shop — could only be corrected by backing out to the booking
    /// screen, which discards the draft that was built. This drives the time
    /// choice and checks the tier is not re-offered: the tier is picked on the
    /// booking screen, and a second toggle here read as a dead control.
    func testCheckoutOffersTimeWithoutReofferingTheTier() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))

        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()

        guard pickFirstGarment(in: app) else {
            throw XCTSkip("this shop published no price list; run scripts/seed.mjs")
        }

        let proceed = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'"))
            .firstMatch
        XCTAssertTrue(proceed.waitForExistence(timeout: 15))
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Checkout"].waitForExistence(timeout: 10))

        // The tier is chosen on the booking screen. Checkout used to repeat it
        // as a Delivery/Pickup toggle that read as dead, so it must stay gone.
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delivery.'")).firstMatch.exists,
            "checkout must not re-offer the tier the booking screen already chose"
        )
        attach(app, "checkout-top")

        // A swipe in from the left edge goes back to the booking, with the
        // order still on it (owner, 2026-12-10), and Continue comes back here.
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.45))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45)))
        XCTAssertTrue(app.buttons["option-delivery"].waitForExistence(timeout: 10),
                      "swiping in from the left edge should return to the booking")
        XCTAssertTrue(proceed.waitForExistence(timeout: 10), "the order is still on the booking")
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Checkout"].waitForExistence(timeout: 10))

        // The time the driver is asked for is a choice, not a stamp. Every
        // booking used to be "now" whatever the customer wanted.
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Now' AND label CONTAINS 'min wait'")).firstMatch.exists,
            "checkout must offer the next available driver, with the wait near this door"
        )
        let schedule = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Schedule'")).firstMatch
        XCTAssertTrue(schedule.exists, "checkout must offer a scheduled slot")
        schedule.tap()
        XCTAssertTrue(
            app.navigationBars["Pickup time"].waitForExistence(timeout: 5),
            "the schedule card must open a slot picker"
        )
        // Day, time and AM/PM in large type; tapping one rolls a wheel of its
        // values up at the bottom of the sheet, and picking one puts the wheel
        // away (owner, 2026-12-14, after a date-of-birth picker in a screen
        // recording; then "put the time picker at the bottom").
        for field in ["schedule-day", "schedule-time", "schedule-period"] {
            XCTAssertTrue(app.buttons[field].exists, "\(field) should be on the picker")
        }
        let period = app.buttons["schedule-period"]
        let other = (period.value as? String) == "AM" ? "PM" : "AM"
        period.tap()
        let wheelRow = app.descendants(matching: .any)[other].firstMatch
        XCTAssertTrue(wheelRow.waitForExistence(timeout: 5), "tapping AM/PM should roll out its wheel")
        XCTAssertGreaterThan(wheelRow.frame.minY, period.frame.maxY, "the wheel rolls up below the fields, not beside them")
        attach(app, "schedule-wheel")
        wheelRow.tap()
        XCTAssertTrue(wheelRow.waitForNonExistence(timeout: 5), "picking a value should put the wheel away")
        XCTAssertTrue(app.staticTexts["schedule-caption"].exists, "the picked time is said in words")
        attach(app, "schedule-picked")
        app.buttons["Cancel"].tap()

        // The money half, below the fold. Every line the customer is being
        // charged has to be reachable on the screen that takes the card — the
        // hold especially, because Stripe's own sheet will show that figure and
        // meeting it there for the first time reads as an overcharge.
        app.swipeUp()
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["TOTAL"].waitForExistence(timeout: 5),
                      "checkout must total the bill")
        XCTAssertTrue(app.staticTexts["Delivery Fee"].exists,
                      "checkout must name the transport line")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'held, not charged'")).firstMatch.exists,
            "the hold must be explained before the card is taken, not after"
        )
        attach(app, "checkout-money")
    }

    /// Apple Pay is visible on a device with no card in Wallet.
    ///
    /// Version 1.0 was rejected twice under guideline 2.1 — "the app binary
    /// includes the PassKit framework ... we were unable to verify any
    /// integration of Apple Pay" — because the checkout asked PassKit whether a
    /// card was provisioned and, on the review iPad, hid every trace of Apple
    /// Pay when the answer was no. Review notes cannot fix that: they described
    /// a row the reviewer's device was never going to show.
    ///
    /// Run against a checkout told it has no card in Wallet, which is the
    /// review device: if Apple Pay can be found here, so can App Review.
    func testApplePayIsOfferedOnADeviceWithNoWalletCard() throws {
        let app = launch(signedIn: true, walletEmpty: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()

        guard pickFirstGarment(in: app) else {
            throw XCTSkip("this shop published no price list; run scripts/seed.mjs")
        }
        let proceed = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'"))
            .firstMatch
        XCTAssertTrue(proceed.waitForExistence(timeout: 15))
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Checkout"].waitForExistence(timeout: 10))

        app.swipeUp()
        let paymentRow = app.buttons
            .matching(NSPredicate(format: "label CONTAINS 'Apple Pay'")).firstMatch
        XCTAssertTrue(
            paymentRow.waitForExistence(timeout: 10),
            "checkout must name Apple Pay even with no card in Wallet — App Review's device has none"
        )
        attach(app, "checkout-apple-pay-row")

        paymentRow.tap()
        XCTAssertTrue(app.navigationBars["Payment"].waitForExistence(timeout: 5))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Apple Pay'")).firstMatch.exists,
            "the payment sheet has to say Apple Pay is taken"
        )
        // PassKit's own control, which is the part a reviewer can recognise
        // without taking anyone's word for it.
        XCTAssertTrue(
            app.buttons["Set up Apple Pay"].waitForExistence(timeout: 5),
            "a device with no Wallet card must be offered Apple Pay setup"
        )
        attach(app, "payment-methods-apple-pay-setup")
        app.buttons["Done"].tap()
    }

    /// What the screen says once the bag is at the shop.
    ///
    /// It used to lead with the pickup window, which by then is a time the
    /// customer already watched happen, and told them to call the cleaner
    /// without giving them the number. Both are the same failure: a screen
    /// that is accurate and answers nothing.
    func testAtTheCleanerItSaysWhenItIsReadyAndHowToCallTheShop() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.openActivity()

        // Prefer an order that is actually at the shop, because that is where
        // the two rows swap over. Any order still proves the rest: the seeded
        // data does not always have one parked there, and a test that only
        // skips guards nothing. Matched by status text rather than by position
        // — the first button in the scroll view is "Book a pickup", and tapping
        // that asserts against the address form instead.
        let atCleaner = app.buttons.containing(
            NSPredicate(format: "label CONTAINS[c] 'At the cleaner' OR label CONTAINS[c] 'counting your items'")
        ).firstMatch
        let anyOrder = app.buttons.matching(identifier: "order-card").containing(
            NSPredicate(format: "label CONTAINS[c] 'cleaner' OR label CONTAINS[c] 'Pickup scheduled'")
        ).firstMatch
        let card = atCleaner.waitForExistence(timeout: 10) ? atCleaner : anyOrder
        guard card.waitForExistence(timeout: 10) else {
            throw XCTSkip("no seeded order to open — run scripts/seed.mjs first")
        }
        card.tap()
        sleep(3)

        let labels = app.staticTexts.allElementsBoundByIndex.map(\.label)
        let onScreen = labels.prefix(14).joined(separator: " | ")
        // Read off the detail screen rather than off the card: a card's own
        // label is an aggregate of its children and not reliably the status.
        let isAtCleaner = labels.contains("At the cleaner")

        if isAtCleaner {
            XCTAssertFalse(
                labels.contains("Pickup window"),
                "the courier already delivered it; that window is in the past. On screen: \(onScreen)"
            )
        }

        // The two rows answer the same question at different times, so exactly
        // one of them can be right. Both at once is the bug in its earlier
        // form, still on screen.
        XCTAssertFalse(
            labels.contains("Pickup window") && labels.contains("Ready by"),
            "a pickup window and a ready estimate contradict each other: \(onScreen)"
        )

        // "Ready by" is legitimately absent when the server has no estimate —
        // an older order, or one whose shop has not been reached. What is not
        // allowed is a row that shows a single minute as though the shop had
        // promised one.
        if labels.contains("Ready by") {
            XCTAssertTrue(
                labels.contains { $0.contains("~") && $0.contains("–") },
                "'Ready by' must read as a window: \(onScreen)"
            )
        }

        // The bug this was written for: the screen named the shop and stopped
        // there, telling the customer to call someone it gave them no way to
        // call. So the rule under test is not "a number is on screen" — it is
        // that a number on screen is always a tappable one.
        //
        // Asserted that way round deliberately. It used to demand the call row
        // unconditionally, which made it a test of the seed data as much as of
        // the app: the moment the live partner's `cleaners.phone` was cleared
        // (it held a personal mobile number), this failed on a screen that was
        // behaving exactly as designed. A shop that has given us no number is a
        // real state the app has to render, and rendering it as nothing is the
        // right answer.
        //
        // Rendered as a Link, which lands in either collection depending on how
        // SwiftUI exposes it, so ask for anything carrying the label.
        let call = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH 'Call '"))
            .firstMatch
        let phoneShaped = try! NSRegularExpression(pattern: "\\(\\d{3}\\) \\d{3}-\\d{4}")
        let deadNumber = labels.first { label in
            phoneShaped.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)) != nil
        }
        if let deadNumber {
            XCTAssertTrue(
                call.waitForExistence(timeout: 8),
                "\(deadNumber) is on screen but nothing dials it — a number the customer "
                    + "cannot tap is the bug this test exists for. Buttons: "
                    + app.buttons.allElementsBoundByIndex.prefix(10).map(\.label).joined(separator: " | ")
                    + " · links: "
                    + app.links.allElementsBoundByIndex.prefix(6).map(\.label).joined(separator: " | ")
                    + " · texts: \(onScreen)"
            )
        } else {
            XCTAssertFalse(
                call.exists,
                "there is a call affordance but no number behind it: \(onScreen)"
            )
        }
        attach(app, "at-cleaner-detail")
    }

    func testCancelIsOfferedAndConfirmed() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.openActivity()

        // Matched on the card id as well as its text: Activity's Rebook
        // buttons name the cleaner too.
        let card = app.buttons.matching(identifier: "order-card").containing(
            NSPredicate(format: "label CONTAINS[c] 'cleaner' OR label CONTAINS[c] 'Pickup scheduled'")
        ).firstMatch
        guard card.waitForExistence(timeout: 10) else {
            throw XCTSkip("no seeded order to open — run scripts/seed.mjs")
        }
        card.tap()
        sleep(3)

        // Confirm we actually reached a detail screen before asserting about
        // its contents; otherwise a failed tap reads as a missing feature.
        // The title no longer distinguishes them — both screens say "Crease" —
        // so this asks for a row only the detail screen draws.
        XCTAssertTrue(
            app.staticTexts["Service"].waitForExistence(timeout: 8),
            "tapping an order should push its detail screen"
        )

        // Cancellation is gated on physical custody. Before a courier holds
        // the bag there must be a button; after, there must be an explanation.
        // A screen offering neither is the bug this guards.
        let cancelButton = app.buttons["Cancel this pickup"]
        if cancelButton.waitForExistence(timeout: 8) {
            cancelButton.tap()

            // confirmationDialog presents as an action sheet, whose buttons are
            // children of the sheet rather than of the app. Querying app.buttons
            // alone finds nothing and reads as "no confirmation was shown".
            sleep(2)
            attach(app, "cancel-dialog")

            // Presented as a popover on current iOS, which deliberately drops
            // the cancel-role button — dismissal is a tap outside. So assert
            // what is actually on screen: the destructive action, and the
            // sentence telling the customer whether this will cost them.
            XCTAssertNotNil(
                button("Cancel pickup", in: app),
                "cancelling is irreversible, so it must be confirmed"
            )
            // The wording moved when the courier fee started being taken at
            // booking: "you won't be charged" is only true of a draft now, and
            // the rest depends on how far the order got. What must not change
            // is that the dialog says which of them this is — a refund, a
            // cancellation fee, or a fee that is already spent.
            let explained = app.staticTexts.allElementsBoundByIndex.contains {
                $0.label.contains("costs you nothing")
                    || $0.label.contains("comes back to you")
                    || $0.label.contains("that trip is charged")
                    || $0.label.contains("isn't refunded automatically")
                    || $0.label.contains("cancellation fee is kept")
            }
            XCTAssertTrue(explained, "the confirmation must say whether cancelling costs anything")
            attach(app, "cancel-confirm")

            // Dismiss without cancelling: tap well away from the popover.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92)).tap()
        } else {
            let labels = app.staticTexts.allElementsBoundByIndex.map(\.label)
            let explained = labels.contains {
                $0.contains("no longer be cancelled")
                    || $0.contains("with a driver")
                    || $0.contains("at the shop")
                    || $0.contains("Cleaning has started")
            }
            XCTAssertTrue(
                explained,
                "no cancel button and no reason. On screen: \(labels.prefix(8).joined(separator: " | "))"
            )
        }
    }

    // MARK: - Screens the coverage gate found no test opening (2026-10-03)

    /// A finished order asks one thing: when to deliver, as soon as possible or
    /// in a window. The ready card opens the sheet, and "Not now" leaves
    /// without booking anything.
    func testAReadyOrderOffersADeliveryTime() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.openActivity()
        // Fails rather than skips: ios-gates.sh seeds a ready order every run.
        let ready = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'ready' AND label != 'Book a pickup'")).firstMatch
        guard ready.waitForExistence(timeout: 15) else {
            XCTFail("no ready order on the list: " + app.buttons.allElementsBoundByIndex.prefix(8).map(\.label).joined(separator: " | "))
            return
        }
        ready.tap()
        let choose = app.buttons["Choose a delivery time"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10), "a ready order must offer a delivery time")
        choose.tap()
        XCTAssertTrue(app.navigationBars["Delivery time"].waitForExistence(timeout: 10),
                      "the delivery-time sheet should open")
        XCTAssertTrue(app.staticTexts["When should we bring it back?"].exists)
        // Both ways to get it back (owner, 2026-12-10): the next driver free,
        // or a window. Schedule shows the days and windows.
        XCTAssertTrue(app.buttons["delivery-asap"].exists, "as soon as possible must be offered")
        let schedule = app.buttons["delivery-schedule"]
        XCTAssertTrue(schedule.exists, "scheduling must be offered")
        schedule.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Morning' OR label BEGINSWITH 'Afternoon' OR label BEGINSWITH 'Evening'")).firstMatch.waitForExistence(timeout: 5),
                      "Schedule should show the delivery windows")
        attach(app, "schedule-delivery")
        app.buttons["Not now"].tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 10), "Not now returns to the order without booking")
    }

    /// A typed (not saved) address goes through the pin step, where the
    /// customer puts the pin on the right door before booking.
    func testATypedAddressAsksForThePickupPoint() {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let field = app.textFields["Street address"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()   // also lets the interruption monitor answer the location prompt
        field.typeText("1 Hanson Pl")
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Hanson'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15), "address search should suggest the typed street")
        result.tap()
        XCTAssertTrue(app.staticTexts["Set your pickup point"].waitForExistence(timeout: 15),
                      "a typed address should open the pin step")
        sleep(2)   // the column that filled the screen has lifted off it
        attach(app, "pin-after-column")
        XCTAssertTrue(app.buttons["Confirm pickup point"].exists)
        // The pin is the answer; no street address is shown on this screen.
        XCTAssertFalse(app.staticTexts["pin-address"].exists, "the pin screen should not show an address")
        attach(app, "pin-confirm")
        // Swiping in from the left edge goes back one step, to the search
        // (owner, 2026-12-14), not out of the booking.
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.45))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.45)))
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10),
                      "an edge swipe on the pin step should return to the address search")
        XCTAssertFalse(app.buttons["Confirm pickup point"].exists)
    }

    /// Meeting the driver across the street (owner, 2026-12-28), on the way to
    /// the cleaner: offered on the pin step, switchable both ways, and shown on
    /// the bill. Fixed routes, since the real saving moves with traffic.
    func testCrossingTheStreetIsOfferedOnThePinStep() {
        let app = launch(signedIn: false, extra: ["-uiTestMeetingTip"])
        let browse = app.buttons["Browse without an account"]
        XCTAssertTrue(browse.waitForExistence(timeout: 15))
        browse.tap()
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 10))
        app.buttons["Book a pickup"].tap()
        let field = app.textFields["Street address"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("854 Atlantic Ave")
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] '854 Atlantic'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        result.tap()

        let toggle = app.buttons["meeting-switch"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 25), "a quicker side of the street should be offered")
        XCTAssertTrue(toggle.label.contains("save 3 min"), toggle.label)
        sleep(2)
        attach(app, "meet-pickup-0-door")
        toggle.tap()
        let there = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '546 Clinton Ave'")).firstMatch
        XCTAssertTrue(there.waitForExistence(timeout: 5) || app.otherElements.matching(NSPredicate(format: "label CONTAINS '546 Clinton Ave'")).firstMatch.exists)
        XCTAssertEqual(toggle.label, "Use my door instead")
        sleep(3)   // the camera settles; the choice must survive it
        XCTAssertEqual(toggle.label, "Use my door instead", "moving the camera to the spot must not undo it")
        attach(app, "meet-pickup-1-across")
        toggle.tap()
        XCTAssertTrue(toggle.label.contains("save 3 min"), "and back to the door")
        sleep(2)
        toggle.tap()
        sleep(2)

        app.buttons["Confirm pickup point"].tap()
        XCTAssertTrue(pickFirstGarment(in: app))
        let proceed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'")).firstMatch
        XCTAssertTrue(proceed.waitForExistence(timeout: 15))
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Checkout"].waitForExistence(timeout: 10))
        let any = app.descendants(matching: .any)
        XCTAssertTrue(any.matching(NSPredicate(format: "label CONTAINS 'Meet the driver at 546 Clinton Ave'")).firstMatch.waitForExistence(timeout: 5),
                      "the bill says where to meet the driver")
        XCTAssertTrue(any.matching(NSPredicate(format: "label CONTAINS '854 Atlantic'")).firstMatch.exists,
                      "and the address is still the door")
        XCTAssertFalse(any.matching(NSPredicate(format: "label CONTAINS 'Meet at my door'")).firstMatch.exists,
                       "the bill must not name two meeting places")
        attach(app, "meet-pickup-2-checkout")
    }

    /// The same, for the drive home. Closed without booking.
    func testMeetingTheDriverNearbyIsOfferedOnDelivery() {
        let app = launch(signedIn: true, extra: ["-uiTestMeetingTip"])
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.openActivity()
        let ready = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'ready' AND label != 'Book a pickup'")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 15), "the gates seed a ready order")
        ready.tap()
        let choose = app.buttons["Choose a delivery time"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.tap()
        let card = app.buttons["meeting-card"]
        XCTAssertTrue(card.waitForExistence(timeout: 15), "a quicker meeting place should be offered")
        attach(app, "meet-delivery-0-offer")
        card.tap()
        XCTAssertTrue(app.staticTexts["Where should we meet you?"].waitForExistence(timeout: 10))
        sleep(2)
        attach(app, "meet-delivery-1-door")
        app.buttons["meeting-switch"].tap()
        sleep(2)
        attach(app, "meet-delivery-2-across")
        app.buttons["Confirm meeting point"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Meet at 546 Clinton Ave'")).firstMatch.waitForExistence(timeout: 5),
                      "the delivery screen shows what was chosen")
        app.buttons["Not now"].tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
    }

    /// Apple rejected 1.0 under 5.1.1(v) (2026-12-26): services and prices must
    /// be open to anyone. A guest sees them all, fills a bag, reads the whole
    /// bill, and meets sign-in only at the button that places the order.
    func testAGuestSeesServicesAndPricesAndSignsInOnlyToBook() {
        let app = launch(signedIn: false)
        let browse = app.buttons["Browse without an account"]
        XCTAssertTrue(browse.waitForExistence(timeout: 15), "the first screen offers a way in without an account")
        XCTAssertLessThanOrEqual(browse.frame.maxY, app.windows.firstMatch.frame.maxY, "and it is on screen without scrolling")
        sleep(2)   // the splash lifts
        attach(app, "guest-0-sign-in")
        browse.tap()
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 10))
        attach(app, "guest-1-home")

        app.tabBars.buttons["Services"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'From $'")).firstMatch
            .waitForExistence(timeout: 5), "courier prices are on the Services tab")
        attach(app, "guest-2-services")
        app.tabBars.buttons["Activity"].tap()
        XCTAssertTrue(app.staticTexts["Your orders show up here"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Account"].tap()
        XCTAssertTrue(app.staticTexts["You're browsing as a guest"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Delete account"].exists, "nothing to delete")
        attach(app, "guest-3-account")

        app.tabBars.buttons["Home"].tap()
        app.buttons["Book a pickup"].tap()
        let field = app.textFields["Street address"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("1 Hanson Pl")
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Hanson'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        result.tap()
        let confirm = app.buttons["Confirm pickup point"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 15))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: confirm)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 15), .completed)
        confirm.tap()

        XCTAssertTrue(pickFirstGarment(in: app), "the shop's own price list loads without an account")
        attach(app, "guest-4-priced")
        let proceed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'")).firstMatch
        XCTAssertTrue(proceed.waitForExistence(timeout: 15))
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Checkout"].waitForExistence(timeout: 10))
        let book = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sign in to book'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 5), "the whole bill shows before sign-in is asked for")
        attach(app, "guest-5-checkout")
        book.tap()
        XCTAssertTrue(app.buttons["Continue with email"].waitForExistence(timeout: 5))
        attach(app, "guest-6-sign-in-to-book")

        // Signing in lands back on the same bill, now with a real button.
        guard let password = ProcessInfo.processInfo.environment["UITEST_PASSWORD"], !password.isEmpty else {
            app.buttons["Not now"].tap()
            XCTAssertTrue(app.staticTexts["Checkout"].waitForExistence(timeout: 5))
            return
        }
        app.buttons["Continue with email"].tap()
        let email = app.textFields["Email"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("testcustomer@crease.local")
        app.secureTextFields["Password"].tap()
        app.secureTextFields["Password"].typeText(password)
        app.buttons["Sign In"].tap()
        let place = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Place Order'")).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 20), "the bag survives signing in")
        XCTAssertTrue(app.staticTexts["Checkout"].exists)
        sleep(2)
        attach(app, "guest-7-signed-in")
    }

    /// Quick add: words become steppers, and the photo tools are offered.
    /// Uses the shop's weighed line, the one every seeded shop sells.
    func testQuickAddFillsTheOrderFromWords() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()

        guard openOrderSheet(in: app) else {
            throw XCTSkip("this shop published no price list; run scripts/seed.mjs")
        }
        XCTAssertTrue(app.buttons["Scan clothes"].exists, "the order sheet should offer clothes scanning")
        XCTAssertTrue(app.buttons["Care label"].exists, "the order sheet should offer care-label reading")

        let field = app.textFields["Describe your order"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("15 lbs of laundry")
        app.buttons["Fill in"].tap()
        let result = app.staticTexts["smart-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 15), "filling in should say what it did")
        XCTAssertTrue(result.label.contains("Added"), "got: \(result.label)")
        attach(app, "quick-add")
        app.buttons["Done"].tap()

        let proceed = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'"))
            .firstMatch
        XCTAssertTrue(proceed.waitForExistence(timeout: 15))
        proceed.tap()
        XCTAssertTrue(app.staticTexts["Checkout"].waitForExistence(timeout: 10))
        let photos = app.staticTexts["Photos for the shop"]
        app.swipeUp()
        XCTAssertTrue(photos.waitForExistence(timeout: 5), "checkout should offer photos for the shop")
        XCTAssertTrue(app.buttons["Handoff photo"].exists)
        XCTAssertTrue(app.buttons["Stain"].exists)
        attach(app, "checkout-photos")
    }

    /// A returning customer's usual, one tap from home, opens a prefilled booking.
    func testTheUsualOrderIsOneTapFromHome() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        let usual = app.buttons["usual-order"]
        guard usual.waitForExistence(timeout: 15) else {
            throw XCTSkip("no usual: the test customer needs two paid orders at an ACTIVE shop (its history is at Bedford, which is switched off)")
        }
        attach(app, "usual-card")
        usual.tap()
        let proceed = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'"))
            .firstMatch
        XCTAssertTrue(proceed.waitForExistence(timeout: 20), "the usual should open with its lines already priced")
        attach(app, "usual-booking")
    }

    /// Weight from a photo: the estimate screen opens from Quick add and its
    /// answer lands in the wash & fold stepper.
    func testAPhotoWeightEstimateSetsTheBag() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book a pickup"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()
        guard openOrderSheet(in: app) else {
            throw XCTSkip("this shop published no price list; run scripts/seed.mjs")
        }
        let estimateButton = app.buttons["Estimate weight from a photo"]
        guard estimateButton.waitForExistence(timeout: 5) else {
            throw XCTSkip("this shop sells nothing by the pound")
        }
        estimateButton.tap()
        XCTAssertTrue(app.navigationBars["Estimate weight"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["weight-estimate"].waitForExistence(timeout: 5))
        attach(app, "weight-estimate")
        let use = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Use ' AND label ENDSWITH ' lb'")).firstMatch
        XCTAssertTrue(use.exists)
        use.tap()
        let result = app.staticTexts["smart-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertTrue(result.label.hasPrefix("Set to"), "got: \(result.label)")
    }

    // MARK: - Ride-hailing layout (2026-10-08)

    /// Every tab opens its own screen, and the account controls that used to
    /// hide in a menu are on the Account tab.
    func testTheTabsOpenTheirScreens() {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        attach(app, "tab-home")

        XCTAssertTrue(app.selectTab("Services"))
        XCTAssertTrue(app.navigationBars["Services"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Get it cleaned"].exists)
        attach(app, "tab-services")

        XCTAssertTrue(app.selectTab("Activity"))
        XCTAssertTrue(app.navigationBars["Activity"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Upcoming"].exists)
        attach(app, "tab-activity")

        XCTAssertTrue(app.selectTab("Account"))
        XCTAssertTrue(app.buttons["Sign out"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Delete account"].exists)
        XCTAssertTrue(app.buttons["Download my data"].exists)
        attach(app, "tab-account")

        XCTAssertTrue(app.selectTab("Home"))
        XCTAssertTrue(app.buttons["Book a pickup"].waitForExistence(timeout: 10))
    }

    /// A tier tile on Services opens the booking with that tier already chosen.
    func testAServiceTileCarriesIntoTheBooking() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.selectTab("Services"))
        // By id: Home stays loaded behind this tab and has its own Pickup only tile.
        let tile = app.buttons["service-tile-pickup_only"]
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()
        let delivery = app.buttons["option-delivery"]
        XCTAssertTrue(delivery.waitForExistence(timeout: 15))
        XCTAssertTrue(delivery.label.contains("Pickup only"), delivery.label)
        delivery.tap()
        let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pickup only'")).firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 15))
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: option)
        XCTAssertEqual(XCTWaiter().wait(for: [selected], timeout: 5), .completed,
                       "the tier picked on Services should open selected")
        sleep(2)   // the camera frames the trip and the Comet starts
        attach(app, "booking-from-tile")
    }

    /// "Later" asks for the time first, then the address, like the ride apps.
    func testLaterAsksForATimeFirst() {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Schedule a pickup for later"].tap()
        XCTAssertTrue(app.navigationBars["Pickup time"].waitForExistence(timeout: 10))
        attach(app, "later-time")
        // The time wheel: tap the field, the wheel rolls out; tap the field
        // again and it goes away, leaving the time it shows.
        let time = app.buttons["schedule-time"]
        XCTAssertTrue(time.exists)
        time.tap()
        let halfHours = app.buttons.matching(NSPredicate(format: "label MATCHES '^[0-9]{1,2}:[0-9]{2}$'"))
        XCTAssertTrue(halfHours.firstMatch.waitForExistence(timeout: 5), "the time wheel should roll out")
        XCTAssertGreaterThanOrEqual(halfHours.count, 3, "the wheel shows the half hours either side")
        XCTAssertGreaterThan(halfHours.firstMatch.frame.minY, app.buttons["schedule-period"].frame.maxY,
                             "the time wheel sits at the bottom, under the fields")
        sleep(1)   // let it settle for the picture
        attach(app, "later-time-wheel")
        time.tap()
        // Set lives at the bottom with everything else, under the fields.
        let set = app.buttons["schedule-set"]
        XCTAssertGreaterThan(set.frame.minY, time.frame.maxY, "Set sits at the bottom, below the fields")
        set.tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Book a pickup"].waitForExistence(timeout: 10))
    }

    /// Rebook on a past order opens a booking with its shop and bag prefilled.
    func testRebookFromActivity() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.selectTab("Activity"))
        let rebook = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rebook'")).firstMatch
        guard rebook.waitForExistence(timeout: 15) else {
            throw XCTSkip("no past order with itemised lines to rebook; run scripts/seed.mjs")
        }
        rebook.tap()
        let proceed = app.buttons
            .matching(NSPredicate(format: "label BEGINSWITH 'Continue' AND label CONTAINS '$'"))
            .firstMatch
        XCTAssertTrue(proceed.waitForExistence(timeout: 20), "a rebook should open with its lines already priced")
        attach(app, "rebook-booking")
    }

    /// The service tapped on Home is the service on the booking screen — even
    /// when the shop has no price for it, which it says instead of quietly
    /// booking wash & fold (owner, 2026-10-08).
    func testTheServiceTappedOnHomeStaysChosen() throws {
        let app = launch(signedIn: true)
        XCTAssertTrue(app.navigationBars["Crease"].waitForExistence(timeout: 20))
        app.buttons["Book Dry cleaning"].tap()
        XCTAssertTrue(app.navigationBars["Pickup address"].waitForExistence(timeout: 10))
        let home = app.buttons.containing(.staticText, identifier: "Home").firstMatch
        guard home.waitForExistence(timeout: 8) else {
            app.buttons["Cancel"].tap()
            throw XCTSkip("no saved address seeded; run scripts/seed.mjs")
        }
        home.tap()

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Dry cleaning'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the booking should still say Dry cleaning")
        // Not the Services tab's tiles: iOS 26 keeps that tab loaded behind the
        // booking, and since the 2026-11-06 redesign their pictures are hidden
        // from VoiceOver, so a tile's label now starts with its service name.
        let switched = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Wash & fold' AND NOT (identifier BEGINSWITH 'service-tile')")).firstMatch
        XCTAssertFalse(switched.exists,
                       "the booking switched the service the customer picked: \(switched.exists ? switched.label : "")")
        attach(app, "dry-cleaning-kept")

        let unavailable = app.buttons["Dry cleaning isn't offered here"]
        guard unavailable.waitForExistence(timeout: 5) else { return }   // this shop sells it
        unavailable.tap()
        let switchTo = app.buttons["Switch to Wash & fold"]
        guard let choice = button("Switch to Wash & fold", in: app) ?? (switchTo.exists ? switchTo : nil) else {
            return XCTFail("the not-offered dialog should offer what the shop does sell")
        }
        choice.tap()
        let washRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Wash & fold'")).firstMatch
        XCTAssertTrue(washRow.waitForExistence(timeout: 5), "switching should be one tap")

        // And back again from the service sheet, which lists every service
        // even when the shop prices only one.
        XCTAssertTrue(openOrderSheet(in: app))
        let dry = app.buttons["Dry cleaning"]
        XCTAssertTrue(dry.waitForExistence(timeout: 5), "the sheet should offer Dry cleaning to switch to")
        for attempt in 0..<3 where !dry.isSelected {
            if attempt == 0 { dry.tap() } else { dry.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: dry)], timeout: 2)
        }
        XCTAssertTrue(dry.isSelected)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS \"doesn't offer dry cleaning\"")).firstMatch
            .waitForExistence(timeout: 5) || app.otherElements.matching(NSPredicate(format: "label CONTAINS \"doesn't offer dry cleaning\"")).firstMatch.exists,
            "the sheet should say the shop doesn't price dry cleaning")
        attach(app, "sheet-dry-cleaning-not-offered")
        XCTAssertFalse(app.staticTexts["One service per order"].exists,
                       "an unpriced service holds nothing, so nothing clashes with it")
        XCTAssertTrue(app.buttons["Done"].isEnabled, "Done must not be blocked on an unpriced service")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Dry cleaning isn't offered here"].waitForExistence(timeout: 5),
                      "the booking should carry the switch back to Dry cleaning")
    }
}

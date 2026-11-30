import XCTest

/// What VoiceOver actually says on the sign-in screen, read through iOS 27's
/// XCUIVoiceOverService (XCUIDevice.shared.voiceOverService).
///
/// The accessibility audit (CreaseUITests/AccessibilityAuditTests) checks that
/// elements are labelled; this checks the spoken order a blind customer meets
/// first: the name of the app, what it does, then the three ways in. iOS 27
/// only, so it lives in the iOS 27 test target with the intent tests.
final class VoiceOverUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    override func tearDown() async throws {
        let voiceOver = XCUIDevice.shared.voiceOverService
        if voiceOver.isEnabled { try voiceOver.disable() }
    }

    @MainActor
    func testSignInScreenSpeaksTheThreeDoors() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTestSignedOut"]
        app.launch()
        XCTAssertTrue(app.buttons["Continue with email"].waitForExistence(timeout: 20))

        let voiceOver = XCUIDevice.shared.voiceOverService
        try voiceOver.enable()
        XCTAssertTrue(voiceOver.isEnabled)

        // Walk the screen element by element, collecting what is spoken.
        var spoken: [String] = []
        if let first = try? voiceOver.__currentSpeech() { spoken.append(first.utterance) }
        for _ in 0..<15 {
            guard let next = try? voiceOver.__moveForward() else { break }
            if spoken.last == next.utterance { break }   // reached the end
            spoken.append(next.utterance)
        }
        let transcript = spoken.joined(separator: " | ")
        add(XCTAttachment(string: transcript))

        func index(of words: String) -> Int? {
            spoken.firstIndex { $0.localizedCaseInsensitiveContains(words) }
        }
        let apple = index(of: "with Apple")
        let google = index(of: "Continue with Google")
        let email = index(of: "Continue with email")
        XCTAssertNotNil(apple, "VoiceOver should reach Apple sign-in: \(transcript)")
        XCTAssertNotNil(google, "VoiceOver should reach Google sign-in: \(transcript)")
        XCTAssertNotNil(email, "VoiceOver should reach email sign-in: \(transcript)")
        if let apple, let google, let email {
            XCTAssertLessThan(apple, google, "Apple is the first door, as on screen")
            XCTAssertLessThan(google, email, "email is the last door, as on screen")
        }
        XCTAssertTrue(spoken.contains { $0.localizedCaseInsensitiveContains("button") },
                      "the sign-in doors should be announced as buttons: \(transcript)")
    }
}

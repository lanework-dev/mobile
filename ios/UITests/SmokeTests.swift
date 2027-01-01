import XCTest

/// The smoke set: pair with the SAS screen and land on the Assistant home. The app is
/// the Dev build launched with `-lanework-ui-test` (in-memory stores, see
/// `App/UITestEnvironment.swift`); the desktop is ``MockDesktop`` in this process.
///
/// The screens are found by their visible text and by the `pairing.*` identifiers, so these
/// tests do not depend on the Assistant and transcript views' internals. The mock desktop does not
/// simulate `assistant.open`, so the chat itself is covered by the package tests.
@MainActor
final class SmokeTests: XCTestCase {
    private var mock: MockDesktop!
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        mock = try MockDesktop()
        try mock.start()
        app = XCUIApplication()
        app.launchArguments = ["-lanework-ui-test"]
    }

    override func tearDown() async throws {
        app?.terminate()
        mock?.stop()
    }

    /// The SAS on the phone is the one the mock (the Mac) derived from the same code, key and pin.
    func testPairingShowsTheSameSixDigitsAsTheMac() throws {
        try startPairing()
        let shown = app.staticTexts["pairing.sas"]
        XCTAssertTrue(shown.waitForExistence(timeout: 20), "the SAS screen did not appear")
        let expected = try XCTUnwrap(eventually { self.mock.shownSAS }, "the mock saw no pair request")
        // VoiceOver label: "123, 456".
        XCTAssertEqual(shown.label.replacingOccurrences(of: ",", with: ""), expected)

        mock.allowPairing()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 20), "no Assistant home after Allow")
    }

    /// The mock names no `assistant` capability, so Home shows its "not available" state: the
    /// Assistant screen is what a paired phone opens on, with no Sessions list in between.
    func testPairedPhoneOpensOnTheAssistantHome() throws {
        try pairAndAllow()
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 30), "no Assistant home after Allow")
        XCTAssertTrue(app.staticTexts["Assistant is not available"].waitForExistence(timeout: 30))
    }

    /// "Scan QR" opens the scanner (or asks for the camera). A tap that never reaches the button, as a
    /// gesture on the surrounding Form once did, leaves the pairing screen as it was.
    func testScanQRButtonOpensTheScanner() throws {
        app.launch()
        let scan = app.buttons["Scan QR"]
        XCTAssertTrue(scan.waitForExistence(timeout: 30), "the pairing screen did not appear")
        let monitor = addUIInterruptionMonitor(withDescription: "Camera") { alert in
            // iOS 26 says "Allow" (and "Don’t Allow"), older iOS "OK": match each label exactly.
            let allow = alert.buttons["Allow"]
            if allow.exists { allow.tap() } else { alert.buttons["OK"].tap() }
            return true
        }
        defer { removeUIInterruptionMonitor(monitor) }
        scan.tap()
        // The camera alert can come late on a cold CI simulator, and the monitor only runs while the
        // test interacts with the app: tap again until the scanner is up or the time is out.
        let bar = app.navigationBars["Scan QR"]
        let end = Date().addingTimeInterval(40)
        while !bar.exists, Date() < end {
            app.tap()
            _ = bar.waitForExistence(timeout: 2)
        }
        let opened = bar.exists
        XCTAssertTrue(opened, "tapping Scan QR did not open the scanner")
    }

    // MARK: Steps

    private func startPairing() throws {
        app.launch()
        let field = app.textFields["pairing.link"]
        XCTAssertTrue(field.waitForExistence(timeout: 30), "the pairing screen did not appear")
        field.tap()
        field.typeText(mock.pairingLink)
        app.buttons["pairing.continue"].tap()
        let connect = app.buttons["pairing.connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 10), "the pairing link was not accepted")
        connect.tap()
    }

    private func pairAndAllow() throws {
        try startPairing()
        XCTAssertTrue(app.staticTexts["pairing.sas"].waitForExistence(timeout: 20))
        XCTAssertNotNil(eventually { self.mock.shownSAS })
        mock.allowPairing()
    }

    /// Polls `read` while the run loop runs, until it returns a value or the time is up.
    private func eventually<T>(timeout: TimeInterval = 20, _ read: () -> T?) -> T? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let value = read() { return value }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return nil
    }
}

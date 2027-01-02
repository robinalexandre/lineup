import XCTest

/// A purchase approved from its own card: the card's security code, then a code, or Face ID once it
/// is turned on in Sécurité. On the mock, whose code is 123456 and whose Face ID always answers.
final class PaymentCardTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-HubMock", "1", "-HubMockClock", "fixed", "-HubMockProof", "payment",
                "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
            ] + arguments
        app.launch()
        return app
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func outcome(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "ProofOutcome").firstMatch
    }

    private func reach(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable, "\(element) is out of reach")
    }

    func testAPurchaseRunsOnBothCodes() {
        let app = launch(["-HubTab", "assistant"])
        let pay = app.buttons["PaymentPay"].firstMatch
        XCTAssertTrue(pay.waitForExistence(timeout: 20), "no purchase waiting")
        XCTAssertFalse(app.buttons["PaymentUseCode"].exists, "Face ID is off")
        reach(pay, in: app)
        pay.tap()
        let code = app.textFields["ProofCode"].firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 10), "no code is asked")
        code.tap()
        code.typeText("123456")
        XCTAssertFalse(pay.isEnabled, "paid without the security code")
        let security = app.secureTextFields["PaymentCode"].firstMatch
        reach(security, in: app)
        security.tap()
        security.typeText("831")
        reach(pay, in: app)
        pay.tap()
        XCTAssertTrue(outcome(in: app).waitForExistence(timeout: 10), "the card does not say it is done")
    }

    func testFaceIDStandsForTheCodeAndNotForTheSecurityCode() {
        let app = launch(["-HubTab", "assistant", "-HubSheet", "settings", "-SettingsOpen", "security"])
        let control = app.switches["ProofSwitch"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 15), "no switch in Sécurité")
        control.switches.firstMatch.tap()
        let code = app.textFields["ProofCode"].firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        code.typeText("123456")
        app.buttons["ProofTurnOn"].firstMatch.tap()
        XCTAssertTrue(code.waitForNonExistence(timeout: 10))
        XCTAssertEqual(control.value as? String, "1")
        app.navigationBars["Sécurité"].buttons.firstMatch.tap()
        let close = app.navigationBars.buttons["Fermer"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()

        let pay = app.buttons["PaymentPay"].firstMatch
        XCTAssertTrue(pay.waitForExistence(timeout: 10))
        let security = app.secureTextFields["PaymentCode"].firstMatch
        XCTAssertTrue(security.waitForExistence(timeout: 10), "the security code is not asked")
        XCTAssertFalse(pay.isEnabled, "Face ID alone pays")
        XCTAssertTrue(app.buttons["PaymentUseCode"].exists, "no way to use a code instead")
        reach(security, in: app)
        security.tap()
        security.typeText("831")
        snapshot("payment-face-id")
        reach(pay, in: app)
        pay.tap()
        XCTAssertTrue(outcome(in: app).waitForExistence(timeout: 10), "the card does not say it is done")
        XCTAssertFalse(app.textFields["ProofCode"].exists)
        snapshot("payment-face-id-done")
    }
}

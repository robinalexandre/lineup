import XCTest

/// Paiements set up from its Configure sheet, step by step, up to the screen that saves the card.
/// On the mock, whose code is 123456.
final class PaymentsSetupTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func reach(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.isHittable, "\(element) is out of reach")
    }

    func testTheSetupEndsOnTheCard() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-HubMock", "1", "-HubMockClock", "fixed", "-HubMockProof", "payment", "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
            "-HubSheet", "settings", "-SettingsOpen", "features", "-SettingsConfigure", "payments",
        ]
        app.launch()
        let guide = app.buttons["configure.guide.PAYMENTS_SETUP"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 20), "no guide in the Configure sheet")
        guide.tap()

        let makeKey = app.buttons["payments-setup.key.make"].firstMatch
        XCTAssertTrue(makeKey.waitForExistence(timeout: 10))
        snapshot("payments-setup")
        makeKey.tap()
        XCTAssertTrue(app.descendants(matching: .any)["payments-setup.key.ready"].firstMatch.waitForExistence(timeout: 10))

        let start = app.buttons["payments-setup.code.start"].firstMatch
        reach(start, in: app)
        start.tap()
        XCTAssertTrue(app.buttons["payments-setup.code.open"].firstMatch.waitForExistence(timeout: 10))
        let field = app.textFields["payments-setup.code.field"].firstMatch
        reach(field, in: app)
        snapshot("payments-setup-code")
        field.tap()
        field.typeText("123456")
        let confirm = app.buttons["payments-setup.code.confirm"].firstMatch
        reach(confirm, in: app)
        confirm.tap()

        let turnOn = app.buttons["payments-setup.turn-on"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["payments-setup.code.ready"].firstMatch.waitForExistence(timeout: 10))
        reach(turnOn, in: app)
        turnOn.tap()
        let card = app.buttons["payments-setup.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 20), "payments do not run after the restart")
        snapshot("payments-setup-done")
        card.tap()
        XCTAssertTrue(app.textFields["PaymentsNumber"].firstMatch.waitForExistence(timeout: 10), "Paiements did not open")
    }
}

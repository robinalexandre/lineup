import XCTest

/// An action that needs the user's proof runs from its own card alone: a code, or Face ID once it
/// is turned on in Sécurité with a code. On the mock, whose code is 123456 and whose Face ID
/// always answers.
final class ProofCardTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ card: String, _ arguments: [String] = ["-HubTab", "assistant"], large: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            [
                "-HubMock", "1", "-HubMockClock", "fixed", "-HubMockProof", card,
                "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
            ] + arguments
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        return app
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func testATransferRunsOnARightCodeOnly() {
        let app = launch("transfer")
        let act = app.buttons["ProofAct"].firstMatch
        XCTAssertTrue(act.waitForExistence(timeout: 20), "no card that needs a proof")
        XCTAssertEqual(act.label, "Demander ce virement")
        XCTAssertTrue(app.buttons["Refuser : Demander ce virement"].exists, "Refuser does not name the action")
        XCTAssertFalse(app.buttons["ProofUseCode"].exists, "Face ID is off")
        snapshot("proof-transfer")

        act.tap()
        let field = app.textFields["ProofCode"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no code field")
        XCTAssertEqual(field.label, "Code pour : Demander ce virement")
        XCTAssertFalse(act.isEnabled, "an empty code can be sent")
        field.tap()
        field.typeText("000000")
        snapshot("proof-code")
        act.tap()
        XCTAssertTrue(element("ProofNotice", in: app).waitForExistence(timeout: 10), "a wrong code says nothing")
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertNotEqual(field.value as? String, "000000", "the wrong code stayed in the field")
        snapshot("proof-refused")

        field.tap()
        field.typeText("123456")
        act.tap()
        let done = element("ProofOutcome", in: app)
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the card does not say it is done")
        XCTAssertTrue(done.label.contains("Qonto"), done.label)
        XCTAssertFalse(app.buttons["ProofAct"].exists)
        XCTAssertFalse(app.debugDescription.contains("123456"), "the code is still on screen")
        snapshot("proof-done")
    }

    func testDecliningAsksNoCode() {
        let app = launch("door")
        let decline = app.buttons["ProofDecline"].firstMatch
        XCTAssertTrue(decline.waitForExistence(timeout: 20))
        XCTAssertEqual(app.buttons["ProofAct"].firstMatch.label, "Déverrouiller")
        decline.tap()
        let outcome = element("ProofOutcome", in: app)
        XCTAssertTrue(outcome.waitForExistence(timeout: 10))
        XCTAssertTrue(outcome.label.contains("Refusée"), outcome.label)
        snapshot("proof-declined")
    }

    func testTheCardAtALargeTextSize() {
        let app = launch("transfer", large: true)
        let act = app.buttons["ProofAct"].firstMatch
        XCTAssertTrue(act.waitForExistence(timeout: 20))
        act.tap()
        XCTAssertTrue(app.textFields["ProofCode"].firstMatch.waitForExistence(timeout: 10))
        snapshot("proof-code-large-text")
    }

    func testFaceIDIsTurnedOnWithACodeAndOffAgain() {
        let app = launch("transfer", ["-HubSheet", "settings", "-SettingsOpen", "security"])
        let control = app.switches["ProofSwitch"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 15), "no switch in Sécurité")
        XCTAssertEqual(control.value as? String, "0", "on by default")
        snapshot("proof-settings-off")
        control.switches.firstMatch.tap()
        let field = app.textFields["ProofCode"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "turning it on asks no code")
        field.tap()
        field.typeText("000000")
        app.buttons["ProofTurnOn"].firstMatch.tap()
        let empty = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value != '000000'"), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [empty], timeout: 10), .completed, "a wrong code is not asked again")
        XCTAssertTrue(app.staticTexts["Faux, expiré ou déjà utilisé. Réessaie avec un nouveau code."].firstMatch.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("123456")
        snapshot("proof-settings-code")
        app.buttons["ProofTurnOn"].firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
        XCTAssertEqual(control.value as? String, "1")
        snapshot("proof-settings-on")
        control.switches.firstMatch.tap()
        let off = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '0'"), object: control)
        XCTAssertEqual(XCTWaiter.wait(for: [off], timeout: 10), .completed)
    }

    func testAHubWithoutProofCardsHasNoSwitch() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-HubMock", "1", "-HubMockClock", "fixed", "-HubSheet", "settings", "-SettingsOpen", "security",
            "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
        ]
        app.launch()
        XCTAssertTrue(app.navigationBars["Sécurité"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.switches["ProofSwitch"].exists)
        XCTAssertFalse(element("ProofCodesOnly", in: app).exists)
        snapshot("proof-settings-none")
    }
}

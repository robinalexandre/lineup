import XCTest

/// Traduction animale on the demo's cat: a sound recorded with the microphone is taught under a
/// known context, and another is interpreted, then corrected. Grant the microphone first:
/// `xcrun simctl privacy <device> grant microphone <bundle id>`.
final class AnimalTranslationTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-HubMock", "1", "-HubMockClock", "fixed", "-HubTab", "animal", "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
        ]
        app.launch()
        return app
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func record(_ app: XCUIApplication) {
        let button = app.buttons["Animal.record"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), app.debugDescription)
        button.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Arrêter l’enregistrement'")).firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2)
        snapshot("Recording")
        button.tap()
    }

    func testASoundIsRecordedAndTaught() {
        let app = launch()
        let add = app.buttons["Animal.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["8 enregistrements"].firstMatch.waitForExistence(timeout: 10))
        snapshot("Screen")
        add.tap()
        let send = app.buttons["Animal.send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 10))
        XCTAssertFalse(send.isEnabled, "no sound yet")
        record(app)
        let known = app.buttons["before food"].firstMatch
        XCTAssertTrue(known.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(send.isEnabled, "no context yet")
        known.tap()
        snapshot("Ready to add")
        send.tap()
        XCTAssertTrue(app.staticTexts["9 enregistrements"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
    }

    func testASoundIsInterpretedThenCorrected() {
        let app = launch()
        let interpret = app.buttons["Animal.interpret"].firstMatch
        XCTAssertTrue(interpret.waitForExistence(timeout: 15), app.debugDescription)
        interpret.tap()
        record(app)
        let send = app.buttons["Animal.send"].firstMatch
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: send)
        wait(for: [ready], timeout: 10)
        send.tap()
        let teach = app.buttons["Animal.teach"].firstMatch
        XCTAssertTrue(teach.waitForExistence(timeout: 10), app.debugDescription)
        snapshot("Guess")
        app.buttons["wants a cuddle"].firstMatch.tap()
        teach.tap()
        XCTAssertTrue(app.staticTexts["9 enregistrements"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
    }
}

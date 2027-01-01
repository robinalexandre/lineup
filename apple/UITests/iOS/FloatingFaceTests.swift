import XCTest

/// A face generated and given its expressions on the demo's hub, then its portrait over the
/// chat: dragged, hidden and brought back, never over the composer.
final class FloatingFaceTests: XCTestCase {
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

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func scroll(_ app: XCUIApplication, to element: XCUIElement, up: Bool = false) {
        let list = app.collectionViews.firstMatch
        let (from, to) = up ? (0.35, 0.6) : (0.6, 0.35)
        for _ in 0..<12 where !(element.exists && element.isHittable) {
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from))
                .press(
                    forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)),
                    withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(element.exists && element.isHittable, "not reached: \(element)")
    }

    func testAFaceTakesExpressionsAndItsPortraitFloatsOverTheChat() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-HubMock", "1", "-HubMockClock", "fixed", "-HubTab", "assistant",
            "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
        ]
        app.launch()
        let title = app.buttons["AssistantCardTitle"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertFalse(element(app, "Chat.face").exists, "a portrait without a face")
        title.tap()
        let row = app.buttons["AssistantCard.identity"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        let request = element(app, "Identity.request")
        XCTAssertTrue(app.navigationBars["Nom, caractère et visage"].waitForExistence(timeout: 10))
        scroll(app, to: request)
        request.tap()
        request.typeText("un renard calme")
        let generate = app.buttons["Générer une image"].firstMatch
        scroll(app, to: generate)
        generate.tap()
        let use = app.buttons["Identity.use"].firstMatch
        XCTAssertTrue(use.waitForExistence(timeout: 15), "no picture was made")
        scroll(app, to: use, up: true)
        use.tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 10), "the picture did not become the face")

        let make = app.buttons["Identity.expressions.make"].firstMatch
        scroll(app, to: make)
        snapshot("face without expressions")
        make.tap()
        XCTAssertTrue(make.waitForNonExistence(timeout: 30), "expressions are still missing")
        snapshot("face with its expressions")

        app.navigationBars.buttons["BackButton"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Fiche d’Assistant"].waitForExistence(timeout: 10))
        app.navigationBars["Fiche d’Assistant"].buttons["BackButton"].tap()

        let face = element(app, "Chat.face")
        XCTAssertTrue(face.waitForExistence(timeout: 10), "no portrait over the chat")
        snapshot("portrait over the chat")
        let start = face.frame
        let composer = element(app, "ChatComposer")
        let grip = face.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6))
        grip.press(forDuration: 0.05, thenDragTo: grip.withOffset(CGVector(dx: -150, dy: 1200)), withVelocity: .default, thenHoldForDuration: 0.2)
        snapshot("portrait dragged down")
        XCTAssertLessThan(face.frame.midX, start.midX - 80)
        XCTAssertGreaterThan(face.frame.midY, start.midY + 100)
        XCTAssertLessThanOrEqual(face.frame.maxY, composer.frame.minY + 1, "the portrait covers the composer")

        app.buttons["Chat.face.hide"].firstMatch.tap()
        XCTAssertTrue(face.waitForNonExistence(timeout: 5), "the portrait did not hide")
        snapshot("portrait hidden")
        app.buttons["Chat.face.show"].firstMatch.tap()
        XCTAssertTrue(face.waitForExistence(timeout: 5), "the portrait did not come back")
        XCTAssertTrue(composer.isHittable)
    }
}

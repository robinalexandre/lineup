import XCTest

/// On the demo hub, Pro's Comptes bancaires: a Qonto account opens its movements, a finalized
/// invoice its PDF, and a draft its lines and totals.
final class QontoTests: XCTestCase {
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

    private func element(containing words: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(element.exists, app.debugDescription)
    }

    func testAnAccountAndTheInvoicesOpen() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-HubMock", "1", "-HubMockClock", "fixed", "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
        ]
        app.launch()
        let pro = app.tabBars.buttons["Pro"].firstMatch
        XCTAssertTrue(pro.waitForExistence(timeout: 15), app.debugDescription)
        pro.tap()
        let banks = element(containing: "Comptes bancaires", in: app)
        reveal(banks, in: app)
        banks.tap()

        let account = element(containing: "Compte principal", in: app)
        XCTAssertTrue(account.waitForExistence(timeout: 10), app.debugDescription)
        reveal(account, in: app)
        account.tap()
        XCTAssertTrue(element(containing: "NETFLIX.COM", in: app).waitForExistence(timeout: 10), app.debugDescription)
        snapshot("iphone-qonto-account")
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let invoice = element(containing: "Atelier Nord", in: app)
        XCTAssertTrue(invoice.waitForExistence(timeout: 10), app.debugDescription)
        reveal(invoice, in: app)
        invoice.tap()
        XCTAssertTrue(app.navigationBars["F-2026-041"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Client"].waitForExistence(timeout: 2), "the PDF shows, not the details")
        snapshot("iphone-qonto-invoice-pdf")
        app.buttons["Fait"].firstMatch.tap()

        let draft = element(containing: "Café Lumière", in: app)
        reveal(draft, in: app)
        draft.tap()
        XCTAssertTrue(element(containing: "Total HT", in: app).waitForExistence(timeout: 10), app.debugDescription)
        snapshot("iphone-qonto-draft")
    }
}

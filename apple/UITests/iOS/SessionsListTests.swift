import XCTest

/// Sessions on the demo hub: the tree folds by computer, repository and branch, and the keyboard
/// of a session's composer can be put away without sending.
final class SessionsListTests: XCTestCase {
    private let session = "e5f6a7b8-c9d0-4e1f-8a2b-3c4d5e6f7a8b"

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments =
            ["-HubMock", "1", "-HubMockClock", "fixed", "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"] + arguments
        app.launch()
        return app
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTheTreeFoldsAtEveryLevel() {
        let app = launch(["-HubFeature", "sessions"])
        let computer = app.buttons["SessionsFold.computer.windows"]
        let repo = app.buttons["SessionsFold.repo.shop-api"].firstMatch
        let branch = app.buttons["SessionsFold.branch.feat/payments/refunds"].firstMatch
        XCTAssertTrue(branch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(branch.value as? String, "déplié")
        snapshot("sessions-tree-open")

        branch.tap()
        XCTAssertEqual(branch.value as? String, "replié")
        repo.tap()
        XCTAssertTrue(branch.waitForNonExistence(timeout: 5), "a folded repository hides its branches")
        snapshot("sessions-tree-repo-folded")
        computer.tap()
        XCTAssertTrue(repo.waitForNonExistence(timeout: 5), "a folded computer hides its repositories")
        snapshot("sessions-tree-computer-folded")

        app.terminate()
        app.launch()
        XCTAssertTrue(computer.waitForExistence(timeout: 15))
        XCTAssertEqual(computer.value as? String, "replié", "what is folded is remembered")
        computer.tap()
        XCTAssertTrue(repo.waitForExistence(timeout: 5))
        repo.tap()
        XCTAssertTrue(branch.waitForExistence(timeout: 5))
        branch.tap()
        XCTAssertEqual(branch.value as? String, "déplié")
    }

    func testTheComposersKeyboardGoesAway() {
        let app = launch(["-HubRoute", "hub://session/\(session)"])
        let field = app.descendants(matching: .any)["SessionComposer"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), app.debugDescription)
        let hide = app.buttons["SessionHideKeyboard"]
        XCTAssertFalse(hide.exists)
        snapshot("session-panel")
        field.tap()
        XCTAssertTrue(hide.waitForExistence(timeout: 5), app.debugDescription)
        snapshot("session-keyboard-up")
        hide.tap()
        XCTAssertTrue(hide.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
    }
}

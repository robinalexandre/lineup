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

    /// Swipes up until `element` can be tapped: the tree starts under what waits for the user,
    /// and the list only builds the rows it shows.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 where !(element.exists && element.isHittable) {
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.exists && element.isHittable, app.debugDescription)
    }

    func testWhatWaitsForTheUserOpensTheList() {
        let app = launch(["-HubFeature", "sessions"])
        let waiting = app.descendants(matching: .any)["SessionsWaiting"].firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 15), app.debugDescription)
        let working = app.staticTexts["En cours"].firstMatch
        XCTAssertTrue(working.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThan(waiting.frame.maxY, working.frame.minY, "above what works")
        XCTAssertFalse(app.buttons["Automatisations"].exists, "an unfiltered list shows no filter")
        XCTAssertFalse(app.buttons["SessionsFold.computer.windows"].exists, "the tree is a choice")
        snapshot("sessions-waiting-first")
    }

    func testTheTreeFoldsAtEveryLevel() {
        let app = launch(["-HubFeature", "sessions", "-sessions.grouped", "1"])
        let computer = app.buttons["SessionsFold.computer.windows"]
        let repo = app.buttons["SessionsFold.repo.shop-api"].firstMatch
        let branch = app.buttons["SessionsFold.branch.feat/payments/refunds"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["SessionsWaiting"].firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        reveal(branch, in: app)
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
        XCTAssertTrue(app.descendants(matching: .any)["SessionsWaiting"].firstMatch.waitForExistence(timeout: 15))
        reveal(computer, in: app)
        XCTAssertEqual(computer.value as? String, "replié", "what is folded is remembered")
        computer.tap()
        reveal(repo, in: app)
        repo.tap()
        reveal(branch, in: app)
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

    private func waitUntilHittable(_ element: XCUIElement) {
        wait(for: [expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: element)], timeout: 20)
    }

    func testARunShowsAtTheTranscriptsEnd() {
        let app = launch(["-HubRoute", "hub://session/3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"])
        let field = app.descendants(matching: .any)["SessionComposer"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20), app.debugDescription)
        let waiting = app.buttons["RemotePromptAllow"].firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 10), "the demo's own prompt")
        waiting.tap()
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 10))
        field.tap()
        if !app.buttons["SessionHideKeyboard"].waitForExistence(timeout: 3) { field.tap() }
        field.typeText("Run the tests again")
        app.buttons["Envoyer"].firstMatch.tap()
        app.buttons["SessionHideKeyboard"].tap()

        let tool = app.staticTexts["Running Bash: npm test"]
        XCTAssertTrue(tool.waitForExistence(timeout: 20), app.debugDescription)
        snapshot("session-live-running")
        // The list may still be moving there.
        waitUntilHittable(tool)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'En direct'")).count, 1)

        let next = app.buttons["RemotePromptAllow"].firstMatch
        waitUntilHittable(next)
        next.tap()
        XCTAssertTrue(tool.waitForNonExistence(timeout: 20), "the live lines leave once recorded")
        snapshot("session-live-done")
        let replies = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'C’est fait'"))
        let shown = replies.count
        XCTAssertGreaterThan(shown, 0)
        XCTAssertTrue(app.staticTexts["En direct"].waitForNonExistence(timeout: 20))
        XCTAssertEqual(replies.count, shown, "the reply does not show twice while the run ends")
    }
}

import XCTest

/// Connected tools, opened by `hub://tools` as the push of a tool's request does: the message a tool
/// asks to send goes only once its end was on screen, and a new tool starts with no right and shows
/// its token once.
final class ConnectedToolsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-HubMock", "1", "-HubMockClock", "fixed", "-HubRoute", "hub://tools",
            "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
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

    private func openRequest(_ app: XCUIApplication) {
        let row = app.buttons["ToolRequest.mr_0123456789abcdef"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        snapshot("Tools")
        row.tap()
    }

    func testAMessageGoesOnlyOnceReadToItsEnd() {
        let app = launch()
        openRequest(app)
        let allow = app.buttons["ToolRequest.allow"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        XCTAssertFalse(allow.isEnabled, "the end of the text was never on screen")
        XCTAssertTrue(app.buttons["ToolRequest.deny"].firstMatch.isEnabled)
        snapshot("Request, opened")
        for _ in 0..<8 where !allow.isEnabled { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(allow.isEnabled, "read to its end, the message can go")
        snapshot("Request, read")
        allow.tap()
        XCTAssertTrue(allow.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["ToolRequest.mr_0123456789abcdef"].firstMatch.waitForNonExistence(timeout: 10))
    }

    func testAMessageIsRefusedAtOnce() {
        let app = launch()
        openRequest(app)
        let deny = app.buttons["ToolRequest.deny"].firstMatch
        XCTAssertTrue(deny.waitForExistence(timeout: 10))
        deny.tap()
        XCTAssertTrue(app.buttons["ToolRequest.mr_0123456789abcdef"].firstMatch.waitForNonExistence(timeout: 10))
    }

    func testANewToolStartsWithNoRightAndShowsItsTokenOnce() {
        let app = launch()
        let add = app.buttons["ConnectedTools.add"].firstMatch
        XCTAssertTrue(app.buttons["ToolRequest.mr_0123456789abcdef"].firstMatch.waitForExistence(timeout: 15))
        for _ in 0..<6 where !(add.exists && add.isHittable) { app.swipeUp() }
        add.tap()
        let name = app.textFields["ConnectedTools.name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        for right in ["agenda", "reminders", "sessions", "pull_requests"] {
            XCTAssertEqual(app.switches["ConnectedTools.scope.\(right)"].firstMatch.value as? String, "0", right)
        }
        snapshot("New tool")
        name.tap()
        name.typeText("Notes")
        app.switches["ConnectedTools.scope.agenda"].firstMatch.switches.firstMatch.tap()
        app.buttons["ConnectedTools.create"].firstMatch.tap()
        let done = app.buttons["ConnectedTools.secret.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 10), app.debugDescription)
        snapshot("Token, once")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'hub_mcp_'")).firstMatch.exists)
    }

    /// The code of the browser's page, then who asks and what it may do, nothing ticked at first.
    func testAToolSignsInWithTheCodeOfItsPage() {
        let app = launch()
        XCTAssertTrue(app.buttons["ToolRequest.mr_0123456789abcdef"].firstMatch.waitForExistence(timeout: 15))
        let open = app.buttons["ConnectedTools.signIn"].firstMatch
        for _ in 0..<6 where !(open.exists && open.isHittable) { app.swipeUp() }
        open.tap()
        let code = app.textFields["ToolSignIn.code"].firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 10), app.debugDescription)
        snapshot("Sign-in, address and code")
        code.tap()
        code.typeText("DEMO2345")
        app.buttons["ToolSignIn.next"].firstMatch.tap()
        let allow = app.buttons["ToolSignIn.allow"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 10), app.debugDescription)
        let notes = app.switches["ConnectedTools.scope.notes_save"].firstMatch
        for _ in 0..<6 where !(notes.exists && notes.isHittable) { app.swipeUp() }
        XCTAssertEqual(notes.value as? String, "0")
        notes.switches.firstMatch.tap()
        snapshot("Sign-in, rights")
        allow.tap()
        XCTAssertTrue(allow.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Claude"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        snapshot("Tools, signed in")
    }
}

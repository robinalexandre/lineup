import XCTest

/// A reply that arrives leaves the thread on screen, at its last message, keyboard open or closed;
/// a reader who scrolled up stays where they read (the demo's assistant answers after 2.5 s).
final class ChatFollowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testRepliesStayInViewWithTheKeyboardOpen() {
        let app = launch()
        for round in 1...3 {
            send("Question \(round)", in: app)
            waitForReplies(round, in: app)
            XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard closed by itself")
            checkLastReplyShows(app, "reply \(round), keyboard open")
        }
    }

    func testAReplyStaysInViewWithTheKeyboardClosed() {
        let app = launch()
        send("Question", in: app)
        thread(app).swipeDown()
        jump(app).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard is still open")
        waitForReplies(1, in: app)
        checkLastReplyShows(app, "keyboard closed")
    }

    func testAReplyLeavesAReaderWhoScrolledUpWhereTheyAre() {
        let app = launch()
        send("Question", in: app)
        thread(app).swipeDown()
        thread(app).swipeDown()
        XCTAssertTrue(jump(app).waitForExistence(timeout: 5), "the reader is still at the end")
        waitForReplies(1, in: app)
        XCTAssertTrue(jump(app).isHittable, "the reply brought the reader down")
        XCTAssertFalse(isInView(replies(app).element(boundBy: 0), app), "the reply brought the reader down")
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-HubMock", "1", "-HubMockClock", "fixed", "-HubTab", "assistant",
            "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
        ]
        app.launch()
        XCTAssertTrue(composer(app).waitForExistence(timeout: 15), "no composer")
        return app
    }

    private func send(_ text: String, in app: XCUIApplication) {
        composer(app).tap()
        composer(app).typeText(text)
        app.buttons["Envoyer"].firstMatch.tap()
    }

    private func composer(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["ChatComposer"].firstMatch
    }

    private func thread(_ app: XCUIApplication) -> XCUIElement { app.scrollViews.firstMatch }

    private func jump(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["Aller au dernier message"].firstMatch
    }

    private func replies(_ app: XCUIApplication) -> XCUIElementQuery {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "C’est noté. En démo"))
    }

    private func waitForReplies(_ count: Int, in app: XCUIApplication) {
        let arrived = expectation(for: NSPredicate(format: "count == %d", count), evaluatedWith: replies(app))
        wait(for: [arrived], timeout: 15)
    }

    private func isInView(_ element: XCUIElement, _ app: XCUIApplication) -> Bool {
        let top = app.navigationBars.firstMatch.frame.maxY
        return element.frame.minY >= top && element.frame.maxY <= composer(app).frame.minY
    }

    private func checkLastReplyShows(_ app: XCUIApplication, _ step: String, line: UInt = #line) {
        let last = replies(app).element(boundBy: replies(app).count - 1)
        for _ in 0..<20 where !isInView(last, app) { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        XCTAssertTrue(isInView(last, app), "\(step): the last reply is out of view", line: line)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "chat-follow \(step)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}

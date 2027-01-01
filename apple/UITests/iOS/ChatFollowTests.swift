import XCTest

/// A message sent and the reply it gets leave the thread on screen, at its last message, keyboard
/// open or closed; a reader who scrolled up stays where they read (the demo's assistant answers
/// after 2.5 s).
final class ChatFollowTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testMessagesAndRepliesStayInViewWithTheKeyboardOpen() {
        let app = launch()
        for (index, text) in ["Question 1", long, "Question 3"].enumerated() {
            let draft = send(text, in: app)
            checkShows(sent(draft, in: app), app, "message \(index + 1) sent, keyboard open", within: 1.5)
            waitForReplies(index + 1, in: app)
            XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard closed by itself")
            checkLastReplyShows(app, "reply \(index + 1), keyboard open")
        }
    }

    func testMessagesAndRepliesStayInViewWithTheKeyboardClosed() {
        let app = launch()
        for (index, text) in ["Question 1", long].enumerated() {
            let draft = write(text, in: app)
            closeKeyboard(app)
            XCTAssertEqual(composer(app).value as? String, draft, "closing the keyboard lost the draft")
            app.buttons["Envoyer"].firstMatch.tap()
            checkShows(sent(draft, in: app), app, "message \(index + 1) sent, keyboard closed", within: 1.5)
            waitForReplies(index + 1, in: app)
            XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard opened by itself")
            checkLastReplyShows(app, "reply \(index + 1), keyboard closed")
        }
    }

    func testTheKeyboardClosesOverTheThreadsEnd() {
        let app = launch()
        XCTAssertFalse(hide(app).exists)
        send("Question", in: app)
        waitForReplies(1, in: app)
        closeKeyboard(app)
        checkLastReplyShows(app, "keyboard closed after the reply")
        composer(app).tap()
        XCTAssertTrue(hide(app).waitForExistence(timeout: 5), "no button to close the keyboard")
        checkLastReplyShows(app, "keyboard open again")
    }

    func testSendingFromFurtherUpShowsTheMessageSent() {
        let app = launch()
        scrollUp(app)
        XCTAssertTrue(jump(app).waitForExistence(timeout: 5), "the reader is still at the end")
        let draft = send("Question", in: app)
        checkShows(sent(draft, in: app), app, "sent from further up", within: 1.5)
    }

    func testAReplyLeavesAReaderWhoScrolledUpWhereTheyAre() {
        let app = launch()
        send("Question", in: app)
        scrollUp(app)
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

    /// Long enough to grow the field to several lines, which fold back once it is sent.
    private let long = Array(repeating: "Une question plus longue", count: 8).joined(separator: " ")

    /// What the field holds once typed in, which the keyboard may have corrected.
    private func write(_ text: String, in app: XCUIApplication) -> String {
        composer(app).tap()
        composer(app).typeText(text)
        return composer(app).value as? String ?? ""
    }

    @discardableResult
    private func send(_ text: String, in app: XCUIApplication) -> String {
        let draft = write(text, in: app)
        app.buttons["Envoyer"].firstMatch.tap()
        return draft
    }

    private func closeKeyboard(_ app: XCUIApplication) {
        XCTAssertTrue(hide(app).waitForExistence(timeout: 5), "no button to close the keyboard")
        hide(app).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard is still open")
        XCTAssertTrue(hide(app).waitForNonExistence(timeout: 5), "the button outlives the keyboard")
    }

    private func hide(_ app: XCUIApplication) -> XCUIElement { app.buttons["ChatHideKeyboard"].firstMatch }

    private func sent(_ text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Toi, \(text)")).firstMatch
    }

    private func composer(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["ChatComposer"].firstMatch
    }

    /// Two drags between the title and the composer: the thread's own frame runs under the keyboard,
    /// which would take a swipe made from its middle.
    private func scrollUp(_ app: XCUIApplication) {
        let top = app.navigationBars.firstMatch.frame.maxY
        let height = composer(app).frame.minY - top
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<2 {
            let start = origin.withOffset(CGVector(dx: app.frame.midX, dy: top + height * 0.3))
            start.press(
                forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: height * 0.6)), withVelocity: .fast,
                thenHoldForDuration: 0)
        }
    }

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
        checkShows(replies(app).element(boundBy: replies(app).count - 1), app, step, within: 5, line: line)
    }

    private func checkShows(
        _ element: XCUIElement, _ app: XCUIApplication, _ step: String, within seconds: TimeInterval, line: UInt = #line
    ) {
        let limit = Date().addingTimeInterval(seconds)
        while !(element.exists && isInView(element, app)), Date() < limit {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(element.exists && isInView(element, app), "\(step): the last message is out of view", line: line)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "chat-follow \(step)"
        shot.lifetime = .keepAlways
        add(shot)
    }
}

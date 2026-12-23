import XCTest

/// The first screen of an app paired with no server: every way to get one is offered and leads
/// where it says, in each of the app's languages.
final class FirstLaunchTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(language: String = "en", locale: String = "en_US", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-HubMock", "1", "-HubMockClock", "fixed", "-HubSheet", "onboarding",
            "-AppleLanguages", "(\(language))", "-AppleLocale", locale,
        ] + extra
        app.launch()
        return app
    }

    private func choice(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["onboarding.choice.\(name)"].firstMatch
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func open(_ name: String, in app: XCUIApplication) {
        let card = choice(name, in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
        scroll(to: card, in: app)
        card.tap()
    }

    /// Above the bar pinned at the bottom, which covers a card XCTest still calls hittable.
    /// The existing server is the bar's first button.
    private func scroll(to card: XCUIElement, in app: XCUIApplication) {
        let bar = choice("existing", in: app)
        for _ in 0..<8 where card.frame.midY > bar.frame.minY - 20 { app.swipeUp() }
    }

    func testEveryWayToAServerIsOffered() {
        for (language, locale) in [("fr", "fr_FR"), ("en", "en_US"), ("es", "es_ES"), ("zh-Hans", "zh_CN")] {
            let app = launch(language: language, locale: locale)
            for name in ["guide", "simple", "command_line", "existing"] {
                XCTAssertTrue(choice(name, in: app).waitForExistence(timeout: 10), "\(language): no \(name)")
            }
            for shortcut in [choice("existing", in: app), app.buttons["onboarding.welcome.demo"].firstMatch] {
                XCTAssertTrue(shortcut.isHittable, "\(language): \(shortcut) is not in sight without scrolling")
            }
            keep(app, "first-launch-\(language)")
            app.terminate()
        }
    }

    func testThePlainWordsLeadToThePairingAndBack() {
        let app = launch()
        open("simple", in: app)
        XCTAssertTrue(app.staticTexts["Your server in four steps"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["See the install guide"].exists)
        keep(app, "simple-guide")
        app.buttons["My server is ready"].tap()
        XCTAssertTrue(app.staticTexts["With the camera. On a device already paired: Settings › Devices"].firstMatch.exists
            || app.buttons.matching(NSPredicate(format: "label CONTAINS 'With the camera'")).firstMatch.waitForExistence(timeout: 10))
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Your server in four steps"].waitForExistence(timeout: 10), "Back returns to the guide")
        app.buttons["Back"].firstMatch.tap()
        XCTAssertTrue(choice("guide", in: app).waitForExistence(timeout: 10))
    }

    func testTheCommandIsShownAndCopied() {
        let app = launch()
        open("command_line", in: app)
        let command = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'deploy/install.sh | sudo sh'")).firstMatch
        XCTAssertTrue(command.waitForExistence(timeout: 10), app.debugDescription)
        keep(app, "command-line")
        app.buttons["Copy the command"].tap()
        XCTAssertTrue(app.buttons["Command copied"].waitForExistence(timeout: 5))
    }

    func testAnExistingServerLeadsToItsAddress() {
        let app = launch()
        let existing = choice("existing", in: app)
        XCTAssertTrue(existing.waitForExistence(timeout: 10), app.debugDescription)
        existing.tap()
        XCTAssertTrue(app.staticTexts["Your hub"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// At the largest text size everything is still reachable by scrolling.
    func testTheLargestTextStillReachesEveryChoice() {
        let app = launch(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(choice("guide", in: app).waitForExistence(timeout: 10))
        keep(app, "first-launch-largest-text")
        XCTAssertTrue(choice("existing", in: app).isHittable)
        let last = choice("command_line", in: app)
        scroll(to: last, in: app)
        XCTAssertTrue(last.isHittable)
        keep(app, "first-launch-largest-text-end")
    }

    func testTheGuideOpensInTheBrowser() {
        let app = launch()
        open("guide", in: app)
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 20))
    }
}

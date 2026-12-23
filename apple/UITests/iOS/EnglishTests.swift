import XCTest

/// The app outside French (ARCHITECTURE §11): the tabs and the hubs read in the device's
/// language (English, Spanish, Chinese), and nothing falls back to a French word.
final class EnglishTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(tab: String, language: String = "en", locale: String = "en_US") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-HubMock", "1", "-HubMockClock", "fixed", "-HubTab", tab,
            "-AppleLanguages", "(\(language))", "-AppleLocale", locale,
        ]
        app.launch()
        return app
    }

    func testTheTabsReadInEnglish() {
        let app = launch(tab: "today")
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        for name in ["Today", "Assistant", "Work", "Personal", "Search"] {
            XCTAssertTrue(bar.buttons[name].exists, "no tab \(name): \(bar.debugDescription)")
        }
        XCTAssertFalse(bar.buttons["Aujourd’hui"].exists)
        let waiting = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' things are waiting for you.'")).firstMatch
        XCTAssertTrue(waiting.waitForExistence(timeout: 10), app.debugDescription)
    }

    func testThePersoHubReadsInEnglish() {
        let app = launch(tab: "perso")
        let health = app.buttons["Health"].firstMatch
        XCTAssertTrue(health.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Santé"].firstMatch.exists)
        health.tap()
        XCTAssertTrue(app.navigationBars["Health"].waitForExistence(timeout: 10), app.debugDescription)
        for name in ["Food journal", "Recipes", "Sport", "Activity and goals", "My profile"] {
            XCTAssertTrue(app.buttons[name].firstMatch.waitForExistence(timeout: 10), "no row \(name): \(app.debugDescription)")
        }
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = "Health"
        picture.lifetime = .keepAlways
        add(picture)
        app.buttons["My profile"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["My profile"].waitForExistence(timeout: 10), app.debugDescription)
    }

    func testTheTabsReadInSpanishAndChinese() {
        let cases = [
            ("es", "es_ES", ["Hoy", "Trabajo", "Personal", "Buscar"]),
            ("zh-Hans", "zh_CN", ["今天", "工作", "个人", "搜索"]),
        ]
        for (language, locale, tabs) in cases {
            let app = launch(tab: "today", language: language, locale: locale)
            let bar = app.tabBars.firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: 10))
            for name in tabs {
                XCTAssertTrue(bar.buttons[name].exists, "\(language): no tab \(name): \(bar.debugDescription)")
            }
            app.terminate()
        }
    }

    /// A language the app does not speak falls back to English, not to French.
    func testAnotherLanguageFallsBackToEnglish() {
        let app = launch(tab: "today", language: "de", locale: "de_DE")
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        XCTAssertTrue(bar.buttons["Today"].exists, bar.debugDescription)
    }
}

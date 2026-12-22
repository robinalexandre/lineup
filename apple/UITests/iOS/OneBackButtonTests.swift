import XCTest

/// Every screen a tab pushes shows one navigation bar with one Back button (DESIGN §3.1). The
/// bar holds every tab: none sits under a system "Autre" list whose bar would stack above it.
final class OneBackButtonTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(tab: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        // In French whatever the simulator's language, so the tabs read as the person sees them.
        app.launchArguments = [
            "-HubMock", "1", "-HubMockClock", "fixed", "-HubTab", tab,
            "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR",
        ] + extra
        app.launch()
        return app
    }

    private func backButtons(_ app: XCUIApplication) -> XCUIElementQuery {
        app.navigationBars.buttons.matching(identifier: "BackButton")
    }

    private func checkOneBar(_ app: XCUIApplication, _ screen: String, file: StaticString = #filePath, line: UInt = #line) {
        let bars = app.navigationBars.debugDescription
        XCTAssertEqual(app.navigationBars.count, 1, "\(screen): \(bars)", file: file, line: line)
        XCTAssertEqual(backButtons(app).count, 1, "\(screen): \(bars)", file: file, line: line)
    }

    /// The assistant's screens, by the identifier of their row on its card.
    private static let cardRows = ["Portrait": "portrait", "Rêves": "dreams", "Relances": "followUps", "Sentinelle": "sentinel", "Autorisations": "approvals"]

    /// Opens `row` from where the app is, checks the pushed screen titled `title`. With the chat,
    /// the assistant's tab opens on the conversation and its screens sit on its card, which the
    /// chat's title opens.
    private func open(_ app: XCUIApplication, row: String, title: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        var cell = app.buttons[row].firstMatch
        if let id = Self.cardRows[row] {
            cell = app.buttons["AssistantCard.\(id)"].firstMatch
            let card = app.buttons["AssistantCardTitle"].firstMatch
            if !cell.exists, card.waitForExistence(timeout: 5) { card.tap() }
        }
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "no row \(row)", file: file, line: line)
        cell.tap()
        XCTAssertTrue(app.navigationBars[title ?? row].waitForExistence(timeout: 10), "\(row) did not open", file: file, line: line)
        checkOneBar(app, row, file: file, line: line)
    }

    private func back(_ app: XCUIApplication, from title: String, file: StaticString = #filePath, line: UInt = #line) {
        backButtons(app).firstMatch.tap()
        XCTAssertTrue(app.navigationBars[title].waitForNonExistence(timeout: 10), "\(title) did not close", file: file, line: line)
    }

    func testEveryAssistantScreenShowsOneBackButton() {
        let app = launch(tab: "assistant")
        for row in ["Portrait", "Rêves", "Relances", "Sentinelle", "Autorisations"] {
            open(app, row: row)
            back(app, from: row)
            checkOneBar(app, "the card after \(row)")
        }
        // Back from the card leads to the chat, the tab's root: nothing to go back to.
        back(app, from: "Fiche d’Assistant")
        XCTAssertTrue(app.buttons["AssistantCardTitle"].waitForExistence(timeout: 10))
        XCTAssertEqual(backButtons(app).count, 0, app.navigationBars.debugDescription)
    }

    /// Five tabs, in the bar's order, and no "Autre".
    func testTheBarHoldsEveryTab() {
        let app = launch(tab: "today")
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        let labels = bar.buttons.allElementsBoundByIndex.map { $0.label }
        XCTAssertEqual(labels, ["Aujourd’hui", "Assistant", "Pro", "Perso", "Recherche"], bar.debugDescription)
        keep(app.screenshot(), named: "tab bar")
    }

    /// A hub that serves nothing of Pro: no Pro tab, and a link to a pull request lands on
    /// Aujourd'hui with the feature-off screen above it.
    func testTheBarLeavesOutASpaceTheHubDoesNotServe() {
        let off = ["-HubFeaturesOff", "dev,reminders,handoffs,sessions,kb,projects,banking,qonto"]
        let app = launch(tab: "today", extra: off)
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        let labels = bar.buttons.allElementsBoundByIndex.map { $0.label }
        XCTAssertEqual(labels, ["Aujourd’hui", "Assistant", "Perso", "Recherche"], bar.debugDescription)
        keep(app.screenshot(), named: "tab bar without Pro")
        app.terminate()

        let linked = launch(tab: "today", extra: off + ["-HubRoute", "hub://pr/widgets-412-117f2240"])
        let today = linked.tabBars.buttons["Aujourd’hui"].firstMatch
        XCTAssertTrue(today.waitForExistence(timeout: 10))
        XCTAssertTrue(today.isSelected, linked.tabBars.debugDescription)
        XCTAssertEqual(backButtons(linked).count, 1, linked.navigationBars.debugDescription)
        keep(linked.screenshot(), named: "link into Pro without Pro")
        backButtons(linked).firstMatch.tap()
        XCTAssertEqual(backButtons(linked).count, 0, linked.navigationBars.debugDescription)
    }

    /// Lieux is a row of Perso: one Back to the hub.
    func testPlacesOpenFromPersoWithOneBackButton() {
        let app = launch(tab: "perso")
        let row = app.buttons["Lieux"].firstMatch
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp() }
        keep(app.screenshot(), named: "Perso with Lieux")
        open(app, row: "Lieux")
        keep(app.screenshot(), named: "Lieux")
        back(app, from: "Lieux")
        XCTAssertTrue(app.navigationBars["Perso"].waitForExistence(timeout: 10), app.navigationBars.debugDescription)
        XCTAssertEqual(backButtons(app).count, 0, app.navigationBars.debugDescription)
    }

    /// Portrait's long lists open from their "Tout voir" row, one Back leading to Portrait again.
    func testPortraitsListsOpenWithOneBackButton() {
        let app = launch(tab: "assistant")
        open(app, row: "Portrait")
        for (row, title) in [("Tout voir (8)", "Retenu sur toi"), ("Tout voir (7)", "Vérifié les jours d’avant")] {
            let link = app.buttons[row].firstMatch
            for _ in 0..<8 where !(link.exists && link.isHittable) { app.swipeUp() }
            keep(app.screenshot(), named: "Portrait \(row)")
            open(app, row: row, title: title)
            keep(app.screenshot(), named: title)
            back(app, from: title)
            XCTAssertTrue(app.navigationBars["Portrait"].waitForExistence(timeout: 10), app.navigationBars.debugDescription)
        }
    }

    private func keep(_ screenshot: XCUIScreenshot, named name: String) {
        let shot = XCTAttachment(screenshot: screenshot)
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// « Mes positions » asks for the device owner as it opens; the system's passcode sheet
    /// would take the Back tap, so the demo refuses at once and the screen shows its lock.
    func testAScreenPushedByALinkInPlacesShowsOneBackButton() {
        let app = launch(tab: "places", extra: ["-PositionsAuth", "refuse"])
        open(app, row: "Mes positions")
        XCTAssertTrue(app.staticTexts["Identification refusée. Réessaie."].waitForExistence(timeout: 10), app.debugDescription)
        back(app, from: "Mes positions")
        checkOneBar(app, "Lieux")
    }

    /// A screen pushed on a tab is still there, with its one bar, when the tab comes back.
    func testAPushedScreenKeepsOneBarAcrossTabs() {
        let app = launch(tab: "assistant")
        open(app, row: "Relances")
        app.tabBars.buttons["Aujourd’hui"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Relances"].waitForNonExistence(timeout: 10), app.navigationBars.debugDescription)
        app.tabBars.buttons["Assistant"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Relances"].waitForExistence(timeout: 10), app.navigationBars.debugDescription)
        checkOneBar(app, "Relances again")
    }
}

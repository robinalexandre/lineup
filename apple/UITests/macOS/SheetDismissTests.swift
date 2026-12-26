import XCTest

/// Every sheet of the Mac app closes with its Cancel button and with Escape (DESIGN §3.2). A
/// `dismiss` that popped an empty stack instead of closing the sheet left them all open.
@MainActor
final class SheetDismissTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Sheets the router presents, by the launch arguments that open each one.
    private static let routed: [(name: String, arguments: [String])] = [
        ("Acknowledge", ["-HubTab", "pro", "-HubDevOpen", "ack/widgets-412-117f2240"]),
        ("Snooze", ["-HubTab", "pro", "-HubDevOpen", "snooze/widgets-412-117f2240"]),
        ("Park", ["-HubTab", "pro", "-HubDevOpen", "park/widgets-412-117f2240"]),
        ("New handoff", ["-HubSheet", "handoff"]),
        ("New reminder", ["-HubSheet", "reminder"]),
        ("New log", ["-HubSheet", "log"]),
        ("New meal", ["-HubSheet", "meal-text"]),
    ]

    private func launch(_ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-HubMock", "1", "-HubMockClock", "fixed", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        return app
    }

    private func sheet(of app: XCUIApplication, _ name: String) -> XCUIElement {
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 15), "\(name): no sheet. \(app.debugDescription)")
        return sheet
    }

    /// "Hand to an agent" from the menu of a pull request under "To handle" in Today.
    private func handToClaude() -> XCUIApplication {
        let app = launch([])
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Paginate the order history'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        row.rightClick()
        let item = app.menuItems["Hand to an agent"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), app.debugDescription)
        item.click()
        return app
    }

    func testHandToClaudeClosesWithCancel() {
        let app = handToClaude()
        let sheet = sheet(of: app, "Hand to an agent")
        sheet.buttons["Cancel"].click()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Cancel left Hand to an agent open")
    }

    func testHandToClaudeClosesWithEscape() {
        let app = handToClaude()
        let sheet = sheet(of: app, "Hand to an agent")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Escape left Hand to an agent open")
    }

    func testRoutedSheetsCloseWithCancel() {
        for (name, arguments) in Self.routed {
            let app = launch(arguments)
            let sheet = sheet(of: app, name)
            sheet.buttons["Cancel"].click()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Cancel left \(name) open")
            app.terminate()
        }
    }

    func testRoutedSheetsCloseWithEscape() {
        for (name, arguments) in Self.routed {
            let app = launch(arguments)
            let sheet = sheet(of: app, name)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "Escape left \(name) open")
            app.terminate()
        }
    }
}

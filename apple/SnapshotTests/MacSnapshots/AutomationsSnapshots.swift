import HubAPI
import HubCore
import HubDesign
import SwiftUI
import XCTest

@testable import Lineup

/// Automatisations on Mac (hub-api.md §34), on the mock's demo: the list pushed over Sessions,
/// an automation fired by a failed check open beside it (an event's run, a refused one), the
/// form of a new one and a webhook's secret shown once.
@MainActor
final class AutomationsSnapshots: XCTestCase {
    private static let ci = "au_2c7d94e0f5a8"
    private static let webhook = "au_4f08a1d5c9e2"

    override func setUp() async throws {
        if case .fixed(let now) = MockOptions.fixed.clock { HubClock.pin(at: now) }
    }

    override func tearDown() async throws {
        HubClock.reset()
    }

    func testAutomationsInTheShell() throws {
        try snapshotScreen(.sessions(.automations), named: "automations")
    }

    /// The detail on its own: in the shell, a list pushed on the list column and an item beside it
    /// set before the first render leave the detail column closed (Sport's history does the same).
    func testAnAutomationFiredByACheck() throws {
        let view = NavigationStack { AutomationDetailScreen(id: Self.ci) }
            .lineupEnvironment(.preview())
        try snapshotView(view, named: "automation", size: CGSize(width: 760, height: 900))
    }

    func testAWebhookAutomation() throws {
        let view = NavigationStack { AutomationDetailScreen(id: Self.webhook) }
            .lineupEnvironment(.preview())
        try snapshotView(view, named: "automation-webhook", size: CGSize(width: 760, height: 1100))
    }

    func testTheEmptyList() throws {
        var options = MockOptions.fixed
        options.scenario = .empty
        let view = NavigationStack { AutomationsListScreen() }
            .lineupEnvironment(.preview(options))
        try snapshotView(view, named: "automations-empty", size: CGSize(width: 620, height: 520))
    }

    func testTheFormForANewAutomation() throws {
        let view = NavigationStack {
            AutomationFormView(automation: nil, page: AutomationsPage(timezone: "Europe/Paris")) { _ in }
        }
        .lineupEnvironment(.preview())
        try snapshotView(view, named: "automation-new", size: CGSize(width: 560, height: 1100))
    }

    func testTheFormWithTargetsAndTriggersOff() throws {
        let page = AutomationsPage(
            targets: ["session": true, "job": false],
            triggers: ["schedule": true, "check_failed": false, "issue_labeled": false, "webhook": true],
            timezone: "Europe/Paris")
        let view = NavigationStack { AutomationFormView(automation: nil, page: page) { _ in } }
            .lineupEnvironment(.preview())
        try snapshotView(view, named: "automation-new-limited", size: CGSize(width: 560, height: 1100))
    }

    func testTheSecretShownOnce() throws {
        let view = NavigationStack {
            WebhookSecretView(
                url: "https://hub.example.com/hub/v1/automations/au_4f08a1d5c9e2/webhook",
                secret: "lw_5Jm2r8QkTn4vXa7Lp0Zc1Yb6Hd3Wf9Gs") {}
        }
        .lineupEnvironment(.preview())
        try snapshotView(view, named: "automation-secret", size: CGSize(width: 560, height: 620))
    }

    func testTheRoutesSitBehindSessionsAndAreGated() {
        XCTAssertTrue(Route.sessions(.automations).isList)
        XCTAssertFalse(Route.sessions(.automation(id: Self.ci)).isList)
        XCTAssertEqual(Route.sessions(.automations).features, [.sessions, .automations])
        XCTAssertEqual(Route.sessions(.automation(id: Self.ci)).features, [.sessions, .automations])
        XCTAssertEqual(Place.parent(of: .sessions(.automation(id: Self.ci))), .sessions)

        // An older hub that lists its features without automations hides the entry.
        let capabilities = HubCapabilities(defaults: nil)
        capabilities.update(HubAbout(features: ["sessions", "sessions_remote"]))
        XCTAssertFalse(capabilities.runsAutomations)
        capabilities.update(HubAbout(features: ["sessions", "sessions_remote", "automations"]))
        XCTAssertTrue(capabilities.runsAutomations)
        capabilities.update(HubAbout(features: ["automations"]))
        XCTAssertFalse(capabilities.runsAutomations, "behind Sessions, so not without them")
        // A hub that answers 404 on the list hides it too.
        let unlisted = HubCapabilities(defaults: nil)
        XCTAssertTrue(unlisted.runsAutomations)
        unlisted.record(.automations, served: false)
        XCTAssertFalse(unlisted.runsAutomations)
    }

    func testTriggersAndTargetsInWords() {
        XCTAssertTrue(AutomationsCopy.trigger(.schedule(cron: "0 3 * * *", nextAt: nil)).contains("03:00"))
        XCTAssertTrue(AutomationsCopy.trigger(.schedule(cron: "*/15 * * * *", nextAt: nil)).contains("*/15 * * * *"))
        XCTAssertTrue(AutomationsCopy.trigger(.issueLabeled(repo: "me/widgets", label: "agent")).contains("agent"))
        XCTAssertTrue(AutomationsCopy.trigger(.checkFailed(repo: "me/widgets", check: "test")).contains("me/widgets"))
        XCTAssertEqual(
            AutomationsCopy.target(.session(machine: "mac", repo: "widgets", branch: "chore/deps", mode: "acceptEdits")),
            "mac · widgets · chore/deps")
        XCTAssertEqual(AutomationsCopy.target(.session(machine: "mac", repo: "widgets", branch: nil, mode: "default")), "mac · widgets")
        XCTAssertEqual(AutomationsCopy.mode("auto"), "auto", "a mode a later hub adds keeps its name")
        XCTAssertEqual(
            AutomationsCopy.refusal(AutomationRun(id: "r", cause: .event, status: .refused, code: "new_code", detail: "Why")),
            "new_code · Why")
        XCTAssertEqual(AutomationsCopy.facts(AutomationEvent(kind: "check_failed", repo: "me/widgets", number: 12)), "me/widgets #12")
        XCTAssertNil(AutomationsCopy.facts(AutomationEvent(kind: "webhook")))
        XCTAssertEqual(AutomationsCopy.status(.refused), .failed)
        XCTAssertNotNil(AutomationsCopy.refusal(APIError.server(status: 403, code: "untrusted_pairing", detail: nil)))
        XCTAssertNotNil(AutomationsCopy.refusal(APIError.server(status: 409, code: "too_many", detail: nil)))
        XCTAssertNil(AutomationsCopy.refusal(APIError.offline))
        XCTAssertTrue(AutomationsCopy.field(of: .invalid(field: "trigger.cron", detail: "bad"))! == (.trigger, "bad"))
        XCTAssertTrue(AutomationsCopy.field(of: .invalid(field: "mode", detail: "bad"))! == (.target, "bad"))
    }
}

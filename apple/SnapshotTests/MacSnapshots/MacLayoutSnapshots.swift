import HubAPI
import HubCore
import HubDesign
import HubDesignGallery
import SwiftUI
import XCTest

@testable import Lineup

/// The main window at the sizes it is used at: a 1440 × 900 window and full screen on a
/// 16-inch MacBook Pro (1728 × 1117), on the places whose width matters most. Light only:
/// what is checked is where the columns fall, not the colours.
@MainActor
final class MacLayoutSnapshots: XCTestCase {
    static let sizes: [(name: String, size: CGSize)] = [
        ("1440x900", CGSize(width: 1440, height: 900)),
        ("fullscreen", CGSize(width: 1728, height: 1117)),
    ]

    func testToday() throws {
        try snapshotPlace(.today, named: "layout-today")
    }

    func testPullRequestsWithOneOpen() throws {
        try snapshotEach("layout-pull-request") { model in
            model.router.reveal(.dev(.pullRequest(id: "widgets-412-117f2240")))
        }
    }

    func testTodayWithAnItemOpen() throws {
        try snapshotEach("layout-today-item") { model in
            model.router.sidebar = .today
            model.router.open(.dev(.pullRequest(id: "widgets-412-117f2240")))
        }
    }

    /// One list and one item beside it on every kind of place that opens an item: Sessions once
    /// drew a second copy of its transcript inside the list column (#561).
    func testPlacesWithAnItemOpen() async throws {
        let routes: [(String, Route)] = [
            ("session", .sessions(.transcript(id: "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f", message: nil))),
            ("handoff", .handoffs(.detail(id: "2026-11-26-fix-the-importer"))),
            ("reminder", .reminders(.detail(id: "2026-11-02-point-equipe"))),
            ("programme", .sport(.programme(guideID: "programme-haut-du-corps"))),
            ("recipe", .recipes(.overview(guideID: "poulet-riz-brocoli"))),
        ]
        for (name, route) in routes {
            let model = AppModel.preview()
            await model.reveal(route)
            XCTAssertEqual(model.router.detail, route, name)
            try snapshot(model, named: "layout-open-\(name)-1440x900", size: Self.sizes[0].size)
        }
    }

    /// What an item pushes goes on the detail column, with Back to the item: a PR's check, and a
    /// session's sub-agent.
    func testAPushOnTheDetailColumnPullRequest() throws {
        let model = AppModel.preview()
        model.router.reveal(.dev(.pullRequest(id: "widgets-412-117f2240")))
        try snapshot(model, named: "layout-push-pr-before", size: Self.sizes[0].size)
        model.router.push(.dev(.checkSteps(pullRequest: "widgets-412-117f2240", check: "build")))
        try snapshot(model, named: "layout-push-pr", size: Self.sizes[0].size)
    }

    func testAPushOnTheDetailColumnSubAgent() throws {
        let session = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"
        let model = AppModel.preview()
        model.router.reveal(.sessions(.transcript(id: session, message: nil)))
        try snapshot(model, named: "layout-push-agent-before", size: Self.sizes[0].size)
        model.router.push(.sessions(.agent(session: session, agent: "agent-a7c1")))
        XCTAssertEqual(model.router.detail, .sessions(.transcript(id: session, message: nil)), "the session's row stays selected")
        try snapshot(model, named: "layout-push-agent", size: Self.sizes[0].size)
    }

    /// A list pushed on the list column fills the window too, with Back.
    func testAListPushedOnTheList() throws {
        try snapshotEach("layout-sport-history") { model in
            model.router.sidebar = .sport
            model.router.open(.sport(.history(day: nil, week: true)))
        }
    }

    func testSport() throws {
        try snapshotPlace(.sport, named: "layout-sport")
    }

    func testMeals() throws {
        try snapshotPlace(.meals, named: "layout-meals")
    }

    func testSavoir() async throws {
        for (label, size) in Self.sizes {
            let model = AppModel.preview()
            await model.knowledge.refresh()
            model.router.sidebar = .knowledge
            try snapshot(model, named: "layout-savoir-\(label)", size: size)
        }
    }

    func testSavoirWithAFicheOpen() async throws {
        for (label, size) in Self.sizes {
            let model = AppModel.preview()
            await model.knowledge.refresh()
            model.router.sidebar = .knowledge
            model.knowledge.select("acme-deploy-window")
            await model.knowledge.load(note: "acme-deploy-window")
            try snapshot(model, named: "layout-savoir-fiche-\(label)", size: size)
        }
    }

    /// The `Settings` window keeps its own size whatever the main window's.
    func testSettingsWindow() throws {
        let model = AppModel.preview()
        let data = try MacSnapshot.png(
            of: SettingsRootView(route: .root).lineupEnvironment(model), size: SettingsSnapshots.window, colorScheme: .light)
        attach(data, named: "layout-settings")
    }

    private func snapshotPlace(_ place: Place, named name: String) throws {
        try snapshotEach(name) { $0.router.sidebar = place }
    }

    private func snapshotEach(_ name: String, prepare: (AppModel) -> Void) throws {
        for (label, size) in Self.sizes {
            let model = AppModel.preview()
            prepare(model)
            try snapshot(model, named: "\(name)-\(label)", size: size)
        }
    }

    private func snapshot(_ model: AppModel, named name: String, size: CGSize) throws {
        let view = RootSplitView().shellPresentations().lineupEnvironment(model)
            .environment(\.controlActiveState, .key)
        let data = try MacSnapshot.png(of: view, size: size, colorScheme: .light, settle: 3.5)
        attach(data, named: name)
    }

    private func attach(_ data: Data, named name: String) {
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
        attachment.name = "\(name).png"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

import HubAPI
import HubCore
import HubDesign
import HubDesignGallery
import HubFixtures
import HubStore
import SwiftUI
import XCTest

@testable import Lineup

/// Aujourd'hui on the Mac (ARCHITECTURE §9.4): each scope rendered tall enough to show every
/// section down to the footer, then the states of DESIGN §10 and the per-source failure rows.
@MainActor
final class TodaySnapshots: XCTestCase {
    override func tearDown() async throws {
        HubClock.reset()
        for key in ["TodayReadyExpanded", "TodayScope", "TodayScroll"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    func testScopes() async throws {
        for (scope, name) in [(HubCore.Scope.all, "today"), (.pro, "today-pro"), (.perso, "today-perso")] {
            let model = AppModel.preview(MockOptions(clock: .live))
            await prepare(model, scope: scope)
            try snapshotTall(.today(.inbox), named: name, model: model)
        }
    }

    func testReadyExpanded() async throws {
        UserDefaults.standard.set(true, forKey: "TodayReadyExpanded")
        let model = AppModel.preview(MockOptions(clock: .live))
        await prepare(model, scope: .all)
        try snapshotTall(.today(.inbox), named: "today-ready", model: model, height: 2600)
    }

    /// "Depuis hier" is a morning section: the mock and the app's clock at 9:30 today.
    func testMorning() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Fixtures.timeZone
        let morning = calendar.date(bySettingHour: 9, minute: 30, second: 0, of: Date())!
        HubClock.pin(at: morning)
        let model = AppModel.preview(MockOptions(clock: .fixed(morning)))
        await prepare(model, scope: .pro)
        try snapshotTall(.today(.inbox), named: "today-morning", model: model)
    }

    func testSourceFailuresAndStaleness() async throws {
        for (fixture, name) in [("overview-dev-down", "today-dev-down"), ("overview-stale", "today-stale")] {
            HubClock.pin(at: fixture == "overview-stale" ? Fixtures.staleNow : Fixtures.now)
            let options = MockOptions(clock: .fixed(Fixtures.now))
            let client = FixtureOverviewClient(base: MockHubClient(options: options), fixture: fixture)
            let stores = HubStores(location: .temporary(), keychain: KeychainStore(storage: MemorySecretStorage()))
            let model = AppModel(mode: .mock(options), client: client, stores: stores, pairing: .paired(host: "mock"))
            await prepare(model, scope: .all)
            try snapshotTall(.today(.inbox), named: name, model: model, height: 1400)
        }
    }

    func testOfflineWithCache() async throws {
        let model = AppModel.preview(MockOptions(clock: .live))
        await prepare(model, scope: .all)
        await (model.repository.client as! MockHubClient).setOffline(true)
        await model.overview.refresh()
        try snapshotScreen(.today(.inbox), named: "today-offline", model: model)
    }

    func testStates() async throws {
        let cases: [(MockOptions, String)] = [
            (MockOptions(scenario: .empty, clock: .live), "today-empty"),
            (MockOptions(clock: .live, failures: [MockFailure("GET /overview", .server(status: 503, code: nil, detail: nil))]), "today-server-down"),
            (MockOptions(scenario: .offline, clock: .live), "today-offline-empty"),
            (MockOptions(scenario: .unpaired, clock: .live), "today-unpaired"),
        ]
        for (options, name) in cases {
            let model = AppModel.preview(options)
            await model.overview.refresh()
            try snapshotScreen(.today(.inbox), named: name, model: model)
        }
    }

    /// The skeleton: the first load never answers while the picture is taken.
    func testLoading() throws {
        let model = AppModel.preview(MockOptions(latency: .seconds(60), clock: .live))
        try snapshotScreen(.today(.inbox), named: "today-loading", model: model)
    }

    /// A due reminder cleared with its own "Fait" (the row's primary action, as `e` runs it): gone
    /// from the list, the undo toast at the bottom, both from the product code.
    func testUndoToast() async throws {
        // The fixtures' afternoon, when two reminders are due.
        HubClock.pin(at: Fixtures.now)
        let model = AppModel.preview()
        await prepare(model, scope: .all)
        let row = try XCTUnwrap(model.overview.state.value?.attention.first { $0.kind == .reminder && $0.reason == .due })
        let actions = TodayActions(
            router: model.router, overview: model.overview, toasts: model.toasts, isProLocked: { false }, open: { model.router.showDetail($0) },
            repeats: { model.reminders.reminder(id: $0.itemID)?.repeats })
        let markDone = try XCTUnwrap(actions.itemActions(for: row).markDone, "a due reminder has Fait")
        markDone()
        XCTAssertTrue(model.overview.isHidden(row))
        XCTAssertFalse(model.overview.state.value?.attention.contains { $0.id == row.id } ?? true)
        let repeats = model.reminders.reminder(id: row.itemID)?.repeats == true
        XCTAssertEqual(model.toasts.current?.message, TodayCopy.string(repeats ? "today.toast.done_today" : "today.toast.done"))
        let view = NavigationStack { RouteView(route: .today(.inbox)) }
            .undoToast(model.toasts)
            .lineupEnvironment(model)
        try attach(view, named: "today-toast", size: CGSize(width: 1280, height: 800))
        // Nothing is sent from a picture.
        model.toasts.performAction()
    }

    /// "Nouveautés" with "Tout marquer lu" at the end of its header, then pressed: its PR and
    /// issue rows gone behind the undo toast, the handoff's run left.
    func testNewsReadAll() async throws {
        HubClock.pin(at: Fixtures.now)
        let model = AppModel.preview()
        await prepare(model, scope: .all)
        let view = NavigationStack { RouteView(route: .today(.inbox)) }
            .undoToast(model.toasts)
            .lineupEnvironment(model)
        try attach(view, named: "today-news", size: CGSize(width: 1280, height: 1100))
        let actions = TodayActions(router: model.router, overview: model.overview, toasts: model.toasts, isProLocked: { false }, open: { model.router.showDetail($0) })
        actions.markAllNewsRead(try XCTUnwrap(model.overview.state.value?.news))
        XCTAssertEqual(model.overview.state.value?.news.map(\.kind), [.handoff])
        XCTAssertEqual(model.toasts.current?.message, TodayCopy.string("today.toast.news_read"))
        try attach(view, named: "today-news-read-all", size: CGSize(width: 1280, height: 1100))
        // Nothing is sent from a picture.
        model.toasts.performAction()
    }

    /// The list column's real width (DESIGN §3.3: 320 to 380 pt), with the clock pinned on the
    /// fixtures' afternoon so the times of "Aujourd'hui" read as they will.
    func testListColumnWidth() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Fixtures.timeZone
        let afternoon = calendar.date(bySettingHour: 15, minute: 30, second: 0, of: Date())!
        HubClock.pin(at: afternoon)
        let model = AppModel.preview(MockOptions(clock: .fixed(afternoon)))
        await prepare(model, scope: .all)
        try snapshotTall(.today(.inbox), named: "today-narrow", model: model, width: 360, height: 3000)
    }

    func testSectionScreen() async throws {
        let model = AppModel.preview(MockOptions(clock: .live))
        await model.overview.refresh()
        try snapshotScreen(.today(.section(.attention)), named: "today-attention", model: model)
    }

    // MARK: Helpers

    /// What the screen's own `.task` loads, awaited, so the hero and the meal gauges are there.
    func testSectionsSheet() throws {
        let model = AppModel.preview()
        model.settings.updateDevice {
            $0.todaySections.move(.today, by: -5, in: .all)
            $0.todaySections.setHidden(true, .ready, in: .all)
        }
        defer { model.settings.updateDevice { $0.todaySections = TodaySectionOrder() } }
        try snapshotView(TodaySectionsSheet(scope: .all).lineupEnvironment(model), named: "today-sections", size: CGSize(width: 420, height: 560))
    }

    private func prepare(_ model: AppModel, scope: HubCore.Scope) async {
        model.scope = scope
        await model.overview.refresh(scope: scope)
        await model.reminders.refresh()
        guard scope != .pro else { return }
        await model.guides.refresh()
        await model.meals.refresh(day: LocalDay.today())
        let saved = await model.repository.stores.local.value
        if let id = PersoHeroResolver(model: model, saved: saved).nextSessionGuideID {
            await model.guides.load(guide: id)
        }
    }

    private func snapshotTall(_ route: Route, named name: String, model: AppModel, width: CGFloat = 1280, height: CGFloat = 2200) throws {
        let view = NavigationStack { RouteView(route: route) }
            .lineupEnvironment(model)
        try attach(view, named: name, size: CGSize(width: width, height: height))
    }

    private func attach(_ view: some View, named name: String, size: CGSize) throws {
        for scheme in [ColorScheme.light, .dark] {
            let data = try XCTUnwrap(MacSnapshot.png(of: view, size: size, colorScheme: scheme), name)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "\(name)-mac-\(scheme == .dark ? "dark" : "light").png"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

/// The mock, with `GET /overview` answered from a fixture (a source down, stale data).
private struct FixtureOverviewClient: HubClientProtocol {
    let base: MockHubClient
    let fixture: String

    func fetch<Response: Sendable>(
        _ endpoint: Endpoint<Response>, ifNoneMatch etag: String?
    ) async throws(APIError) -> Fetched<Response> {
        guard endpoint.descriptor.path == "/overview" else {
            return try await base.fetch(endpoint, ifNoneMatch: etag)
        }
        do {
            let data = try Fixtures.data(fixture)
            return .modified(try endpoint.decodeResponse(data), etag: nil, body: data)
        } catch {
            throw .decoding(description: "\(error)")
        }
    }

    func perform(_ request: RequestDescriptor) async throws(APIError) -> RawResponse {
        try await base.perform(request)
    }
}

import HubCore
import HubDesign
import HubAPI
import HubDesignGallery
import SwiftUI
import XCTest

@testable import Lineup

/// Réglages on Mac: the `Settings` window (sidebar and section) on each section, the pairing
/// sheet, and the states: the Pro lock on, locked and refused, the expired code, an empty
/// outbox, the server offline and failing, notifications denied, an unpaired device, and the
/// largest text size. The outbox holds one refused and one waiting write, as after a spell
/// offline, unless the state says otherwise.
@MainActor
final class SettingsSnapshots: XCTestCase {
    static let window = CGSize(width: 820, height: 640)

    override func setUp() async throws {
        if case .fixed(let now) = MockOptions.fixed.clock { HubClock.pin(at: now) }
    }

    override func tearDown() async throws {
        HubClock.reset()
    }

    func testSettingsWindow() async throws {
        let model = try await loaded(.preview(), outbox: true)
        for section in SettingsRoute.Section.allCases {
            try snapshot(SettingsRootView(route: .section(section)), named: "settings-\(section.rawValue)", model: model)
        }
    }

    func testPairingSheet() throws {
        try snapshot(
            NavigationStack { SettingsRootView(route: .pairDevice) }, named: "settings-pair", model: .preview(),
            size: CGSize(width: 460, height: 640))
    }

    func testPairingFailed() throws {
        let model = AppModel.preview(MockOptions(clock: MockOptions.fixed.clock, failures: [MockFailure("POST /pairing-codes", .offline)]))
        try snapshot(
            NavigationStack { SettingsRootView(route: .pairDevice) }, named: "settings-pair-failed", model: model,
            size: CGSize(width: 460, height: 640))
    }

    func testLockStates() async throws {
        let on = try await loaded(.preview())
        on.appLock.demo(enabled: true, locked: false, refuses: false)
        try snapshot(SettingsRootView(route: .section(.security)), named: "settings-security-lock-on", model: on)

        let refused = try await loaded(.preview())
        refused.appLock.demo(enabled: true, locked: true, refuses: true)
        try snapshot(
            NavigationStack { Color.clear.proLock(space: .pro) }, named: "settings-lock-refused", model: refused,
            size: CGSize(width: 820, height: 560))

        let locked = try await loaded(.preview())
        locked.appLock.demo(enabled: true, locked: true, refuses: false)
        try snapshot(
            NavigationStack { Color.clear.proLock(space: .pro) }, named: "settings-lock", model: locked,
            size: CGSize(width: 820, height: 560))
    }

    /// The lock armed: a Pro screen reached any way (here the PR list, as a link would open it)
    /// shows the lock, and Aujourd'hui in Tout keeps its Perso rows and redacts the Pro ones.
    func testProLockCoversProScreensAndRedactsTout() async throws {
        let locked = try await loaded(.preview())
        locked.appLock.demo(enabled: true, locked: true, refuses: false)
        await locked.dev.refresh()
        await locked.overview.refresh(scope: .all)
        try snapshot(NavigationStack { RouteView(route: .dev(.pullRequests)) }, named: "lock-dev", model: locked, schemes: [.light])
        try snapshot(NavigationStack { RouteView(route: .today(.inbox)) }, named: "lock-today-all", model: locked, schemes: [.light])

        XCTAssertEqual(Route.dev(.pullRequests).lockedSpace { _ in nil }, .pro)
        XCTAssertEqual(Route.handoffs(.detail(id: "h")).lockedSpace { _ in nil }, .pro)
        XCTAssertEqual(Route.sessions(.transcript(id: "s", message: nil)).lockedSpace { _ in nil }, .pro)
        XCTAssertEqual(Route.reminders(.detail(id: "r")).lockedSpace { _ in .pro }, .pro)
        XCTAssertNil(Route.reminders(.detail(id: "r")).lockedSpace { _ in .perso })
        XCTAssertNil(Route.reminders(.list(space: nil)).lockedSpace { _ in nil })
        XCTAssertNil(Route.today(.inbox).lockedSpace { _ in nil })
        XCTAssertNil(Route.meals(.day(nil)).lockedSpace { _ in nil })
    }

    func testEmptyOutbox() async throws {
        let model = try await loaded(.preview())
        try snapshot(SettingsRootView(route: .section(.data)), named: "settings-data-empty", model: model)
    }

    func testServerStates() async throws {
        for scenario in [MockOptions.Scenario.offline, .failing, .unpaired] {
            let model = try await loaded(.preview(MockOptions(scenario: scenario, clock: MockOptions.fixed.clock)))
            for section in [SettingsRoute.Section.spaces, .devices, .data] {
                try snapshot(
                    SettingsRootView(route: .section(section)), named: "settings-\(section.rawValue)-\(scenario.rawValue)", model: model,
                    schemes: [.light])
            }
        }
    }

    /// One list: the Mac and its app as one row, the other computers and phones beside it.
    func testDevicesInOneList() async throws {
        let model = try await loaded(.preview())
        await model.sessions.refreshComputers()
        let rows = model.devices.rows(model.sessions.computers)
        let mac = try XCTUnwrap(rows.first { $0.computer?.machine == "mac" })
        XCTAssertNotNil(mac.app, "the app whose machine is mac and the computer mac are one row")
        XCTAssertTrue(mac.capabilities.contains(.app) && mac.capabilities.contains(.uploads))
        XCTAssertEqual(rows.filter { $0.app?.id == mac.app?.id }.count, 1)
        try snapshot(SettingsRootView(route: .section(.devices)), named: "settings-devices-one-list", model: model)
    }

    func testLargeText() async throws {
        let model = try await loaded(.preview(), outbox: true)
        for section in [SettingsRoute.Section.devices, .data] {
            try snapshot(
                SettingsRootView(route: .section(section)).environment(\.dynamicTypeSize, .accessibility2),
                named: "settings-\(section.rawValue)-ax", model: model, schemes: [.light])
        }
    }

    private func loaded(_ model: AppModel, outbox: Bool = false) async throws -> AppModel {
        if outbox { await SettingsDemo.seedOutbox(model.repository.stores.outbox) }
        await model.settings.refresh()
        await model.settings.refreshLocal()
        await model.settings.refreshOverview()
        await model.devices.refresh()
        return model
    }

    private func snapshot(
        _ view: some View, named name: String, model: AppModel, size: CGSize = window,
        schemes: [ColorScheme] = [.light, .dark]
    ) throws {
        let hosted = view.lineupEnvironment(model)
        for scheme in schemes {
            let data = try MacSnapshot.png(of: hosted, size: size, colorScheme: scheme, settle: 1.6)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "\(name)-mac-\(scheme == .dark ? "dark" : "light").png"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

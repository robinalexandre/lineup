import HubAPI
import HubCore
import HubDesign
import HubDesignGallery
import HubStore
import SwiftUI
import XCTest

@testable import Lineup

/// The computers at a glance under the plan in Sessions (API §8.9, DESIGN §6.7), on the demo
/// hub: one laptop on its battery, one server with its disk nearly full and no battery;
/// `sessions-computers-*-mac-<light|dark>.png`.
@MainActor
final class ComputersSnapshots: XCTestCase {
    func testComputersOpenAndClosed() async throws {
        let model = AppModel.preview()
        await model.sessions.refreshComputers()
        XCTAssertEqual(model.sessions.computers.count, 2)
        XCTAssertEqual(model.sessions.computers[1].knownWarnings, [.diskLow])
        XCTAssertNil(model.sessions.computers[1].battery, "a computer without a battery shows none, never 0")

        try snapshot(List { ComputersRow(startsOpen: true) }, model: model, named: "sessions-computers")
        try snapshot(List { ComputersRow() }, model: model, named: "sessions-computers-closed")
    }

    func testComputersFollowTheHubsAnswer() async throws {
        let model = AppModel.preview()
        XCTAssertTrue(model.sessions.computers.isEmpty, "nothing is shown before the first read")
        await model.sessions.refreshComputers()
        XCTAssertFalse(model.sessions.computers.isEmpty)
        XCTAssertNil(model.sessions.computersError)
    }

    func testTheFiguresOfAComputer() {
        let figures = ComputersCopy.figures(
            ComputerStatus(
                machine: "tower", os: "linux", battery: .init(percent: 9, charging: false, plugged: false),
                memory: .init(total: 32 << 30, free: 30 << 30), disk: .init(total: 500 << 30, free: 10 << 30),
                uptimeSeconds: 12 * 86_400, warnings: ["disk_low", "battery_low"]))
        XCTAssertEqual(figures.map(\.kind), [.battery, .memory, .disk, .uptime])
        XCTAssertTrue(figures[0].isHigh && figures[2].isHigh)
        XCTAssertFalse(figures[1].isHigh)
        XCTAssertNil(figures[3].gauge)
        XCTAssertTrue(ComputersCopy.figures(ComputerStatus(machine: "empty")).isEmpty)
    }

    private func snapshot(_ view: some View, model: AppModel, named name: String) throws {
        let root = NavigationStack { view }.lineupEnvironment(model)
        for scheme in [ColorScheme.light, .dark] {
            let data = try XCTUnwrap(MacSnapshot.png(of: root, colorScheme: scheme), name)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "\(name)-mac-\(scheme == .dark ? "dark" : "light").png"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

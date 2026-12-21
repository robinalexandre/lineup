import HubAPI
import HubCore
import HubDesign
import HubFixtures
import SwiftUI
import XCTest

@testable import Lineup

/// Réglages › Comptes bancaires on Mac, on the mock's fixtures, and its gate on the hub's features.
@MainActor
final class BankingSnapshots: XCTestCase {
    override func setUp() async throws {
        if case .fixed(let now) = MockOptions.fixed.clock { HubClock.pin(at: now) }
    }

    override func tearDown() async throws {
        HubClock.reset()
    }

    func testTheList() throws {
        let view = NavigationStack { SettingsSectionView(section: .banking) }
            .lineupEnvironment(.preview())
        try snapshotView(view, named: "banking-list", size: CGSize(width: 620, height: 900))
    }

    func testTheSectionIsGatedByTheHub() {
        XCTAssertEqual(SettingsRoute.Section.banking.feature, .banking)
        XCTAssertEqual(Route.settings(.section(.banking)).features, [.banking])
        let capabilities = HubCapabilities(defaults: nil)
        capabilities.update(HubAbout(features: ["guides"]))
        XCTAssertFalse(SettingsRoute.Section.groups(offered: capabilities).joined().contains(.banking))
        capabilities.update(HubAbout(features: ["guides", "banking"]))
        XCTAssertTrue(SettingsRoute.Section.groups(offered: capabilities).joined().contains(.banking))
    }
}

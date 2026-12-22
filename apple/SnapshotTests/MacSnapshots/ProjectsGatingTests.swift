import HubCore
import XCTest

@testable import Lineup

/// Projects and the one Sport and activity line, as the hub's `/about` decides them: an older
/// hub that does not list `projects` shows no Projects row, and the line stays while either the
/// guides or the goals are served.
@MainActor
final class ProjectsGatingTests: XCTestCase {
    private func capabilities(_ features: [String]?) -> HubCapabilities {
        let model = HubCapabilities(defaults: nil)
        model.update(HubAbout(features: features))
        return model
    }

    func testAnOlderHubShowsNoProjectsRow() {
        let older = capabilities(["dev", "reminders", "guides", "goals"])
        XCTAssertFalse(older.offers(.persoProjects))
        XCTAssertFalse(older.offers(.proProjects))
        XCTAssertNotNil(older.missingFeature(for: .projects(.list(space: .perso))))
    }

    func testANewerHubShowsProjectsInBothSpaces() {
        let newer = capabilities(["dev", "reminders", "projects"])
        XCTAssertTrue(newer.offers(.persoProjects) && newer.offers(.proProjects))
        XCTAssertNil(newer.missingFeature(for: .projects(.plan(id: "p1", space: .pro))))
        XCTAssertTrue(Place.persoHub.contains(.persoProjects) && Place.persoSidebar.contains(.persoProjects))
        XCTAssertTrue(Place.proHub.contains(.proProjects) && Place.proSidebar.contains(.proProjects))
    }

    func testHealthHoldsItsPlacesAndStaysWithAnyOfThem() {
        XCTAssertEqual(Place.persoHub.first, .health)
        XCTAssertEqual(Place.healthPlaces, [.meals, .recipes, .sport, .activity, .healthProfile])
        XCTAssertTrue(Set(Place.healthPlaces).isDisjoint(with: Place.persoHub + Place.persoSidebar))
        for feature in ["guides", "goals", "meals", "health_profile"] { XCTAssertTrue(capabilities([feature]).offers(.health), feature) }
        XCTAssertFalse(capabilities(["dev"]).offers(.health))
        XCTAssertFalse(capabilities(["goals"]).offers(.sport))
        XCTAssertFalse(capabilities(["meals"]).offers(Place.healthProfile), "an older hub has no profile")
        XCTAssertEqual(Place.parent(of: .activity), .activity)
    }

    func testBackFromAScreenOfHealthLeadsToHealth() {
        let phone = Router(layout: .tabs)
        phone.reveal(.meals(.day(nil)))
        XCTAssertEqual(phone.stacks[.perso], [.health(.home), .meals(.day(nil))])
        phone.reveal(.health(.profile))
        XCTAssertEqual(phone.stacks[.perso], [.health(.home), .health(.profile)])
        XCTAssertEqual(DeepLink("hub://health-profile", linkHost: nil), .route(.health(.profile)))
    }

    func testAPlanLinkOpensThePlanInItsSpace() {
        XCTAssertEqual(DeepLink("hub://project/p0123?space=pro"), .route(.projects(.plan(id: "p0123", space: .pro))))
        XCTAssertEqual(DeepLink("hub://project/p0123"), .route(.projects(.plan(id: "p0123", space: .perso))))
        XCTAssertEqual(
            DeepLink.url(for: .projects(.plan(id: "p0123", space: .pro)))?.absoluteString, "hub://project/p0123?space=pro")
    }

    func testAProjectsRouteBelongsToTheListItWasOpenedFrom() {
        XCTAssertEqual(Place.parent(of: .projects(.list(space: .pro))), .proProjects)
        XCTAssertEqual(Place.parent(of: .projects(.plan(id: "p1", space: .perso))), .persoProjects)
        XCTAssertEqual(Place.persoProjects.route(), .projects(.list(space: .perso)))
    }
}

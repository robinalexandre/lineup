import HubAPI
import HubCore
import SwiftUI
import XCTest

@testable import Lineup

/// Santé in the sidebar, Mon profil, and the figures typed there.
@MainActor
final class HealthSnapshots: XCTestCase {
    func testTheProfileBesideTheSidebar() throws {
        let model = AppModel.preview()
        model.router.sidebar = .healthProfile
        try snapshotShell(model, named: "health-profile")
    }

    func testTheProfileAlone() throws {
        let view = NavigationStack { HealthProfileScreen() }.lineupEnvironment(.preview())
        try snapshotView(view, named: "health-profile-form", size: CGSize(width: 520, height: 1000))
    }

    func testOnlyWhatChangedIsSaved() throws {
        let page = HealthProfilePage(
            profile: HealthProfile(weightKg: 80, heightCm: 178, sex: .unknown, goal: .gain), weightUnasked: true)
        var draft = HealthProfileDraft(page)
        XCTAssertEqual(draft.changes(from: page)?.isEmpty, true, "a value this version doesn't know is left alone")
        draft.weight = "79,5"
        draft.goal = nil
        draft.weightUnasked = false
        XCTAssertEqual(
            draft.changes(from: page)?.fields,
            ["weight_kg": .number(79.5), "goal": .empty, "weight_unasked": .flag(false)])
    }

    func testAnUnfinishedTargetIsNotSaved() {
        let page = HealthProfilePage()
        var draft = HealthProfileDraft(page)
        draft.kcalLow = "2000"
        XCTAssertNil(draft.changes(from: page), "one end only")
        draft.kcalHigh = "1800"
        XCTAssertNil(draft.changes(from: page), "low over high")
        draft.kcalHigh = "2200"
        XCTAssertEqual(draft.changes(from: page)?.fields, ["kcal": .band(Band(low: 2000, high: 2200))])
        draft.height = "tall"
        XCTAssertNil(draft.changes(from: page))
    }

    func testASuggestionFillsTheTargetsItHas() {
        let page = HealthProfilePage()
        var draft = HealthProfileDraft(page)
        draft.use(.init(proteinG: Band(low: 95, high: 130)))
        XCTAssertEqual(draft.changes(from: page)?.fields, ["protein_g": .band(Band(low: 95, high: 130))])
    }

    func testAJournalWithoutTargets() throws {
        let day = MealsDay(date: LocalDay("2026-12-22")!, targetsSet: ["kcal"])
        let content = MealsDayContent(day: day)
        XCTAssertNil(content.proteinGauge)
        XCTAssertNotNil(content.energyGauge)
        let view = TotalsCard(content: content, sideBySide: true).padding().lineupEnvironment(.preview())
        try snapshotView(view, named: "meals-one-target", size: CGSize(width: 700, height: 260))
    }
}

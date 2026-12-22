import HubCore
import XCTest

@testable import Lineup

@MainActor
final class PlaceSummaryTests: XCTestCase {
    func testRecipesAndGuidesStayOnceTheLastOneIsDeleted() {
        for kind in [GuideKind.recipe, .guide] {
            let empty = AppModel.guides(kind, count: 0)
            XCTAssertFalse(empty.isHidden)
            guard case .about = empty.line else { return XCTFail("says what the row is for, not a count of 0") }
            XCTAssertFalse(AppModel.guides(kind, count: 3).isHidden)
        }
    }

    func testTheMessageForAGuideWaitsForWhatThePersonWantsToDo() {
        XCTAssertEqual(RecipesCopy.guidePrompt("  \n"), "")
        XCTAssertTrue(RecipesCopy.guidePrompt(" fit a tap ").contains("fit a tap."))
    }
}

import Foundation
import Testing
@testable import HubDesign

@Suite("Split flips")
struct SplitFlipsTests {
    @Test("A split that keeps flipping is held, then allowed again once it settles")
    func holdsAFightingSplit() {
        let flips = SplitFlips(limit: 3, window: 1.5)
        let start = Date(timeIntervalSince1970: 0)
        #expect(flips.allow(at: start))
        #expect(flips.allow(at: start.addingTimeInterval(0.01)))
        #expect(flips.allow(at: start.addingTimeInterval(0.02)))
        #expect(!flips.allow(at: start.addingTimeInterval(0.03)))
        #expect(!flips.allow(at: start.addingTimeInterval(1.0)))
        #expect(flips.allow(at: start.addingTimeInterval(2.0)))
    }

    @Test("Two panes from 700 pt, back to one under 660 pt, never flipping in between")
    func splitsByWidthWithAGap() {
        var split = PaneSplit()
        split = split.measured(402)
        #expect(!split.isWide)
        split = split.measured(720)
        #expect(split.isWide)
        #expect(split.listWidth == 320)
        split = split.measured(680)
        #expect(split.isWide)
        split = split.measured(659)
        #expect(!split.isWide)
        split = split.measured(690)
        #expect(!split.isWide)
        split = split.measured(890)
        #expect(split.isWide && split.listWidth == 392)
    }

    @Test("The open Duo splits on its side only, an iPad upright still does")
    func splitsTheDuoOnItsSideOnly() {
        #expect(!PaneSplit().measured(626).isWide)
        #expect(PaneSplit().measured(890).isWide)
        #expect(!PaneSplit().measured(890).measured(626).isWide)
        #expect(PaneSplit().measured(744).isWide)
    }

    @Test("Folding and unfolding by hand is never held")
    func allowsRealPoseChanges() {
        let flips = SplitFlips()
        let start = Date(timeIntervalSince1970: 0)
        for second in 0..<10 {
            #expect(flips.allow(at: start.addingTimeInterval(Double(second) * 2)))
        }
    }
}

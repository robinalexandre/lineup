import CoreGraphics
import Testing
@testable import HubDesign

@Suite("End of a scrolling conversation")
struct ScrollEndTests {
    /// An 874 pt screen over 10,305 pt of messages, with 153 pt of composer and tab bar.
    private let end = ScrollEnd(offset: 9_584, length: 10_458, visibleEnd: 10_458)

    private func reading(offset: CGFloat, length: CGFloat = 10_458) -> ScrollEnd {
        ScrollEnd(offset: offset, length: length, visibleEnd: offset + 874)
    }

    @Test("The end is reached within a few points of the bottom")
    func reachesTheEnd() {
        #expect(reading(offset: 9_584).isReached)
        #expect(reading(offset: 9_540).isReached)
        #expect(!reading(offset: 9_500).isReached)
    }

    @Test("Scrolling up leaves the end, coming back reaches it")
    func leavesAndReturns() {
        let up = reading(offset: 9_000)
        #expect(up.step(from: end, atEnd: true, byHand: true) == .left)
        #expect(up.step(from: end, atEnd: true, byHand: false) == .left)
        #expect(end.step(from: up, atEnd: false, byHand: true) == .reached)
    }

    @Test("What arrives under a reader at the end never moves them off it")
    func growthStaysAtTheEnd() {
        let grown = reading(offset: 9_584, length: 12_000)
        #expect(grown.step(from: end, atEnd: true, byHand: false) == .outgrown)
        #expect(grown.step(from: end, atEnd: true, byHand: true) == .left)
    }

    @Test("What arrives under a reader who is up leaves them there")
    func growthWhileUp() {
        let up = reading(offset: 5_000)
        let grown = reading(offset: 5_000, length: 12_000)
        #expect(grown.step(from: up, atEnd: false, byHand: false) == .unchanged)
    }

    @Test("A scroll on its way down does not leave the end")
    func followingDown() {
        let start = reading(offset: 9_584, length: 12_000)
        let halfway = reading(offset: 10_500, length: 12_000)
        #expect(halfway.step(from: start, atEnd: true, byHand: false) == .unchanged)
    }

    @Test("A view left past the end of what it shows goes back to the end")
    func overshootIsCaught() {
        // A reply folds a progress line and the working row: 600 pt fewer under the reader.
        let shrunk = reading(offset: 9_584, length: 9_858)
        #expect(shrunk.isOvershot)
        #expect(shrunk.step(from: end, atEnd: true, byHand: false) == .overshot)
        #expect(shrunk.step(from: end, atEnd: false, byHand: false) == .overshot)
    }

    @Test("A blank past the last row shows only against the real length, never an estimated one")
    func blankNeedsTheRealLength() {
        // The rows end at 10,458; a lazy stack still counts 2,400 pt more for those it has not drawn.
        let estimated = reading(offset: 11_984, length: 12_858)
        #expect(estimated.step(from: end, atEnd: true, byHand: false) == .reached)
        let measured = reading(offset: 11_984)
        #expect(measured.step(from: end, atEnd: true, byHand: false) == .overshot)
    }

    @Test("The keyboard closing over a reply shorter than what it replaced goes back to the end")
    func keyboardClosing() {
        let withKeyboard = ScrollEnd(offset: 9_920, length: 10_794, visibleEnd: 10_794)
        let closed = ScrollEnd(offset: 9_920, length: 10_390, visibleEnd: 10_794)
        #expect(closed.step(from: withKeyboard, atEnd: true, byHand: false) == .overshot)
    }

    @Test("Sending a long draft, whose field folds under the bubble it became, goes back to the end")
    func sendingALongDraft() {
        // The bubble is laid out first, then the field gives back more than the bubble took.
        let bubble = reading(offset: 9_584, length: 10_578)
        #expect(bubble.step(from: end, atEnd: true, byHand: false) == .outgrown)
        let folded = ScrollEnd(offset: 9_704, length: 10_458, visibleEnd: 10_578)
        #expect(folded.step(from: bubble, atEnd: true, byHand: false) == .overshot)
    }

    @Test("A drag past the end, or a thread shorter than the screen, is not an overshoot")
    func bounceAndShortThreadsAreNot() {
        let bounce = reading(offset: 9_700)
        #expect(bounce.step(from: end, atEnd: true, byHand: true) == .reached)
        let short = ScrollEnd(offset: -100, length: 400, visibleEnd: 774)
        #expect(!short.isOvershot)
        #expect(short.step(from: short, atEnd: true, byHand: false) == .reached)
        #expect(!end.isOvershot)
    }
}

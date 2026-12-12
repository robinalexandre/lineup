import Testing
@testable import HubCore

@Suite("Feedback timing")
struct FeedbackTimingTests {
    typealias Phase = FeedbackTiming.Phase

    func phase(_ ms: Int, _ expectation: FeedbackTiming.Expectation = .quick) -> Phase {
        FeedbackTiming.phase(after: .milliseconds(ms), expecting: expectation)
    }

    @Test("A quick action shows nothing, then a disabled look, a spinner after 1 s, stages after 3 s")
    func quick() {
        #expect(phase(0) == .idle)
        #expect(phase(99) == .idle)
        #expect(phase(100) == .disabled)
        #expect(phase(999) == .disabled)
        #expect(phase(1000) == .spinner)
        #expect(phase(2999) == .spinner)
        #expect(phase(3000) == .stages)
    }

    @Test("An action known to take seconds shows its spinner after ~200 ms")
    func seconds() {
        #expect(phase(50, .seconds) == .idle)
        #expect(phase(150, .seconds) == .disabled)
        #expect(phase(200, .seconds) == .spinner)
        #expect(phase(3000, .seconds) == .stages)
    }

    @Test("A long action names its stage as soon as the spinner shows")
    func long() {
        #expect(phase(50, .long) == .idle)
        #expect(phase(150, .long) == .disabled)
        #expect(phase(200, .long) == .stages)
    }

    @Test("The next change is the next mark, and none once the last phase is reached")
    func nextChange() {
        #expect(FeedbackTiming.nextChange(after: .zero) == .milliseconds(100))
        #expect(FeedbackTiming.nextChange(after: .milliseconds(100)) == .seconds(1))
        #expect(FeedbackTiming.nextChange(after: .seconds(1)) == .seconds(3))
        #expect(FeedbackTiming.nextChange(after: .seconds(3)) == nil)
        #expect(FeedbackTiming.nextChange(after: .milliseconds(150), expecting: .long) == .milliseconds(200))
        #expect(FeedbackTiming.nextChange(after: .milliseconds(200), expecting: .long) == nil)
    }
}

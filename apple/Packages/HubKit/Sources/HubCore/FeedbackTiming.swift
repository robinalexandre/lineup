import Foundation

/// What a confirmed action's control shows while it waits for the server (DESIGN §4.6): nothing
/// at first, then a disabled look, a spinner, and the stage it is at once it runs long. The
/// control ignores taps from the first instant, whatever it looks like.
public enum FeedbackTiming {
    public enum Phase: Int, Comparable, Sendable {
        /// Under ~100 ms: the control looks as it did, so a quick answer never flickers.
        case idle
        /// The control is dimmed and disabled.
        case disabled
        /// A spinner in place of the label, the label's width kept.
        case spinner
        /// The spinner and the stage the action is at ("Fusion sur GitHub…").
        case stages

        public static func < (lhs: Phase, rhs: Phase) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// How long the action usually takes, when the caller knows.
    public enum Expectation: Sendable {
        /// Under a second (most writes): the spinner comes only if it runs past 1 s.
        case quick
        /// One to three seconds (a merge, a deployment's approval): the spinner after ~200 ms.
        case seconds
        /// Longer: the spinner after ~200 ms, and stage labels as soon as it shows.
        case long
    }

    public static let quiet: Duration = .milliseconds(100)
    public static let spinnerDelay: Duration = .milliseconds(200)
    public static let spinnerWhenQuick: Duration = .seconds(1)
    public static let stagesAfter: Duration = .seconds(3)

    public static func phase(after elapsed: Duration, expecting expectation: Expectation = .quick) -> Phase {
        if elapsed < quiet { return .idle }
        let spinnerAt = expectation == .quick ? spinnerWhenQuick : spinnerDelay
        if elapsed < spinnerAt { return .disabled }
        if expectation == .long || elapsed >= stagesAfter { return .stages }
        return .spinner
    }

    /// When the phase after `elapsed` ends, for a view that redraws only when it changes.
    public static func nextChange(after elapsed: Duration, expecting expectation: Expectation = .quick) -> Duration? {
        let spinnerAt = expectation == .quick ? spinnerWhenQuick : spinnerDelay
        let marks = expectation == .long ? [quiet, spinnerAt] : [quiet, spinnerAt, stagesAfter]
        return marks.first { $0 > elapsed }
    }
}

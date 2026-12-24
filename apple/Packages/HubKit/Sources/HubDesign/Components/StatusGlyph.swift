import HubCore
import SwiftUI

// The status vocabulary of DESIGN §4.2: five states (`WorkStatus`, HubCore), one glyph each,
// the same on every screen. Every state has a symbol and a word, never colour alone.

extension WorkStatus {
    /// Working draws `progress.indicator`, animated by `StatusGlyph` (still under Reduce Motion).
    public var symbol: String {
        switch self {
        case .working: "progress.indicator"
        case .needsYou: "questionmark.circle.fill"
        case .done: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .idle: "circle.fill"
        }
    }

    /// The outline variant drawn for data "as last seen" (stale Azure DevOps rows, stale builds).
    public var outlineSymbol: String {
        switch self {
        case .working: "progress.indicator"
        case .needsYou: "questionmark.circle"
        case .done: "checkmark.circle"
        case .failed: "xmark.circle"
        case .idle: "circle.dotted"
        }
    }

    public var color: Color {
        switch self {
        case .working: .hub.tint
        case .needsYou: .hub.statusPending
        case .done: .hub.statusOk
        case .failed: .hub.statusAttention
        case .idle: .hub.statusQuiet
        }
    }

    /// The colour of words in this state ("CI à réparer"): the text tokens keep 4.5:1.
    public var textColor: Color {
        switch self {
        case .needsYou: .hub.statusPendingText
        case .done: .hub.statusOkText
        case .failed: .hub.statusAttentionText
        case .working, .idle: .secondary
        }
    }

    /// The glyph's accessibility label, and the word a row speaks for its state.
    public var label: String { CommonCopy.string(String.LocalizationValue(copyKey)) }
}

extension StatusGroup {
    /// "À toi", "En cours", "Au repos": the section titles of the sessions list on iPhone.
    public var title: String { CommonCopy.string(String.LocalizationValue(copyKey)) }
}

/// A row's state on the screens that already had one (DESIGN §4.2). Each is drawn as one of
/// the five `WorkStatus` glyphs; an acknowledged or parked item is idle with its own mark.
public enum ItemStatus: String, CaseIterable, Hashable, Sendable {
    /// Needs you: conflict, changes requested, review requested, due reminder, handoff waiting.
    case attention
    /// Failed or interrupted: CI to fix, failed run or check, failed handoff or command.
    case failed
    /// Nothing asked yet: queued, waiting on others, an updated issue. Drawn idle.
    case waiting
    /// Working: a pipeline, a CI, a handoff's run, a session's turn.
    case running
    /// Done: mergeable, CI green, succeeded.
    case ready
    /// Acknowledged until it changes: idle, with `eye.slash.fill`.
    case acknowledged
    /// Waiting for others, upcoming, final.
    case quiet
    /// Set aside: idle, with `moon.fill`.
    case parked

    public init(_ work: WorkStatus) {
        switch work {
        case .working: self = .running
        case .needsYou: self = .attention
        case .done: self = .ready
        case .failed: self = .failed
        case .idle: self = .quiet
        }
    }

    /// The vocabulary's state this one is drawn and read as.
    public var work: WorkStatus {
        switch self {
        case .attention: .needsYou
        case .failed: .failed
        case .running: .working
        case .ready: .done
        case .waiting, .acknowledged, .quiet, .parked: .idle
        }
    }

    public var symbol: String {
        switch self {
        case .acknowledged: "eye.slash.fill"
        case .parked: "moon.fill"
        default: work.symbol
        }
    }

    public var outlineSymbol: String {
        switch self {
        case .acknowledged: "eye.slash"
        case .parked: "moon"
        default: work.outlineSymbol
        }
    }

    /// The five states, then the two idle ones with a mark of their own.
    public static var shownInGallery: [ItemStatus] {
        WorkStatus.allCases.map(ItemStatus.init) + [.acknowledged, .parked]
    }

    public var color: Color { work.color }

    public var textColor: Color { work.textColor }

    public var word: String {
        switch self {
        case .acknowledged: CommonCopy.string("status.acknowledged")
        case .parked: CommonCopy.string("status.parked")
        default: work.label
        }
    }
}

/// A 20 pt status symbol in its colour, scaled with Dynamic Type, labelled for VoiceOver.
/// Working spins (still under Reduce Motion); the others are solid discs with the mark
/// knocked out.
public struct StatusGlyph: View {
    let status: ItemStatus
    let asLastSeen: Bool
    @ScaledMetric(relativeTo: .body) private var size = HubSize.statusGlyph
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ status: ItemStatus, asLastSeen: Bool = false) {
        self.status = status
        self.asLastSeen = asLastSeen
    }

    public init(_ work: WorkStatus, asLastSeen: Bool = false) {
        self.init(ItemStatus(work), asLastSeen: asLastSeen)
    }

    public var body: some View {
        // Monochrome: hierarchical rendering paled the discs, so "needs you" was the weakest
        // mark on screen.
        Image(systemName: asLastSeen ? status.outlineSymbol : status.symbol)
            .symbolRenderingMode(marksInDark ? .palette : .monochrome)
            .symbolEffect(
                .variableColor.iterative.dimInactiveLayers.nonReversing, options: .repeating,
                isActive: spins)
            // Idle is a small dot: an empty circle reads as a box to tick.
            .font(.system(size: size * (status.symbol == WorkStatus.idle.symbol ? 0.4 : 0.86), weight: .semibold))
            .foregroundStyle(marksInDark ? Color.black.opacity(0.8) : glyphColor, glyphColor)
            .opacity(asLastSeen ? 0.8 : 1)
            .frame(width: size, height: size)
            .accessibilityElement()
            .accessibilityLabel(label)
    }

    private var spins: Bool { status.work == .working && !reduceMotion && !asLastSeen }

    private var marksInDark: Bool { status.work == .needsYou && !asLastSeen && contrast != .increased }

    private var glyphColor: Color {
        // Amber glyphs lose their shape on white with Increase Contrast; the text tone keeps it.
        if contrast == .increased, status.work == .needsYou { return .hub.statusPendingText }
        return status.color
    }

    private var label: String {
        asLastSeen ? "\(status.word), \(CommonCopy.string("status.as_last_seen"))" : status.word
    }
}

/// The 6 pt tint dot before an unread title.
public struct UnreadDot: View {
    let gender: GrammaticalGender
    @ScaledMetric(relativeTo: .body) private var size = HubSize.dot

    public init(gender: GrammaticalGender = .masculine) {
        self.gender = gender
    }

    public var body: some View {
        Circle()
            .fill(Color.hub.tint)
            .frame(width: size, height: size)
            .accessibilityLabel(CommonCopy.unread(gender))
    }
}

extension ItemStatus {
    /// The symbol of a status inside a chip, banner or Markdown check: the same monochrome
    /// rendering as `StatusGlyph`, so one symbol never has two looks.
    public func symbolImage(asLastSeen: Bool = false) -> some View {
        Image(systemName: asLastSeen ? outlineSymbol : symbol)
            .symbolRenderingMode(.monochrome)
    }
}

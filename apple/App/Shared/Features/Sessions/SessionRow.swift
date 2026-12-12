import HubCore
import HubDesign
import SwiftUI

/// A session in the list (DESIGN §6.7), in the grammar of `ItemRow`: its status glyph, title,
/// context (`repo@worktree · branch · machine`), the last prompt on a third line, the age, PR
/// capsules.
struct SessionRow: View {
    let session: SessionSummary
    var status: WorkStatus = .idle
    var showsLastPrompt = true
    /// The capsules open their PR when the row lets inner buttons through (the Mac's list);
    /// otherwise they publish where they are drawn, for `SessionLinkRow` to lay buttons over them.
    var openPR: ((SessionPR) -> Void)?

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var capHalf: CGFloat = 5
    private let ages = RelativeAge()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            if typeSize.isAccessibilitySize {
                stacked(now: HubClock.now(after: timeline.date))
            } else {
                standard(now: HubClock.now(after: timeline.date))
            }
        }
        .padding(.vertical, verticalPadding)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityAddTraits(.isButton)
    }

    private func standard(now: Date) -> some View {
        VStack(alignment: .leading, spacing: lineSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                titleView
                Spacer(minLength: Spacing.xs)
                age(now: now)
            }
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                contextView
                Spacer(minLength: Spacing.xs)
                capsules
            }
            lastPromptView
            usageView
        }
    }

    private func stacked(now: Date) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            titleView
            contextView
            lastPromptView
            usageView
            HStack(spacing: Spacing.s) {
                age(now: now)
                capsules
            }
        }
    }

    private var titleView: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            // The glyph's middle on the title's capitals, not its own symbol baseline.
            StatusGlyph(status)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHalf }
                .accessibilityHidden(true)
            Text(SessionsCopy.title(of: session))
                .font(.hub.rowTitle)
                .foregroundStyle(session.displayTitle == nil ? .secondary : .primary)
                .lineLimit(titleLineLimit)
                .truncationMode(.tail)
        }
    }

    private var contextView: some View {
        Text(contextString)
            .font(.hub.rowContext)
            .foregroundStyle(.secondary)
            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            .truncationMode(.middle)
    }

    @ViewBuilder
    private var lastPromptView: some View {
        if showsLastPrompt, let prompt = session.lastPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty,
           prompt != session.displayTitle {
            Text(prompt)
                .font(.hub.rowContext)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    /// "≈ 2,31 $ · +120 −40": the estimated cost and the lines changed, when counted.
    @ViewBuilder
    private var usageView: some View {
        if let line = UsageCopy.line(session.usage) {
            Text(line)
                .font(.hub.meta)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(UsageCopy.string("sessions.usage.cost.estimated"))
        }
    }

    private func age(now: Date) -> some View {
        Group {
            if let last = session.lastAt ?? session.startedAt {
                Text(ages.compact(last, now: now))
            }
        }
        .font(.hub.meta)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .fixedSize()
    }

    @ViewBuilder
    private var capsules: some View {
        if !session.prs.isEmpty {
            HStack(spacing: Spacing.xs) {
                ForEach(session.prs.prefix(3), id: \.self) { pr in
                    if let openPR {
                        Button {
                            openPR(pr)
                        } label: {
                            Chip(SessionsCopy.prLabel(pr), tone: .tint, size: .small, monospaced: true)
                        }
                        .buttonStyle(.borderless)
                        .help(pr.label)
                        .accessibilityLabel(SessionsCopy.string("sessions.row.open_pr \(pr.label)"))
                    } else {
                        Chip(SessionsCopy.prLabel(pr), tone: .tint, size: .small, monospaced: true)
                            .anchorPreference(key: SessionPRBounds.self, value: .bounds) { [SessionPRAnchor(pr: pr, bounds: $0)] }
                    }
                }
            }
            .fixedSize()
        }
    }

    private var contextString: AttributedString {
        var result = AttributedString()
        for (index, part) in SessionsCopy.context(of: session).enumerated() {
            if index > 0 { result += AttributedString("\u{00A0}· ") }
            switch part {
            case .ref(let ref):
                var piece = AttributedString(ref)
                piece.inlinePresentationIntent = .code
                result += piece
            case .text(let text), .status(let text, _):
                result += AttributedString(text)
            }
        }
        return result
    }

    /// "Fix the statement importer dates, widgets, fix/importer/paris-dates, mac, ouverte, il y a
    /// 2 heures, PR 412", with the title read in English when it is.
    private var accessibilityText: String {
        var parts = [status.label, SessionsCopy.title(of: session)]
        parts += SessionsCopy.context(of: session).map {
            switch $0 {
            case .text(let text), .ref(let text), .status(let text, _): text
            }
        }
        if session.open { parts.append(SessionsCopy.string("sessions.row.open_now")) }
        if let last = session.lastAt ?? session.startedAt { parts.append(ages.spoken(last)) }
        parts += session.prs.map { SessionsCopy.string("sessions.row.pr \($0.number)") }
        if let usage = UsageCopy.spoken(session.usage) { parts.append(usage) }
        return parts.joined(separator: ", ")
    }

    private var titleLineLimit: Int {
        if typeSize.isAccessibilitySize { return 4 }
        #if os(macOS)
        return 1
        #else
        return 2
        #endif
    }

    private var lineSpacing: CGFloat {
        #if os(macOS)
        SessionsMetrics.rowLineSpacingMac
        #else
        SessionsMetrics.rowLineSpacing
        #endif
    }

    private var verticalPadding: CGFloat {
        #if os(macOS)
        Spacing.rowVerticalCompact
        #else
        Spacing.rowVerticalRegular
        #endif
    }

    private var minHeight: CGFloat {
        #if os(macOS)
        HubSize.macRowComfortable
        #else
        HubSize.iPhoneRowMinimum
        #endif
    }
}

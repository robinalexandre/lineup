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
    /// Under the list's computer, repository and branch headers: the row does not repeat them.
    var placed = false
    /// Right under the session that started it: the row does not name it again.
    var nested = false
    /// Under "À toi": why it waits and its last words, nothing else.
    var isBrief = false
    /// The plan window closest to its limit: the row adds the session's share of it when it is
    /// the 5-hour one.
    var tightestWindow: String?
    /// The capsules open their PR when the row lets inner buttons through (the Mac's list);
    /// otherwise they publish where they are drawn, for `SessionLinkRow` to lay buttons over them.
    var openPR: ((SessionPR) -> Void)?

    @Environment(\.dynamicTypeSize) private var typeSize
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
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
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            glyph
            standardLines(now: now)
        }
    }

    private func standardLines(now: Date) -> some View {
        VStack(alignment: .leading, spacing: lineSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                titleView
                Spacer(minLength: Spacing.xs)
                // With no context line under the title, the PR capsules sit beside the age
                // rather than alone on a line of their own.
                if !hasContext { capsules }
                age(now: now)
            }
            if hasContext {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    contextView
                    Spacer(minLength: Spacing.xs)
                    capsules
                }
            }
            lines
        }
    }

    @ViewBuilder
    private var lines: some View {
        if !isBrief {
            statusView
            doneMeansView
        }
        // The latest reply says where it stands: the prompt before it is one tap away.
        if lastReply == nil || (placed && !isCompact) { lastPromptView }
        lastReplyView
        if !isBrief {
            agentsView
            coordinatorView
            // Its cost is in the session's details; the grouped list keeps it in view.
            if placed { usageView }
        }
    }

    /// "Worker de Découper l'import", for a worker shown away from the session that started it.
    @ViewBuilder
    private var coordinatorView: some View {
        if let line = coordinatorLine {
            Label {
                Text(verbatim: line).lineLimit(1).truncationMode(.tail)
            } icon: {
                Image(systemName: "arrow.turn.down.right")
            }
            .font(.hub.rowContext)
            .foregroundStyle(Color.hub.rowSecondary)
        }
    }

    private var coordinatorLine: String? {
        guard !nested, let link = session.workerOf, !link.id.isEmpty, HubCapabilities.current?.runsSessionWorkers ?? true else { return nil }
        return SessionWorkersCopy.string("of \(SessionWorkersCopy.title(link.title))")
    }

    private var hasContext: Bool { !SessionsCopy.context(of: session, placed: placed, status: status).isEmpty }

    /// "3 sous-agents · 1 en cours", with the running glyph while one works.
    @ViewBuilder
    private var agentsView: some View {
        if session.agents > 0 {
            HStack(spacing: Spacing.xs) {
                if (session.agentsWorking ?? 0) > 0 {
                    StatusGlyph(.working).scaleEffect(0.75)
                } else {
                    Image(systemName: "arrow.triangle.branch")
                }
                Text(SessionAgentsStrip.rowLine(count: session.agents, working: session.agentsWorking))
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .font(.hub.rowContext)
            .foregroundStyle(Color.hub.rowSecondary)
        }
    }

    private func stacked(now: Date) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                glyph
                titleView
            }
            if hasContext { contextView }
            lines
            HStack(spacing: Spacing.s) {
                age(now: now)
                capsules
            }
        }
    }

    /// Its middle on the title's capitals, not its own symbol baseline.
    private var glyph: some View {
        StatusGlyph(status)
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHalf }
            .accessibilityHidden(true)
    }

    private var titleView: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text(SessionsCopy.title(of: session))
                .font(.hub.rowTitle)
                .foregroundStyle(session.displayTitle == nil ? .secondary : .primary)
                .lineLimit(titleLineLimit)
                .truncationMode(.tail)
            // Claude Code is the default and stays unmarked; any other agent says its name.
            if let agent = otherAgent {
                Chip(agent, tone: .neutral, size: .small).fixedSize()
            }
            if session.isPinned {
                Image(systemName: "pin.fill").font(.hub.rowContext).foregroundStyle(Color.hub.rowSecondary)
                    .accessibilityHidden(true)
            }
            if session.hasNote == true {
                Image(systemName: "note.text").font(.hub.rowContext).foregroundStyle(Color.hub.rowSecondary)
                    .accessibilityHidden(true)
            }
        }
    }

    /// What the session says of itself: "En revue · Tests verts, il reste la doc" (hub-api.md
    /// §8.20, `sessions_status`). Plain text the agent wrote: nothing reads it as an instruction.
    /// An older hub sends none, and a hub that does not list the feature shows none.
    @ViewBuilder
    private var statusView: some View {
        if HubCapabilities.current?.showsSessionStatus ?? true, let line = SessionsCopy.statusLine(of: session) {
            Label {
                Text(verbatim: line).lineLimit(1).truncationMode(.tail)
            } icon: {
                Image(systemName: SessionsCopy.phaseSymbol(of: session))
            }
            .font(.hub.rowContext)
            .foregroundStyle(Color.hub.rowSecondary)
            .accessibilityElement(children: .combine)
        }
    }

    /// What the user said done means for this piece of work (`sessions_manage`).
    @ViewBuilder
    private var doneMeansView: some View {
        if let line = session.doneMeans?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty {
            Label {
                Text(SessionsCopy.string("sessions.row.done_means \(line)")).lineLimit(1).truncationMode(.tail)
            } icon: {
                Image(systemName: "flag.checkered")
            }
            .font(.hub.rowContext)
            .foregroundStyle(Color.hub.rowSecondary)
        }
    }

    private var otherAgent: String? {
        guard let agent = session.agent, agent != MachineAgent.claude else { return nil }
        return MachineAgent.name(of: agent)
    }

    private var contextView: some View {
        Text(contextString)
            .font(.hub.rowContext)
            .foregroundStyle(Color.hub.rowSecondary)
            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            // A long branch is cut in its middle, but never what the session waits for.
            .truncationMode(status == .needsYou || SessionsCopy.liveStatus(of: session)?.status == .attention ? .tail : .middle)
    }

    @ViewBuilder
    private var lastPromptView: some View {
        if showsLastPrompt, let prompt = session.lastPrompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty,
           prompt != session.displayTitle {
            Text(prompt)
                .font(.hub.rowContext)
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    /// The start of Claude's latest reply, one line under the prompt, while the hub sends it
    /// (`sessions_last_reply`): an older hub sends none and the row has no such line.
    @ViewBuilder
    private var lastReplyView: some View {
        if showsLastPrompt, let reply = lastReply {
            Label {
                Text(SessionsCopy.redacted(reply))
                    .lineLimit(1)
                    .truncationMode(.tail)
            } icon: {
                Image(systemName: "arrow.turn.down.right")
            }
            .font(.hub.rowContext)
            .foregroundStyle(Color.hub.rowSecondary)
        }
    }

    private var lastReply: String? {
        guard let reply = session.lastReply?.trimmingCharacters(in: .whitespacesAndNewlines), !reply.isEmpty else { return nil }
        return reply
    }

    /// "≈ 4 % du quota hebdo · ≈ 2,31 $ équivalent API · +120 −40": the plan share leads; on an
    /// iPhone the API equivalent waits in the session's info, so the line stays one line.
    @ViewBuilder
    private var usageView: some View {
        if let line = UsageCopy.line(session.usage, tightest: tightestWindow, withCost: !isCompact) {
            Text(line)
                .font(.hub.meta)
                .monospacedDigit()
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                .help(usageHelp)
        }
    }

    private var usageHelp: String {
        let usage = session.usage
        var parts: [String] = []
        if let usage, !usage.quotaShown(tightest: tightestWindow).isEmpty {
            parts.append(UsageCopy.string("sessions.usage.quota.estimated"))
        }
        if usage?.costUSD != nil { parts.append(UsageCopy.string("sessions.usage.cost.estimated")) }
        return parts.joined(separator: "\n")
    }

    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    private func age(now: Date) -> some View {
        Group {
            if let last = session.lastAt ?? session.startedAt {
                Text(ages.compact(last, now: now))
            }
        }
        .font(.hub.meta)
        .foregroundStyle(Color.hub.rowSecondary)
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
        for (index, part) in SessionsCopy.context(of: session, placed: placed, status: status).enumerated() {
            if index > 0 { result += AttributedString("\u{00A0}· ") }
            switch part {
            case .ref(let ref):
                var piece = AttributedString(ref)
                piece.inlinePresentationIntent = .code
                result += piece
            case .text(let text):
                result += AttributedString(text)
            case .status(let text, let status):
                var piece = AttributedString(text)
                if status == .attention || status == .failed { piece.foregroundColor = status.textColor }
                result += piece
            }
        }
        return result
    }

    /// "Fix the statement importer dates, widgets, fix/importer/paris-dates, mac, ouverte, il y a
    /// 2 heures, PR 412", with the title read in English when it is.
    private var accessibilityText: String {
        var parts = [status.label, SessionsCopy.title(of: session)]
        if let otherAgent { parts.append(otherAgent) }
        parts += SessionsCopy.context(of: session).map {
            switch $0 {
            case .text(let text), .ref(let text), .status(let text, _): text
            }
        }
        if HubCapabilities.current?.showsSessionStatus ?? true, let line = SessionsCopy.statusLine(of: session) { parts.append(line) }
        if showsLastPrompt, let lastReply { parts.append(SessionsCopy.string("sessions.row.last_reply \(SessionsCopy.redacted(lastReply))")) }
        if session.agents > 0 { parts.append(SessionAgentsStrip.rowLine(count: session.agents, working: session.agentsWorking)) }
        if let coordinatorLine { parts.append(coordinatorLine) }
        if session.open { parts.append(SessionsCopy.string("sessions.row.open_now")) }
        if let last = session.lastAt ?? session.startedAt { parts.append(ages.spoken(last)) }
        parts += session.prs.map { SessionsCopy.string("sessions.row.pr \($0.number)") }
        if let usage = UsageCopy.spoken(session.usage, tightest: tightestWindow) { parts.append(usage) }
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

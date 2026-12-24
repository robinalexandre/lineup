import HubCore
import HubDesign
import SwiftUI

/// The session's sub-agents (DESIGN §6.7), pinned above the transcript under Claude's plan:
/// one line that says how many work and how many ended, opening in place the tree of who
/// launched whom, each with its state, what it does now and a way into its own transcript.
struct SessionAgentsStrip: View {
    let agents: [SessionAgent]
    let open: (SessionAgent) -> Void
    /// Stops one sub-agent on its own (hub-api.md §8.17); `nil` where it cannot be.
    let stop: ((SessionAgent) -> Void)?
    @State private var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        agents: [SessionAgent], expanded: Bool = false, stop: ((SessionAgent) -> Void)? = nil,
        open: @escaping (SessionAgent) -> Void
    ) {
        self.agents = agents
        self.stop = stop
        self.open = open
        _expanded = State(initialValue: expanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(HubMotion.adapted(.easeOut(duration: 0.2), reduceMotion: reduceMotion)) {
                    expanded.toggle()
                }
            } label: {
                head
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(SessionsCopy.string("sessions.agents.title")), \(Self.line(agents))"))
            .accessibilityHint(Text(SessionsCopy.string(expanded ? "sessions.agents.hide" : "sessions.agents.show")))
            .accessibilityIdentifier("SessionAgentsStrip")
            if expanded {
                tree.transition(.opacity)
            }
        }
        .frame(maxWidth: HubSize.readingWidth + 2 * Spacing.l)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var head: some View {
        HStack(spacing: Spacing.s) {
            StatusGlyph(agents.overallStatus)
                .accessibilityHidden(true)
            Text(SessionsCopy.string("sessions.agents.title"))
                .font(.hub.rowTitle)
            Text(Self.line(agents))
                .font(.hub.meta)
                .monospacedDigit()
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.hub.rowSecondary)
                .rotationEffect(.degrees(expanded ? 180 : 0))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .frame(minHeight: HubSize.touchTarget)
        .contentShape(.rect)
    }

    private var tree: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(SessionAgentNode.tree(agents).flatMap(\.flattened)) { node in
                    SessionAgentRow(agent: node.agent, depth: node.depth, open: { open(node.agent) }, stop: stop.map { stop in { stop(node.agent) } })
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.s)
        }
        .frame(maxHeight: 260)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// "1 en cours · 2 terminés · 1 en échec", else the count alone from a hub that sends no
    /// state.
    static func line(_ agents: [SessionAgent]) -> String {
        var parts: [String] = []
        let working = agents.count(.working)
        let done = agents.count(.done)
        let failed = agents.count(.failed)
        let stopped = agents.count { $0.state == .stopped }
        if working > 0 { parts.append(SessionsCopy.string("sessions.agents.working \(working)")) }
        if done > 0 { parts.append(SessionsCopy.string("sessions.agents.done \(done)")) }
        if failed > 0 { parts.append(SessionsCopy.string("sessions.agents.failed \(failed)")) }
        if stopped > 0 { parts.append(SessionsCopy.string("sessions.agents.stopped \(stopped)")) }
        if parts.isEmpty { return SessionsCopy.string("sessions.transcript.agent.count \(agents.count)") }
        return parts.joined(separator: " · ")
    }

    /// The line of a session row: "3 sous-agents · 1 en cours".
    static func rowLine(count: Int, working: Int?) -> String {
        let total = SessionsCopy.string("sessions.transcript.agent.count \(count)")
        guard let working, working > 0 else { return total }
        return "\(total) · \(SessionsCopy.string("sessions.agents.working \(working)"))"
    }
}

/// One sub-agent of the tree: its state, what it was asked, its type and size, and what it
/// does now. Indented under the sub-agent that launched it.
struct SessionAgentRow: View {
    let agent: SessionAgent
    var depth = 0
    let open: () -> Void
    /// Present where the hub, the runner and the agent can stop one sub-agent on its own (§8.17).
    var stop: (() -> Void)?

    @ScaledMetric(relativeTo: .body) private var capHalf: CGFloat = 5

    var body: some View {
        HStack(spacing: Spacing.s) {
            openButton
            if let stop, agent.workStatus == .working {
                Button(SessionQueueCopy.string("queue.stop"), role: .destructive, action: stop)
                    .buttonStyle(.borderless)
                    .font(.hub.rowContext)
                    .accessibilityIdentifier("SessionAgentStop")
            }
        }
    }

    private var openButton: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                if depth > 0 {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.hub.meta)
                        .foregroundStyle(.tertiary)
                        .padding(.leading, CGFloat(depth - 1) * Spacing.l)
                        .accessibilityHidden(true)
                }
                StatusGlyph(agent.workStatus)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + capHalf }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(SessionsCopy.redacted(Self.title(agent)))
                        .font(.hub.rowTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(Self.meta(agent))
                        .font(.hub.meta)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(1)
                    if let activity = agent.activity, agent.workStatus == .working || agent.workStatus == .failed {
                        Text(SessionsCopy.redacted(activity))
                            .font(.hub.ref(.caption))
                            .foregroundStyle(Color.hub.rowSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward")
                    .font(.hub.kicker)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, Spacing.s)
            .frame(minHeight: HubSize.touchTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(SessionsCopy.string("sessions.agents.open \(Self.title(agent))")))
        .accessibilityValue(Text(Self.spokenState(agent)))
        .accessibilityIdentifier("SessionAgentRow")
    }

    static func title(_ agent: SessionAgent) -> String {
        agent.description ?? agent.type ?? SessionsCopy.string("sessions.agents.untitled")
    }

    /// "Explore · 12 messages".
    static func meta(_ agent: SessionAgent) -> String {
        var parts: [String] = []
        if let type = agent.type, agent.description != nil { parts.append(type) }
        parts.append(SessionsCopy.string("sessions.transcript.agent.messages \(agent.messages)"))
        if agent.state == .stopped { parts.append(SessionsCopy.string("sessions.agents.state.stopped")) }
        return parts.joined(separator: " · ")
    }

    static func spokenState(_ agent: SessionAgent) -> String {
        agent.state == .stopped ? SessionsCopy.string("sessions.agents.state.stopped") : agent.workStatus.label
    }
}

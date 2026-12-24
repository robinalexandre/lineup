import HubCore
import HubDesign
import SwiftUI

// The elements of a transcript (DESIGN §6.7): prompts in blocks, replies as plain reading text,
// one folded line per turn of tools, labelled answers, markers, and sub-agents.

/// What the user typed: a block on the grouped background, "Toi · 14:02", the text selectable.
/// Slash commands and shell input are monospaced capsules.
struct PromptBlock: View {
    let message: Message
    var inAgent = false
    /// "Revenir ici" and "Bifurquer d'ici" (hub-api.md §8.25); `nil` where the hub offers none.
    var rewind: RewindActions?
    private let ages = RelativeAge()

    private var offersRewind: Bool { rewind?.offers(message) == true }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: inAgent ? "arrow.turn.down.right" : "person.fill")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(label)
                if let rewind, offersRewind {
                    Spacer(minLength: Spacing.s)
                    Menu {
                        RewindMenuItems(message: message, actions: rewind)
                    } label: {
                        Image(systemName: "ellipsis.circle").imageScale(.medium).contentShape(.rect)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel(SessionRewindCopy.string("rewind.action"))
                    .accessibilityIdentifier("TranscriptPromptMenu")
                }
            }
            .font(.hub.meta.weight(.semibold))
            .foregroundStyle(Color.hub.rowSecondary)
            content
            if message.images > 0 {
                Label(SessionsCopy.string("sessions.transcript.prompt.images \(message.images)"), systemImage: "photo")
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .padding(.vertical, Spacing.xs)
                    .padding(.horizontal, Spacing.s)
                    .background(.fill.tertiary, in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
            }
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.tertiary, in: .rect(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .modifier(RewindAccessibility(message: message, actions: rewind))
    }

    private var label: String {
        var parts = [SessionsCopy.role(.user, inAgent: inAgent)]
        if message.origin == .system || message.origin == .sdk {
            parts = [SessionsCopy.named("sessions.transcript.origin.\(message.origin?.rawValue ?? "")")]
        }
        if let ts = message.ts { parts.append(ages.clock(ts)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var content: some View {
        let text = message.text ?? ""
        switch message.kind {
        case .command, .shell:
            HStack(spacing: Spacing.xs) {
                if message.kind == .shell {
                    Image(systemName: "terminal").imageScale(.small).foregroundStyle(Color.hub.rowSecondary)
                }
                Text(SessionsCopy.redacted(text))
                    .font(.hub.ref(.subheadline, weight: .medium))
                    .lineLimit(4)
            }
            .padding(.vertical, Spacing.xs)
            .padding(.horizontal, Spacing.m)
            .background(.fill.tertiary, in: .capsule)
            .textSelection(.enabled)
        default:
            if !text.isEmpty {
                Text(SessionsCopy.redacted(text))
                    .font(.hub.body)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The output of a shell command sent from the app, right under the command: monospaced, its
/// line breaks kept, folded past a few lines; a command that did not exit 0 says "Échec" with
/// the failed tint. Copy only: nothing here runs it again.
struct ShellOutputBlock: View {
    let message: Message

    @State private var isUnfolded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Past this many lines the output folds to them.
    static let foldedLines = 12

    private var text: String { message.text ?? "" }
    private var lines: [Substring] { text.split(separator: "\n", omittingEmptySubsequences: false) }
    private var isLong: Bool { lines.count > Self.foldedLines }
    private var failed: Bool { message.ok == false }

    private var shown: String {
        guard isLong, !isUnfolded else { return text }
        return lines.prefix(Self.foldedLines).joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                Label(SessionsCopy.string("sessions.transcript.shell.output"), systemImage: "terminal")
                    .foregroundStyle(Color.hub.rowSecondary)
                if failed {
                    Label(SessionsCopy.string("sessions.transcript.shell.failed"), systemImage: "xmark.circle.fill")
                        .foregroundStyle(Color.hub.statusAttentionText)
                }
                Spacer(minLength: 0)
            }
            .font(.hub.meta.weight(.semibold))
            if text.isEmpty {
                Text(SessionsCopy.string("sessions.transcript.shell.empty"))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            } else {
                Text(SessionsCopy.redacted(shown))
                    .font(.hub.ref(.footnote))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isLong {
                Button {
                    withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) { isUnfolded.toggle() }
                } label: {
                    Label(
                        isUnfolded
                            ? SessionsCopy.string("sessions.transcript.shell.less")
                            : SessionsCopy.string("sessions.transcript.shell.more \(lines.count)"),
                        systemImage: isUnfolded ? "chevron.up" : "chevron.down")
                        .font(.hub.footnote)
                        .frame(minHeight: HubSize.touchTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(failed ? Color.hub.statusAttention.opacity(0.08) : Color.secondary.opacity(0.08), in: .rect(cornerRadius: Radius.control, style: .continuous))
        .overlay {
            if failed {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .strokeBorder(Color.hub.statusAttention.opacity(0.4), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Claude's text: no bubble, markdown rendered natively, links off (third-party text).
struct ReplyBlock: View {
    let text: String

    var body: some View {
        MarkdownText(SessionsCopy.redactedMarkdown(text), links: .disabled)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One collapsed line per turn of tools: "14 outils · Bash 6 · Edit 4 · Read 4". Unfolds to each
/// call's name, label and ok / erreur mark.
struct ToolSummaryLine: View {
    let message: Message
    /// Said once per transcript, under the first line the reader unfolds.
    var showsRetentionNote = false
    var onUnfold: () -> Void = {}
    var onShownUnfolded: () -> Void = {}

    @State private var isUnfolded = SessionsLaunch.toolsUnfolded
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var tools: [ToolCall] { message.tools ?? [] }
    private var failures: Int { tools.filter { $0.ok == false }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Button {
                withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) { isUnfolded.toggle() }
                if isUnfolded { onUnfold() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Image(systemName: "wrench.and.screwdriver")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.hub.rowSecondary)
                    Text(summary)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(isUnfolded || typeSize.isAccessibilitySize ? 3 : 1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if failures > 0 {
                        Label(SessionsCopy.string("sessions.transcript.tools.failures \(failures)"), systemImage: "xmark.circle.fill")
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(Color.hub.statusAttentionText)
                            .fixedSize()
                    }
                    Image(systemName: "chevron.down")
                        .imageScale(.small)
                        .fontWeight(.bold)
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isUnfolded ? 180 : 0))
                }
                .font(.hub.footnote)
                .padding(.vertical, Spacing.xs)
                .frame(minHeight: HubSize.touchTarget)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(spoken))
            .accessibilityValue(Text(isUnfolded ? SessionsCopy.string("sessions.transcript.tools.unfolded") : SessionsCopy.string("sessions.transcript.tools.folded")))

            if isUnfolded {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    ForEach(Array(tools.enumerated()), id: \.offset) { _, tool in
                        ToolCallRow(tool: tool)
                    }
                    if showsRetentionNote {
                        Text(SessionsCopy.string("sessions.transcript.tools.not_kept"))
                            .font(.hub.meta)
                            .foregroundStyle(Color.hub.rowSecondary)
                            .padding(.top, Spacing.xxs)
                    }
                }
                .padding(.leading, Spacing.xxl + Spacing.xs)
                .padding(.bottom, Spacing.xs)
                .transition(HubMotion.slide(edge: .top, reduceMotion: reduceMotion))
            }
        }
        .onAppear { if isUnfolded { onShownUnfolded() } }
    }

    private var summary: String {
        let count = SessionsCopy.string("sessions.transcript.tools.count \(tools.count)")
        let names = message.toolCounts.prefix(4).map { "\(SessionsCopy.shortTool($0.name)) \($0.count)" }
        return ([count] + names).joined(separator: " · ")
    }

    private var spoken: String {
        var text = summary.replacingOccurrences(of: " · ", with: ", ")
        if failures > 0 { text += ", " + SessionsCopy.string("sessions.transcript.tools.failures \(failures)") }
        return text
    }
}

private struct ToolCallRow: View {
    let tool: ToolCall

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .imageScale(.small)
                .accessibilityLabel(Text(status))
            Text(SessionsCopy.shortTool(tool.name))
                .font(.hub.ref(.footnote, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let label = tool.label, !label.isEmpty {
                Text(SessionsCopy.redacted(label))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch tool.ok {
        case true?: "checkmark.circle.fill"
        case false?: "xmark.circle.fill"
        case nil: "circle.dotted"
        }
    }

    private var color: Color {
        switch tool.ok {
        case true?: Color.hub.statusOk
        case false?: Color.hub.statusAttention
        case nil: .secondary
        }
    }

    private var status: String {
        switch tool.ok {
        case true?: SessionsCopy.string("sessions.transcript.tool.ok")
        case false?: SessionsCopy.string("sessions.transcript.tool.error")
        case nil: SessionsCopy.string("sessions.transcript.tool.no_result")
        }
    }
}

/// A sub-agent launched in this turn: "Agent : <description>", which opens its own transcript.
struct AgentLink: View {
    let agent: MessageAgent
    /// The sub-agent as the session's detail knows it: its size, and from a hub that says so,
    /// its state and what it does now.
    var known: SessionAgent?
    let open: () -> Void

    private var messages: Int? { known?.messages }

    var body: some View {
        Button(action: open) {
            HStack(spacing: Spacing.m) {
                if let known, known.state != nil {
                    StatusGlyph(known.workStatus)
                        .frame(width: HubSize.statusGlyph + Spacing.xs)
                        .accessibilityLabel(Text(SessionAgentRow.spokenState(known)))
                } else {
                    Image(systemName: "arrow.triangle.branch")
                        .font(Font.hub.body.weight(.medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.hub.tint)
                        .frame(width: HubSize.statusGlyph + Spacing.xs)
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(SessionsCopy.string("sessions.transcript.agent.title \(agent.description ?? agent.type ?? agent.stream)"))
                        .font(.hub.rowTitle.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    HStack(spacing: Spacing.s) {
                        if let type = agent.type { Text(type).font(.hub.ref(.caption)) }
                        if let messages { Text(SessionsCopy.string("sessions.transcript.agent.messages \(messages)")) }
                    }
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
                    if let known, known.workStatus == .working, let activity = known.activity {
                        Text(SessionsCopy.redacted(activity))
                            .font(.hub.ref(.caption))
                            .foregroundStyle(Color.hub.rowSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: Spacing.s)
                Image(systemName: "chevron.forward")
                    .font(.hub.kicker)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, Spacing.m)
            .padding(.horizontal, Spacing.m)
            .frame(maxWidth: .infinity, minHeight: HubSize.touchTarget, alignment: .leading)
            .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.control, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .strokeBorder(Color.hub.tint.opacity(0.25), lineWidth: 1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(SessionsCopy.string("sessions.transcript.agent.hint")))
    }
}

/// "Question" and "Plan" answers: a labelled inset block.
struct LabelledAnswerBlock: View {
    let message: Message

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label(title, systemImage: symbol)
                .font(.hub.meta.weight(.semibold))
                .foregroundStyle(Color.hub.rowSecondary)
            if let text = message.text, !text.isEmpty {
                MarkdownText(SessionsCopy.redactedMarkdown(text), links: .disabled)
                    .textSelection(.enabled)
            }
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            Capsule().fill(.tertiary).frame(width: SessionsMetrics.answerRule)
        }
        .background(.fill.quaternary, in: .rect(cornerRadius: Radius.control, style: .continuous))
    }

    private var title: String {
        switch message.kind {
        case .question: SessionsCopy.string("sessions.transcript.answer.question")
        case .plan: SessionsCopy.string("sessions.transcript.answer.plan")
        default: SessionsCopy.string("sessions.transcript.answer.other")
        }
    }

    private var symbol: String {
        switch message.kind {
        case .question: "questionmark.bubble"
        case .plan: "list.bullet.clipboard"
        default: "text.bubble"
        }
    }
}

/// "Contexte compacté" as a divider, "Tour de 4 min 12" and away summaries as captions.
struct TranscriptMarker: View {
    let message: Message

    var body: some View {
        switch message.kind {
        case .compact:
            HStack(spacing: Spacing.m) {
                line
                Label(SessionsCopy.string("sessions.transcript.marker.compact"), systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.hub.meta.weight(.medium))
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize()
                line
            }
            .padding(.vertical, Spacing.s)
            .accessibilityElement(children: .combine)
        case .turn:
            if let duration = message.durationMS {
                Text(SessionsCopy.string("sessions.transcript.marker.turn \(Formatters.duration(duration / 1000))"))
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        case .away:
            if let text = message.text, !text.isEmpty {
                Text(SessionsCopy.redacted(text))
                    .font(.hub.footnote.italic())
                    .foregroundStyle(Color.hub.rowSecondary)
                    .textSelection(.enabled)
            }
        default:
            EmptyView()
        }
    }

    private var line: some View {
        Rectangle().fill(.separator).frame(height: 1).accessibilityHidden(true)
    }
}

import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// What links a session to others, above its transcript (hub-api.md §8.16): "Reprise de" and
/// "Reprise dans", the continuation waiting for a usage limit's reset (cancellable, or offered to
/// choose), the default setting, and "Passer à…" for another agent. It sits above the messages,
/// never in the composer.
struct SessionHandoverStrip: View {
    let sessionID: String
    let canHandOff: Bool

    @Environment(SessionsStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    @State private var state: HandoverState?
    @State private var busy = false
    @State private var pressed: Pressed?
    private enum Pressed { case handOff, choose, cancel }

    /// Every agent the hub takes for a hand-off; one the session's computer does not have answers
    /// `agent_unavailable`, said in words.
    private static let agents = [MachineAgent.claude, MachineAgent.codex] + MachineAgent.acp

    var body: some View {
        Group {
            if let state, !state.isEmpty || canHandOff {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if let from = state.continuedFrom {
                        link(SessionsCopy.string("sessions.handover.from"), [from])
                    }
                    if !state.continuedIn.isEmpty {
                        link(SessionsCopy.string("sessions.handover.into"), state.continuedIn)
                    }
                    if let continuation = state.continuation {
                        continuationRow(continuation)
                    }
                    if canHandOff {
                        actions(state)
                    }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.xs)
                .frame(maxWidth: HubSize.readingWidth + 2 * Spacing.l, alignment: .leading)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(SessionsCopy.string("sessions.handover.label")))
            }
        }
        .task(id: sessionID) { state = await store.handover(sessionID) }
    }

    private func link(_ label: String, _ sessions: [LinkedSession]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            Text(label)
                .font(.hub.meta)
                .foregroundStyle(Color.hub.rowSecondary)
            ForEach(sessions) { linked in
                Button(linked.title ?? SessionsCopy.string("sessions.session.untitled")) {
                    router.open(TranscriptTarget.session(linked.id).route)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .font(.hub.meta)
                .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func continuationRow(_ continuation: Continuation) -> some View {
        switch continuation.state {
        case "queued":
            waiting(SessionsCopy.string("sessions.handover.queued"), continuation) {
                Button(SessionsCopy.string("sessions.handover.cancel")) { cancel() }
                    .showsProgress(pressed == .cancel, expecting: .quick)
            }
        case "offered":
            waiting(SessionsCopy.string("sessions.handover.offered"), continuation) {
                Button(SessionsCopy.string("sessions.handover.choose")) { choose() }
                    .showsProgress(pressed == .choose)
                Button(SessionsCopy.string("sessions.handover.cancel")) { cancel() }
                    .showsProgress(pressed == .cancel, expecting: .quick)
            }
        case "skipped":
            Text(SessionsCopy.string("sessions.handover.skipped")).font(.hub.meta).foregroundStyle(Color.hub.rowSecondary)
        case "failed":
            Text(SessionsCopy.string("sessions.handover.failed")).font(.hub.meta).foregroundStyle(Color.hub.rowSecondary)
        default:
            EmptyView()
        }
    }

    private func waiting<Actions: View>(
        _ text: String, _ continuation: Continuation, @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack(spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: 0) {
                Text(text).font(.hub.meta)
                if let at = continuation.runAt ?? continuation.resetsAt {
                    Text(at, style: .time).font(.hub.meta).foregroundStyle(Color.hub.rowSecondary)
                }
            }
            Spacer(minLength: Spacing.s)
            actions().disabled(busy).font(.hub.meta)
        }
    }

    private func actions(_ state: HandoverState) -> some View {
        HStack(spacing: Spacing.s) {
            Menu(SessionsCopy.string("sessions.handover.handOff")) {
                ForEach(Self.agents, id: \.self) { agent in
                    Button(MachineAgent.name(of: agent)) { handOff(to: agent) }
                }
            }
            .font(.hub.meta)
            .disabled(busy && pressed != .handOff)
            .showsProgress(pressed == .handOff)
            Spacer(minLength: Spacing.s)
            Toggle(
                SessionsCopy.string("sessions.handover.setting"),
                isOn: Binding(get: { state.continueAfterReset }, set: { setDefault($0) })
            )
            .font(.hub.meta)
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(busy)
        }
    }

    // MARK: Actions

    private func run(_ action: Pressed? = nil, _ work: @escaping () async throws -> Void) {
        busy = true
        pressed = action
        Task {
            defer {
                busy = false
                pressed = nil
            }
            do {
                try await work()
            } catch {
                let code = (error as? APIError)?.code ?? ""
                toasts.show(ToastItem(Self.refusal(code), symbol: "exclamationmark.triangle", duration: 4))
            }
        }
    }

    private func handOff(to agent: String) {
        run(.handOff) {
            let answer = try await store.handOff(sessionID, HandoffRequest(agent: agent))
            toasts.show(ToastItem(SessionsCopy.string("sessions.handover.started"), symbol: "arrow.right.circle", duration: 3))
            if !answer.command.sessionID.isEmpty {
                router.open(TranscriptTarget.session(answer.command.sessionID).route)
            }
        }
    }

    private func choose() { run(.choose) { state = try await store.chooseContinuation(sessionID) } }

    private func cancel() { run(.cancel) { state = try await store.cancelContinuation(sessionID) } }

    private func setDefault(_ on: Bool) {
        run {
            try await store.setContinueAfterReset(on)
            state = await store.handover(sessionID)
        }
    }

    /// The hub's own refusals, in the app's words; anything else shows its code.
    static func refusal(_ code: String) -> String {
        switch code {
        case "no_folder", "no_limit", "native_app_only", "untrusted_pairing", "agent_unavailable", "computer_off":
            SessionsCopy.named("sessions.handover.refused.\(code)")
        default: code
        }
    }
}

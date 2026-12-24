import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of a session's queue controls (`SessionQueue.xcstrings`).
enum SessionQueueCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "SessionQueue", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }
}

/// Under the failed message that paused its queue (hub-api.md §8.17): Retry or Discard.
struct SessionPausedQueue: View {
    let command: RemoteCommand
    let sessionID: String

    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(SessionQueueCopy.string("queue.paused"))
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
            HStack(spacing: Spacing.m) {
                Button(SessionQueueCopy.string("queue.retry")) {
                    remote.run(Routes.SessionQueueRoutes.retry(command.id), session: sessionID, toasts: toasts)
                }
                .accessibilityIdentifier("SessionQueueRetry")
                Button(SessionQueueCopy.string("queue.discard"), role: .destructive) {
                    remote.run(Routes.SessionQueueRoutes.discard(command.id), session: sessionID, toasts: toasts)
                }
                .accessibilityIdentifier("SessionQueueDiscard")
            }
            .buttonStyle(.borderless)
            .font(.hub.rowContext)
        }
    }
}

/// A message its computer has not taken yet (hub-api.md §8.17), in one short row: its text, why it
/// waits, and a menu to edit, move, merge or cancel it. Trusted writes, sent at once.
struct SessionWaitingRow: View {
    let command: RemoteCommand
    let waiting: [RemoteCommand]
    let sessionID: String
    /// The computer's runner can close the session in its terminal.
    let takesOver: Bool
    let cancel: () -> Void

    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(ToastCenter.self) private var toasts
    @State private var editing: String?
    @State private var confirmsNow = false

    private var index: Int? { waiting.firstIndex { $0.id == command.id } }
    private var offersNow: Bool { takesOver && command.held?.isTerminal == true }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                StatusGlyph(SessionsRemoteCopy.tone(of: command))
                SessionWaitingLine(
                    text: command.text ?? "", images: command.attachments.count, state: SessionsRemoteCopy.state(of: command))
                if offersNow {
                    Button {
                        confirmsNow = true
                    } label: {
                        Label(SessionQueueCopy.string("take_over.now.action"), systemImage: "bolt.fill")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, -(HubSize.touchTarget - 24) / 2)
                    .help(SessionQueueCopy.string("take_over.now.action"))
                    .accessibilityIdentifier("SessionWaitingSendNow")
                }
                SessionWaitingMenu { actions }
            }
            if let text = editing { editor(text) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("SessionWaitingMessage")
        .takeOverConfirmation(now: true, machine: command.machine, isPresented: $confirmsNow) {
            run(Routes.SessionQueueRoutes.sendNow(command.id))
        }
    }

    @ViewBuilder
    private var actions: some View {
        Section {
            if offersNow {
                Button(SessionQueueCopy.string("take_over.now.action"), systemImage: "bolt") { confirmsNow = true }
            }
            Button(SessionQueueCopy.string("queue.edit"), systemImage: "pencil") { editing = command.text ?? "" }
            if let index, index > 0 {
                Button(SessionQueueCopy.string("queue.up"), systemImage: "arrow.up") { move(-1) }
            }
            if let index, index + 1 < waiting.count {
                Button(SessionQueueCopy.string("queue.down"), systemImage: "arrow.down") { move(1) }
                Button(SessionQueueCopy.string("queue.merge"), systemImage: "arrow.triangle.merge") {
                    run(Routes.SessionQueueRoutes.merge([command.id, waiting[index + 1].id]))
                }
            }
        } header: {
            if let ran = SessionRemotePanel.ranWith(command) { Text(ran) }
        }
        Button(SessionsRemoteCopy.string("sessions.remote.command.cancel"), systemImage: "xmark", role: .destructive, action: cancel)
    }

    private func editor(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            TextField(
                SessionQueueCopy.string("queue.field"),
                text: Binding(get: { text }, set: { editing = $0 }), axis: .vertical
            )
            .lineLimit(1...6)
            .textFieldStyle(.roundedBorder)
            HStack(spacing: Spacing.m) {
                Button(SessionQueueCopy.string("queue.save")) {
                    let edited = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    editing = nil
                    run(Routes.SessionQueueRoutes.edit(command.id, text: edited))
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button(SessionQueueCopy.string("queue.cancel_edit")) { editing = nil }
            }
            .buttonStyle(.borderless)
            .font(.hub.rowContext)
        }
    }

    private func move(_ by: Int) {
        guard let index, waiting.indices.contains(index + by) else { return }
        var ids = waiting.map(\.id)
        ids.swapAt(index, index + by)
        run(Routes.SessionQueueRoutes.reorder(sessionID: sessionID, ids: ids))
    }

    private func run<Answer: Sendable>(_ endpoint: Endpoint<Answer>) {
        remote.run(endpoint, session: sessionID, toasts: toasts)
    }
}

extension View {
    /// What sending does to a session open in a terminal (hub-api.md §8.17), said before it does it:
    /// Claude Code closes there, at once or at the end of its turn.
    func takeOverConfirmation(now: Bool, machine: String, isPresented: Binding<Bool>, confirm: @escaping () -> Void) -> some View {
        alert(SessionQueueCopy.string(now ? "take_over.now.title" : "take_over.end.title"), isPresented: isPresented) {
            Button(SessionQueueCopy.string(now ? "take_over.now.action" : "take_over.end.action"), role: now ? .destructive : nil, action: confirm)
            Button(SessionsRemoteCopy.string("sessions.remote.command.cancel"), role: .cancel) {}
        } message: {
            Text(
                SessionQueueCopy.string(now ? "take_over.now.body \(machine)" : "take_over.end.body \(machine)")
                    + "\n\n" + SessionQueueCopy.string("take_over.back"))
        }
    }
}

/// A waiting message's text and why it waits: on one line when both fit, else the reason under it.
struct SessionWaitingLine: View {
    let text: String
    let images: Int
    let state: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                message
                reason
            }
            VStack(alignment: .leading, spacing: 0) {
                message
                reason
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var message: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
            if images > 0 {
                Image(systemName: "photo.on.rectangle")
                    .imageScale(.small)
                    .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.command.images \(images)"))
            }
            Text(SessionsCopy.redacted(text.replacingOccurrences(of: "\n", with: " ")))
                .truncationMode(.tail)
        }
        .font(.hub.rowContext)
        .lineLimit(1)
    }

    private var reason: some View {
        Text(state)
            .font(.hub.footnote)
            .foregroundStyle(Color.hub.rowSecondary)
            .lineLimit(1)
    }
}

/// The "…" of a waiting message: a full touch target that adds no height to its row.
struct SessionWaitingMenu<Actions: View>: View {
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        Menu(content: actions) {
            Label(SessionQueueCopy.string("queue.actions"), systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
                .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                .contentShape(.rect)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .fixedSize()
        .padding(.vertical, -(HubSize.touchTarget - 24) / 2)
        .help(SessionQueueCopy.string("queue.actions"))
        .accessibilityIdentifier("SessionWaitingActions")
    }
}

/// Its one view at the height it wants, up to a limit.
struct CappedHeight: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let wanted = view.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? wanted.width, height: min(wanted.height, limit, proposal.height ?? .infinity))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension SessionsRemoteStore {
    /// A queue action, its refusal said in a toast.
    fileprivate func run<Answer: Sendable>(_ endpoint: Endpoint<Answer>, session: String, toasts: ToastCenter) {
        Task {
            if let problem = await control(endpoint, session: session) {
                toasts.show(ToastItem(problem, symbol: "exclamationmark.triangle", duration: 4))
            }
        }
    }
}

/// "Continue" under the session's latest message when its reply was cut short and nothing newer waits.
struct SessionContinueButton: View {
    let commands: [RemoteCommand]
    let sessionID: String

    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(ToastCenter.self) private var toasts

    private var cutOff: RemoteCommand? {
        guard !commands.contains(where: { $0.state == .queued || $0.state == .running }) else { return nil }
        guard let latest = commands.first(where: { $0.kind == "send" || $0.kind == "start" }), latest.isCutOff else { return nil }
        return latest
    }

    var body: some View {
        if let latest = cutOff {
            HStack(spacing: Spacing.m) {
                Text(SessionQueueCopy.string("queue.cut_off"))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                Button(SessionQueueCopy.string("queue.continue")) { send(after: latest) }
                    .buttonStyle(.borderless)
                    .font(.hub.rowContext)
                    .accessibilityIdentifier("SessionContinue")
            }
        }
    }

    private func send(after latest: RemoteCommand) {
        let mode = latest.permissionMode
        let message = RemoteSend(
            sessionID: sessionID, text: SessionQueueCopy.string("queue.continue_text"),
            permissionMode: mode == "default" ? nil : mode, pausable: true)
        Task {
            let outcome = await remote.send(
                message, key: UUID().uuidString.lowercased(), machine: latest.machine,
                label: SessionsRemoteCopy.messageLabel(message.text))
            if case .rolledBack(let error) = outcome, error != .cancelled {
                toasts.show(ToastItem(SessionsRemoteCopy.message(for: error), symbol: "exclamationmark.triangle", duration: 4))
            }
            await remote.refresh(session: sessionID)
        }
    }
}

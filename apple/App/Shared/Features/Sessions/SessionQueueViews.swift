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

/// Under a message of the panel (hub-api.md §8.15): edit, move and merge one its computer has not
/// taken, Retry or Discard the failed one that paused the queue. Trusted writes, sent at once.
struct SessionQueueControls: View {
    let command: RemoteCommand
    let waiting: [RemoteCommand]
    let sessionID: String

    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(ToastCenter.self) private var toasts
    @State private var editing: String?

    var body: some View {
        if command.retryable {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(SessionQueueCopy.string("queue.paused"))
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
                HStack(spacing: Spacing.m) {
                    Button(SessionQueueCopy.string("queue.retry")) { run(Routes.SessionQueueRoutes.retry(command.id)) }
                        .accessibilityIdentifier("SessionQueueRetry")
                    Button(SessionQueueCopy.string("queue.discard"), role: .destructive) {
                        run(Routes.SessionQueueRoutes.discard(command.id))
                    }
                    .accessibilityIdentifier("SessionQueueDiscard")
                }
                .buttonStyle(.borderless)
                .font(.hub.rowContext)
            }
        } else if command.editable {
            controls
        }
    }

    private var index: Int? { waiting.firstIndex { $0.id == command.id } }

    @ViewBuilder
    private var controls: some View {
        if let text = editing {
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
        } else {
            HStack(spacing: Spacing.m) {
                Button(SessionQueueCopy.string("queue.edit")) { editing = command.text ?? "" }
                Button(SessionQueueCopy.string("queue.up")) { move(-1) }
                    .disabled((index ?? 0) == 0)
                Button(SessionQueueCopy.string("queue.down")) { move(1) }
                    .disabled(index == nil || index == waiting.count - 1)
                if let index, index + 1 < waiting.count {
                    Button(SessionQueueCopy.string("queue.merge")) {
                        run(Routes.SessionQueueRoutes.merge([command.id, waiting[index + 1].id]))
                    }
                }
            }
            .buttonStyle(.borderless)
            .font(.hub.rowContext)
            .accessibilityIdentifier("SessionQueueControls")
        }
    }

    private func move(_ by: Int) {
        guard let index, waiting.indices.contains(index + by) else { return }
        var ids = waiting.map(\.id)
        ids.swapAt(index, index + by)
        run(Routes.SessionQueueRoutes.reorder(sessionID: sessionID, ids: ids))
    }

    private func run<Answer: Sendable>(_ endpoint: Endpoint<Answer>) {
        Task {
            if let problem = await remote.control(endpoint, session: sessionID) {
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
                    .foregroundStyle(.secondary)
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

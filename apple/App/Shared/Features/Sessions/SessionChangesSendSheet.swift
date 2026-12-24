import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Envoyer les notes…" from a session's Modifications: the one message the hub makes of the
/// unresolved notes (hub-api.md §8.12), shown exactly as it will go, sent only on "Envoyer";
/// then the hub is told which notes it held. A device that may not drive the computer says why.
struct SessionChangesSendSheet: View {
    let sessionID: String

    @Environment(SessionChangesStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.loading
    @State private var isSending = false
    @State private var sendError: String?
    /// One key per sheet: a second tap queues nothing more.
    @State private var key = UUID().uuidString.lowercased()

    /// `draft`: the message already read (the snapshots).
    init(sessionID: String, draft: ChangeNotesDraft? = nil) {
        self.sessionID = sessionID
        _phase = State(initialValue: draft.map(Phase.ready) ?? .loading)
    }

    enum Phase: Equatable {
        case loading
        case ready(ChangeNotesDraft)
        case failed(APIError)
        case sent

        var isSent: Bool { self == .sent }
    }

    var body: some View {
        Form {
            switch phase {
            case .loading:
                Section {
                    ForEach(0..<3, id: \.self) { SkeletonRow(seed: $0 + 1, density: .compact) }
                } header: {
                    Text(DevCopy.string("dev.session.preparing"))
                }
            case .failed(let error):
                Section {
                    EmptyState(
                        DevCopy.string("dev.session.failed"), detail: SendToSessionSheet.loadFailure(error),
                        symbol: "exclamationmark.triangle", actionTitle: CommonCopy.retry, actionSymbol: "arrow.clockwise"
                    ) { Task { await load() } }
                    .listRowInsets(EdgeInsets())
                }
            case .ready(let draft):
                message(draft)
            case .sent:
                sent
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SessionsCopy.string("sessions.changes.send.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if phase.isSent {
                    Button(CommonCopy.done, systemImage: "checkmark") { dismiss() }
                        .devSheetButton()
                } else {
                    Button(CommonCopy.cancel, systemImage: "xmark") { dismiss() }
                        .devSheetButton()
                }
            }
            if case .ready(let draft) = phase {
                ToolbarItem(placement: .confirmationAction) {
                    Button(DevCopy.string("dev.session.send"), systemImage: "paperplane.fill") { send(draft) }
                        .devProminent()
                        .devSheetButton()
                        .disabled(!draft.canSend && !isSending)
                        .showsProgress(isSending)
                }
            }
        }
        .sensoryFeedback(.success, trigger: phase) { _, new in new.isSent }
        .sensoryFeedback(.error, trigger: sendError) { _, new in new != nil }
        .task { if phase == .loading { await load() } }
        .presentationDetents([.large])
        #if os(macOS)
        .frame(minWidth: DevMetrics.delegateSheetWidth, minHeight: DevMetrics.delegateSheetHeight)
        #endif
    }

    private func message(_ draft: ChangeNotesDraft) -> some View {
        Section {
            Text(verbatim: draft.text)
                .font(.hub.ref(.footnote))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .typesettingLanguage(.explicit(.init(identifier: "en")))
                .frame(maxWidth: .infinity, alignment: .leading)
            if isSending {
                HStack(spacing: Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text(SessionsCopy.string("sessions.changes.send.sending"))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            }
        } header: {
            Text(DevCopy.string("dev.notes.count \(draft.notes.count)"))
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                if !draft.canSend {
                    Text(SendToSessionSheet.refusal(draft.refusal))
                        .foregroundStyle(Color.hub.statusAttentionText)
                }
                if let sendError {
                    Text(sendError).foregroundStyle(Color.hub.statusAttentionText)
                }
                Text(SessionsCopy.string("sessions.changes.send.footnote"))
            }
        }
    }

    private var sent: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(SessionsCopy.string("sessions.changes.send.sent")).font(.body.weight(.semibold))
                    Text(SessionsCopy.string("sessions.changes.send.sent.detail"))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.hub.statusOk)
            }
            Button(DevCopy.string("dev.session.show"), systemImage: "terminal") {
                dismiss()
                router.open(.sessions(.transcript(id: sessionID, message: nil)))
            }
        }
    }

    private func load() async {
        phase = .loading
        do throws(APIError) {
            phase = .ready(try await store.draft(session: sessionID))
        } catch {
            if error == .cancelled { return }
            phase = .failed(error)
        }
    }

    private func send(_ draft: ChangeNotesDraft) {
        guard draft.canSend, !isSending else { return }
        isSending = true
        sendError = nil
        Task {
            defer { isSending = false }
            do throws(APIError) {
                try await store.send(draft, session: sessionID, key: key)
                phase = .sent
            } catch {
                sendError = SendToSessionSheet.sendFailure(error) ?? SessionsRemoteCopy.message(for: error)
            }
        }
    }
}

import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of "Revenir ici" and "Bifurquer d'ici" (`SessionRewind.xcstrings`).
enum SessionRewindCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "SessionRewind", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String {
        string(String.LocalizationValue(key))
    }

    /// Why the actions are shown off: the agent cannot, or its runner is too old.
    static func reason(_ access: RewindAccess) -> String? {
        switch access {
        case .enabled: nil
        case .runnerTooOld: string("unsupported.runner")
        case .unsupportedAgent(let agent): string("unsupported.agent \(MachineAgent.name(of: agent))")
        }
    }

    private static let known: Set<String> = [
        "rewind_off", "files_off", "message_not_found", "not_a_prompt", "first_message", "too_large", "session_busy",
        "open_elsewhere", "no_checkpoint", "changed", "not_allowed", "not_git", "undo_failed", "agent_unsupported",
        "fork_untrusted", "no_folder", "runner_offline", "runner_too_old", "runner_timeout",
    ]

    /// The words of a refusal, by the code the hub (or the runner) gave.
    static func message(_ error: APIError) -> String {
        if known.contains(error.code) { return named("error.\(error.code)") }
        switch error.code {
        case "no_passkey", "passkey_required", "untrusted_pairing", "forbidden":
            return SessionFilesCopy.message(error)
        default:
            return error.isConnectivity ? SessionFilesCopy.message(error) : ErrorCopy.message(for: SessionsCopy.errorCase(error))
        }
    }

    static func changeWords(_ action: RewindFileChange.Action) -> String {
        switch action {
        case .restore, .unknown: string("files.restore")
        case .delete: string("files.delete")
        }
    }
}

/// The message a rewind or a fork was asked from, for the sheet that follows.
struct RewindRequest: Identifiable {
    let message: Message
    var id: Int { message.index }
}

/// What a user message offers: rewinding the conversation to it and forking from it. Shown off, with
/// the reason, where the session's agent or its runner cannot.
struct RewindActions {
    var access: RewindAccess
    var rewind: (Message) -> Void
    var fork: (Message) -> Void

    /// Only on a message the user sent that has an id.
    func offers(_ message: Message) -> Bool {
        message.role == .user && message.kind == .prompt && message.uuid != nil && message.origin != .system && message.origin != .sdk
    }
}

/// The two actions as menu items, for a message's context menu and its own menu.
struct RewindMenuItems: View {
    let message: Message
    let actions: RewindActions

    var body: some View {
        if let reason = SessionRewindCopy.reason(actions.access) {
            Text(reason)
        }
        Button {
            actions.rewind(message)
        } label: {
            Label(SessionRewindCopy.string("rewind.action"), systemImage: "arrow.uturn.backward")
        }
        .disabled(!actions.access.isEnabled)
        .accessibilityIdentifier("TranscriptRewind")
        Button {
            actions.fork(message)
        } label: {
            Label(SessionRewindCopy.string("fork.action"), systemImage: "arrow.triangle.branch")
        }
        .disabled(!actions.access.isEnabled)
        .accessibilityIdentifier("TranscriptFork")
    }
}

/// The two actions for VoiceOver, where the block's own menu is folded into the block.
struct RewindAccessibility: ViewModifier {
    let message: Message
    let actions: RewindActions?

    func body(content: Content) -> some View {
        if let actions, actions.offers(message), actions.access.isEnabled {
            content
                .accessibilityAction(named: Text(SessionRewindCopy.string("rewind.action"))) { actions.rewind(message) }
                .accessibilityAction(named: Text(SessionRewindCopy.string("fork.action"))) { actions.fork(message) }
        } else {
            content
        }
    }
}

/// The list of what putting the files back changes: each file with what happens to it.
private struct RewindChangeList: View {
    let changes: [RewindFileChange]
    let hidden: Int

    var body: some View {
        ForEach(changes) { change in
            HStack(spacing: Spacing.s) {
                Text(SessionRewindCopy.changeWords(change.action))
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .frame(minWidth: 56, alignment: .leading)
                Text(verbatim: change.path)
                    .font(.hub.ref(.subheadline))
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
        }
        if hidden > 0 {
            Text(SessionRewindCopy.string("files.more \(hidden)")).font(.footnote).foregroundStyle(Color.hub.rowSecondary)
        }
    }
}

// MARK: Rewind

/// "Revenir ici": the conversation continues from before the message, which goes back into the
/// message box (hub-api.md §8.25). With "remettre aussi les fichiers", the list of what changes is
/// shown first, the box is never ticked for the user, and a second, explicit confirmation names how
/// many files are written again or removed; the computer checks the list once more and keeps the
/// current files so the restore can be undone.
struct SessionRewindSheet: View {
    let sessionID: String
    let message: Message
    /// Told once the conversation went back, so the transcript is read again.
    var onRewound: @MainActor () -> Void = {}

    @Environment(SessionRewindStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var phase: Phase = .loading
    @State private var withFiles = false
    @State private var confirmsFiles = false
    @State private var confirmsUndo = false
    @State private var isSending = false
    @State private var problem: String?
    @State private var done: RewindResult?
    @State private var undone = false
    /// One key per attempt: a retry after a lost answer rewinds once.
    @State private var key = UUID().uuidString.lowercased()
    @State private var undoKey = UUID().uuidString.lowercased()

    private enum Phase {
        case loading
        case ready(RewindPreview)
        case failed(String)
    }

    private var uuid: String { message.uuid ?? "" }
    private var preview: RewindPreview? {
        if case .ready(let found) = phase { return found }
        return nil
    }

    private var busyWords: String? {
        switch preview?.busy {
        case nil: nil
        case .openElsewhere: SessionRewindCopy.string("busy.terminal")
        case .running, .unknown: SessionRewindCopy.string("busy.running")
        }
    }

    private var restoring: Bool { withFiles && preview?.hasList == true }
    private var canSubmit: Bool { preview != nil && busyWords == nil && !isSending }

    var body: some View {
        Group {
            if let done { doneForm(done) } else { form }
        }
        .navigationTitle(SessionRewindCopy.string("rewind.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: uuid) { await read() }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }

    // MARK: Before

    private var form: some View {
        Form {
            Section {
                Text(SessionRewindCopy.string("rewind.explain")).fixedSize(horizontal: false, vertical: true)
            }
            switch phase {
            case .loading:
                Section {
                    HStack(spacing: Spacing.s) {
                        ProgressView().controlSize(.small)
                        Text(SessionRewindCopy.string("rewind.reading"))
                    }
                }
            case .failed(let words):
                Section { Text(words).foregroundStyle(Color.hub.statusAttentionText) }
            case .ready(let found):
                if let busyWords {
                    Section { Text(busyWords).foregroundStyle(Color.hub.statusAttentionText) }
                } else {
                    filesSection(found)
                }
            }
            if let problem {
                Section { Text(problem).foregroundStyle(Color.hub.statusAttentionText) }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel, systemImage: "xmark") { dismiss() }.devSheetButton()
            }
            ToolbarItem(placement: .confirmationAction) {
                if restoring {
                    Button(SessionRewindCopy.string("rewind.submit.files"), systemImage: "arrow.uturn.backward", role: .destructive) {
                        confirmsFiles = true
                    }
                    .devSheetButton()
                    .disabled(!canSubmit)
                } else {
                    Button(SessionRewindCopy.string("rewind.submit"), systemImage: "arrow.uturn.backward") { Task { await send() } }
                        .devProminent()
                        .devSheetButton()
                        .disabled(!canSubmit)
                }
            }
        }
        .confirmationDialog(
            SessionRewindCopy.string("rewind.confirm.title \(preview?.total ?? 0)"), isPresented: $confirmsFiles, titleVisibility: .visible
        ) {
            Button(SessionRewindCopy.string("rewind.confirm.action"), role: .destructive) { Task { await send() } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(SessionRewindCopy.string("rewind.confirm.message"))
        }
        .sensoryFeedback(.error, trigger: problem) { _, new in new != nil }
        .overlay { if isSending { ProgressView().controlSize(.large) } }
    }

    @ViewBuilder
    private func filesSection(_ found: RewindPreview) -> some View {
        switch found.files {
        case .ok where found.total == 0:
            Section { Text(SessionRewindCopy.string("files.nothing")).font(.footnote).foregroundStyle(Color.hub.rowSecondary) }
        case .ok:
            Section {
                // Never ticked for the user: putting files back is a choice made each time.
                Toggle(SessionRewindCopy.string("files.toggle"), isOn: $withFiles)
                    .accessibilityIdentifier("RewindRestoreFiles")
                    .onChange(of: withFiles) { key = UUID().uuidString.lowercased() }
            }
            if withFiles, found.hasList {
                Section {
                    RewindChangeList(changes: found.changes, hidden: found.hiddenCount)
                } header: {
                    Text(SessionRewindCopy.string("files.count \(found.total)"))
                } footer: {
                    Text(SessionRewindCopy.string("files.keeps"))
                }
            }
        case .off:
            Section { Text(SessionRewindCopy.string("files.off")).font(.footnote).foregroundStyle(Color.hub.rowSecondary) }
        case .noCopy, .unknown:
            Section { Text(SessionRewindCopy.string("files.none")).font(.footnote).foregroundStyle(Color.hub.rowSecondary) }
        }
    }

    // MARK: After

    private func doneForm(_ result: RewindResult) -> some View {
        Form {
            Section {
                Label(SessionRewindCopy.string("done.text"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.hub.statusOk)
                if result.restored > 0 {
                    Text(SessionRewindCopy.string("done.files \(result.restored)"))
                }
            }
            if let undo = result.undo, !undone {
                Section {
                    RewindChangeList(changes: undo.changes, hidden: undo.hiddenCount)
                } header: {
                    Text(SessionRewindCopy.string("undo.list"))
                }
                Section {
                    Button(SessionRewindCopy.string("undo.action"), role: .destructive) { confirmsUndo = true }
                        .disabled(isSending || undo.digest == nil)
                    if let problem { Text(problem).foregroundStyle(Color.hub.statusAttentionText) }
                }
            }
            if undone {
                Section { Label(SessionRewindCopy.string("undo.done"), systemImage: "arrow.uturn.backward.circle") }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(SessionRewindCopy.string("close")) { dismiss() }.devProminent().devSheetButton()
            }
        }
        .confirmationDialog(
            SessionRewindCopy.string("undo.action"), isPresented: $confirmsUndo, titleVisibility: .visible
        ) {
            Button(SessionRewindCopy.string("undo.confirm.action"), role: .destructive) { Task { await undo() } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(SessionRewindCopy.string("rewind.confirm.message"))
        }
    }

    // MARK: Asking

    private func read() async {
        guard !uuid.isEmpty else {
            phase = .failed(SessionRewindCopy.named("error.message_not_found"))
            return
        }
        phase = .loading
        do {
            phase = .ready(try await store.preview(session: sessionID, message: uuid))
        } catch {
            guard error != .cancelled else { return }
            phase = .failed(SessionRewindCopy.message(error))
        }
    }

    private func send() async {
        guard let found = preview, canSubmit else { return }
        isSending = true
        problem = nil
        defer { isSending = false }
        do {
            let digest = restoring ? found.digest : nil
            let result = try await store.rewind(
                session: sessionID, message: uuid, text: message.text ?? "", restoringWith: digest, key: key)
            onRewound()
            if result.undo != nil || result.restored > 0 {
                done = result
            } else {
                toasts.show(ToastItem(SessionRewindCopy.string("toast"), symbol: "arrow.uturn.backward", duration: 3))
                dismiss()
            }
        } catch {
            guard error != .cancelled else { return }
            problem = SessionRewindCopy.message(error)
            // A refusal is a new attempt's business; a lost answer keeps its key.
            if error.code == "changed" { await read() }
            if !error.isConnectivity { key = UUID().uuidString.lowercased() }
        }
    }

    private func undo() async {
        guard let wanted = done?.undo, !isSending else { return }
        isSending = true
        problem = nil
        defer { isSending = false }
        do {
            _ = try await store.undo(session: sessionID, wanted, key: undoKey)
            undone = true
        } catch {
            guard error != .cancelled else { return }
            problem = SessionRewindCopy.message(error)
            if !error.isConnectivity { undoKey = UUID().uuidString.lowercased() }
        }
    }
}

// MARK: Fork

/// "Bifurquer d'ici": a new session that continues this one up to just before the message, in the
/// same folder or in a new worktree on a branch of its own, with the message (changed if wanted) as
/// its first one (hub-api.md §8.25). This session does not change.
struct SessionForkSheet: View {
    let sessionID: String
    let message: Message

    @Environment(SessionRewindStore.self) private var store
    @Environment(SessionsStore.self) private var sessions
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var place = ForkPlace.same
    @State private var branch = ""
    @State private var text: String
    @State private var isSending = false
    @State private var problem: String?
    @State private var key = UUID().uuidString.lowercased()

    init(sessionID: String, message: Message) {
        self.sessionID = sessionID
        self.message = message
        _text = State(initialValue: message.text ?? "")
    }

    private var body_: ForkBody {
        ForkBody(
            messageUUID: message.uuid ?? "", place: place, branch: branch.trimmingCharacters(in: .whitespaces), text: text)
    }

    private var branchIsBad: Bool {
        place == .worktree && !branch.isEmpty && !ForkBody.isPlainBranch(branch.trimmingCharacters(in: .whitespaces))
    }

    private var canSend: Bool { message.uuid != nil && body_.isSendable && !isSending }

    var body: some View {
        Form {
            Section {
                Text(SessionRewindCopy.string("fork.explain")).fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Picker(SessionRewindCopy.string("fork.where"), selection: $place) {
                    Text(SessionRewindCopy.string("fork.where.same")).tag(ForkPlace.same)
                    Text(SessionRewindCopy.string("fork.where.worktree")).tag(ForkPlace.worktree)
                }
                if place == .worktree {
                    TextField(SessionRewindCopy.string("fork.branch"), text: $branch)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                }
            } header: {
                Text(SessionRewindCopy.string("fork.where"))
            } footer: {
                if place == .worktree {
                    Text(SessionRewindCopy.string(branchIsBad ? "fork.branch.bad" : "fork.branch.help"))
                        .foregroundStyle(branchIsBad ? Color.hub.statusAttentionText : Color.secondary)
                }
            }
            Section {
                TextEditor(text: $text).frame(minHeight: 100)
            } header: {
                Text(SessionRewindCopy.string("fork.message"))
            } footer: {
                if let problem { Text(problem).foregroundStyle(Color.hub.statusAttentionText) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SessionRewindCopy.string("fork.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel, systemImage: "xmark") { dismiss() }.devSheetButton()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(SessionRewindCopy.string("fork.submit"), systemImage: "arrow.triangle.branch") { Task { await send() } }
                    .devProminent()
                    .devSheetButton()
                    .disabled(!canSend)
            }
        }
        .onChange(of: [place == .same ? "same" : "worktree", branch, text]) { key = UUID().uuidString.lowercased() }
        .overlay { if isSending { ProgressView().controlSize(.large) } }
        .sensoryFeedback(.error, trigger: problem) { _, new in new != nil }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 420)
        #endif
    }

    private func send() async {
        guard canSend else { return }
        isSending = true
        problem = nil
        defer { isSending = false }
        do {
            let answer = try await store.fork(session: sessionID, body_, key: key)
            await sessions.refresh()
            dismiss()
            toasts.show(ToastItem(SessionRewindCopy.string("fork.done"), symbol: "arrow.triangle.branch", duration: 3))
            if !answer.sessionID.isEmpty { router.open(.sessions(.transcript(id: answer.sessionID, message: nil))) }
        } catch {
            guard error != .cancelled else { return }
            problem = SessionRewindCopy.message(error)
            // A lost answer keeps its key: trying again must not fork twice.
            if !error.isConnectivity { key = UUID().uuidString.lowercased() }
        }
    }
}

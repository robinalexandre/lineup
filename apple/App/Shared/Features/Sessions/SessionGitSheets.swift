import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Why a git write did not go, in words, with the runner's own output (a failed hook, a rejected
/// push) apart.
struct SessionGitFailure: Equatable {
    var text: String
    var detail: String?

    init(text: String, detail: String? = nil) {
        self.text = text
        self.detail = detail
    }

    /// A request the runner settled without doing it, or did not settle in time.
    init(_ request: GitRequest) {
        if request.isPending {
            self.init(text: SessionsCopy.string("sessions.git.request.pending"))
        } else if request.state == .expired {
            self.init(text: SessionsCopy.string("sessions.git.request.expired"))
        } else {
            self.init(text: SessionGitCopy.words(for: request), detail: request.detail)
        }
    }
}

/// What the runner said, shown as it said it: monospaced, selectable, scrolling.
private struct GitOutput: View {
    let text: String

    var body: some View {
        ScrollView(.horizontal) {
            Text(verbatim: text)
                .font(.hub.footnote.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: true)
                .padding(Spacing.s)
        }
        .frame(maxHeight: 200)
        .background(.fill.quaternary, in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
    }
}

private struct GitFailureView: View {
    let failure: SessionGitFailure

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label(failure.text, systemImage: "exclamationmark.triangle")
                .foregroundStyle(Color.hub.statusAttentionText)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = failure.detail {
                GitOutput(text: detail)
            }
        }
    }
}

// MARK: Commit

/// "Commit…": the files the runner read, the message the user types, and what happens said
/// before it goes: everything not ignored is taken (`git add -A`) and committed on the branch.
/// A hook that refuses the commit shows its output here.
struct SessionGitCommitSheet: View {
    let sessionID: String
    /// What the screen read; its fingerprint goes with the write.
    let state: SessionGitState

    @Environment(SessionGitStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var message = ""
    @State private var isSending = false
    @State private var failure: SessionGitFailure?
    /// One key per attempt: a retry after a lost answer commits once.
    @State private var key = UUID().uuidString.lowercased()

    private var trimmed: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canCommit: Bool { !trimmed.isEmpty && trimmed.count <= GitCommitBody.maxMessage && !isSending }

    /// "Commiter sur feat/x : 2 fichiers".
    private var summary: String {
        let files = DevCopy.string("dev.files.count \(state.files.count)")
        return SessionsCopy.string("sessions.git.commit.summary \(state.branch ?? "") \(files)")
    }

    var body: some View {
        Form {
            Section {
                Text(summary)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(state.files) { file in
                    HStack(spacing: Spacing.s) {
                        Text(verbatim: file.path).font(.hub.ref(.footnote)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: Spacing.s)
                        Text(verbatim: file.status).font(.hub.meta).foregroundStyle(.secondary)
                    }
                }
                if state.truncated {
                    Text(SessionsCopy.string("sessions.git.files.truncated")).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text(SessionsCopy.string("sessions.git.commit.files"))
            } footer: {
                Text(SessionsCopy.string("sessions.git.commit.footnote"))
            }
            Section {
                TextField(SessionsCopy.string("sessions.git.commit.message.placeholder"), text: $message, axis: .vertical)
                    .lineLimit(4...12)
                    .font(.hub.ref(.footnote))
                    .multilineTextAlignment(.leading)
                    .typesettingLanguage(.explicit(.init(identifier: "en")))
                    .disabled(isSending)
            } header: {
                Text(SessionsCopy.string("sessions.git.commit.message"))
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    if trimmed.count > GitCommitBody.maxMessage {
                        Text(SessionsCopy.string("sessions.git.commit.message.too_long \(GitCommitBody.maxMessage)"))
                            .foregroundStyle(Color.hub.statusAttentionText)
                    }
                    if let failure { GitFailureView(failure: failure) }
                    if isSending {
                        HStack(spacing: Spacing.s) {
                            ProgressView().controlSize(.small)
                            Text(SessionsCopy.string("sessions.git.sending"))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SessionsCopy.string("sessions.git.commit.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel, systemImage: "xmark") { dismiss() }
                    .devSheetButton()
                    .disabled(isSending)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(SessionsCopy.string("sessions.git.commit.submit"), systemImage: "checkmark") { Task { await send() } }
                    .devProminent()
                    .devSheetButton()
                    .disabled(!canCommit)
            }
        }
        .interactiveDismissDisabled(isSending)
        .sensoryFeedback(.error, trigger: failure) { _, new in new != nil }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 480)
        #endif
    }

    private func send() async {
        guard canCommit else { return }
        isSending = true
        failure = nil
        defer { isSending = false }
        do {
            let request = try await store.commit(session: sessionID, message: trimmed, fingerprint: state.fingerprint, key: key)
            if request.state == .done {
                toasts.show(ToastItem(SessionsCopy.string("sessions.git.commit.done"), symbol: "checkmark.circle", duration: 3))
                dismiss()
            } else {
                failure = SessionGitFailure(request)
                if !request.isPending { key = UUID().uuidString.lowercased() }
            }
        } catch {
            guard error != .cancelled else { return }
            failure = SessionGitFailure(text: SessionGitCopy.message(error))
            if !error.isConnectivity { key = UUID().uuidString.lowercased() }
            if SessionGitCopy.isMoved(error) { await store.load(session: sessionID) }
        }
    }
}

// MARK: Push

/// "Push", and "Forcer le push…" as a separate sheet of its own: the exact action said, the
/// head it was read on sent with it. A force push (`--force-with-lease`) asks once more, in a
/// destructive confirmation, and is never offered for `main`, `master`, `trunk` or `develop`.
struct SessionGitPushSheet: View {
    let sessionID: String
    let state: SessionGitState
    let force: Bool

    @Environment(SessionGitStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var isSending = false
    @State private var confirmsForce = false
    @State private var failure: SessionGitFailure?
    @State private var key = UUID().uuidString.lowercased()

    private var branch: String { state.branch ?? "" }
    private var allowed: Bool { force ? state.canForcePush : state.canPush }

    var body: some View {
        Form {
            Section {
                Text(summary)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Label {
                    Text(verbatim: state.shortHead).font(.hub.ref(.footnote))
                } icon: {
                    Image(systemName: "number")
                }
                .foregroundStyle(.secondary)
                if !force, state.ahead > 0, !state.commits.isEmpty {
                    ForEach(Array(state.commits.suffix(state.ahead).enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line).font(.footnote).lineLimit(2)
                    }
                }
            } header: {
                Text(SessionsCopy.string(force ? "sessions.git.force.header" : "sessions.git.push.header"))
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(SessionsCopy.string(force ? "sessions.git.force.footnote" : "sessions.git.push.footnote"))
                    if state.branchIsProtected {
                        Text(SessionsCopy.string("sessions.git.force.protected"))
                            .foregroundStyle(Color.hub.statusAttentionText)
                    }
                    if let failure { GitFailureView(failure: failure) }
                    if isSending {
                        HStack(spacing: Spacing.s) {
                            ProgressView().controlSize(.small)
                            Text(SessionsCopy.string("sessions.git.sending"))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SessionsCopy.string(force ? "sessions.git.force.title" : "sessions.git.push.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel, systemImage: "xmark") { dismiss() }
                    .devSheetButton()
                    .disabled(isSending)
            }
            ToolbarItem(placement: .confirmationAction) {
                if force {
                    Button(SessionsCopy.string("sessions.git.force.submit"), systemImage: "exclamationmark.triangle") { confirmsForce = true }
                        .devSheetButton()
                        .tint(Color.hub.statusAttentionText)
                        .disabled(!allowed || isSending)
                } else {
                    Button(SessionsCopy.string("sessions.git.push.submit"), systemImage: "arrow.up") { Task { await send() } }
                        .devProminent()
                        .devSheetButton()
                        .disabled(!allowed || isSending)
                }
            }
        }
        .confirmationDialog(
            SessionsCopy.string("sessions.git.force.confirm \(branch)"), isPresented: $confirmsForce, titleVisibility: .visible
        ) {
            Button(SessionsCopy.string("sessions.git.force.submit"), role: .destructive) { Task { await send() } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(SessionsCopy.string("sessions.git.force.confirm.detail"))
        }
        .interactiveDismissDisabled(isSending)
        .sensoryFeedback(.error, trigger: failure) { _, new in new != nil }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 320)
        #endif
    }

    /// "Pousser feat/x vers origin/feat/x", "Pousser feat/x et la suivre sur origin", or the force.
    private var summary: String {
        if force { return SessionsCopy.string("sessions.git.force.summary \(branch) \(state.upstream ?? "origin")") }
        if let upstream = state.upstream { return SessionsCopy.string("sessions.git.push.summary \(branch) \(upstream)") }
        return SessionsCopy.string("sessions.git.push.summary.new \(branch)")
    }

    private func send() async {
        guard allowed, !isSending else { return }
        isSending = true
        failure = nil
        defer { isSending = false }
        do {
            let request = try await store.push(session: sessionID, head: state.head, force: force, key: key)
            if request.state == .done {
                toasts.show(ToastItem(SessionsCopy.string(force ? "sessions.git.force.done" : "sessions.git.push.done"), symbol: "arrow.up.circle", duration: 3))
                dismiss()
            } else {
                failure = SessionGitFailure(request)
                if !request.isPending { key = UUID().uuidString.lowercased() }
            }
        } catch {
            guard error != .cancelled else { return }
            failure = SessionGitFailure(text: SessionGitCopy.message(error))
            if !error.isConnectivity { key = UUID().uuidString.lowercased() }
            if SessionGitCopy.isMoved(error) { await store.load(session: sessionID) }
        }
    }
}

// MARK: Pull request

/// "Ouvrir une pull request…": the draft the commits suggest (`GET …/git/pull-request/draft`),
/// its title, body and base editable, a draft switch, and the repository and branches said
/// before it goes. Opened with the hub's token from the branch the runner reported pushed, then
/// linked to the session.
struct SessionGitPullRequestSheet: View {
    let sessionID: String
    let state: SessionGitState

    @Environment(SessionGitStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var phase = Phase.loading
    @State private var title = ""
    @State private var prBody = ""
    @State private var base = ""
    @State private var isDraft = false
    @State private var isSending = false
    @State private var problem: String?
    @State private var key = UUID().uuidString.lowercased()

    enum Phase: Equatable {
        case loading
        case ready(PullRequestDraft)
        case failed(String)
        case opened(OpenedSessionPullRequest)
    }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedBase: String { base.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            switch phase {
            case .loading:
                Section {
                    ForEach(0..<3, id: \.self) { SkeletonRow(seed: $0 + 1, density: .compact) }
                } header: {
                    Text(SessionsCopy.string("sessions.git.pr.preparing"))
                }
            case .failed(let text):
                Section {
                    EmptyState(
                        text, symbol: "exclamationmark.triangle", actionTitle: CommonCopy.retry, actionSymbol: "arrow.clockwise"
                    ) { Task { await load() } }
                    .listRowInsets(EdgeInsets())
                }
            case .ready(let draft):
                form(draft)
            case .opened(let opened):
                done(opened)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SessionsCopy.string("sessions.git.pr.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if case .opened = phase {
                    Button(CommonCopy.done, systemImage: "checkmark") { dismiss() }.devSheetButton()
                } else {
                    Button(CommonCopy.cancel, systemImage: "xmark") { dismiss() }
                        .devSheetButton()
                        .disabled(isSending)
                }
            }
            if case .ready(let draft) = phase {
                ToolbarItem(placement: .confirmationAction) {
                    Button(SessionsCopy.string("sessions.git.pr.submit"), systemImage: "arrow.triangle.pull") { Task { await open(draft) } }
                        .devProminent()
                        .devSheetButton()
                        .disabled(trimmedTitle.isEmpty || trimmedBase.isEmpty || isSending)
                }
            }
        }
        .task { if phase == .loading { await load() } }
        .interactiveDismissDisabled(isSending)
        .sensoryFeedback(.error, trigger: problem) { _, new in new != nil }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 520)
        #endif
    }

    private func form(_ draft: PullRequestDraft) -> some View {
        Group {
            Section {
                Text(SessionsCopy.string("sessions.git.pr.summary \(draft.repo) \(draft.head) \(trimmedBase)"))
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if draft.template {
                    Label(SessionsCopy.string("sessions.git.pr.template"), systemImage: "doc.text")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(SessionsCopy.string("sessions.git.pr.header"))
            }
            Section {
                TextField(SessionsCopy.string("sessions.git.pr.field.title"), text: $title)
                    .disabled(isSending)
                TextField(SessionsCopy.string("sessions.git.pr.field.base"), text: $base)
                    .font(.hub.ref(.body))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .disabled(isSending)
                Toggle(SessionsCopy.string("sessions.git.pr.field.draft"), isOn: $isDraft)
                    .disabled(isSending)
            }
            Section {
                TextField(SessionsCopy.string("sessions.git.pr.field.body"), text: $prBody, axis: .vertical)
                    .lineLimit(6...20)
                    .font(.hub.ref(.footnote))
                    .disabled(isSending)
            } header: {
                Text(SessionsCopy.string("sessions.git.pr.field.body"))
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    if let problem { Text(problem).foregroundStyle(Color.hub.statusAttentionText) }
                    if isSending {
                        HStack(spacing: Spacing.s) {
                            ProgressView().controlSize(.small)
                            Text(SessionsCopy.string("sessions.git.pr.sending"))
                        }
                    }
                    Text(SessionsCopy.string("sessions.git.pr.footnote"))
                }
            }
        }
    }

    private func done(_ opened: OpenedSessionPullRequest) -> some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(SessionsCopy.string("sessions.git.pr.opened \(opened.label)")).font(.body.weight(.semibold))
                    Text(SessionsCopy.string("sessions.git.pr.opened.detail"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.hub.statusOk)
            }
            if let url = opened.url.flatMap(URL.init(string:)), url.scheme?.lowercased() == "https" {
                Button(SessionsCopy.string("sessions.git.pr.open_github"), systemImage: "arrow.up.forward.square") { openURL(url) }
            }
        }
    }

    private func load() async {
        phase = .loading
        problem = nil
        do {
            let draft = try await store.draft(session: sessionID)
            title = draft.title
            prBody = draft.body
            base = draft.base
            isDraft = draft.draft
            phase = .ready(draft)
        } catch {
            guard error != .cancelled else { return }
            phase = .failed(SessionGitCopy.message(error))
        }
    }

    private func open(_ draft: PullRequestDraft) async {
        guard !isSending, !trimmedTitle.isEmpty, !trimmedBase.isEmpty else { return }
        isSending = true
        problem = nil
        defer { isSending = false }
        let body = NewSessionPullRequest(title: trimmedTitle, body: prBody, base: trimmedBase, head: draft.head, draft: isDraft)
        do {
            let opened = try await store.openPullRequest(session: sessionID, body, key: key)
            toasts.show(ToastItem(SessionsCopy.string("sessions.git.pr.done \(opened.label)"), symbol: "arrow.triangle.pull", duration: 3))
            phase = .opened(opened)
        } catch {
            guard error != .cancelled else { return }
            problem = SessionGitCopy.message(error)
            if !error.isConnectivity { key = UUID().uuidString.lowercased() }
            if SessionGitCopy.isMoved(error) { await store.load(session: sessionID) }
        }
    }
}

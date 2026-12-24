import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Relancer avec d'autres réglages…" on a run the hub signed that came back asking or failed,
/// and "Copier pour un autre dépôt…" on a note whose work spans two repos (DESIGN §6.6): the
/// repo, chosen among the user's GitHub repos, the branch and the scope. A rerun is signed again
/// and queued (another repo or branch goes on under a new id); a copy is a new note.
struct HandoffRepoSheet: View {
    enum Mode: Sendable {
        case rerun
        case copy
    }

    let id: String
    let mode: Mode

    @Environment(HandoffsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var choice: HandoffRepoChoice?
    @State private var initial: HandoffRepoChoice?
    @State private var error: APIError?
    @State private var isSaving = false

    var body: some View {
        Form {
            if let error {
                Section { SourceBanner.error(NoteErrors.errorCase(error, dataFrom: store.state.fetchedAt)) }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            if let handoff = store.handoff(id), let binding = Binding($choice) {
                Section {
                    Text(handoff.title).font(.hub.cardTitle)
                } footer: {
                    Text(footer(handoff))
                }
                Section {
                    Picker(HandoffsCopy.string("handoffs.repo.repo"), selection: binding.repo) {
                        if mode == .rerun {
                            Text(HandoffsCopy.string("handoffs.repo.none")).tag(HandoffRepoChoice.noRepo)
                        }
                        ForEach(repos(handoff), id: \.self) { repo in
                            Text(verbatim: repo).tag(repo)
                        }
                    }
                    TextField(HandoffsCopy.string("handoffs.repo.branch"), text: binding.branch, prompt: Text(HandoffsCopy.string("handoffs.repo.branch_default")))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    Picker(HandoffsCopy.string("handoffs.repo.scope"), selection: binding.scope) {
                        ForEach(HandoffRepoChoice.scopes, id: \.self) { scope in
                            Text(HandoffLaunchFields.title(of: scope)).tag(scope)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .tint(Color.hub.tint)
        .navigationTitle(HandoffsCopy.string(mode == .rerun ? "handoffs.repo.rerun_title" : "handoffs.repo.copy_title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: close) {
                    Label(CommonCopy.cancel, systemImage: "xmark")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: save) {
                    Label(HandoffsCopy.string(mode == .rerun ? "handoffs.repo.rerun" : "handoffs.repo.copy"), systemImage: "checkmark")
                }
                .disabled(!canSave && !isSaving)
                .showsProgress(isSaving, expecting: .quick)
            }
        }
        .onAppear {
            guard choice == nil, let handoff = store.handoff(id) else { return }
            var start = HandoffRepoChoice(handoff)
            if mode == .copy { start.repo = repos(handoff).first { $0 != handoff.repo } ?? "" }
            choice = start
            initial = HandoffRepoChoice(handoff)
        }
        .task { await store.loadWorkRepos() }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 420, idealWidth: 480, minHeight: 360)
        #endif
    }

    /// The user's GitHub repos, the note's own kept in the list.
    private func repos(_ handoff: Handoff) -> [String] {
        var list = store.repoChoices
        if let repo = handoff.repo, !list.contains(repo) { list.insert(repo, at: 0) }
        if let repo = choice?.repo, repo != HandoffRepoChoice.noRepo, !repo.isEmpty, !list.contains(repo) { list.append(repo) }
        return list
    }

    private func footer(_ handoff: Handoff) -> String {
        let machine = HandoffsCopy.machine(handoff.machine ?? "?")
        return mode == .rerun
            ? HandoffsCopy.string("handoffs.repo.rerun_message \(machine)")
            : HandoffsCopy.string("handoffs.repo.copy_message")
    }

    private var canSave: Bool {
        guard let choice, let initial, !isSaving, !store.isReadOnly, let handoff = store.handoff(id) else { return false }
        switch mode {
        case .rerun: return handoff.rescopable && choice.isValid && choice != initial
        case .copy: return handoff.copyable && choice.isValid && choice.repo != HandoffRepoChoice.noRepo && !choice.sameCheckout(as: initial)
        }
    }

    private func close() {
        dismiss()
        router.sheet = nil
    }

    private func save() {
        guard let choice, let initial, canSave else { return }
        isSaving = true
        error = nil
        Task {
            defer { isSaving = false }
            do throws(APIError) {
                switch mode {
                case .rerun:
                    let handoff = try await store.rescope(
                        id, to: choice.scope == initial.scope ? nil : choice.scope,
                        repo: choice.repo == initial.repo ? nil : choice.repo,
                        branch: choice.sameCheckout(as: initial) ? nil : choice.branchValue)
                    toasts.show(ToastItem(
                        HandoffsCopy.string("handoffs.toast.rerun \(HandoffsCopy.machine(handoff.machine ?? "?"))"),
                        symbol: "play.circle", symbolColor: .hub.statusOk, duration: 4))
                case .copy:
                    let handoff = try await store.copy(
                        id, to: choice.repo, branch: choice.branchValue,
                        scope: choice.scope == initial.scope ? nil : choice.scope)
                    toasts.show(ToastItem(
                        HandoffsCopy.string("handoffs.toast.copied \(handoff.repo ?? choice.repo)"),
                        symbol: "doc.on.doc", symbolColor: .hub.statusOk, duration: 4))
                }
                close()
            } catch {
                if case .server(_, let code?, _) = error, code == "not_rescopable" || code == "not_copyable" {
                    self.error = .server(status: 409, code: code, detail: HandoffsCopy.string("handoffs.rescope.refused"))
                } else {
                    self.error = error
                }
            }
        }
    }
}

/// What the sheet holds: a repo (`none` for no repo), a branch (empty for the default one) and
/// a scope.
struct HandoffRepoChoice: Hashable, Sendable {
    static let noRepo = "none"
    static let scopes: [HandoffScope] = [.read, .edit, .push, .ops]

    var repo: String
    var branch: String
    var scope: HandoffScope

    init(repo: String, branch: String = "", scope: HandoffScope = .edit) {
        self.repo = repo
        self.branch = branch
        self.scope = scope
    }

    init(_ handoff: Handoff) {
        let scope = handoff.scope ?? .edit
        self.init(
            repo: handoff.repo ?? Self.noRepo, branch: handoff.branch ?? "",
            scope: Self.scopes.contains(scope) ? scope : .edit)
    }

    /// The branch as the API takes it: `none` for the default one.
    var branchValue: String {
        let typed = branch.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? "none" : typed
    }

    func sameCheckout(as other: HandoffRepoChoice) -> Bool {
        repo == other.repo && branchValue == other.branchValue
    }

    /// A repo `owner/name` (or none) and a branch git takes plainly.
    var isValid: Bool {
        let parts = repo.split(separator: "/", omittingEmptySubsequences: false)
        let repoOK = repo == Self.noRepo || (parts.count == 2 && parts.allSatisfy { !$0.isEmpty })
        let typed = branchValue
        let branchOK = typed == "none"
            || (!typed.hasPrefix("-") && !typed.contains("..") && !typed.contains(" ") && typed.count <= 200)
        return repoOK && branchOK
    }
}

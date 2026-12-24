import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Which management sheet of a GitHub PR to show (hub-api.md §7.4, `dev_pr_manage`), with the
/// conversation as it was read: the head commit it sends back, and what it edits.
struct PullRequestManageDraft: Identifiable {
    enum Kind { case edit, reviewers }

    let id = UUID()
    let kind: Kind
    let ref: String
    let talk: PullRequestConversation
}

/// "Modifier sur GitHub": the title and the description of a PR, sent at the head commit shown
/// (hub-api.md §7.4). A description the hub gave as null is locked (too long, or it holds a key):
/// the sheet says why and leaves it alone. A push in between is said inline, nothing was done.
struct PullRequestEditSheet: View {
    let prID: String
    let draft: PullRequestManageDraft

    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var text: String
    @State private var key = PullRequestCommentSheet.newKey()
    @State private var isSaving = false
    @State private var headMoved = false
    @State private var saveError: String?
    @State private var confirmsDiscard = false
    @State private var isClosing = false

    init(prID: String, draft: PullRequestManageDraft) {
        self.prID = prID
        self.draft = draft
        _title = State(initialValue: draft.talk.title ?? "")
        _text = State(initialValue: draft.talk.description ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(DevCopy.string("dev.manage.field_title"), text: $title)
                        .onChange(of: title) { _, new in
                            let clean = Self.oneLine(new)
                            if clean != new { title = clean }
                            touched()
                        }
                } header: {
                    Text(DevCopy.string("dev.manage.field_title"))
                }
                Section {
                    if talk.descriptionLocked {
                        Label(DevCopy.string("dev.manage.description_locked"), systemImage: "lock")
                            .font(.subheadline)
                            .foregroundStyle(Color.hub.rowSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        TextField(DevCopy.string("dev.manage.field_description"), text: $text, axis: .vertical)
                            .lineLimit(5...16)
                            .onChange(of: text) { _, new in
                                if new.unicodeScalars.count > PullRequestManageLimits.description {
                                    text = Self.clip(new, to: PullRequestManageLimits.description)
                                }
                                touched()
                            }
                    }
                } header: {
                    Text(DevCopy.string("dev.manage.field_description"))
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        if let saveError {
                            Text(saveError).foregroundStyle(Color.hub.statusAttentionText)
                        }
                        Text(DevCopy.string("dev.manage.edit_footnote \(String(talk.head.prefix(7)))"))
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(DevCopy.string("dev.manage.edit_title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel, systemImage: "xmark") {
                        if hasChanges { confirmsDiscard = true } else { close() }
                    }
                    .devSheetButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(DevCopy.string("dev.manage.save"), systemImage: "checkmark") { save() }
                        .devProminent()
                        .devSheetButton()
                        .disabled(!canSave)
                }
            }
        }
        .interactiveDismissDisabled(hasChanges && !isClosing)
        .confirmationDialog(CommonCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button(CommonCopy.discardConfirm, role: .destructive) { close() }
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .sensoryFeedback(.error, trigger: saveError) { _, new in new != nil }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: DevMetrics.sheetWidth, minHeight: DevMetrics.sheetHeight)
        #endif
    }

    private var talk: PullRequestConversation { draft.talk }

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var titleChanged: Bool { cleanTitle != (talk.title ?? "") }

    private var descriptionChanged: Bool { !talk.descriptionLocked && text != (talk.description ?? "") }

    private var hasChanges: Bool { titleChanged || descriptionChanged }

    private var canSave: Bool {
        !isSaving && !headMoved && !talk.head.isEmpty && hasChanges && !cleanTitle.isEmpty
            && cleanTitle.unicodeScalars.count <= PullRequestManageLimits.title
    }

    /// Another text is another request: the hub must not take it for the one before.
    private func touched() {
        saveError = nil
        key = PullRequestCommentSheet.newKey()
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        saveError = nil
        let request = PullRequestEditRequest(
            head: talk.head, title: titleChanged ? cleanTitle : nil, description: descriptionChanged ? text : nil)
        Task {
            defer { isSaving = false }
            do throws(APIError) {
                try await store.editPullRequest(pr: prID, request, key: key)
                toasts.show(ToastItem(DevCopy.string("dev.manage.edited \(draft.ref)"), symbol: "pencil.circle.fill", symbolColor: .hub.statusOk))
                close()
            } catch {
                failed(error)
            }
        }
    }

    private func failed(_ error: APIError) {
        if DevStore.isHeadMoved(error) {
            headMoved = true
            saveError = DevCopy.string("dev.conversation.head_moved")
            return
        }
        saveError = ManageErrors.message(error)
    }

    private func close() {
        isClosing = true
        Task { @MainActor in dismiss() }
    }

    /// A title is one line: breaks become spaces.
    static func oneLine(_ value: String) -> String {
        value.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    }

    static func clip(_ value: String, to limit: Int) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: value.unicodeScalars.prefix(limit))
        return String(scalars)
    }
}

/// "Demander ou retirer des relecteurs": the logins asked now, each with a button to stop asking,
/// and a field for the ones to ask (GitHub logins, separated by commas; people only, up to 15, the
/// author refused). Sent at the head commit shown.
struct PullRequestReviewersSheet: View {
    let prID: String
    let draft: PullRequestManageDraft

    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var adding = ""
    @State private var removed: Set<String> = []
    @State private var key = PullRequestCommentSheet.newKey()
    @State private var isSaving = false
    @State private var headMoved = false
    @State private var saveError: String?
    @State private var confirmsDiscard = false
    @State private var isClosing = false

    var body: some View {
        NavigationStack {
            Form {
                if !talk.reviewers.isEmpty {
                    Section {
                        ForEach(talk.reviewers, id: \.self) { login in
                            HStack {
                                Text(verbatim: login)
                                    .strikethrough(removed.contains(login))
                                    .foregroundStyle(removed.contains(login) ? .secondary : .primary)
                                Spacer()
                                Button {
                                    toggle(login)
                                } label: {
                                    Image(systemName: removed.contains(login) ? "arrow.uturn.backward.circle" : "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(DevCopy.string("dev.manage.reviewers_stop \(login)"))
                            }
                        }
                    } header: {
                        Text(DevCopy.string("dev.manage.reviewers_asked"))
                    }
                } else {
                    Section {
                        Text(DevCopy.string("dev.manage.reviewers_none"))
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                }
                Section {
                    TextField(DevCopy.string("dev.manage.reviewers_add"), text: $adding, axis: .vertical)
                        .lineLimit(1...4)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .onChange(of: adding) { touched() }
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        if let problem {
                            Text(problem).foregroundStyle(Color.hub.statusAttentionText)
                        }
                        if let saveError {
                            Text(saveError).foregroundStyle(Color.hub.statusAttentionText)
                        }
                        Text(DevCopy.string("dev.manage.reviewers_footnote \(String(talk.head.prefix(7)))"))
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(DevCopy.string("dev.manage.reviewers_title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel, systemImage: "xmark") {
                        if hasChanges { confirmsDiscard = true } else { close() }
                    }
                    .devSheetButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(DevCopy.string("dev.manage.save"), systemImage: "checkmark") { save() }
                        .devProminent()
                        .devSheetButton()
                        .disabled(!canSave)
                }
            }
        }
        .interactiveDismissDisabled(hasChanges && !isClosing)
        .confirmationDialog(CommonCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button(CommonCopy.discardConfirm, role: .destructive) { close() }
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .sensoryFeedback(.error, trigger: saveError) { _, new in new != nil }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: DevMetrics.sheetWidth, minHeight: DevMetrics.sheetHeight)
        #endif
    }

    private var talk: PullRequestConversation { draft.talk }

    /// The logins typed, minus the ones already asked (GitHub ignores the case).
    private var toAdd: [String] {
        let asked = Set(talk.reviewers.map { $0.lowercased() })
        return PullRequestManageLimits.parse(adding).filter { !asked.contains($0.lowercased()) }
    }

    private var toRemove: [String] { talk.reviewers.filter { removed.contains($0) } }

    private var hasChanges: Bool { !toAdd.isEmpty || !toRemove.isEmpty }

    /// What the hub would refuse before it is asked.
    private var problem: String? {
        if toAdd.count > PullRequestManageLimits.perRequest || toRemove.count > PullRequestManageLimits.perRequest {
            return DevCopy.string("dev.manage.reviewers_too_many")
        }
        if let author = talk.author?.lowercased(), toAdd.contains(where: { $0.lowercased() == author }) {
            return DevCopy.string("dev.manage.reviewers_author")
        }
        return nil
    }

    private var canSave: Bool {
        !isSaving && !headMoved && !talk.head.isEmpty && hasChanges && problem == nil
    }

    private func toggle(_ login: String) {
        if removed.contains(login) { removed.remove(login) } else { removed.insert(login) }
        touched()
    }

    /// Other logins are another request: the hub must not take it for the one before.
    private func touched() {
        saveError = nil
        key = PullRequestCommentSheet.newKey()
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        saveError = nil
        let request = PullRequestReviewersRequest(head: talk.head, add: toAdd, remove: toRemove)
        Task {
            defer { isSaving = false }
            do throws(APIError) {
                try await store.setReviewers(pr: prID, request, key: key)
                toasts.show(
                    ToastItem(DevCopy.string("dev.manage.reviewers_saved \(draft.ref)"), symbol: "person.2.fill", symbolColor: .hub.statusOk))
                close()
            } catch {
                failed(error)
            }
        }
    }

    private func failed(_ error: APIError) {
        if DevStore.isHeadMoved(error) {
            headMoved = true
            saveError = DevCopy.string("dev.conversation.head_moved")
            return
        }
        saveError = ManageErrors.message(error)
    }

    private func close() {
        isClosing = true
        Task { @MainActor in dismiss() }
    }
}

/// The words of a refused or failed write in a management sheet: GitHub's reason when it said
/// no, the offline line, the generic one.
enum ManageErrors {
    static func message(_ error: APIError) -> String {
        switch error {
        case .offline, .timedOut, .transport: CommonCopy.unavailableOffline
        case .server, .cancelled, .decoding, .encoding, .notPaired: CommonCopy.sendFailed
        default: ErrorCopy.message(for: DevErrors.errorCase(error, dataFrom: nil))
        }
    }
}

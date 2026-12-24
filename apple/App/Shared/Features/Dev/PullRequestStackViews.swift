import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// "Pile de PR" in a GitHub PR's detail (hub-api.md §7.4, `dev_pr_stacks`): the PRs this one is
/// stacked on and the ones stacked on it, read on GitHub now, and "Ouvrir une PR au-dessus" on an
/// open PR where the server may act. A merged base, a fork or a loop of branches is said.
struct PullRequestStackSection: View {
    let pr: PullRequest

    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var composing: PullRequestStackDraft?

    private var actions: DevActions { DevActions(store: store, toasts: toasts, router: router, openURL: openURL) }

    /// Where the hub reads the stack: a GitHub PR, the hub lists `dev_pr_stacks`.
    static func offers(_ pr: PullRequest) -> Bool {
        HubCapabilities.stackingPullRequests && pr.host == .github
    }

    private var openTalk: PullRequestConversation? {
        guard !pr.status.isFinal, store.state.error?.isConnectivity != true,
              let talk = store.conversation(pr: pr.id).value, talk.actsOnOpenPR
        else { return nil }
        return talk
    }

    var body: some View {
        let stack = store.stack(pr: pr.id).value
        let talk = openTalk
        Group {
            if let stack, stack.isStacked || talk != nil {
                DetailSection(
                    title: DevCopy.string("dev.stack.title"), count: stack.isStacked ? stack.members.count : nil,
                    accessory: { openButton(talk) }
                ) {
                    members(stack)
                    notes(stack)
                }
            }
        }
        .task(id: LoadKey(pr: pr.id, updated: pr.updated)) { await store.loadStack(pr: pr.id) }
        .sheet(item: $composing) { draft in
            PullRequestStackSheet(prID: pr.id, draft: draft)
        }
    }

    private struct LoadKey: Hashable {
        let pr: String
        let updated: Date?
    }

    @ViewBuilder
    private func openButton(_ talk: PullRequestConversation?) -> some View {
        if let talk {
            Button(DevCopy.string("dev.stack.on_top"), systemImage: "square.stack.3d.up") {
                composing = PullRequestStackDraft(ref: pr.ref, base: pr.source, head: talk.head)
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderless)
            .tint(Color.hub.tint)
        }
    }

    @ViewBuilder
    private func members(_ stack: PullRequestStack) -> some View {
        if stack.isStacked {
            ForEach(Array(stack.members.enumerated()), id: \.element.id) { index, member in
                if index > 0 { Divider().padding(.leading, Spacing.cardPadding) }
                row(member)
            }
        }
    }

    @ViewBuilder
    private func row(_ member: StackedPullRequest) -> some View {
        let line = MemberLine(member: member)
        if member.isCurrent {
            line
        } else if let hubID = member.hubID {
            NavigationLink(value: Route.dev(.pullRequest(id: hubID))) { line }
                .buttonStyle(.plain)
        } else {
            Button { actions.open(URL(string: member.url)) } label: { line }
                .buttonStyle(.plain)
                .disabled(URL(string: member.url) == nil)
        }
    }

    @ViewBuilder
    private func notes(_ stack: PullRequestStack) -> some View {
        let flags: [(String, String)] = [
            stack.baseGone ? ("dev.stack.base_gone", "exclamationmark.triangle") : nil,
            stack.forks ? ("dev.stack.forks", "arrow.triangle.branch") : nil,
            stack.cycle ? ("dev.stack.cycle", "arrow.triangle.2.circlepath") : nil,
            stack.truncated ? ("dev.stack.truncated", "scissors") : nil,
        ].compactMap { $0 }
        ForEach(Array(flags.enumerated()), id: \.offset) { _, flag in
            if stack.isStacked { Divider() }
            Label(DevCopy.named(flag.0), systemImage: flag.1)
                .font(.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Spacing.cardPadding)
        }
    }
}

/// One PR of the stack: its number and title, indented by its depth, with its state.
private struct MemberLine: View {
    let member: StackedPullRequest

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: member.isCurrent ? "circle.inset.filled" : "circle")
                .font(.footnote)
                .foregroundStyle(member.isCurrent ? Color.hub.tint : .secondary)
                .frame(width: HubSize.statusGlyph)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: "#\(member.number) \(member.title)")
                    .font(.subheadline.weight(member.isCurrent ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(min(member.depth, 5)) * Spacing.l)
        .padding(.horizontal, Spacing.cardPadding)
        .padding(.vertical, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts: [String] = []
        if member.isCurrent { parts.append(DevCopy.string("dev.stack.here")) }
        if member.draft { parts.append(DevCopy.string("dev.stack.draft")) }
        let state =
            switch member.state {
            case .open, .unknown: DevCopy.string("dev.stack.state.open")
            case .merged: DevCopy.string("dev.stack.state.merged")
            case .closed: DevCopy.string("dev.stack.state.closed")
            }
        parts.append(state)
        return parts.joined(separator: " · ")
    }
}

/// What "Ouvrir une PR au-dessus" opens on: this PR, its branch (the new PR's base) and the head
/// commit shown.
struct PullRequestStackDraft: Identifiable {
    let id = UUID()
    let ref: String
    let base: String
    let head: String
}

/// "Ouvrir une PR au-dessus": a branch of the repository, a title and a description; GitHub opens
/// the PR with this PR's branch as its base, at the head commit shown. A push in between is said
/// inline and nothing is sent; GitHub's own refusal (no commits between, a PR already there) is
/// shown as it says it.
struct PullRequestStackSheet: View {
    let prID: String
    let draft: PullRequestStackDraft

    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var branch = ""
    @State private var title = ""
    @State private var text = ""
    @State private var isDraft = false
    @State private var key = PullRequestCommentSheet.newKey()
    @State private var isSaving = false
    @State private var headMoved = false
    @State private var saveError: String?
    @State private var confirmsDiscard = false
    @State private var isClosing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(DevCopy.string("dev.stack.branch"), text: $branch)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .onChange(of: branch) { _, new in
                            let clean = new.trimmingCharacters(in: .whitespacesAndNewlines)
                            if clean != new { branch = clean }
                            touched()
                        }
                } header: {
                    Text(DevCopy.string("dev.stack.branch"))
                }
                Section {
                    TextField(DevCopy.string("dev.manage.field_title"), text: $title)
                        .onChange(of: title) { _, new in
                            let clean = PullRequestEditSheet.oneLine(new)
                            if clean != new { title = clean }
                            touched()
                        }
                } header: {
                    Text(DevCopy.string("dev.manage.field_title"))
                }
                Section {
                    TextField(DevCopy.string("dev.manage.field_description"), text: $text, axis: .vertical)
                        .lineLimit(4...12)
                        .onChange(of: text) { _, new in
                            if new.unicodeScalars.count > StackOnTopLimits.description {
                                text = PullRequestEditSheet.clip(new, to: StackOnTopLimits.description)
                            }
                            touched()
                        }
                    Toggle(DevCopy.string("dev.stack.as_draft"), isOn: $isDraft)
                        .onChange(of: isDraft) { touched() }
                } header: {
                    Text(DevCopy.string("dev.manage.field_description"))
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        if let saveError {
                            Text(saveError).foregroundStyle(Color.hub.statusAttentionText)
                        }
                        Text(DevCopy.string("dev.stack.footnote \(draft.base) \(String(draft.head.prefix(7)))"))
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(DevCopy.string("dev.stack.sheet_title"))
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
                    Button(DevCopy.string("dev.stack.open"), systemImage: "checkmark") { save() }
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

    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var hasChanges: Bool { !branch.isEmpty || !cleanTitle.isEmpty || !text.isEmpty }

    private var canSave: Bool {
        !isSaving && !headMoved && StackOnTopLimits.isValid(branch: branch) && !cleanTitle.isEmpty
            && cleanTitle.unicodeScalars.count <= StackOnTopLimits.title
    }

    /// Other words are another request: the hub must not take it for the one before.
    private func touched() {
        saveError = nil
        key = PullRequestCommentSheet.newKey()
    }

    private func save() {
        guard canSave else { return }
        isSaving = true
        saveError = nil
        let request = StackOnTopRequest(head: draft.head, branch: branch, title: cleanTitle, description: text, draft: isDraft)
        Task {
            defer { isSaving = false }
            do throws(APIError) {
                let made = try await store.openOnTop(pr: prID, request, key: key)
                toasts.show(
                    ToastItem(DevCopy.string("dev.stack.opened \(made.number)"), symbol: "square.stack.3d.up.fill", symbolColor: .hub.statusOk))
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

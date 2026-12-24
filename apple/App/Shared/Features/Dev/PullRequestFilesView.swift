import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// "Fichiers modifiés" (DESIGN §6.3): a GitHub PR's changed files, each unfolding to its hunks as
/// a monospaced diff with the old and new line numbers (hub-api.md §7.1, `dev_pr_files`). On an
/// open PR, each hunk offers "Expliquer" and "Demander…": the send sheet with the topic `hunk`.
/// With `dev_pr_notes`, lines or ranges take review notes, pinned under them on every device and
/// sent to the PR's session as one message (§7.6).
struct PullRequestFilesView: View {
    let id: String

    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    /// The files the user unfolded; `nil` until the first answer picks the default.
    @State private var unfolded: Set<String>?
    @State private var asking: AskedHunk?
    /// The send sheet to open once the question sheet is gone.
    @State private var pendingAsk: SessionMessageDraftRequest?
    @State private var composing: PullRequestCommentDraft?
    /// The lines picked for a note.
    @State private var selection: DiffNoteSelection?
    @State private var writing: DiffNoteComposer?
    @State private var deleting: PullRequestNote?
    @AppStorage("lineup.dev.notes.hide-resolved") private var hidesResolved = false

    /// `selection`: lines already picked (the snapshots and previews).
    init(id: String, selection: DiffNoteSelection? = nil) {
        self.id = id
        _selection = State(initialValue: selection)
    }

    private var actions: DevActions { DevActions(store: store, toasts: toasts, router: router, openURL: openURL) }

    var body: some View {
        Group {
            if let pr = store.pullRequest(id) {
                content(pr)
            } else {
                DevMissingItem(route: .dev(.pullRequestFiles(id: id))) { [id] in $0.pullRequest(id) != nil }
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func content(_ pr: PullRequest) -> some View {
        let loaded = store.files(pr: pr.id)
        return DetailColumn {
            DetailHeader(title: DevCopy.string("dev.files.title"), titleLanguage: nil, subtitle: pr.ref) {
                HostCapsule(host: pr.host)
                if let files = loaded.value {
                    Chip(DevCopy.string("dev.files.count \(files.changedFiles)"), symbol: "doc.on.doc", tone: .neutral, size: .small)
                    DiffCounts(additions: files.additions, deletions: files.deletions)
                }
            }
            if loaded.value != nil, loaded.error?.isConnectivity == true {
                Label(DevCopy.string("dev.files.offline_cached"), systemImage: "wifi.slash")
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .padding(.horizontal, Spacing.xs)
            }
            switch loaded {
            case .cached(let files, _), .fresh(let files, _), .failed(_, let files?):
                list(files, pr: pr)
            case .failed(let error, nil):
                failure(error, pr: pr)
            case .empty:
                loading
            }
            openButton(pr)
        }
        .navigationTitle(DevCopy.string("dev.files.title"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(DevCopy.string("dev.files.reload"), systemImage: "arrow.clockwise") {
                    Task { await reload(pr) }
                }
            }
            if keepsNotes {
                ToolbarItem(placement: .secondaryAction) {
                    Toggle(DevCopy.string("dev.notes.hide_resolved"), systemImage: "checkmark.circle", isOn: $hidesResolved)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selection, let head = loaded.value?.head {
                DiffNoteSelectionBar(
                    selection: selection, comments: commentsLines(loaded.value!, pr: pr) != nil
                ) {
                    write(selection, head: head)
                } comment: {
                    commentSelection(selection, pr: pr)
                } cancel: {
                    self.selection = nil
                }
            }
        }
        .refreshable { await reload(pr) }
        .task(id: LoadKey(pr: pr.id, updated: pr.updated)) { await store.loadFiles(pr: pr.id) }
        .task(id: LoadKey(pr: pr.id, updated: pr.updated)) {
            if readsConversation(pr) { await store.loadConversation(pr: pr.id) }
        }
        .task(id: LoadKey(pr: pr.id, updated: pr.updated)) {
            if keepsNotes { await store.loadNotes(pr: pr.id) }
        }
        .task(id: LoadKey(pr: pr.id, updated: pr.updated)) {
            if HubCapabilities.markingFilesViewed, pr.host == .github { await store.loadViewed(pr: pr.id) }
        }
        .onChange(of: loaded.value?.head) { _, _ in selection = nil }
        .sheet(item: $writing) { composer in
            DiffNoteComposerSheet(composer: composer) { text in save(composer, text: text, pr: pr) }
        }
        .confirmationDialog(
            deleting.map { DevCopy.string("dev.notes.delete.title \(DiffNotePlace.subject(path: $0.path, side: $0.side, start: $0.startLine, end: $0.endLine))") } ?? "",
            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
            titleVisibility: .visible,
            presenting: deleting
        ) { note in
            Button(DevCopy.string("dev.notes.delete"), role: .destructive) {
                Task { await store.deleteNote(pr: pr.id, note: note) }
            }
            Button(CommonCopy.cancel, role: .cancel) {}
        }
        .onChange(of: loaded.value, initial: true) { _, files in
            guard unfolded == nil, let files else { return }
            unfolded = files.files.count <= Self.unfoldedUpTo ? Set(files.files.filter { !$0.noPatch }.map(\.path)) : []
        }
        .sheet(item: $asking, onDismiss: openPendingAsk) { asked in
            HunkQuestionSheet(subject: asked.subject) { question in
                pendingAsk = .hunk(asked.hunk, pr: pr.id, question: question)
            }
        }
        .sheet(item: $composing) { draft in
            PullRequestCommentSheet(prID: pr.id, draft: draft)
        }
        .menuBarActions(\.itemActions, itemActions(pr))
    }

    private func readsConversation(_ pr: PullRequest) -> Bool {
        HubCapabilities.actingOnPullRequests && pr.host == .github && !pr.status.isFinal
    }

    /// The hub keeps review notes on these files (§7.6).
    private var keepsNotes: Bool { HubCapabilities.keepingPullRequestNotes }

    private func reload(_ pr: PullRequest) async {
        await store.loadFiles(pr: pr.id)
        if keepsNotes { await store.loadNotes(pr: pr.id) }
        if HubCapabilities.markingFilesViewed, pr.host == .github { await store.loadViewed(pr: pr.id) }
    }

    // MARK: Notes

    /// A tap on a line's numbers: picks the line; on the same hunk and side, another line grows
    /// the range to it (on the Mac, with ⇧). Tapping the one line picked again lets it go.
    private func select(_ line: DiffLine, file: PullRequestFile, hunk: DiffHunk) {
        let side = DiffSide(line.kind)
        guard let number = side.number(of: line) else { return }
        if let current = selection, current.path == file.path, current.hunk == hunk.index, current.side == side, extends {
            if current.isSingleLine && current.start == number {
                selection = nil
                return
            }
            let (grown, clamped) = current.extended(to: number)
            selection = grown
            if clamped {
                toasts.show(ToastItem(DevCopy.string("dev.notes.clamped \(PullRequestNoteLimits.lines)"), symbol: "scissors"))
            }
        } else if selection?.isSingleLine == true, selection?.path == file.path, selection?.hunk == hunk.index,
                  selection?.side == side, selection?.start == number {
            selection = nil
        } else {
            selection = DiffNoteSelection(path: file.path, hunk: hunk.index, side: side, line: number)
        }
    }

    /// Whether a tap grows the range: always on iPhone and iPad, with ⇧ on the Mac.
    private var extends: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.shift)
        #else
        true
        #endif
    }

    private func write(_ selection: DiffNoteSelection, head: String) {
        writing = DiffNoteComposer(mode: .new(path: selection.path, side: selection.side, start: selection.start, end: selection.end, head: head))
    }

    /// "Ajouter une note" in a line's menu: that line alone.
    private func noteOnLine(_ line: DiffLine, file: PullRequestFile, hunk: DiffHunk, head: String) {
        let side = DiffSide(line.kind)
        guard let number = side.number(of: line) else { return }
        let picked = DiffNoteSelection(path: file.path, hunk: hunk.index, side: side, line: number)
        selection = picked
        write(picked, head: head)
    }

    private func commentSelection(_ selection: DiffNoteSelection, pr: PullRequest) {
        guard let files = store.files(pr: pr.id).value, let head = commentsLines(files, pr: pr) else { return }
        let target = PullRequestCommentTarget.line(path: selection.path, line: selection.start, side: selection.side)
        composing = PullRequestCommentDraft(
            target: target, head: head, subject: DevCopy.string("dev.conversation.on_line \(selection.path) \(selection.start)"))
        self.selection = nil
    }

    private func save(_ composer: DiffNoteComposer, text: String, pr: PullRequest) {
        switch composer.mode {
        case .new(let path, let side, let start, let end, let head):
            selection = nil
            let note = NewPullRequestNote(path: path, side: side, startLine: start, endLine: end, head: head, text: text)
            Task { await store.addNote(pr: pr.id, note) }
        case .edit(let note):
            Task { await store.editNote(pr: pr.id, note: note, text: text) }
        }
    }

    private func notesOnDiff(_ pr: PullRequest, head: String?) -> DiffNotes? {
        guard keepsNotes else { return nil }
        let notes = store.notes(pr: pr.id).value ?? PullRequestNotes()
        let actions = DiffNoteCardActions(
            resolve: { note, resolved in Task { await store.setResolved(pr: pr.id, note: note, resolved) } },
            edit: { note in writing = DiffNoteComposer(mode: .edit(note)) },
            delete: { note in deleting = note },
            retry: { draft in Task { await store.retry(draft) } },
            discard: { draft in store.discard(draft) },
            reloadFiles: { Task { await reload(pr) } })
        return DiffNotes(
            notes: notes, drafts: store.noteDrafts(pr: pr.id), selection: selection, hidesResolved: hidesResolved,
            select: { line, file, hunk in select(line, file: file, hunk: hunk) },
            noteOnLine: { line, file, hunk in
                guard let head else { return }
                noteOnLine(line, file: file, hunk: hunk, head: head)
            },
            actions: actions)
    }

    /// "Envoyer les notes…": every unresolved note, in the hub's one message, to the PR's session.
    private func canSendNotes(_ pr: PullRequest) -> Bool {
        HubCapabilities.sendingPullRequestNotes && !pr.status.isFinal
    }

    @ViewBuilder
    private func notesHeader(_ notesOnDiff: DiffNotes?, files: PullRequestFiles, pr: PullRequest) -> some View {
        if let notesOnDiff {
            let all = notesOnDiff.notes
            if !all.notes.isEmpty {
                DiffNotesSummary(notes: all, canSend: canSendNotes(pr)) {
                    router.open(.dev(.sendToSession(.notes(pr: pr.id))))
                }
            }
            let off = notesOnDiff.offDiff(files)
            if !off.isEmpty {
                DetailSection(DevCopy.string("dev.notes.off_diff")) {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        ForEach(off) { item in
                            DiffNoteCard(item: item, showsCode: true, saving: isSaving(item), actions: notesOnDiff.actions)
                        }
                    }
                    .padding(Spacing.cardPadding)
                }
            }
            if case .failed(let error, nil) = store.notes(pr: pr.id), !error.isConnectivity {
                HStack(spacing: Spacing.m) {
                    Label(DevCopy.string("dev.notes.unavailable"), systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                    Button(CommonCopy.retry, systemImage: "arrow.clockwise") { Task { await store.loadNotes(pr: pr.id) } }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                }
                .padding(.horizontal, Spacing.xs)
            }
        }
    }

    private func isSaving(_ item: DiffNoteItem) -> Bool {
        if case .note(let note) = item { return store.savingNotes.contains(note.id) }
        return false
    }

    /// "Commenter cette ligne": the server may act on this open PR (§7.4), at the files' head.
    private func commentsLines(_ files: PullRequestFiles, pr: PullRequest) -> String? {
        guard readsConversation(pr), store.state.error?.isConnectivity != true,
              store.conversation(pr: pr.id).value?.actsOnOpenPR == true, let head = files.head
        else { return nil }
        return head
    }

    /// The "Vu" box of a file, once GitHub's viewed state is read; it writes only where the server
    /// may act on this open PR, at the files' head.
    private func viewedToggle(_ file: PullRequestFile, files: PullRequestFiles, pr: PullRequest) -> ViewedToggle? {
        guard HubCapabilities.markingFilesViewed, pr.host == .github, let state = store.viewed(pr: pr.id).value else { return nil }
        let head = commentsLines(files, pr: pr)
        let isViewed = state.contains(file.path)
        return ViewedToggle(
            isViewed: isViewed, isEnabled: head != nil && !store.isSavingViewed(pr: pr.id, path: file.path)
        ) {
            guard let head else { return }
            Task {
                await actions.onConversation(nil, symbol: "checkmark.square") {
                    () async throws(APIError) in try await store.setViewed(pr: pr.id, head: head, path: file.path, viewed: !isViewed)
                }
            }
        }
    }

    /// A short PR opens with its files unfolded.
    private static let unfoldedUpTo = 3

    /// The files are read again when the PR moved.
    private struct LoadKey: Hashable {
        let pr: String
        let updated: Date?
    }

    // MARK: The files

    @ViewBuilder
    private func list(_ files: PullRequestFiles, pr: PullRequest) -> some View {
        let asks = HubCapabilities.askingAboutHunks && !pr.status.isFinal ? files.head : nil
        let comments = commentsLines(files, pr: pr)
        let notes = files.head == nil ? nil : notesOnDiff(pr, head: files.head)
        notesHeader(notes, files: files, pr: pr)
        if files.files.isEmpty {
            Text(DevCopy.string("dev.files.empty"))
                .font(.subheadline)
                .foregroundStyle(Color.hub.rowSecondary)
                .padding(.horizontal, Spacing.xs)
        } else {
            VStack(alignment: .leading, spacing: Spacing.m) {
                ForEach(files.files) { file in
                    FileCard(
                        file: file, isUnfolded: unfolded?.contains(file.path) == true,
                        asks: asks != nil, comments: comments != nil, notes: notes,
                        savingNotes: store.savingNotes, viewed: viewedToggle(file, files: files, pr: pr)
                    ) {
                        withAnimation(HubMotion.spring) { toggle(file.path) }
                    } explain: { hunk in
                        guard let head = asks else { return }
                        router.open(.dev(.sendToSession(.hunk(Self.hunk(hunk, of: file, head: head), pr: pr.id))))
                    } ask: { hunk in
                        guard let head = asks else { return }
                        asking = AskedHunk(hunk: Self.hunk(hunk, of: file, head: head), subject: Self.subject(hunk, of: file))
                    } comment: { line in
                        guard let head = comments, let target = PullRequestCommentTarget.line(line, path: file.path),
                              case .line(_, let number, _) = target
                        else { return }
                        composing = PullRequestCommentDraft(
                            target: target, head: head, subject: DevCopy.string("dev.conversation.on_line \(file.path) \(number)"))
                    }
                }
            }
            if notes != nil {
                Label(Self.notesFootnote, systemImage: "note.text")
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.xs)
            } else if comments != nil {
                Label(Self.lineFootnote, systemImage: "text.bubble")
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.xs)
            }
        }
        if files.truncated {
            Label(DevCopy.string("dev.files.list_truncated \(files.files.count) \(files.changedFiles)"), systemImage: "scissors")
                .font(.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.xs)
        }
    }

    private static var lineFootnote: String {
        #if os(macOS)
        DevCopy.string("dev.conversation.line_footnote.mac")
        #else
        DevCopy.string("dev.conversation.line_footnote")
        #endif
    }

    private static var notesFootnote: String {
        #if os(macOS)
        DevCopy.string("dev.notes.footnote.mac")
        #else
        DevCopy.string("dev.notes.footnote")
        #endif
    }

    private func openPendingAsk() {
        guard let request = pendingAsk else { return }
        pendingAsk = nil
        router.open(.dev(.sendToSession(request)))
    }

    private func toggle(_ path: String) {
        var paths = unfolded ?? []
        if paths.contains(path) { paths.remove(path) } else { paths.insert(path) }
        unfolded = paths
    }

    static func hunk(_ hunk: DiffHunk, of file: PullRequestFile, head: String) -> SessionMessageDraftRequest.Hunk {
        SessionMessageDraftRequest.Hunk(path: file.path, index: hunk.index, head: head)
    }

    static func subject(_ hunk: DiffHunk, of file: PullRequestFile) -> String {
        let request = SessionMessageDraftRequest(
            about: .init(kind: .pr, id: ""), topic: .hunk, hunk: .init(path: file.path, index: hunk.index, head: ""))
        return SendToSessionSheet.topicLine(request, hunk: hunk)
    }

    private var loading: some View {
        DetailSection(DevCopy.string("dev.files.title")) {
            VStack(spacing: 0) {
                ForEach(0..<5, id: \.self) { SkeletonRow(seed: $0, density: .compact) }
            }
            .padding(.horizontal, Spacing.cardPadding)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(DevCopy.string("dev.files.loading"))
        }
    }

    @ViewBuilder
    private func failure(_ error: APIError, pr: PullRequest) -> some View {
        if case .server(_, "not_github"?, _) = error {
            Label(DevCopy.string("dev.files.not_github"), systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.xs)
        } else {
            DetailSection(DevCopy.string("dev.files.title")) {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Label {
                        Text(
                            error.isConnectivity
                                ? DevCopy.string("dev.files.offline")
                                : ErrorCopy.message(for: DevErrors.errorCase(error, dataFrom: nil))
                        )
                        .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: error.isConnectivity ? "wifi.slash" : "exclamationmark.triangle")
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.hub.rowSecondary)
                    Button(CommonCopy.retry, systemImage: "arrow.clockwise") {
                        Task { await store.loadFiles(pr: pr.id) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.hub.tint)
                }
                .padding(Spacing.cardPadding)
            }
        }
    }

    // MARK: GitHub

    private func filesURL(_ pr: PullRequest) -> URL? {
        guard let url = URL(string: pr.url), url.scheme?.lowercased() == "https" else { return nil }
        return url.appending(path: "files")
    }

    @ViewBuilder
    private func openButton(_ pr: PullRequest) -> some View {
        if let url = filesURL(pr) {
            Button(DevCopy.string("dev.action.open_github"), systemImage: "arrow.up.forward.square") { actions.open(url) }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(Color.hub.tint)
        }
    }

    private func itemActions(_ pr: PullRequest) -> ItemActions {
        let actions = actions
        var result = ItemActions()
        guard let url = filesURL(pr) else { return result }
        result.openInBrowser = { actions.open(url) }
        result.copyLink = { actions.copy(url.absoluteString, toast: DevCopy.string("dev.toast.link_copied")) }
        return result
    }
}

/// A hunk the user is about to ask about, with the words that name it.
private struct AskedHunk: Identifiable {
    let hunk: SessionMessageDraftRequest.Hunk
    let subject: String

    var id: String { "\(hunk.path)#\(hunk.index)" }
}

// MARK: - A file

/// A file's "Vu" box (`dev_pr_viewed`): GitHub's state for the hub's user, and what a tap does.
struct ViewedToggle {
    let isViewed: Bool
    /// Off while the server may not act, offline, or a write for this file is on the way.
    let isEnabled: Bool
    let action: () -> Void
}

/// One changed file: its status, path and counts, unfolding to its hunks, or to its two sides
/// for an image a session changed (§8.12). A session's Modifications screen draws its files
/// with it too.
struct FileCard: View {
    let file: PullRequestFile
    let isUnfolded: Bool
    /// "Expliquer" and "Demander…" under each hunk.
    let asks: Bool
    /// "Commenter cette ligne" on each line.
    let comments: Bool
    /// Review notes: lines to pick, notes pinned under them.
    let notes: DiffNotes?
    let savingNotes: Set<String>
    /// "Vu", synced with GitHub (`dev_pr_viewed`); nil where the hub offers none.
    var viewed: ViewedToggle?
    let toggle: () -> Void
    let explain: (DiffHunk) -> Void
    let ask: (DiffHunk) -> Void
    let comment: (DiffLine) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let viewed {
                HStack(spacing: 0) {
                    header
                    viewedButton(viewed)
                }
            } else {
                header
            }
            if isUnfolded {
                Divider()
                if let image = file.image {
                    DiffImageSides(image: image)
                        .padding(Spacing.cardPadding)
                } else if file.noPatch {
                    note(DevCopy.string("dev.files.no_patch"), symbol: "doc.badge.ellipsis")
                } else if file.hunks.isEmpty {
                    note(DevCopy.string("dev.files.no_lines"), symbol: "equal")
                } else {
                    ForEach(Array(file.hunks.enumerated()), id: \.element.id) { offset, hunk in
                        if offset > 0 { Divider() }
                        HunkView(
                            hunk: hunk, file: file, asks: asks, comment: comments ? comment : nil, notes: notes,
                            savingNotes: savingNotes
                        ) {
                            explain(hunk)
                        } ask: {
                            ask(hunk)
                        }
                    }
                }
                if file.truncated {
                    Divider()
                    note(DevCopy.string("dev.files.file_truncated"), symbol: "scissors")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }

    private var header: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Image(systemName: Self.symbol(file.status))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Self.color(file.status))
                    .frame(width: HubSize.statusGlyph)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: file.path)
                        .font(.hub.ref(.subheadline, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.leading)
                    if let previous = file.previousPath, previous != file.path {
                        Text(DevCopy.string("dev.files.renamed_from \(previous)"))
                            .font(.hub.ref(.footnote))
                            .foregroundStyle(Color.hub.rowSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(Self.status(file.status))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                Spacer(minLength: Spacing.s)
                if file.image == nil {
                    DiffCounts(additions: file.additions, deletions: file.deletions)
                }
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.hub.rowSecondary)
                    .rotationEffect(.degrees(isUnfolded ? 90 : 0))
            }
            .padding(.horizontal, Spacing.cardPadding)
            .padding(.vertical, Spacing.m)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(isUnfolded ? DevCopy.string("dev.files.unfolded") : DevCopy.string("dev.files.folded"))
        .accessibilityAddTraits(.isButton)
    }

    /// The file's "Vu" box: GitHub's own state, ticked on every device.
    private func viewedButton(_ viewed: ViewedToggle) -> some View {
        Button(action: viewed.action) {
            Image(systemName: viewed.isViewed ? "checkmark.square.fill" : "square")
                .font(.title3)
                .foregroundStyle(viewed.isViewed ? Color.hub.tint : .secondary)
                .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!viewed.isEnabled)
        .padding(.trailing, Spacing.s)
        .accessibilityLabel(DevCopy.string("dev.viewed.label \(file.path)"))
        .accessibilityValue(viewed.isViewed ? DevCopy.string("dev.viewed.on") : DevCopy.string("dev.viewed.off"))
        .accessibilityAddTraits(.isToggle)
    }

    private var accessibilityText: String {
        var parts = [file.path, Self.status(file.status)]
        if let previous = file.previousPath, previous != file.path { parts.append(DevCopy.string("dev.files.renamed_from \(previous)")) }
        parts.append(DevCopy.string("dev.files.counts.label \(file.additions) \(file.deletions)"))
        return parts.joined(separator: ", ")
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.footnote)
            .foregroundStyle(Color.hub.rowSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(Spacing.cardPadding)
    }

    static func status(_ status: FileChangeStatus) -> String {
        switch status {
        case .added: DevCopy.string("dev.files.status.added")
        case .removed: DevCopy.string("dev.files.status.removed")
        case .modified: DevCopy.string("dev.files.status.modified")
        case .renamed: DevCopy.string("dev.files.status.renamed")
        case .copied: DevCopy.string("dev.files.status.copied")
        case .unchanged: DevCopy.string("dev.files.status.unchanged")
        case .changed, .unknown: DevCopy.string("dev.files.status.changed")
        }
    }

    static func symbol(_ status: FileChangeStatus) -> String {
        switch status {
        case .added: "plus.square"
        case .removed: "minus.square"
        case .renamed: "arrow.right.square"
        case .copied: "plus.square.on.square"
        case .unchanged: "equal.square"
        case .modified, .changed, .unknown: "pencil.line"
        }
    }

    static func color(_ status: FileChangeStatus) -> Color {
        switch status {
        case .added: .hub.statusOk
        case .removed: .hub.statusAttention
        default: .secondary
        }
    }
}

/// "+3 −2", in the diff's colours.
struct DiffCounts: View {
    let additions: Int
    let deletions: Int

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Text(verbatim: "+\(additions)").foregroundStyle(Color.hub.statusOkText)
            Text(verbatim: "−\(deletions)").foregroundStyle(Color.hub.statusAttentionText)
        }
        .font(.footnote.weight(.medium).monospacedDigit())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(DevCopy.string("dev.files.counts.label \(additions) \(deletions)"))
    }
}

// MARK: - A hunk

/// A hunk: its header, its lines, and what the session can do with it.
private struct HunkView: View {
    let hunk: DiffHunk
    let file: PullRequestFile
    let asks: Bool
    let comment: ((DiffLine) -> Void)?
    let notes: DiffNotes?
    let savingNotes: Set<String>
    let explain: () -> Void
    let ask: () -> Void

    var body: some View {
        let lines = hunk.numberedLines
        let digits = String(lines.compactMap { max($0.old ?? 0, $0.new ?? 0) }.max() ?? 0).count
        let cards = notes?.cards(file, hunk) ?? [:]
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(verbatim: header)
                .font(.hub.ref(.caption))
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityLabel(accessibilityHeader)
            // The lines, cut under each line a note is pinned to, its cards in between.
            ForEach(Self.segments(lines, cutAfter: Set(cards.keys)), id: \.first?.id) { segment in
                DiffLines(lines: segment, digits: digits, file: file, hunk: hunk, comment: comment, notes: notes)
                if let last = segment.last, let pinned = cards[last.id], let notes {
                    ForEach(pinned) { item in
                        DiffNoteCard(item: item, saving: Self.isSaving(item, savingNotes), actions: notes.actions)
                    }
                }
            }
            if asks {
                HStack(spacing: Spacing.s) {
                    Button(DevCopy.string("dev.files.explain"), systemImage: "text.magnifyingglass", action: explain)
                    Button(DevCopy.string("dev.files.ask"), systemImage: "questionmark.bubble", action: ask)
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(Color.hub.tint)
            }
        }
        .padding(Spacing.cardPadding)
    }

    private var header: String {
        let range = "@@ -\(hunk.oldStart),\(hunk.oldLines) +\(hunk.newStart),\(hunk.newLines) @@"
        return hunk.section.map { "\(range) \($0)" } ?? range
    }

    private var accessibilityHeader: String {
        guard let range = hunk.lineRange else { return hunk.section ?? header }
        let lines = DevCopy.string("dev.files.hunk.label \(range.lowerBound) \(range.upperBound)")
        return hunk.section.map { "\(lines), \($0)" } ?? lines
    }

    /// The lines in runs, each ending on a line a card is pinned under.
    static func segments(_ lines: [DiffLine], cutAfter: Set<Int>) -> [[DiffLine]] {
        var result: [[DiffLine]] = []
        var current: [DiffLine] = []
        for line in lines {
            current.append(line)
            if cutAfter.contains(line.id) {
                result.append(current)
                current = []
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    static func isSaving(_ item: DiffNoteItem, _ saving: Set<String>) -> Bool {
        if case .note(let note) = item { return saving.contains(note.id) }
        return false
    }
}

/// A hunk's lines: old and new numbers, the mark, the text; added and removed lines tinted.
/// Someone else's code, monospaced and selectable, scrolled sideways rather than wrapped. A
/// race's diff (RaceCompareScreen) shows its hunks with it too, read-only.
struct DiffLines: View {
    let lines: [DiffLine]
    let digits: Int
    let file: PullRequestFile
    let hunk: DiffHunk
    /// "Commenter cette ligne", where the server may act on the PR.
    let comment: ((DiffLine) -> Void)?
    let notes: DiffNotes?
    @State private var visibleWidth = MeasuredWidth()

    init(
        lines: [DiffLine], digits: Int, file: PullRequestFile, hunk: DiffHunk, comment: ((DiffLine) -> Void)? = nil,
        notes: DiffNotes? = nil
    ) {
        self.lines = lines
        self.digits = digits
        self.file = file
        self.hunk = hunk
        self.comment = comment
        self.notes = notes
    }

    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    let usable = line.kind != .note
                    DiffLineRow(
                        line: line, digits: digits, path: file.path,
                        comment: usable ? comment.map { action in { action(line) } } : nil,
                        select: usable ? notes.map { notes in { notes.select(line, file, hunk) } } : nil,
                        noteHere: usable ? notes.map { notes in { notes.noteOnLine(line, file, hunk) } } : nil,
                        isSelected: notes?.selection?.contains(line, in: file.path, hunk: hunk.index) == true)
                        .frame(minWidth: visibleWidth.value, maxWidth: .infinity, alignment: .leading)
                }
            }
            // Every row as wide as the widest, so a tint runs the whole line.
            .fixedSize(horizontal: true, vertical: false)
            .padding(.vertical, Spacing.xs)
        }
        .scrollIndicators(.visible)
        .measuresWidth($visibleWidth)
        .background(.fill.quaternary, in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
        .clipShape(.rect(cornerRadius: Radius.thumbnail, style: .continuous))
    }
}

private struct DiffLineRow: View {
    let line: DiffLine
    let digits: Int
    let path: String
    let comment: (() -> Void)?
    /// Review notes: a tap on the numbers picks the line, the menu writes a note on it.
    let select: (() -> Void)?
    let noteHere: (() -> Void)?
    let isSelected: Bool

    var body: some View {
        if comment != nil || noteHere != nil {
            row
                .contextMenu {
                    if let noteHere {
                        Button(DevCopy.string("dev.notes.add"), systemImage: "note.text.badge.plus", action: noteHere)
                    }
                    if let comment {
                        Button(DevCopy.string("dev.conversation.comment_line"), systemImage: "text.bubble", action: comment)
                    }
                }
                .accessibilityActions {
                    if let noteHere {
                        Button(DevCopy.string("dev.notes.add"), action: noteHere)
                    }
                    if let select {
                        Button(DevCopy.string("dev.notes.select"), action: select)
                    }
                    if let comment {
                        Button(DevCopy.string("dev.conversation.comment_line"), action: comment)
                    }
                }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            numbers
            Text(verbatim: mark)
                .foregroundStyle(markColor)
            Text(verbatim: line.text.isEmpty ? " " : line.text)
                .foregroundStyle(line.kind == .note ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .italic(line.kind == .note)
                .textSelection(.enabled)
        }
        .font(.hub.ref(.caption))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, 1)
        .background(tint)
        .overlay(alignment: .leading) {
            if isSelected {
                Rectangle().fill(Color.hub.tint).frame(width: DevMetrics.quoteBarWidth)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityValue(line.text)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The old and new numbers; a tap on them picks the line for a note, or comments it, where
    /// it can be.
    @ViewBuilder private var numbers: some View {
        let text = Text(verbatim: number(line.old) + " " + number(line.new))
        if let select {
            Button(action: select) {
                text.foregroundStyle(Color.hub.tint)
            }
            .buttonStyle(.plain)
            .help(DevCopy.string("dev.notes.select"))
        } else if let comment {
            Button(action: comment) {
                text.foregroundStyle(Color.hub.tint)
            }
            .buttonStyle(.plain)
            .help(DevCopy.string("dev.conversation.comment_line.label \(path) \(line.new ?? line.old ?? 0)"))
        } else {
            text.foregroundStyle(Color.hub.rowSecondary)
        }
    }

    /// Right-aligned in a monospaced font, so the columns line up.
    private func number(_ value: Int?) -> String {
        let text = value.map(String.init) ?? ""
        return String(repeating: " ", count: max(0, digits - text.count)) + text
    }

    private var mark: String {
        switch line.kind {
        case .added: "+"
        case .removed: "-"
        case .context, .note: " "
        }
    }

    private var markColor: Color {
        switch line.kind {
        case .added: .hub.statusOkText
        case .removed: .hub.statusAttentionText
        case .context, .note: .secondary
        }
    }

    private var tint: Color {
        if isSelected { return Color.hub.tint.opacity(DevMetrics.selectedLineOpacity) }
        return switch line.kind {
        case .added: Color.hub.statusOk.opacity(DevMetrics.diffLineOpacity)
        case .removed: Color.hub.statusAttention.opacity(DevMetrics.diffLineOpacity)
        case .context, .note: .clear
        }
    }

    private var accessibilityText: String {
        switch line.kind {
        case .added: DevCopy.string("dev.files.line.added \(line.new ?? 0)")
        case .removed: DevCopy.string("dev.files.line.removed \(line.old ?? 0)")
        case .context: DevCopy.string("dev.files.line.context \(line.new ?? line.old ?? 0)")
        case .note: ""
        }
    }
}

// MARK: - The question

/// "Demander…": the user's own question about a hunk, before the send sheet shows the hub's
/// message built from it. Nothing is sent from here.
private struct HunkQuestionSheet: View {
    let subject: String
    let onContinue: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(subject, systemImage: "text.magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                Section {
                    TextField(DevCopy.string("dev.files.question.placeholder"), text: binding, axis: .vertical)
                        .lineLimit(3...12)
                        .focused($isFocused)
                } footer: {
                    Text(DevCopy.string("dev.session.plan_mode"))
                }
            }
            .formStyle(.grouped)
            .navigationTitle(DevCopy.string("dev.files.ask.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel, systemImage: "xmark") { dismiss() }
                        .devSheetButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(DevCopy.string("dev.files.ask.continue"), systemImage: "arrow.forward") {
                        onContinue(question)
                        dismiss()
                    }
                    .devProminent()
                    .devSheetButton()
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { isFocused = true }
        #if os(macOS)
        .frame(minWidth: DevMetrics.sheetWidth, minHeight: DevMetrics.sheetHeight)
        #endif
    }

    private var binding: Binding<String> {
        Binding { question } set: { question = SessionMessageLimits.clipQuestion($0) }
    }
}

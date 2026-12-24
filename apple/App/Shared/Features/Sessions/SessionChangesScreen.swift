import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// "Modifications" (DESIGN §6.7): what a session changed in its folder on its computer, read by
/// its runner (hub-api.md §8.12, `sessions_changes`). The branch, what the changes count from,
/// the commit and when it was read, Actualiser; then "Non commité" and "Commité", each file drawn
/// as a PR's files are, an image with its two sides. Lines take review notes, pinned under them
/// and sent to the session as one message on the user's tap.
struct SessionChangesScreen: View {
    let sessionID: String
    /// The file to open on, from a turn's card in the transcript.
    let focus: String?

    @Environment(SessionChangesStore.self) private var store
    @Environment(SessionsStore.self) private var sessions
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(ToastCenter.self) private var toasts
    /// The files the user unfolded, by `list:path`; `nil` until the first answer picks the default.
    @State private var unfolded: Set<String>?
    @State private var selection: DiffNoteSelection?
    @State private var selectionList: ChangeListKind?
    @State private var writing: DiffNoteComposer?
    @State private var writingList: ChangeListKind = .uncommitted
    @State private var deleting: PullRequestNote?
    @State private var showsSend = false
    @State private var focused = false
    @AppStorage("lineup.dev.notes.hide-resolved") private var hidesResolved = false

    /// `selection`: lines already picked in `list` (the snapshots).
    init(sessionID: String, focus: String? = nil, selection: DiffNoteSelection? = nil, in list: ChangeListKind? = nil) {
        self.sessionID = sessionID
        self.focus = focus
        _selection = State(initialValue: selection)
        _selectionList = State(initialValue: selection == nil ? nil : list)
    }

    private var loaded: Loadable<SessionChangesAnswer> { store.answer(sessionID) }
    private var session: SessionSummary? { sessions.summary(sessionID) }

    var body: some View {
        ScrollViewReader { proxy in
            DetailColumn {
                DetailHeader(
                    title: SessionsCopy.string("sessions.changes.title"), titleLanguage: nil,
                    subtitle: session.map(SessionsCopy.title(of:)), subtitleMonospaced: false
                ) {
                    if let changes = loaded.value?.changes {
                        Chip(DevCopy.string("dev.files.count \(changes.committed.changedFiles + changes.uncommitted.changedFiles)"),
                             symbol: "doc.on.doc", tone: .neutral, size: .small)
                        DiffCounts(
                            additions: changes.committed.additions + changes.uncommitted.additions,
                            deletions: changes.committed.deletions + changes.uncommitted.deletions)
                    }
                }
                content
            }
            .onChange(of: loaded.value?.changes?.id, initial: true) { _, _ in
                scrollToFocus(proxy)
            }
        }
        .navigationTitle(SessionsCopy.string("sessions.changes.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(SessionsCopy.string("sessions.changes.refresh"), systemImage: "arrow.clockwise") {
                    Task { await store.refresh(session: sessionID) }
                }
                .disabled(store.isRefreshing(sessionID) || !canRefresh)
                .keyboardShortcut("r", modifiers: .command)
            }
            ToolbarItem(placement: .secondaryAction) {
                Toggle(DevCopy.string("dev.notes.hide_resolved"), systemImage: "checkmark.circle", isOn: $hidesResolved)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selection, let list = selectionList, let changes = loaded.value?.changes {
                DiffNoteSelectionBar(selection: selection, comments: false) {
                    write(selection, list: list, changes: changes.id)
                } comment: {
                } cancel: {
                    self.selection = nil
                }
            }
        }
        .refreshable { await store.refresh(session: sessionID) }
        .task(id: sessionID) { await store.open(session: sessionID) }
        .onChange(of: loaded.value?.changes?.id) { _, _ in selection = nil }
        .onChange(of: loaded.value?.changes, initial: true) { _, changes in
            guard unfolded == nil, let changes else { return }
            unfolded = Self.defaultUnfolded(changes, focus: focus)
        }
        .sheet(item: $writing) { composer in
            DiffNoteComposerSheet(composer: composer) { text in save(composer, text: text) }
        }
        .sheet(isPresented: $showsSend) {
            NavigationStack { SessionChangesSendSheet(sessionID: sessionID) }
        }
        .confirmationDialog(
            deleting.map {
                DevCopy.string("dev.notes.delete.title \(DiffNotePlace.subject(path: $0.path, side: $0.side, start: $0.startLine, end: $0.endLine))")
            } ?? "",
            isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
            titleVisibility: .visible,
            presenting: deleting
        ) { note in
            Button(DevCopy.string("dev.notes.delete"), role: .destructive) {
                Task { await store.deleteNote(session: sessionID, note: note) }
            }
            Button(CommonCopy.cancel, role: .cancel) {}
        }
    }

    // MARK: States

    @ViewBuilder
    private var content: some View {
        switch loaded {
        case .empty:
            loading
        case .failed(let error, nil):
            failure(error)
        case .cached(let answer, _), .fresh(let answer, _), .failed(_, let answer?):
            status(answer)
            if let changes = answer.changes {
                if changes.isEmpty {
                    EmptyState(
                        SessionsCopy.string("sessions.changes.empty.clean"),
                        detail: SessionsCopy.string("sessions.changes.empty.clean.detail"), symbol: "checkmark.circle")
                } else {
                    lists(changes, answer: answer)
                }
            } else if answer.runner == .ready {
                EmptyState(
                    SessionsCopy.string("sessions.changes.empty.none"), detail: SessionsCopy.string("sessions.changes.empty.none.detail"),
                    symbol: "doc.text.magnifyingglass", actionTitle: SessionsCopy.string("sessions.changes.refresh"),
                    actionSymbol: "arrow.clockwise"
                ) { Task { await store.refresh(session: sessionID) } }
            }
        }
    }

    private var canRefresh: Bool {
        guard let runner = loaded.value?.runner else { return true }
        return runner != .needsUpdate
    }

    private var loading: some View {
        DetailSection(SessionsCopy.string("sessions.changes.title")) {
            VStack(spacing: 0) {
                ForEach(0..<5, id: \.self) { SkeletonRow(seed: $0, density: .compact) }
            }
            .padding(.horizontal, Spacing.cardPadding)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SessionsCopy.string("sessions.changes.loading"))
        }
    }

    @ViewBuilder
    private func failure(_ error: APIError) -> some View {
        if error == .notFound {
            EmptyState(SessionsCopy.string("sessions.changes.unavailable"), symbol: "info.circle")
        } else {
            let errorCase = SessionsCopy.errorCase(error)
            EmptyState(
                ErrorCopy.message(for: errorCase), symbol: ErrorCopy.symbol(for: errorCase),
                actionTitle: CommonCopy.retry, actionSymbol: "arrow.clockwise"
            ) { Task { await store.open(session: sessionID) } }
        }
    }

    /// The header card: the branch, what the changes count from, the commit and when it was
    /// read, the refresh's progress, and what the computer said, in words.
    private func status(_ answer: SessionChangesAnswer) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if let changes = answer.changes {
                if let branch = changes.branch ?? session?.branch {
                    Label {
                        Text(verbatim: branch).font(.hub.ref(.subheadline)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    } icon: {
                        Image(systemName: "arrow.triangle.branch")
                    }
                }
                Label(Self.baseLine(changes), systemImage: "flag")
                    .font(.subheadline)
                Label(Self.headLine(changes), systemImage: "number")
                    .font(.hub.ref(.footnote))
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            if store.isRefreshing(sessionID) {
                RefreshStageLabel()
            }
            if loaded.error?.isConnectivity == true {
                Label(DevCopy.string("dev.files.offline_cached"), systemImage: "wifi.slash")
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(Self.notices(answer, failure: store.refreshFailure(sessionID)), id: \.self) { notice in
                Label(notice.text, systemImage: notice.symbol)
                    .font(.footnote)
                    .foregroundStyle(notice.isProblem ? Color.hub.statusAttentionText : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }

    static func baseLine(_ changes: SessionChanges) -> String {
        if changes.countsFromStart { return SessionsCopy.string("sessions.changes.base.start") }
        if let ref = changes.baseRef { return SessionsCopy.string("sessions.changes.base.ref \(ref)") }
        return SessionsCopy.string("sessions.changes.base.none")
    }

    static func headLine(_ changes: SessionChanges) -> String {
        guard let reported = changes.reportedAt else { return SessionsCopy.string("sessions.changes.head_only \(changes.shortHead)") }
        let age = reported.formatted(.relative(presentation: .named).locale(.hub))
        return SessionsCopy.string("sessions.changes.head \(changes.shortHead) \(age)")
    }

    struct Notice: Hashable {
        let text: String
        let symbol: String
        let isProblem: Bool
    }

    /// What is true about the runner and the last refresh, each said once.
    static func notices(_ answer: SessionChangesAnswer, failure: APIError?) -> [Notice] {
        var result: [Notice] = []
        switch answer.runner {
        case .needsUpdate:
            result.append(Notice(text: SessionsCopy.string("sessions.changes.runner.needs_update"), symbol: "arrow.down.circle", isProblem: true))
        case .offline, .none:
            let key: String.LocalizationValue = answer.changes == nil ? "sessions.changes.runner.offline_empty" : "sessions.changes.runner.offline"
            result.append(Notice(text: SessionsCopy.string(key), symbol: "desktopcomputer.trianglebadge.exclamationmark", isProblem: true))
        case .ready, .unknown:
            break
        }
        // A runner that cannot read already says why nothing new comes: the request adds nothing.
        let runnerSaid = !result.isEmpty
        if let failure {
            if !(runnerSaid && SessionChangesStore.runnerCode(failure) != nil) {
                result.append(Notice(text: refreshFailure(failure), symbol: "exclamationmark.triangle", isProblem: true))
            }
        } else if !runnerSaid, let request = answer.request {
            switch request.state {
            case .failed:
                let text = request.detail.map { SessionsCopy.string("sessions.changes.request.failed \($0)") }
                    ?? SessionsCopy.string("sessions.changes.request.failed_plain")
                result.append(Notice(text: text, symbol: "exclamationmark.triangle", isProblem: true))
            case .expired:
                result.append(Notice(text: SessionsCopy.string("sessions.changes.request.expired"), symbol: "clock.badge.exclamationmark", isProblem: true))
            case .queued, .sent:
                result.append(Notice(text: SessionsCopy.string("sessions.changes.request.pending"), symbol: "hourglass", isProblem: false))
            case .done, .unknown:
                break
            }
        }
        return result
    }

    static func refreshFailure(_ error: APIError) -> String {
        switch SessionChangesStore.runnerCode(error) {
        case "runner_too_old": SessionsCopy.string("sessions.changes.runner.needs_update")
        case "runner_offline": SessionsCopy.string("sessions.changes.refusal.runner_offline")
        default: ErrorCopy.message(for: SessionsCopy.errorCase(error))
        }
    }

    // MARK: The lists

    @ViewBuilder
    private func lists(_ changes: SessionChanges, answer: SessionChangesAnswer) -> some View {
        let notes = ChangeListKind.allCases.map { notesOnDiff(answer, list: $0, changes: changes) }
        if !answer.notes.isEmpty {
            DiffNotesSummary(notes: answer.allNotes, canSend: canSendNotes) { showsSend = true }
        }
        offDiff(changes, notes: notes)
        ForEach(Array(ChangeListKind.allCases.enumerated()), id: \.element) { offset, list in
            listSection(changes.list(list), kind: list, notes: notes[offset])
        }
        Label(Self.notesFootnote, systemImage: "note.text")
            .font(.footnote)
            .foregroundStyle(Color.hub.rowSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Spacing.xs)
    }

    /// "Envoyer les notes…": the session can take a message from this app.
    private var canSendNotes: Bool {
        capabilities.servesEverything || capabilities.offers(HubFeature.sessionsRemote)
    }

    @ViewBuilder
    private func listSection(_ list: ChangeList, kind: ChangeListKind, notes: DiffNotes) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(Self.title(kind))
                    .hubSectionHeaderStyle()
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Spacing.s)
                if !list.isEmpty {
                    Text(DevCopy.string("dev.files.count \(list.changedFiles)"))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                    DiffCounts(additions: list.additions, deletions: list.deletions)
                }
            }
            .padding(.horizontal, Spacing.xs)
            if list.files.isEmpty {
                Text(Self.emptyLine(kind))
                    .font(.subheadline)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .padding(.horizontal, Spacing.xs)
            } else {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    ForEach(list.files) { file in
                        let key = Self.key(kind, file.path)
                        FileCard(
                            file: file, isUnfolded: unfolded?.contains(key) == true, asks: false, comments: false,
                            notes: file.image == nil ? notes : nil, savingNotes: store.savingNotes
                        ) {
                            withAnimation(HubMotion.spring) { toggle(key) }
                        } explain: { _ in
                        } ask: { _ in
                        } comment: { _ in
                        }
                        .id(key)
                    }
                }
            }
            if list.truncated {
                Label(SessionsCopy.string("sessions.changes.truncated"), systemImage: "scissors")
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.xs)
            }
        }
    }

    @ViewBuilder
    private func offDiff(_ changes: SessionChanges, notes: [DiffNotes]) -> some View {
        let off = zip(ChangeListKind.allCases, notes).flatMap { list, notes in notes.offDiff(changes.list(list).asFiles) }
        if !off.isEmpty, let actions = notes.first?.actions {
            DetailSection(DevCopy.string("dev.notes.off_diff")) {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    ForEach(off) { item in
                        DiffNoteCard(item: item, showsCode: true, saving: isSaving(item), actions: actions)
                    }
                }
                .padding(Spacing.cardPadding)
            }
        }
    }

    private func isSaving(_ item: DiffNoteItem) -> Bool {
        if case .note(let note) = item { return store.savingNotes.contains(note.id) }
        return false
    }

    static func title(_ kind: ChangeListKind) -> String {
        switch kind {
        case .uncommitted: SessionsCopy.string("sessions.changes.section.uncommitted")
        case .committed: SessionsCopy.string("sessions.changes.section.committed")
        }
    }

    static func emptyLine(_ kind: ChangeListKind) -> String {
        switch kind {
        case .uncommitted: SessionsCopy.string("sessions.changes.section.empty.uncommitted")
        case .committed: SessionsCopy.string("sessions.changes.section.empty.committed")
        }
    }

    private static var notesFootnote: String {
        #if os(macOS)
        DevCopy.string("dev.notes.footnote.mac")
        #else
        DevCopy.string("dev.notes.footnote")
        #endif
    }

    static func key(_ list: ChangeListKind, _ path: String) -> String { "\(list.rawValue):\(path)" }

    /// The file asked for, else every file of a short list, folded otherwise.
    static func defaultUnfolded(_ changes: SessionChanges, focus: String?) -> Set<String> {
        if let focus, let list = changes.kind(of: focus) { return [key(list, focus)] }
        let all = ChangeListKind.allCases.flatMap { list in changes.list(list).files.map { (list, $0) } }
        guard all.count <= 4 else { return [] }
        return Set(all.filter { !$0.1.noPatch || $0.1.image != nil }.map { key($0.0, $0.1.path) })
    }

    private func toggle(_ key: String) {
        var keys = unfolded ?? []
        if keys.contains(key) { keys.remove(key) } else { keys.insert(key) }
        unfolded = keys
    }

    private func scrollToFocus(_ proxy: ScrollViewProxy) {
        guard !focused, let focus, let changes = loaded.value?.changes, let list = changes.kind(of: focus) else { return }
        focused = true
        Task { @MainActor in proxy.scrollTo(Self.key(list, focus), anchor: .top) }
    }

    // MARK: Notes

    private func notesOnDiff(_ answer: SessionChangesAnswer, list: ChangeListKind, changes: SessionChanges) -> DiffNotes {
        let actions = DiffNoteCardActions(
            resolve: { note, resolved in Task { await store.setResolved(session: sessionID, note: note, resolved) } },
            edit: { note in
                writingList = answer.note(note.id)?.list ?? list
                writing = DiffNoteComposer(mode: .edit(note))
            },
            delete: { note in deleting = note },
            retry: { draft in Task { await store.retry(draft) } },
            discard: { draft in store.discard(draft) },
            reloadFiles: { Task { await store.load(session: sessionID) } })
        return DiffNotes(
            notes: answer.notes(in: list), drafts: store.drafts(session: sessionID, in: list),
            selection: selectionList == list ? selection : nil, hidesResolved: hidesResolved,
            select: { line, file, hunk in select(line, file: file, hunk: hunk, list: list) },
            noteOnLine: { line, file, hunk in noteOnLine(line, file: file, hunk: hunk, list: list, changes: changes.id) },
            actions: actions)
    }

    /// A tap on a line's numbers, as on a PR's files: picks the line; on the same hunk and side,
    /// another line grows the range to it (on the Mac, with ⇧).
    private func select(_ line: DiffLine, file: PullRequestFile, hunk: DiffHunk, list: ChangeListKind) {
        let side = DiffSide(line.kind)
        guard let number = side.number(of: line) else { return }
        let same = selectionList == list && selection?.path == file.path && selection?.hunk == hunk.index && selection?.side == side
        if same, let current = selection, extends {
            if current.isSingleLine && current.start == number {
                selection = nil
                return
            }
            let (grown, clamped) = current.extended(to: number)
            selection = grown
            if clamped {
                toasts.show(ToastItem(DevCopy.string("dev.notes.clamped \(PullRequestNoteLimits.lines)"), symbol: "scissors"))
            }
        } else if same, selection?.isSingleLine == true, selection?.start == number {
            selection = nil
        } else {
            selection = DiffNoteSelection(path: file.path, hunk: hunk.index, side: side, line: number)
            selectionList = list
        }
    }

    private var extends: Bool {
        #if os(macOS)
        NSEvent.modifierFlags.contains(.shift)
        #else
        true
        #endif
    }

    private func write(_ selection: DiffNoteSelection, list: ChangeListKind, changes: String) {
        writingList = list
        writing = DiffNoteComposer(mode: .new(path: selection.path, side: selection.side, start: selection.start, end: selection.end, head: changes))
    }

    private func noteOnLine(_ line: DiffLine, file: PullRequestFile, hunk: DiffHunk, list: ChangeListKind, changes: String) {
        let side = DiffSide(line.kind)
        guard let number = side.number(of: line) else { return }
        let picked = DiffNoteSelection(path: file.path, hunk: hunk.index, side: side, line: number)
        selection = picked
        selectionList = list
        write(picked, list: list, changes: changes)
    }

    private func save(_ composer: DiffNoteComposer, text: String) {
        switch composer.mode {
        case .new(let path, let side, let start, let end, let changes):
            selection = nil
            let note = NewPullRequestNote(path: path, side: side, startLine: start, endLine: end, head: changes, text: text)
            let list = writingList
            Task {
                await store.addNote(session: sessionID, list: list, note)
                if let failure = store.drafts(session: sessionID, in: list).last?.failure, SessionChangesStore.isChangesMoved(failure) {
                    toasts.show(ToastItem(SessionsCopy.string("sessions.changes.notes.moved"), symbol: "arrow.triangle.2.circlepath"))
                }
            }
        case .edit(let note):
            Task { await store.editNote(session: sessionID, note: note, text: text) }
        }
    }
}

/// While the runner is asked: a spinner shown after 200 ms, then words that move with the wait,
/// since a read can take up to 20 s (DESIGN §20, 8).
private struct RefreshStageLabel: View {
    @State private var stage = -1

    var body: some View {
        HStack(spacing: Spacing.s) {
            if stage >= 0 {
                ProgressView().controlSize(.small)
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .contentTransition(.opacity)
            }
        }
        .frame(minHeight: 20, alignment: .leading)
        .accessibilityElement(children: .combine)
        .task {
            for (delay, next) in [(0.2, 0), (2.8, 1), (7.0, 2)] {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                withAnimation(.easeOut(duration: 0.2)) { stage = next }
            }
        }
    }

    private var text: String {
        switch stage {
        case 0: SessionsCopy.string("sessions.changes.refreshing.ask")
        case 1: SessionsCopy.string("sessions.changes.refreshing.read")
        default: SessionsCopy.string("sessions.changes.refreshing.late")
        }
    }
}

/// An image a session changed: before and after side by side; a side that does not exist says
/// the image is new or removed.
struct DiffImageSides: View {
    let image: DiffImage

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            side(SessionsCopy.string("sessions.changes.image.before"), data: image.beforeData, hasSide: image.before != nil,
                 missing: SessionsCopy.string("sessions.changes.image.added"), missingSymbol: "plus.square.dashed")
            side(SessionsCopy.string("sessions.changes.image.after"), data: image.afterData, hasSide: image.after != nil,
                 missing: SessionsCopy.string("sessions.changes.image.removed"), missingSymbol: "minus.square")
        }
    }

    private func side(_ title: String, data: Data?, hasSide: Bool, missing: String, missingSymbol: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.hub.rowSecondary)
            Group {
                if let data, let (picture, size) = Self.image(data) {
                    // Never larger than the image itself: a small icon stays sharp.
                    picture
                        .resizable()
                        .interpolation(.medium)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: size.width, maxHeight: min(260, size.height))
                        .accessibilityLabel(title)
                } else {
                    Label(hasSide ? SessionsCopy.string("sessions.changes.image.unreadable") : missing,
                          systemImage: hasSide ? "photo.badge.exclamationmark" : missingSymbol)
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .frame(maxWidth: .infinity, minHeight: 96)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(Spacing.s)
            .background(.fill.quaternary, in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func image(_ data: Data) -> (Image, CGSize)? {
        #if os(iOS)
        UIImage(data: data).map { (Image(uiImage: $0), $0.size) }
        #else
        NSImage(data: data).map { (Image(nsImage: $0), $0.size) }
        #endif
    }
}

import HubAPI
import HubCore
import HubDesign
import SwiftUI

// Review notes pinned on a PR's files (DESIGN §6.3, hub-api.md §7.6): the lines picked for a
// note, the note cards, the summary that sends them, and the sheet that writes one.

/// The lines picked for a note: one file, one hunk, one side, `start` to `end`.
struct DiffNoteSelection: Hashable {
    let path: String
    let hunk: Int
    let side: DiffSide
    /// The line tapped first: a range grows from it.
    let anchor: Int
    var start: Int
    var end: Int

    init(path: String, hunk: Int, side: DiffSide, line: Int) {
        self.path = path
        self.hunk = hunk
        self.side = side
        anchor = line
        start = line
        end = line
    }

    var isSingleLine: Bool { start == end }

    func contains(_ line: DiffLine, in path: String, hunk: Int) -> Bool {
        guard path == self.path, hunk == self.hunk, DiffSide(line.kind) == side || line.kind == .context,
              let number = side.number(of: line)
        else { return false }
        return (start...end).contains(number)
    }

    /// The range from the anchor to `line`, at most `PullRequestNoteLimits.lines`; `clamped`
    /// when it had to stop short.
    func extended(to line: Int) -> (selection: DiffNoteSelection, clamped: Bool) {
        var copy = self
        let limit = PullRequestNoteLimits.lines
        copy.start = min(anchor, line)
        copy.end = max(anchor, line)
        guard copy.end - copy.start + 1 > limit else { return (copy, false) }
        if line > anchor { copy.end = anchor + limit - 1 } else { copy.start = anchor - limit + 1 }
        return (copy, true)
    }

    /// "src/app.py · Lignes 12 à 14".
    var subject: String { DiffNotePlace.subject(path: path, side: side, start: start, end: end) }
}

/// The words for a note's place.
enum DiffNotePlace {
    static func lines(side: DiffSide, start: Int, end: Int) -> String {
        switch (side, start == end) {
        case (.right, true): DevCopy.string("dev.notes.line \(start)")
        case (.right, false): DevCopy.string("dev.notes.lines \(start) \(end)")
        case (.left, true): DevCopy.string("dev.notes.old_line \(start)")
        case (.left, false): DevCopy.string("dev.notes.old_lines \(start) \(end)")
        }
    }

    static func subject(path: String, side: DiffSide, start: Int, end: Int) -> String {
        DevCopy.string("dev.notes.place \(path) \(lines(side: side, start: start, end: end))")
    }
}

/// A card under the lines it is about: a note kept on the hub, or one being added.
enum DiffNoteItem: Identifiable, Hashable {
    case note(PullRequestNote)
    case draft(DevStore.NoteDraft)

    var id: String {
        switch self {
        case .note(let note): note.id
        case .draft(let draft): draft.id
        }
    }
}

/// What the files screen does with notes, handed down to each hunk.
@MainActor
struct DiffNotes {
    let notes: PullRequestNotes
    let drafts: [DevStore.NoteDraft]
    let selection: DiffNoteSelection?
    let hidesResolved: Bool
    /// A tap on a line's numbers: picks it, or grows the range to it.
    let select: (DiffLine, PullRequestFile, DiffHunk) -> Void
    /// "Ajouter une note" in a line's menu: a note on that line alone.
    let noteOnLine: (DiffLine, PullRequestFile, DiffHunk) -> Void
    let actions: DiffNoteCardActions

    private var shown: [PullRequestNote] { hidesResolved ? notes.notes.filter(\.isWaiting) : notes.notes }

    /// The cards under each line of a hunk, by the line's id.
    func cards(_ file: PullRequestFile, _ hunk: DiffHunk) -> [Int: [DiffNoteItem]] {
        var result: [Int: [DiffNoteItem]] = [:]
        let placed = PullRequestNotes(notes: shown).placed(in: file, hunk: hunk)
        for (line, notes) in placed { result[line, default: []] += notes.map(DiffNoteItem.note) }
        let lines = hunk.numberedLines
        for draft in drafts where draft.note.path == file.path {
            let side = draft.note.side
            guard lines.contains(where: { $0.kind != .note && side.number(of: $0) == draft.note.startLine }),
                  let last = lines.last(where: { $0.kind != .note && side.number(of: $0) == draft.note.endLine })
            else { continue }
            result[last.id, default: []].append(.draft(draft))
        }
        return result
    }

    /// The notes no hunk shows (outdated, or their lines are not listed), and the drafts too.
    func offDiff(_ files: PullRequestFiles) -> [DiffNoteItem] {
        let notes = PullRequestNotes(notes: shown).offDiff(files).map(DiffNoteItem.note)
        let placed = Set(files.files.flatMap { file in file.hunks.flatMap { cards(file, $0).values.flatMap { $0.map(\.id) } } })
        return notes + drafts.filter { !placed.contains($0.id) }.map(DiffNoteItem.draft)
    }
}

/// What a card's buttons do.
@MainActor
struct DiffNoteCardActions {
    let resolve: (PullRequestNote, Bool) -> Void
    let edit: (PullRequestNote) -> Void
    let delete: (PullRequestNote) -> Void
    let retry: (DevStore.NoteDraft) -> Void
    let discard: (DevStore.NoteDraft) -> Void
    let reloadFiles: () -> Void
}

/// One note: the user's words, where it is, its marks (Résolue, Obsolète, Envoyée), and
/// Résoudre or Rouvrir, Modifier, Supprimer. A note being added shows its progress, or why it
/// failed with Réessayer.
struct DiffNoteCard: View {
    let item: DiffNoteItem
    /// Off the diff: the lines it was written on, and the commit.
    var showsCode = false
    let saving: Bool
    let actions: DiffNoteCardActions

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            header
            Text(verbatim: text)
                .font(.subheadline)
                .foregroundStyle(isResolved ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if showsCode, case .note(let note) = item, !note.code.isEmpty {
                code(note)
            }
            buttons
        }
        .padding(Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hub.tint.opacity(isResolved ? 0.04 : 0.08), in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: Radius.thumbnail, bottomLeadingRadius: Radius.thumbnail, style: .continuous)
                .fill(isResolved ? Color.secondary.opacity(0.4) : Color.hub.tint)
                .frame(width: DevMetrics.quoteBarWidth)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityText)
    }

    private var text: String {
        switch item {
        case .note(let note): note.text
        case .draft(let draft): draft.note.text
        }
    }

    private var isResolved: Bool {
        if case .note(let note) = item { return note.resolved }
        return false
    }

    private var place: String {
        switch item {
        case .note(let note): DiffNotePlace.subject(path: note.path, side: note.side, start: note.startLine, end: note.endLine)
        case .draft(let draft): DiffNotePlace.subject(path: draft.note.path, side: draft.note.side, start: draft.note.startLine, end: draft.note.endLine)
        }
    }

    private var accessibilityText: String {
        var parts = [DevCopy.string("dev.notes.label \(place)")]
        if case .note(let note) = item {
            if note.resolved { parts.append(DevCopy.string("dev.notes.resolved")) }
            if note.outdated { parts.append(DevCopy.string("dev.notes.outdated")) }
        }
        return parts.joined(separator: ", ")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: isResolved ? "checkmark.circle.fill" : "note.text")
                .foregroundStyle(isResolved ? Color.hub.statusOkText : Color.hub.tint)
                .accessibilityHidden(true)
            Text(verbatim: place)
                .font(.hub.ref(.caption))
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Spacing.s)
            marks
        }
    }

    @ViewBuilder private var marks: some View {
        switch item {
        case .note(let note):
            if saving {
                ProgressView().controlSize(.small).accessibilityLabel(DevCopy.string("dev.notes.saving"))
            }
            if note.resolved {
                Chip(DevCopy.string("dev.notes.resolved"), symbol: "checkmark", tone: .status(.ready), size: .small)
            } else if let sent = note.sentAt {
                Chip(DevCopy.string("dev.notes.sent \(sent.formatted(.relative(presentation: .named).locale(.hub)))"),
                     symbol: "paperplane", tone: .neutral, size: .small)
            }
            if note.outdated {
                Chip(DevCopy.string("dev.notes.outdated.short"), symbol: "clock.arrow.circlepath", tone: .status(.waiting), size: .small)
            }
        case .draft(let draft):
            if draft.isSaving {
                ProgressView().controlSize(.small)
                    .accessibilityLabel(DevCopy.string("dev.notes.saving"))
            } else {
                Chip(DevCopy.string("dev.notes.failed"), symbol: "exclamationmark.triangle", tone: .status(.failed), size: .small)
            }
        }
    }

    private func code(_ note: PullRequestNote) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if note.outdated {
                Label(DevCopy.string("dev.notes.outdated"), systemImage: "clock.arrow.circlepath")
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(note.code.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line.isEmpty ? " " : line)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .font(.hub.ref(.caption))
                .textSelection(.enabled)
                .padding(Spacing.xs)
            }
            .background(.fill.quaternary, in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
            if !note.head.isEmpty {
                Text(DevCopy.string("dev.notes.written_at \(note.shortHead)"))
                    .font(.hub.ref(.caption2))
                    .foregroundStyle(Color.hub.rowSecondary)
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        switch item {
        case .note(let note):
            HStack(spacing: Spacing.s) {
                if note.resolved {
                    Button(DevCopy.string("dev.notes.reopen"), systemImage: "arrow.uturn.backward") { actions.resolve(note, false) }
                } else {
                    Button(DevCopy.string("dev.notes.resolve"), systemImage: "checkmark") { actions.resolve(note, true) }
                }
                Button(DevCopy.string("dev.notes.edit"), systemImage: "pencil") { actions.edit(note) }
                Spacer(minLength: 0)
                Button(DevCopy.string("dev.notes.delete"), systemImage: "trash", role: .destructive) { actions.delete(note) }
                    .labelStyle(.iconOnly)
                    .help(DevCopy.string("dev.notes.delete"))
            }
            .noteButtons()
            .disabled(saving)
        case .draft(let draft):
            if let failure = draft.failure {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(
                        DevStore.noteFailure(failure) ?? SessionChangesStore.noteFailure(failure)
                            ?? ErrorCopy.message(for: DevErrors.errorCase(failure, dataFrom: nil)))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.statusAttentionText)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Spacing.s) {
                        if DevStore.isHeadMoved(failure) || SessionChangesStore.isChangesMoved(failure) {
                            Button(DevCopy.string("dev.files.reload"), systemImage: "arrow.clockwise", action: actions.reloadFiles)
                        } else {
                            Button(CommonCopy.retry, systemImage: "arrow.clockwise") { actions.retry(draft) }
                        }
                        Spacer(minLength: 0)
                        Button(DevCopy.string("dev.notes.delete"), systemImage: "trash", role: .destructive) { actions.discard(draft) }
                            .labelStyle(.iconOnly)
                            .help(DevCopy.string("dev.notes.delete"))
                    }
                    .noteButtons()
                }
            }
        }
    }
}

private extension View {
    func noteButtons() -> some View {
        font(.footnote.weight(.semibold))
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(Color.hub.tint)
    }
}

/// Above the files: how many notes wait, and "Envoyer les notes…" to the PR's session.
struct DiffNotesSummary: View {
    let notes: PullRequestNotes
    let canSend: Bool
    let send: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .center, spacing: Spacing.m) {
                Label(summary, systemImage: notes.unresolved > 0 ? "note.text" : "checkmark.circle")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: Spacing.s)
                if notes.unresolved > 0 {
                    Button(DevCopy.string("dev.notes.send"), systemImage: "paperplane", action: send)
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(Color.hub.tint)
                        .disabled(!canSend)
                }
            }
            Text(DevCopy.string("dev.notes.sent_footnote"))
                .font(.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }

    private var summary: String {
        guard notes.unresolved > 0 else { return DevCopy.string("dev.notes.all_resolved") }
        let waiting = DevCopy.string("dev.notes.to_send \(notes.unresolved)")
        let resolved = notes.resolvedCount
        return resolved > 0 ? "\(waiting) · \(DevCopy.string("dev.notes.resolved_count \(resolved)"))" : waiting
    }
}

/// "Lignes 12 à 14" picked: Ajouter une note, Commenter cette ligne (one line, where the server
/// may comment), Annuler.
struct DiffNoteSelectionBar: View {
    let selection: DiffNoteSelection
    let comments: Bool
    let add: () -> Void
    let comment: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: Spacing.m) {
            Label(selection.subject, systemImage: "text.line.first.and.arrowtriangle.forward")
                .font(.hub.ref(.footnote))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Spacing.s)
            Button(CommonCopy.cancel, action: cancel)
                .buttonStyle(.bordered)
            if comments && selection.isSingleLine {
                Button(DevCopy.string("dev.conversation.comment_line"), systemImage: "text.bubble", action: comment)
                    .buttonStyle(.bordered)
                    .labelStyle(.iconOnly)
                    .help(DevCopy.string("dev.conversation.comment_line"))
            }
            Button(DevCopy.string("dev.notes.add"), systemImage: "note.text.badge.plus", action: add)
                .buttonStyle(.borderedProminent)
                .tint(Color.hub.tint)
                .keyboardShortcut(.defaultAction)
        }
        .font(.subheadline.weight(.semibold))
        .buttonBorderShape(.capsule)
        .padding(.horizontal, Spacing.cardPadding)
        .padding(.vertical, Spacing.s)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// The sheet that writes a note or changes its words. Closes at once on Enregistrer: the note
/// shows pinned with its progress, and fails on its card.
struct DiffNoteComposer: Identifiable, Hashable {
    enum Mode: Hashable {
        case new(path: String, side: DiffSide, start: Int, end: Int, head: String)
        case edit(PullRequestNote)
    }

    let id = UUID()
    let mode: Mode

    var subject: String {
        switch mode {
        case .new(let path, let side, let start, let end, _): DiffNotePlace.subject(path: path, side: side, start: start, end: end)
        case .edit(let note): DiffNotePlace.subject(path: note.path, side: note.side, start: note.startLine, end: note.endLine)
        }
    }

    var initialText: String {
        if case .edit(let note) = mode { return note.text }
        return ""
    }

    var title: String {
        if case .edit = mode { return DevCopy.string("dev.notes.edit.title") }
        return DevCopy.string("dev.notes.new.title")
    }
}

struct DiffNoteComposerSheet: View {
    let composer: DiffNoteComposer
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var confirmsDiscard = false
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(composer.subject, systemImage: "note.text")
                        .font(.subheadline)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                Section {
                    TextField(DevCopy.string("dev.notes.placeholder"), text: binding, axis: .vertical)
                        .lineLimit(3...12)
                        .focused($isFocused)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(composer.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel, systemImage: "xmark") {
                        if changed { confirmsDiscard = true } else { dismiss() }
                    }
                    .devSheetButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(DevCopy.string("dev.notes.save"), systemImage: "checkmark") {
                        onSave(trimmed)
                        dismiss()
                    }
                    .devProminent()
                    .devSheetButton()
                    .disabled(trimmed.isEmpty || !changed)
                }
            }
            .confirmationDialog(CommonCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button(CommonCopy.discardConfirm, role: .destructive) { dismiss() }
                Button(CommonCopy.discardKeep, role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(changed)
        .presentationDetents([.medium, .large])
        .onAppear {
            text = composer.initialText
            isFocused = true
        }
        #if os(macOS)
        .frame(minWidth: DevMetrics.sheetWidth, minHeight: DevMetrics.sheetHeight)
        #endif
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var changed: Bool { trimmed != composer.initialText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var binding: Binding<String> {
        Binding { text } set: { text = PullRequestNoteLimits.clip($0) }
    }
}

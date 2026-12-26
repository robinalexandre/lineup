import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// One note (DESIGN §6.6): where it stands, its chips, the body as native markdown with the
/// computers' reports and the replies, the reply composer, editing and the guarded delete.
struct HandoffDetailScreen: View {
    let id: String
    @Environment(HandoffsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var loadError: APIError?

    var body: some View {
        Group {
            if let handoff = store.handoff(id) {
                HandoffDetail(handoff: handoff)
            } else if store.deletedIDs.contains(id) {
                EmptyState(HandoffsCopy.string("handoffs.detail.deleted"), symbol: "trash", placement: .center)
            } else if let loadError {
                EmptyState(
                    NoteErrors.message(loadError, dataFrom: store.state.fetchedAt), symbol: "questionmark.folder",
                    placement: .center, actionTitle: CommonCopy.retry, actionSymbol: "arrow.clockwise"
                ) { Task { await load() } }
            } else {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task { await load() }
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func load() async {
        loadError = nil
        if store.state.value == nil { await store.refresh() }
        guard store.handoff(id) == nil else { return }
        // A note written offline that is no longer here was sent or given up: back to the list.
        guard !HandoffsStore.isLocal(id) else {
            dismiss()
            return
        }
        do throws(APIError) {
            try await store.load(id: id)
        } catch {
            guard error == .notFound else {
                loadError = error
                return
            }
            // Gone everywhere: say so, then back to the list (DESIGN §10).
            toasts.show(ToastItem(
                NoteErrors.message(error, dataFrom: nil), symbol: "questionmark.folder",
                symbolColor: .hub.statusAttention, duration: 4))
            await store.refresh()
            dismiss()
        }
    }
}

struct HandoffDetail: View {
    let handoff: Handoff
    @Environment(HandoffsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var guarded: HandoffGuard?
    @State private var confirmsDiscard = false
    @State private var saveError: APIError?
    @State private var isSaving = false
    @State private var copied = false

    private var editDraft: Binding<HandoffEdit>? {
        guard store.editDrafts[handoff.id] != nil else { return nil }
        return Binding(
            get: { store.editDrafts[handoff.id] ?? HandoffEdit(title: handoff.title, body: handoff.body) },
            set: { store.editDrafts[handoff.id] = $0 })
    }

    private var actions: HandoffActions {
        HandoffActions(handoff: handoff, store: store, toasts: toasts, router: router) { guarded = $0 }
    }

    private var isLocal: Bool { HandoffsStore.isLocal(handoff.id) }

    private var rescopeAction: (@MainActor () -> Void)? {
        guard actions.canRescope else { return nil }
        return actions.rescope
    }

    private var openSessionAction: (@MainActor () -> Void)? {
        guard let id = handoff.codingSession else { return nil }
        return { router.open(.sessions(.transcript(id: id, message: nil))) }
    }

    var body: some View {
        Group {
            if let editDraft {
                HandoffEditor(draft: editDraft, current: handoff, error: saveError, margin: margin, focusesBody: HandoffsDebugLaunch.focusesEditor)
            } else {
                reader
            }
        }
        .background(Color.hubGroupedBackground)
        .tint(Color.hub.tint)
        .navigationTitle(editDraft == nil ? handoff.title : HandoffsCopy.string("handoffs.edit.title"))
        #if os(iOS)
        // The title is the first line of the content; the bar keeps only its buttons.
        .toolbar(removing: editDraft == nil ? .title : nil)
        #endif
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if editDraft == nil, handoff.actionCase == .awaitingAnswer, !isLocal {
                ReplyComposer(handoff: handoff, margin: margin)
            }
        }
        .onAppear {
            if let kind = HandoffsDebugLaunch.guardKind, handoff.runMayStart { guarded = HandoffGuard(kind: kind, handoff: handoff) }
        }
        .confirmationDialog(CommonCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button(CommonCopy.discardConfirm, role: .destructive, action: endEditing)
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .menuBarActions(\.itemActions, editDraft == nil ? actions.itemActions : nil)
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
        .animation(.default, value: handoff.state)
        .navigationBarBackButtonHidden(editDraft != nil)
    }

    private var margin: CGFloat {
        #if os(macOS)
        Spacing.macDetailMargin
        #else
        Spacing.screenMargin
        #endif
    }

    // MARK: Content

    /// The note as one lazy column whose parts carry ids, so the scroll position is an item,
    /// not an offset: folding or unfolding lands on the same paragraph (DESIGN §19.5).
    private var reader: some View {
        let segments = readingOrder(handoff.bodySegments)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.l) {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text(verbatim: handoff.title)
                        .font(.hub.stateSentence)
                        .textSelection(.enabled)
                        .typesettingLanguage(HandoffRow.language(of: handoff.title).map { .explicit($0) } ?? .automatic)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    HandoffChips(handoff: handoff)
                }
                .padding(.bottom, Spacing.xs)
                .id("header")
                HandoffStateCard(
                    handoff: handoff,
                    isPending: store.pendingIDs.contains(handoff.id),
                    hasReport: segments.contains(where: \.isReport),
                    command: actions.resumeCommand,
                    readReport: { readReport(in: segments) },
                    copyCommand: copyCommand,
                    restore: actions.canRestore ? actions.restore : nil,
                    isSendingToAssistant: store.sendingToAssistant.contains(handoff.id),
                    sendToAssistant: actions.canSendToAssistant ? actions.sendToAssistant : nil,
                    messageAssistant: actions.canMessageAssistant ? actions.messageAssistant : nil,
                    rescope: rescopeAction,
                    copyPrompt: actions.canCopyPrompt && !actions.canCopyCommand ? actions.copyPrompt : nil,
                    startSession: actions.canStartSession ? actions.startSession : nil,
                    openSession: openSessionAction)
                    .padding(.bottom, Spacing.xs)
                    .id("state")
                if handoff.runsByItself && handoff.state == .open {
                    Label {
                        Text(HandoffsCopy.string("handoffs.detail.runs_alone_note"))
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .id("runs-alone")
                }
                HandoffBody(handoff: handoff, segments: segments)
            }
            .scrollTargetLayout()
            .padding(.horizontal, margin)
            .padding(.vertical, Spacing.l)
            .hubReadingWidth()
        }
        .scrollPosition(id: readingPosition, anchor: .top)
        .scrollDismissesKeyboard(.interactively)
    }

    /// While the run waits for an answer, its last report, which asks, comes before the note.
    private func readingOrder(_ segments: [HandoffBodySegment]) -> [HandoffBodySegment] {
        guard handoff.actionCase == .awaitingAnswer, let asks = segments.lastIndex(where: \.isReport) else { return segments }
        var ordered = segments
        ordered.insert(ordered.remove(at: asks), at: 0)
        return ordered
    }

    private var readingPosition: Binding<String?> {
        Binding(
            get: { store.readingPositions[handoff.id] },
            set: { store.readingPositions[handoff.id] = $0 })
    }

    private func readReport(in segments: [HandoffBodySegment]) {
        guard let report = segments.last(where: \.isReport) else { return }
        withAnimation(HubMotion.spring) { store.readingPositions[handoff.id] = report.id }
    }

    // MARK: Toolbar (DESIGN §19.4: the case's action, Modifier, then everything else under ellipsis)

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if editDraft != nil {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: cancelEditing) {
                    Label(CommonCopy.cancel, systemImage: "xmark")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: save) {
                    Label(CommonCopy.save, systemImage: "checkmark")
                }
                .disabled(!isSaving && (store.isReadOnly || (editDraft?.wrappedValue.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)))
                .showsProgress(isSaving, expecting: .quick)
                .keyboardShortcut("s", modifiers: .command)
            }
        } else if isLocal {
            // Written offline: the server does not know it yet, so only deleting it makes sense.
            ToolbarItem(placement: .primaryAction) {
                Button {} label: {
                    Label(CommonCopy.pendingSend, systemImage: "arrow.triangle.2.circlepath")
                        .labelStyle(.titleAndIcon)
                }
                .disabled(true)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    deleteButton
                } label: {
                    Label(CommonCopy.more, systemImage: "ellipsis")
                }
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                primaryButton
                    .disabled(store.isReadOnly)
            }
            if handoff.state == .open && handoff.editable && !handoff.runsByItself {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: startEditing) {
                        Label(CommonCopy.edit, systemImage: "pencil")
                    }
                    .disabled(store.isReadOnly)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    menuItems
                } label: {
                    Label(CommonCopy.more, systemImage: "ellipsis")
                }
                // Anchored here so the question points at the buttons that asked it.
                .handoffGuardDialog($guarded) { item in
                    store.perform(item.kind == .delete ? .delete : .cancel, on: item.handoff.id, toasts: toasts)
                    if item.kind == .delete { dismiss() }
                }
            }
        }
    }

    /// Terminer, or Annuler on a run that is queued or under way, or Restaurer once closed.
    @ViewBuilder
    private var primaryButton: some View {
        switch handoff.actionCase {
        case .closed:
            Button(action: actions.restore) {
                Label(CommonCopy.restore, systemImage: "arrow.uturn.backward")
            }
        case .runPending:
            Button(action: actions.cancel) {
                Label(HandoffsCopy.string("handoffs.action.cancel"), systemImage: "xmark.circle")
            }
        case .openPlain, .awaitingAnswer, .runDone:
            Button(action: actions.markDone) {
                Label(HandoffsCopy.string("handoffs.action.done"), systemImage: "checkmark.circle")
            }
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        if handoff.actionCase == .openPlain || handoff.actionCase == .awaitingAnswer {
            Button(action: actions.cancel) {
                Label(HandoffsCopy.string("handoffs.action.cancel"), systemImage: "xmark.circle")
            }
            .disabled(store.isReadOnly)
        }
        if actions.canStartSession {
            Button(action: actions.startSession) {
                Label(HandoffsCopy.string("handoffs.action.start_session"), systemImage: "play.circle")
            }
        }
        if actions.canCopyPrompt {
            Button(action: actions.copyPrompt) {
                Label(HandoffsCopy.string("handoffs.action.copy_prompt"), systemImage: "doc.on.doc")
            }
        }
        if actions.canLaunch {
            Button(action: actions.launch) {
                Label(HandoffsCopy.string("handoffs.action.launch"), systemImage: "play.circle")
            }
        }
        if actions.canRescope {
            Button(action: actions.rescope) {
                Label(HandoffsCopy.string("handoffs.action.rescope"), systemImage: "lock.open")
            }
        }
        if actions.canCopyForRepo {
            Button(action: actions.copyForRepo) {
                Label(HandoffsCopy.string("handoffs.action.copy_for_repo"), systemImage: "doc.on.doc")
            }
        }
        if actions.canCopyCommand {
            Button(action: copyCommand) {
                Label(HandoffsCopy.string("handoffs.action.copy_command"), systemImage: "terminal")
            }
        }
        if actions.canSendToAssistant {
            Button(action: actions.sendToAssistant) {
                Label(HandoffsCopy.string("handoffs.action.send_to_assistant"), systemImage: "paperplane")
            }
        }
        if actions.canMessageAssistant {
            Button(action: actions.messageAssistant) {
                Label(AssistantCopy.string("assistant.action"), systemImage: "paperplane")
            }
        }
        Divider()
        deleteButton
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            if actions.delete() { dismiss() }
        } label: {
            Label(HandoffsCopy.string("handoffs.action.delete"), systemImage: "trash")
        }
        .disabled(store.isReadOnly)
    }

    // MARK: Actions

    private func startEditing() {
        saveError = nil
        store.beginEditing(handoff.id)
    }

    /// An unchanged draft closes at once; a changed one asks first, as the new-handoff form does
    /// (DESIGN §3.2).
    private func cancelEditing() {
        guard let draft = store.editDrafts[handoff.id] else { return }
        if draft.title != handoff.title || draft.body != handoff.body {
            confirmsDiscard = true
        } else {
            endEditing()
        }
    }

    private func endEditing() {
        saveError = nil
        store.endEditing(handoff.id)
    }

    private func save() {
        guard !isSaving, let draft = store.editDrafts[handoff.id] else { return }
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do throws(APIError) {
                let outcome = try await store.save(handoff.id, title: title, body: draft.body)
                store.endEditing(handoff.id)
                saveError = nil
                if case .queued = outcome {
                    toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", duration: 3))
                } else {
                    toasts.show(ToastItem(HandoffsCopy.string("handoffs.toast.saved"), symbol: "checkmark", symbolColor: .hub.statusOk, duration: 3))
                }
            } catch {
                switch error {
                case .changedElsewhere, .invalid:
                    saveError = error
                default:
                    if error == .runsByItself { store.endEditing(handoff.id) }
                    toasts.show(ToastItem(
                        NoteErrors.toastMessage(error, dataFrom: store.state.fetchedAt),
                        symbol: "exclamationmark.triangle.fill", symbolColor: .hub.statusAttention))
                }
            }
        }
    }

    private func copyCommand() {
        actions.copyCommand()
        copied.toggle()
    }
}

/// De, Écrit le, Dépôt, Branche, where it runs and its scope (DESIGN §6.6). The run and its scope
/// are two chips so each fits a line at the largest text sizes.
struct HandoffChips: View {
    let handoff: Handoff

    var body: some View {
        FlowLayout(spacing: Spacing.xs + 2, lineSpacing: Spacing.xs + 2) {
            if let from = handoff.from {
                Chip(HandoffsCopy.string("handoffs.chip.from \(HandoffsCopy.machine(from))"), symbol: from.lowercased() == "iphone" ? "iphone" : "laptopcomputer", wrapsAtAccessibilitySizes: true)
            }
            if let written = NoteDates.written(handoff.date) {
                Chip(HandoffsCopy.string("handoffs.chip.written \(written)"), symbol: "calendar", wrapsAtAccessibilitySizes: true)
            }
            if let repo = handoff.repo {
                Chip(repo, symbol: "folder", tone: .domain(.hub.domainHandoffs), monospaced: true, wrapsAtAccessibilitySizes: true)
                    .accessibilityLabel(HandoffsCopy.string("handoffs.chip.repo \(repo)"))
            }
            if let branch = handoff.branch {
                Chip(branch, symbol: "arrow.triangle.branch", tone: .domain(.hub.domainHandoffs), monospaced: true, truncation: .middle, wrapsAtAccessibilitySizes: true)
                    .accessibilityLabel(HandoffsCopy.string("handoffs.chip.branch \(branch)"))
            }
            if handoff.runsByItself {
                Chip(HandoffsCopy.string("handoffs.chip.runs_on \(HandoffsCopy.machine(handoff.machine ?? "?"))"), symbol: "gearshape.2", wrapsAtAccessibilitySizes: true)
                if let scope = handoff.scope, scope != .unknown {
                    Chip(HandoffsCopy.string("handoffs.chip.scope \(HandoffsCopy.scope(scope))"), symbol: "lock.open", wrapsAtAccessibilitySizes: true)
                }
            } else if let target = handoff.for {
                Chip(HandoffsCopy.string("handoffs.chip.for \(HandoffsCopy.machine(target))"), symbol: "arrow.right", wrapsAtAccessibilitySizes: true)
            }
            if handoff.signed {
                Chip(HandoffsCopy.string("handoffs.chip.signed"), symbol: "checkmark.seal", wrapsAtAccessibilitySizes: true)
            }
        }
    }
}

extension HandoffsCopy {
    static func scope(_ scope: HandoffScope) -> String {
        switch scope {
        case .read: string("handoffs.scope.read")
        case .review: string("handoffs.scope.review")
        case .edit: string("handoffs.scope.edit")
        case .ops: string("handoffs.scope.ops")
        case .push, .unknown: string("handoffs.scope.push")
        }
    }
}

/// Where the note stands, in one sentence, with the one thing to do about it.
struct HandoffStateCard: View {
    let handoff: Handoff
    let isPending: Bool
    let hasReport: Bool
    /// The resume command, for an open plain note the server knows, where an agent can take it.
    let command: String?
    let readReport: @MainActor () -> Void
    let copyCommand: @MainActor () -> Void
    /// Nil while nothing can be written.
    let restore: (@MainActor () -> Void)?
    var isSendingToAssistant = false
    /// "Envoyer à l’assistant", for an open plain note with a repo not sent yet.
    var sendToAssistant: (@MainActor () -> Void)?
    /// "Envoyer à l’assistant…", for an open plain note with no GitHub repo.
    var messageAssistant: (@MainActor () -> Void)?
    /// "Relancer avec une autre portée…", for a run the hub signed that came back.
    var rescope: (@MainActor () -> Void)?
    /// "Copier la note en prompt", where no computer has an agent that finds it by its id.
    var copyPrompt: (@MainActor () -> Void)?
    /// "Démarrer une session…", for an open plain note.
    var startSession: (@MainActor () -> Void)?
    /// The coding session started from the note.
    var openSession: (@MainActor () -> Void)?

    private func capsule(_ title: String, symbol: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(Color.hub.tint)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                StatusGlyph(handoff.itemStatus)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: headline)
                        .font(.hub.cardTitle)
                        .foregroundStyle(handoff.itemStatus == .attention ? Color.hub.statusAttentionText : .primary)
                    if let detail {
                        Text(verbatim: detail)
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                    if isPending {
                        Label(CommonCopy.pendingSend, systemImage: "arrow.triangle.2.circlepath")
                            .font(.hub.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                            .padding(.top, Spacing.xxs)
                    }
                    if let job = handoff.assistantJob {
                        Label(HandoffsCopy.string("handoffs.state.sent_to_assistant \(job)"), systemImage: "paperplane.fill")
                            .font(.hub.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                            .padding(.top, Spacing.xxs)
                    } else if isSendingToAssistant {
                        Label {
                            Text(HandoffsCopy.string("handoffs.state.sending_to_assistant"))
                        } icon: {
                            ProgressView().controlSize(.mini)
                        }
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .padding(.top, Spacing.xxs)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            switch handoff.actionCase {
            case .openPlain:
                if let command {
                    CommandBlock(command: command, copy: copyCommand)
                }
                if let copyPrompt {
                    capsule(HandoffsCopy.string("handoffs.action.copy_prompt"), symbol: "doc.on.doc", action: copyPrompt)
                }
                if let startSession {
                    capsule(HandoffsCopy.string("handoffs.action.start_session"), symbol: "play.circle", action: startSession)
                }
                if let openSession {
                    capsule(HandoffsCopy.string("handoffs.action.open_session"), symbol: "terminal", action: openSession)
                }
                if let sendToAssistant {
                    Button(action: sendToAssistant) {
                        Label(HandoffsCopy.string("handoffs.action.send_to_assistant"), systemImage: "paperplane")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.hub.tint)
                }
                if let messageAssistant {
                    Button(action: messageAssistant) {
                        Label(AssistantCopy.string("assistant.action"), systemImage: "paperplane")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.hub.tint)
                }
            case .runDone, .awaitingAnswer:
                if hasReport {
                    Button(action: readReport) {
                        Label(HandoffsCopy.string("handoffs.action.read_report"), systemImage: "doc.text.magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.hub.tint)
                }
                if let rescope {
                    Button(action: rescope) {
                        Label(HandoffsCopy.string("handoffs.action.rescope"), systemImage: "lock.open")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.hub.tint)
                }
            case .closed:
                if let restore {
                    Button(action: restore) {
                        Label(CommonCopy.restore, systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Color.hub.tint)
                }
            case .runPending:
                EmptyView()
            }
        }
        .hubCard()
        .overlay(alignment: .leading) {
            if handoff.itemStatus == .attention {
                Rectangle()
                    .fill(Color.hub.statusAttention)
                    .frame(width: 4)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(.rect(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var machine: String { HandoffsCopy.machine(handoff.machine ?? "?") }

    private var headline: String {
        switch handoff.state {
        case .done: return HandoffsCopy.string("handoffs.state.closed_done")
        case .canceled: return HandoffsCopy.string("handoffs.state.canceled")
        default: break
        }
        guard handoff.runsByItself else {
            if handoff.waitsForYou, let from = handoff.from {
                return HandoffsCopy.string("handoffs.state.from_elsewhere \(HandoffsCopy.machine(from))")
            }
            return HandoffsCopy.string("handoffs.state.open")
        }
        switch handoff.status {
        case .running: return HandoffsCopy.string("handoffs.state.running \(machine)")
        case .needsYou: return HandoffsCopy.string("handoffs.state.needs_you \(machine)")
        case .failed: return HandoffsCopy.string("handoffs.state.failed \(machine)")
        case .done: return HandoffsCopy.string("handoffs.state.done \(machine)")
        case nil, .queued, .unknown:
            if let run = handoff.run, run != "now", let when = NoteDates.moment(run) {
                return HandoffsCopy.string("handoffs.state.scheduled \(machine) \(when)")
            }
            return HandoffsCopy.string("handoffs.state.queued \(machine)")
        }
    }

    private var detail: String? {
        switch handoff.state {
        case .done, .canceled:
            return NoteDates.moment(handoff.closed).map { HandoffsCopy.string("handoffs.state.closed_at \($0)") }
        default: break
        }
        guard handoff.runsByItself else {
            // Both sentences introduce the command block below them.
            guard command != nil else { return nil }
            return handoff.waitsForYou
                ? HandoffsCopy.string("handoffs.state.from_elsewhere.detail")
                : HandoffsCopy.string("handoffs.state.open.detail")
        }
        switch handoff.status {
        case .running:
            return NoteDates.moment(handoff.started).map { HandoffsCopy.string("handoffs.state.since \($0)") }
        case .needsYou where !handoff.signed, .failed where !handoff.signed:
            return HandoffsCopy.string("handoffs.state.unsigned.detail")
        case .needsYou:
            return HandoffsCopy.string("handoffs.state.needs_you.detail")
        case .failed:
            return HandoffsCopy.string("handoffs.state.failed.detail")
        case .done:
            return NoteDates.moment(handoff.ended).map { HandoffsCopy.string("handoffs.state.ended \($0)") }
        case nil, .queued, .unknown:
            return HandoffsCopy.string("handoffs.state.queued.detail")
        }
    }
}

/// The resume command in SF Mono with its copy button.
struct CommandBlock: View {
    let command: String
    let copy: @MainActor () -> Void
    @State private var copied = false

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.s) {
            Image(systemName: "chevron.forward.dotted.chevron.forward")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(verbatim: command)
                .font(.hub.ref(.footnote))
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                copy()
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Label(HandoffsCopy.string("handoffs.action.copy_command"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(copied ? Color.hub.statusOk : Color.hub.tint)
                    .hubTouchTarget()
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, Spacing.m)
        .padding(.trailing, Spacing.xs)
        .padding(.vertical, Spacing.xxs)
        .background(.fill.tertiary, in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
    }
}

/// The body: the author's sections as markdown, then each computer's report and each reply
/// in a card of its own. One view per part, each with its id, laid out by the reader's column.
struct HandoffBody: View {
    let handoff: Handoff
    let segments: [HandoffBodySegment]

    var body: some View {
        let lastReport = segments.last(where: \.isReport)
        ForEach(segments) { segment in
            Group {
                switch segment {
                case .note(let text):
                    MarkdownText(text, links: links)
                case .report(let machine, let stamp, let text):
                    SegmentCard(
                        symbol: "desktopcomputer",
                        color: segment == lastReport ? reportColor : .secondary,
                        title: HandoffsCopy.string("handoffs.body.report \(HandoffsCopy.machine(machine))"),
                        stamp: NoteDates.moment(stamp) ?? stamp,
                        fill: AnyShapeStyle(Color.hubSecondaryGroupedBackground)
                    ) {
                        if text.isEmpty {
                            Text(HandoffsCopy.string("handoffs.body.report_empty")).foregroundStyle(Color.hub.rowSecondary)
                        } else {
                            MarkdownText(text, links: .disabled)
                        }
                    }
                case .reply(let stamp, let text):
                    SegmentCard(
                        symbol: "arrowshape.turn.up.left.fill", color: .hub.tint,
                        title: HandoffsCopy.string("handoffs.body.reply"),
                        stamp: NoteDates.moment(stamp) ?? stamp,
                        fill: AnyShapeStyle(Color.hub.tint.opacity(0.08))
                    ) {
                        MarkdownText(text, links: links)
                    }
                }
            }
            .id(segment.id)
        }
    }

    /// Links are live only in a note a trusted computer signed; any other body may quote
    /// text from elsewhere (ARCHITECTURE §7).
    private var links: MarkdownDocument.LinkPolicy { handoff.signed ? .enabled : .disabled }

    private var reportColor: Color {
        switch handoff.status {
        case .failed, .needsYou: .hub.statusAttention
        case .done: .hub.statusOk
        default: .secondary
        }
    }
}

struct SegmentCard<Content: View>: View {
    let symbol: String
    let color: Color
    let title: String
    let stamp: String?
    let fill: AnyShapeStyle
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                Text(verbatim: title)
                    .font(.hub.cardTitle)
                Spacer(minLength: Spacing.s)
                if let stamp {
                    Text(verbatim: stamp)
                        .font(.hub.meta)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fill, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }
}

enum Clipboard {
    @MainActor
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

#Preview("Waits for an answer") {
    NavigationStack { HandoffsRootView(route: .detail(id: "2026-11-26-fix-the-importer")) }
        .previewEnvironment()
}

#Preview("Plain note, dark") {
    NavigationStack { HandoffsRootView(route: .detail(id: "2026-11-25-payments-review")) }
        .previewEnvironment()
        .preferredColorScheme(.dark)
}

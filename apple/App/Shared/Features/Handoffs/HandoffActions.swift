import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// What one note offers, by case (DESIGN §6.6 "Actions by case"), shared by the list rows, the
/// detail's toolbar and the Élément menu so the three never disagree.
@MainActor
struct HandoffActions {
    let handoff: Handoff
    let store: HandoffsStore
    let toasts: ToastCenter
    /// Opens "Envoyer à l’assistant…"; without it, that action is not offered.
    var router: Router?
    /// Asks before a write that cannot stop a run already under way.
    let confirm: (HandoffGuard) -> Void

    private var isLocal: Bool { HandoffsStore.isLocal(handoff.id) }
    private var canWrite: Bool { !store.isReadOnly }

    /// "Terminer" on a note someone picks up or a run that came back; never on a run that is
    /// queued or under way, where "Annuler" is the action.
    var canMarkDone: Bool {
        canWrite && !isLocal && handoff.state == .open && handoff.actionCase != .runPending
    }

    var canCancel: Bool {
        canWrite && !isLocal && handoff.state == .open && handoff.actionCase != .runDone
    }

    var canRestore: Bool { canWrite && !isLocal && handoff.state != .open }
    var canEdit: Bool { canWrite && !isLocal && handoff.state == .open && handoff.editable && !handoff.runsByItself }
    var canDelete: Bool { canWrite }
    /// What picks the note up on a computer, where one has the agent that can.
    var resumeCommand: String? {
        guard handoff.isPickedUpByHand else { return nil }
        return handoff.resumeCommand(on: SessionsRemoteStore.current?.overview?.machines ?? [])
    }
    var canCopyCommand: Bool { resumeCommand != nil }
    /// The note as a message, for any coding agent.
    var canCopyPrompt: Bool { handoff.isPickedUpByHand }
    /// "Démarrer une session…": the note given to a coding agent on one of the computers.
    var canStartSession: Bool {
        router != nil && canWrite && !isLocal && handoff.canStartSession
            && (HubCapabilities.current?.startsHandoffSessions ?? false)
    }
    /// A coding job, and a request in the chat, each only while the hub serves it.
    var canSendToAssistant: Bool {
        canWrite && !isLocal && handoff.canSendToAssistant && !store.sendingToAssistant.contains(handoff.id)
            && HubCapabilities.offering(.jobs)
    }
    var canMessageAssistant: Bool {
        router != nil && !isLocal && handoff.canMessageAssistant && HubCapabilities.offering(.requests)
    }
    var canLaunch: Bool { router != nil && canWrite && !isLocal && handoff.state == .open && handoff.launchable }
    /// "Relancer avec d'autres réglages…": a run the hub signed that came back asking or failed,
    /// given another scope, repo or branch.
    var canRescope: Bool { router != nil && canWrite && !isLocal && handoff.state == .open && handoff.rescopable }
    /// "Copier pour un autre dépôt…": work that spans two repos, one note each.
    var canCopyForRepo: Bool { router != nil && canWrite && !isLocal && handoff.state == .open && handoff.copyable }

    func rescope() { router?.open(.handoffs(.rerun(id: handoff.id))) }

    func copyForRepo() { router?.open(.handoffs(.copyForRepo(id: handoff.id))) }

    func markDone() { store.perform(.done, on: handoff.id, toasts: toasts) }

    /// "Envoyer à l’assistant…": the note as a request in her chat, reviewed first in a sheet.
    func messageAssistant() { router?.open(.handoffs(.sendToAssistant(id: handoff.id))) }

    /// "Lancer sur un ordinateur…": its computer, and whether it runs there now or later.
    func launch() { router?.open(.handoffs(.launch(id: handoff.id))) }

    func startSession() { router?.open(.handoffs(.session(id: handoff.id))) }

    func sendToAssistant() {
        let id = handoff.id
        let store = store
        let toasts = toasts
        Task { await HandoffAssistant.send(id, store: store, toasts: toasts) }
    }
    func restore() { store.perform(.restore, on: handoff.id, toasts: toasts) }

    func cancel() {
        if handoff.runMayStart {
            confirm(HandoffGuard(kind: .cancel, handoff: handoff))
        } else {
            store.perform(.cancel, on: handoff.id, toasts: toasts)
        }
    }

    /// Returns false when it asks first.
    @discardableResult
    func delete() -> Bool {
        if handoff.runMayStart {
            confirm(HandoffGuard(kind: .delete, handoff: handoff))
            return false
        }
        store.perform(.delete, on: handoff.id, toasts: toasts)
        return true
    }

    func copyCommand() {
        guard let resumeCommand else { return }
        Clipboard.copy(resumeCommand)
        toasts.show(ToastItem(HandoffsCopy.string("handoffs.toast.command_copied"), symbol: "terminal", duration: 2.5))
    }

    func copyPrompt() {
        Clipboard.copy(handoff.prompt)
        toasts.show(ToastItem(HandoffsCopy.string("handoffs.toast.prompt_copied"), symbol: "doc.on.doc", duration: 2.5))
    }

    // MARK: Row actions (DESIGN §4.3)

    var leading: [ItemAction] {
        if canMarkDone {
            return [ItemAction(HandoffsCopy.string("handoffs.action.done"), symbol: "checkmark.circle", role: .primary, key: "e", perform: markDone)]
        }
        if canRestore {
            return [ItemAction(CommonCopy.restore, symbol: "arrow.uturn.backward", role: .primary, perform: restore)]
        }
        return []
    }

    func trailing(reply: @escaping @MainActor () -> Void) -> [ItemAction] {
        var actions: [ItemAction] = []
        if canWrite && handoff.takesReply && !isLocal {
            actions.append(ItemAction(HandoffsCopy.string("handoffs.action.reply"), symbol: "arrowshape.turn.up.left", perform: reply))
        }
        if canCancel {
            actions.append(ItemAction(HandoffsCopy.string("handoffs.action.cancel_short"), symbol: "xmark.circle", role: handoff.actionCase == .runPending ? .primary : .neutral, perform: cancel))
        }
        if canCopyCommand {
            actions.append(ItemAction(HandoffsCopy.string("handoffs.action.copy_command"), symbol: "terminal", swipes: false, perform: copyCommand))
        }
        if canCopyPrompt {
            actions.append(ItemAction(HandoffsCopy.string("handoffs.action.copy_prompt"), symbol: "doc.on.doc", swipes: false, perform: copyPrompt))
        }
        if canStartSession {
            actions.append(ItemAction(HandoffsCopy.string("handoffs.action.start_session"), symbol: "play.circle", swipes: false, perform: startSession))
        }
        if canLaunch {
            actions.append(ItemAction(HandoffsCopy.string("handoffs.action.launch"), symbol: "play.circle", swipes: false, perform: launch))
        }
        if canRescope {
            actions.append(ItemAction(HandoffsCopy.string("handoffs.action.rescope"), symbol: "lock.open", swipes: false, perform: rescope))
        }
        if canCopyForRepo {
            actions.append(ItemAction(HandoffsCopy.string("handoffs.action.copy_for_repo"), symbol: "doc.on.doc", swipes: false, perform: copyForRepo))
        }
        // It starts a job at once: from the context menu only, never from a stray swipe.
        if canSendToAssistant {
            actions.append(ItemAction(HandoffsCopy.string("handoffs.action.send_to_assistant"), symbol: "paperplane", swipes: false, perform: sendToAssistant))
        }
        if canMessageAssistant {
            actions.append(ItemAction(AssistantCopy.string("assistant.action"), symbol: "paperplane", swipes: false, perform: messageAssistant))
        }
        // An open note is deleted from its context menu only: a swipe there clears it with Terminer.
        if canDelete {
            let swipes = handoff.state != .open || isLocal
            actions.append(ItemAction(CommonCopy.delete, symbol: "trash", role: .destructive, swipes: swipes) { delete() })
        }
        return actions
    }

    /// For the Élément menu and ⌘⌫ (ARCHITECTURE §4.1).
    var itemActions: ItemActions {
        var actions = ItemActions()
        if canMarkDone { actions.markDone = markDone }
        if canCopyCommand {
            actions.copyAsPrompt = copyCommand
        } else if canCopyPrompt {
            actions.copyAsPrompt = copyPrompt
        }
        if canDelete { actions.delete = { delete() } }
        return actions
    }
}

/// "Envoyer à l’assistant" and its toasts, shared by the list, the detail and "Confier à Claude".
@MainActor
enum HandoffAssistant {
    static func send(_ id: String, store: HandoffsStore, toasts: ToastCenter, created: Bool = false) async {
        do throws(APIError) {
            let sent = try await store.sendToAssistant(id)
            let message = sent.started
                ? HandoffsCopy.string("handoffs.toast.sent_to_assistant \(sent.job)")
                : HandoffsCopy.string("handoffs.toast.already_sent_to_assistant \(sent.job)")
            toasts.show(ToastItem(message, symbol: "paperplane.fill", symbolColor: .hub.statusOk, duration: 4))
        } catch {
            let reason = HandoffsCopy.assistantFailure(error)
            var message = reason ?? NoteErrors.toastMessage(error, dataFrom: store.state.fetchedAt)
            if created { message = HandoffsCopy.string("handoffs.toast.created_not_sent \(message)") }
            var retry: (@MainActor () -> Void)?
            if reason == nil, NoteErrors.isRetryable(error) {
                retry = { Task { await HandoffAssistant.send(id, store: store, toasts: toasts) } }
            }
            toasts.show(ToastItem(
                message, symbol: "exclamationmark.triangle.fill", symbolColor: .hub.statusAttention,
                actionTitle: CommonCopy.retry, duration: 6, action: retry))
        }
    }
}

extension HandoffsCopy {
    /// The hub's reasons a note cannot go to the assistant, which no retry changes.
    static func assistantFailure(_ error: APIError) -> String? {
        guard case .server(_, let code?, _) = error else { return nil }
        switch code {
        case "needs_repo": return string("handoffs.assistant.needs_repo")
        case "jobs_off": return string("handoffs.assistant.jobs_off")
        case "too_long": return string("handoffs.assistant.too_long")
        case "ops_scope": return string("handoffs.assistant.ops_scope")
        default: return nil
        }
    }
}

/// A write on a self-running note that is queued or running, held until it is confirmed.
struct HandoffGuard: Identifiable {
    enum Kind: Sendable {
        case cancel
        case delete
    }

    let kind: Kind
    let handoff: Handoff
    var id: String { handoff.id }
}

extension Handoff {
    /// A run is under way or about to start: cancelling or deleting the note does not stop it
    /// (DESIGN §6.6).
    var runMayStart: Bool {
        runsByItself && state == .open && (status == nil || status == .queued || status == .running)
    }

    /// An open plain note with no `owner/name` repo: no job, but a request in the assistant's chat.
    var canMessageAssistant: Bool {
        state == .open && !runsByItself && repo?.contains("/") != true
    }
}

extension View {
    /// "Ce handoff tourne (ou va tourner) sur windows…" before a self-running note is cancelled
    /// or deleted.
    func handoffGuardDialog(_ pending: Binding<HandoffGuard?>, confirmed: @escaping @MainActor (HandoffGuard) -> Void) -> some View {
        confirmationDialog(
            pending.wrappedValue.map(HandoffsCopy.guardTitle) ?? "",
            isPresented: Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } }),
            titleVisibility: .visible,
            presenting: pending.wrappedValue
        ) { item in
            Button(HandoffsCopy.guardAction(item), role: .destructive) { confirmed(item) }
            Button(HandoffsCopy.guardKeep(item), role: .cancel) {}
        } message: { item in
            Text(verbatim: HandoffsCopy.guardMessage(item))
        }
        .sensoryFeedback(.warning, trigger: pending.wrappedValue != nil) { _, shown in shown }
    }
}

extension HandoffsCopy {
    static func guardTitle(_ item: HandoffGuard) -> String {
        item.kind == .delete ? string("handoffs.delete.confirm.title") : string("handoffs.cancel.confirm.title")
    }

    static func guardAction(_ item: HandoffGuard) -> String {
        item.kind == .delete ? string("handoffs.delete.confirm.action") : string("handoffs.cancel.confirm.action")
    }

    static func guardKeep(_ item: HandoffGuard) -> String {
        item.kind == .delete ? CommonCopy.cancel : string("handoffs.cancel.confirm.keep")
    }

    static func guardMessage(_ item: HandoffGuard) -> String {
        let machine = machine(item.handoff.machine ?? "?")
        return item.kind == .delete
            ? string("handoffs.delete.confirm.message \(machine)")
            : string("handoffs.cancel.confirm.message \(machine)")
    }
}

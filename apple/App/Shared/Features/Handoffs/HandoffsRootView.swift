import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Handoffs: list, detail, edit, reply, new (DESIGN §6.6).
struct HandoffsRootView: View {
    let route: HandoffsRoute

    var body: some View {
        switch route {
        case .list: HandoffsListScreen()
        case .detail(let id): HandoffDetailScreen(id: id)
        case .new: NewHandoffSheet()
        case .sendToAssistant(let id): SendToAssistantSheet(item: .handoff(id: id))
        case .launch(let id): HandoffLaunchSheet(id: id)
        case .session(let id): HandoffSessionSheet(id: id)
        case .rerun(let id): HandoffRepoSheet(id: id, mode: .rerun)
        case .copyForRepo(let id): HandoffRepoSheet(id: id, mode: .copy)
        }
    }
}

/// The list and its note side by side when the system gives two panes (the open Duo held in
/// landscape), one pushed over the other otherwise (DESIGN §19.3). For a shell that hosts
/// Handoffs as the root of a tab or of a detail pane; pushed on a stack, `HandoffsRootView(.list)`
/// pushes `Route.handoffs(.detail)` instead, since a stack cannot hold another.
struct HandoffsPanes: View {
    @Binding var selection: String?

    var body: some View {
        AdaptivePanes(selection: $selection) {
            HandoffsListScreen(selection: $selection)
                .environment(\.handoffsInPanes, true)
        } detail: { id in
            HandoffDetailScreen(id: id)
        }
    }
}

/// Mock mode only, for screenshots until the shell reads `-HubRoute` and `-HubSheet`
/// (ARCHITECTURE §9.2); delete it then. `-HandoffsOpen <id>` pushes a note, `-HandoffsEdit 1`
/// opens it in edit mode with the body focused (the keyboard up; `-HandoffsEditFocus 0` keeps
/// it down), `-HandoffsEditTitle <text>`
/// replaces the draft's title, `-HandoffsConfirm delete|cancel` asks the guard question on a
/// self-running note, `-HandoffsNew 1` presents the form, `-HandoffsShowClosed 1` unfolds
/// Terminés and scrolls to it, `-HandoffsUndo <id>` marks a note done under the undo toast.
struct HandoffsDebugLaunch: ViewModifier {
    @Binding var showsClosed: Bool
    var scrollToClosed: @MainActor () -> Void = {}
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(HandoffsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @MainActor private static var done = false

    private static let isMock: Bool = {
        if case .mock = HubMode.from(arguments: ProcessInfo.processInfo.arguments) { return true }
        return false
    }()

    static let focusesEditor: Bool = {
        let defaults = UserDefaults.standard
        let focus = defaults.object(forKey: "HandoffsEditFocus") == nil || defaults.bool(forKey: "HandoffsEditFocus")
        return isMock && defaults.bool(forKey: "HandoffsEdit") && focus
    }()

    static let guardKind: HandoffGuard.Kind? = {
        guard isMock else { return nil }
        switch UserDefaults.standard.string(forKey: "HandoffsConfirm") {
        case "delete": return .delete
        case "cancel": return .cancel
        default: return nil
        }
    }()

    func body(content: Content) -> some View {
        content.task {
            guard case .mock = model.mode, !Self.done else { return }
            Self.done = true
            if store.state.value == nil { await store.refresh() }
            let defaults = UserDefaults.standard
            if defaults.bool(forKey: "HandoffsShowClosed") {
                showsClosed = true
                try? await Task.sleep(for: .milliseconds(600))
                scrollToClosed()
            }
            if let id = defaults.string(forKey: "HandoffsUndo") {
                store.perform(.done, on: id, toasts: toasts)
            }
            if let id = defaults.string(forKey: "HandoffsOpen") {
                if defaults.bool(forKey: "HandoffsEdit") {
                    store.beginEditing(id)
                    if let title = defaults.string(forKey: "HandoffsEditTitle") { store.editDrafts[id]?.title = title }
                }
                router.open(.handoffs(.detail(id: id)))
            } else if defaults.bool(forKey: "HandoffsNew") {
                router.open(.handoffs(.new))
            }
        }
    }
}

#Preview("Handoffs in panes") {
    @Previewable @State var selection: String? = "2026-11-26-fix-the-importer"
    HandoffsPanes(selection: $selection)
        .previewEnvironment()
}

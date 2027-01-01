import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Rappels: list, detail and form (DESIGN §6.5).
struct RemindersRootView: View {
    let route: RemindersRoute
    @Environment(AppModel.self) private var model

    var body: some View {
        // The tint is the only interactive colour (DESIGN §12.1), whatever the shell sets.
        content.tint(Color.hub.tint)
    }

    @ViewBuilder
    private var content: some View {
        switch route {
        case .list(let space):
            #if os(iOS)
            if RemindersDemo.mountsPanes(in: model) {
                // Over the placeholder shell's stack, which would keep the panes from splitting.
                Color.hubGroupedBackground
                    .fullScreenCover(isPresented: .constant(true)) {
                        RemindersDemoPanes(space: RemindersDemo.space(in: model) ?? space)
                    }
            } else {
                ReminderListView(space: RemindersDemo.space(in: model) ?? space, demo: RemindersDemo.start(in: model))
                    .modifier(RemindersDemo())
            }
            #else
            ReminderListView(space: space, demo: RemindersDemo.start(in: model))
                .modifier(RemindersDemo())
            #endif
        case .detail(let id):
            // A new id is a new screen: its "was shown" state must not carry over.
            ReminderDetailView(id: id).id(id).screenContext(type: "reminder", id: id)
        case .new(let space):
            // The space picker starts on the list's space, else the current scope (DESIGN §2.1).
            ReminderFormView(reminder: nil, space: space ?? model.scope.space ?? .perso)
        case .edit(let id):
            ReminderEditLoader(id: id)
        case .sendToAssistant(let id):
            SendToAssistantSheet(item: .reminder(id: id))
        }
    }
}

/// The list and its detail side by side when the system gives two panes (the unfolded Duo held
/// in landscape), the detail pushed otherwise (DESIGN §19.3, §19.4). For the shell to host as a
/// tab's or a pane's root, with the selection it owns; pushed on a stack, `.list` pushes
/// `Route.reminders(.detail)` instead, since a stack cannot hold another.
struct RemindersPanes: View {
    let space: Space?
    @Binding var selection: String?

    var body: some View {
        AdaptivePanes(selection: $selection) {
            ReminderListView(space: space, selection: $selection)
        } detail: { id in
            // A new id is a new screen: its "was shown" state must not carry over.
            ReminderDetailView(id: id, onClose: { selection = nil }).id(id).screenContext(type: "reminder", id: id)
        }
    }
}

/// The edit sheet once the reminder is known (a deep link can open it before the list loads).
private struct ReminderEditLoader: View {
    let id: String
    @Environment(RemindersStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?
    @State private var showsForm = false

    var body: some View {
        if let reminder = store.reminder(id: id) {
            if store.queued.contains(id), !showsForm {
                // Its waiting write would make this edit's `rev` stale (see `ReminderActions.offer`).
                // Checked on opening only: the form's own queued save must not swap it out.
                EmptyState(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", placement: .center)
                    .toolbar { closeButton }
            } else if reminder.editable {
                ReminderFormView(reminder: reminder, space: reminder.space)
                    .onAppear { showsForm = true }
            } else {
                EmptyState(RemindersCopy.string("reminders.detail.read_only"), symbol: "lock", placement: .center)
                    .toolbar { closeButton }
            }
        } else if let failure {
            EmptyState(failure, symbol: "questionmark.folder", placement: .center)
                .toolbar { closeButton }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task {
                    if store.state.value == nil { await store.refresh() }
                    guard store.reminder(id: id) == nil else { return }
                    do throws(APIError) {
                        _ = try await store.load(id: id)
                    } catch {
                        failure = RemindersErrors.message(error, lastSync: store.checkedAt)
                    }
                }
        }
    }

    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button { dismiss() } label: { Label(CommonCopy.close, systemImage: "xmark") }
        }
    }
}

/// Mock mode only, until the shell's `-HubRoute` and `-HubSheet` exist: `-HubRemindersDemo
/// detail:<id>`, `edit:<id>` or `new` opens that screen over the list; `past` starts with
/// Terminés open and scrolled to; `snooze:<id>` and `stop:<id>` start with that question up.
/// `-HubRemindersSpace pro|perso` filters the list as the Pro or Perso hub opens it, and
/// `-HubRemindersPanes 1` mounts `RemindersPanes` as the screen's root, as the shell will
/// (`detail:<id>` then selects into the pane; `delete:<id>` selects it, then deletes it from the
/// detail, which clears the selection). For screenshots; to be deleted once the shell has those
/// launch values and hosts `RemindersPanes`.
struct RemindersDemo: ViewModifier {
    enum Start: Equatable {
        case detail(String), edit(String), new, past, snooze(String), stop(String), delete(String)

        /// Asks the list's question once the list is loaded.
        @MainActor
        func prompt(_ prompts: ReminderPrompts, store: RemindersStore) {
            switch self {
            case .snooze(let id): prompts.choosingDate = store.reminder(id: id)
            case .stop(let id): prompts.stopping = store.reminder(id: id)
            default: break
            }
        }
    }

    @MainActor
    static func start(in model: AppModel) -> Start? {
        guard model.mode.isMock, let value = UserDefaults.standard.string(forKey: "HubRemindersDemo") else { return nil }
        let parts = value.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts.first, parts.count > 1 ? parts[1] : nil) {
        case ("detail", let id?): return .detail(id)
        case ("edit", let id?): return .edit(id)
        case ("new", _): return .new
        case ("past", _): return .past
        case ("snooze", let id?): return .snooze(id)
        case ("stop", let id?): return .stop(id)
        case ("delete", let id?): return .delete(id)
        default: return nil
        }
    }

    @MainActor
    static func space(in model: AppModel) -> Space? {
        guard model.mode.isMock else { return nil }
        switch UserDefaults.standard.string(forKey: "HubRemindersSpace") {
        case "pro": return .pro
        case "perso": return .perso
        default: return nil
        }
    }

    @MainActor
    static func mountsPanes(in model: AppModel) -> Bool {
        model.mode.isMock && UserDefaults.standard.bool(forKey: "HubRemindersPanes")
    }

    /// `HubClock` says mock mode pins it to the fixtures' instant; until the shell does it, a
    /// fixed mock clock is applied here so "aujourd'hui" agrees with the data.
    @MainActor
    static func pinClock(in model: AppModel) {
        if case .mock(let options) = model.mode, case .fixed(let date) = options.clock { HubClock.pin(at: date) }
    }

    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @State private var done = false

    func body(content: Content) -> some View {
        content.task {
            Self.pinClock(in: model)
            guard !done, let start = Self.start(in: model) else { return }
            done = true
            try? await Task.sleep(for: .milliseconds(600))
            switch start {
            case .detail(let id):
                #if os(macOS)
                router.showDetail(.reminders(.detail(id: id)))
                #else
                router.open(.reminders(.detail(id: id)))
                #endif
            case .edit(let id): router.open(.reminders(.edit(id: id)))
            case .new: router.open(.reminders(.new(space: .perso)))
            case .past, .snooze, .stop, .delete: break
            }
        }
    }
}

#if os(iOS)
/// Mock mode only: `RemindersPanes` with the selection the shell will own. Deleted with
/// `RemindersDemo`.
private struct RemindersDemoPanes: View {
    let space: Space?
    @Environment(AppModel.self) private var model
    @Environment(RemindersStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @State private var selection: String?
    @State private var started = false

    var body: some View {
        RemindersPanes(space: space, selection: $selection)
            .task {
                RemindersDemo.pinClock(in: model)
                guard !started else { return }
                started = true
                switch RemindersDemo.start(in: model) {
                case .detail(let id)?:
                    try? await Task.sleep(for: .milliseconds(600))
                    selection = id
                case .delete(let id)?:
                    try? await Task.sleep(for: .milliseconds(600))
                    selection = id
                    try? await Task.sleep(for: .milliseconds(900))
                    guard let reminder = store.reminder(id: id) else { return }
                    ReminderActions(store: store, toasts: toasts, router: router, prompts: ReminderPrompts(), reduceMotion: true)
                        .delete(reminder)
                default:
                    break
                }
            }
    }
}
#endif

#Preview {
    NavigationStack { RemindersRootView(route: .list(space: nil)) }
        .previewEnvironment()
}

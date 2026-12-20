import AppKit
import HubAPI
import HubCore
import HubDesign
import HubStore
import Observation
import SwiftUI

/// The menu bar extra's state beside the app model: the field, the rows cleared while their
/// undo toast runs, the clock of the countdowns, the refresh loop, the hot key and ⌥-click.
@Observable @MainActor
final class MenuBarController {
    /// The main window's scene id, `Window(ShellCopy.appName, id: "main")` in the shell (A7).
    static let mainWindowID = "main"
    /// The controller of the status item, once its label has started it.
    private(set) static weak var running: MenuBarController?

    let model: AppModel
    var query = ""
    private(set) var now = Date.now
    private(set) var isRefreshing = false
    /// Rows acted on: hidden at once, back on "Annuler" or a failed write.
    private(set) var cleared: Set<String> = []
    /// Cleared rows whose write waits in the outbox: shown again after the next good reload.
    @ObservationIgnored private var queued: Set<String> = []
    /// The workout's "Terminer" while its undo toast runs.
    private(set) var isFinishingWorkout = false
    /// What the snapshots show in place of the engines' live timers and workout, so a capture
    /// needs neither running.
    var timersOverride: TimerBoard?
    var workoutOverride: WorkoutEngine.Live?
    /// Whether the hot key could be registered; the field's hint shows only then.
    var isHotKeyRegistered = false
    private(set) var shortcut = GlobalHotKey.Shortcut.saved()

    @ObservationIgnored private var hotKey: GlobalHotKey?
    @ObservationIgnored private var clickMonitor: Any?
    @ObservationIgnored private var loops: [Task<Void, Never>] = []
    @ObservationIgnored private var openWindow: OpenWindowAction?
    /// The app that was frontmost when the hot key opened the popover, given back on close.
    @ObservationIgnored private var previousApp: NSRunningApplication?
    @ObservationIgnored private var openedMainWindow = false

    init(model: AppModel) {
        self.model = model
    }

    // MARK: - What the icon and the popover show

    var isPaired: Bool {
        if case .paired = model.pairing { return true }
        return false
    }

    var overview: Overview? { isPaired ? model.overview.state.value : nil }
    var timers: TimerBoard { timersOverride ?? model.timers.board }
    var workout: WorkoutEngine.Live? {
        isFinishingWorkout ? nil : workoutOverride ?? model.workout.live
    }

    var signal: MenuBarSignal {
        MenuBarSignal(overview: overview, timers: timers, now: now)
    }

    var hotKeyHint: String? {
        isHotKeyRegistered ? shortcut.display : nil
    }

    var attention: [AttentionItem] {
        (overview?.attention ?? []).filter { !cleared.contains($0.id) }
    }

    var remindersLater: [Reminder] {
        (overview?.today.remindersLater ?? []).filter { !cleared.contains(AttentionItem(menuBarReminder: $0).id) }
    }

    var meals: MealsToday? {
        overview?.today.meals.flatMap { $0.meals > 0 ? $0 : nil }
    }

    var today: LocalDay { LocalDay.today(now: now) }

    var quickReminder: QuickReminder.Parse {
        let clock = Calendar.hub.dateComponents([.hour, .minute], from: now)
        return QuickReminder.parse(query, today: today, now: LocalTime(hour: clock.hour ?? 0, minute: clock.minute ?? 0))
    }

    /// What the field finds among the overview's rows (the palette engine, A17, takes over at
    /// integration): the inbox, what runs, what is ready and today's reminders.
    var results: [AttentionItem] {
        let words = Self.fold(query).split(separator: " ").map(String.init)
        guard !words.isEmpty, let overview else { return [] }
        let pool = attention + overview.running + overview.ready + overview.news
            + remindersLater.map { AttentionItem(menuBarReminder: $0) }
        var seen: Set<String> = []
        return pool.filter { item in
            let haystack = Self.fold([item.title, item.ref ?? ""].joined(separator: " "))
            return words.allSatisfy(haystack.contains) && seen.insert(item.id).inserted
        }
        .prefix(8)
        .map { $0 }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .hub)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Lifetime

    /// From the status item's label, at launch: the scene's `openWindow`, the hot key, ⌥-click
    /// and the loops.
    func start(openWindow: OpenWindowAction) {
        self.openWindow = openWindow
        Self.running = self
        guard hotKey == nil else { return }
        let hotKey = GlobalHotKey(shortcut: shortcut) { [weak self] in self?.hotKeyPressed() }
        self.hotKey = hotKey
        isHotKeyRegistered = hotKey.isRegistered
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard event.modifierFlags.contains(.option), StatusItemButton.isStatusItemWindow(event.window) else { return event }
            MainActor.assumeIsolated { self?.showApp() }
            return nil
        }
        startLoops()
    }

    private func startLoops() {
        guard loops.isEmpty else { return }
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                await self?.reload()
                try? await Task.sleep(for: .seconds(5 * 60))
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                if !self.timers.isEmpty || self.workout != nil { self.now = .now }
            }
        })
    }

    private func hotKeyPressed() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        StatusItemButton.toggle()
    }

    /// The popover opened: a fresh clock, and the overview when it is older than a minute.
    func popoverAppeared() {
        startLoops()
        openedMainWindow = false
        now = .now
        let age = model.overview.state.fetchedAt.map { now.timeIntervalSince($0) } ?? .infinity
        if age > 60 { Task { await reload() } }
    }

    /// The popover closed: the field starts empty next time, and the app the hot key came
    /// from gets the focus back unless the main window was opened.
    func popoverDisappeared() {
        query = ""
        if let previousApp, !openedMainWindow { previousApp.activate() }
        previousApp = nil
    }

    func reload() async {
        guard isPaired else { return }
        await model.overview.refresh(scope: model.scope)
        now = .now
        if model.overview.state.error == nil, !queued.isEmpty {
            cleared.subtract(queued)
            queued.removeAll()
        }
    }

    /// "Actualiser": GitHub and the config repo (Azure DevOps refreshes from its PC), then the overview.
    func refresh() async {
        guard isPaired, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            _ = try await model.repository.client.send(Routes.refresh([.github, .notes]))
            model.toasts.show(ToastItem(CommonCopy.refreshedWorkLater, symbol: "arrow.clockwise", actionTitle: nil))
        } catch {
            showError(ErrorCase(menuBar: error))
        }
        await reload()
    }

    func setScope(_ scope: Scope) {
        guard isPaired, scope != model.scope else { return }
        model.scope = scope
        Task { await reload() }
    }

    // MARK: - Opening the main window

    /// The main window, brought forward when it is on screen or in the Dock, otherwise opened
    /// again through its scene.
    func showApp() {
        openedMainWindow = true
        if let window = NSApp.windows.first(where: { Self.isMainWindow($0) && ($0.isVisible || $0.isMiniaturized) }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow?(id: Self.mainWindowID)
        }
        NSApp.activate()
    }

    /// `Window(id: "main")` names its window "main"; a `WindowGroup(id: "main")` window is
    /// "main-AppWindow-1".
    static func isMainWindow(_ window: NSWindow) -> Bool {
        guard let identifier = window.identifier?.rawValue else { return false }
        return identifier == mainWindowID || identifier.hasPrefix("\(mainWindowID)-")
    }

    func open(_ item: AttentionItem) {
        let (list, detail) = item.menuBarRoutes
        model.router.reveal(detail ?? list, under: Place.parent(of: list))
        showApp()
    }

    func openToday() {
        model.router.reveal(.today(.inbox), under: .today)
        showApp()
    }

    func openMeals() {
        model.router.reveal(.meals(.day(nil)), under: .meals)
        showApp()
    }

    // MARK: - Row actions (DESIGN §4.3), each behind its undo toast

    func actions(for item: AttentionItem) -> [MenuBarAction] {
        var actions: [MenuBarAction] = []
        switch (item.kind, item.reason) {
        case (.reminder, .due):
            actions.append(MenuBarAction("menubar.action.done", symbol: "checkmark.circle", primary: true, key: "e") { [weak self] in
                self?.markDone(item)
            })
            actions.append(MenuBarAction("menubar.action.snooze", symbol: "moon.zzz", key: "s") { [weak self] in
                self?.snooze(item)
            })
        case (.pr, _) where item.tone == .attention:
            actions.append(MenuBarAction("menubar.action.ack", symbol: "bell.slash", primary: true, key: "a") { [weak self] in
                self?.acknowledge(item)
            })
            actions.append(MenuBarAction("menubar.action.snooze", symbol: "moon.zzz", key: "s") { [weak self] in
                self?.acknowledge(item, until: self?.today.adding(days: 1))
            })
        case (.build, .runFailed):
            actions.append(MenuBarAction("menubar.action.ack", symbol: "bell.slash", primary: true, key: "a") { [weak self] in
                self?.acknowledge(item)
            })
        default:
            break
        }
        // Return opens in the main window; O stays "open in the browser" (DESIGN §3.4).
        actions.append(MenuBarAction("menubar.action.open", symbol: "arrow.up.forward.app") { [weak self] in
            self?.open(item)
        })
        return actions
    }

    private func markDone(_ item: AttentionItem) {
        write(
            item, message: MenuBarCopy.string("menubar.toast.done"), symbol: "checkmark.circle.fill",
            endpoint: Routes.Reminders.done(item.itemID), label: MenuBarCopy.string("menubar.label.done \(item.title)")
        )
    }

    private func snooze(_ item: AttentionItem) {
        write(
            item, message: MenuBarCopy.string("menubar.toast.snoozed"), symbol: "moon.zzz.fill",
            endpoint: Routes.Reminders.snooze(item.itemID, until: "\(today.adding(days: 1)) 09:00"),
            label: MenuBarCopy.string("menubar.label.snoozed \(item.title)")
        )
    }

    private func acknowledge(_ item: AttentionItem, until: LocalDay? = nil) {
        let label = MenuBarCopy.string("menubar.label.acked \(item.ref ?? item.title)")
        if item.kind == .build {
            write(item, message: MenuBarCopy.string("menubar.toast.acked.run"), symbol: "bell.slash.fill", endpoint: Routes.Dev.ack(build: item.itemID), label: label)
        } else {
            write(
                item, message: MenuBarCopy.string("menubar.toast.acked.pr"), symbol: "bell.slash.fill",
                endpoint: Routes.Dev.ack(pr: item.itemID, AckRequest(until: until)), label: label
            )
        }
    }

    private func write<Response: Sendable>(_ item: AttentionItem, message: String, symbol: String, endpoint: Endpoint<Response>, label: String) {
        let id = item.id
        withAnimation(HubMotion.spring) { _ = cleared.insert(id) }
        model.toasts.show(ToastItem(
            message, symbol: symbol, symbolColor: .hub.tint,
            action: { [weak self] in withAnimation(HubMotion.spring) { _ = self?.cleared.remove(id) } },
            onExpire: { [weak self] in Task { await self?.send(endpoint, label: label, restoring: id) } }
        ))
    }

    private func send<Response: Sendable>(_ endpoint: Endpoint<Response>, label: String, restoring id: String) async {
        do {
            switch try await model.repository.send(endpoint, label: label) {
            case .sent:
                await reload()
                cleared.remove(id)
            case .queued:
                queued.insert(id)
                model.toasts.show(ToastItem(MenuBarCopy.string("menubar.toast.queued"), symbol: "tray.and.arrow.up"))
            }
        } catch {
            withAnimation(HubMotion.spring) { _ = cleared.remove(id) }
            showError(ErrorCase(menuBar: error))
        }
    }

    private func showError(_ failure: ErrorCase) {
        model.toasts.show(ToastItem(
            ErrorCopy.message(for: failure), symbol: ErrorCopy.symbol(for: failure), symbolColor: .hub.statusAttention
        ))
    }

    // MARK: - The field

    /// Return in the field: creates the reminder it reads, else opens the first result.
    func submit() -> Bool {
        guard isPaired else { return false }
        switch quickReminder {
        case .reminder(let reminder):
            create(reminder)
            return true
        case .missingTitle:
            return false
        case .notReminder:
            guard let first = results.first else { return false }
            open(first)
            return true
        }
    }

    private func create(_ reminder: QuickReminder) {
        let form = ReminderForm(title: reminder.title, on: reminder.on, space: model.scope.space)
        let label = MenuBarCopy.string("menubar.label.created \(reminder.title)")
        let key = UUID().uuidString.lowercased()
        let typed = query
        query = ""
        Task {
            do {
                if case .queued = try await model.repository.send(Routes.Reminders.create(form, idempotencyKey: key), label: label) {
                    model.toasts.show(ToastItem(MenuBarCopy.string("menubar.toast.queued"), symbol: "tray.and.arrow.up"))
                    return
                }
                model.toasts.show(ToastItem(MenuBarCopy.string("menubar.toast.created"), symbol: "bell.badge.fill", symbolColor: .hub.domainReminders))
                await reload()
            } catch {
                if query.isEmpty { query = typed }
                showError(ErrorCase(menuBar: error))
            }
        }
    }

    // MARK: - En cours

    func toggle(timer: KitchenTimer) {
        timer.isPaused ? model.timers.resume(timer.key) : model.timers.pause(timer.key)
    }

    func stop(timer: KitchenTimer) {
        timer.done ? model.timers.dismiss(timer.key) : model.timers.cancel(timer.key)
    }

    func addMinute(_ timer: KitchenTimer) {
        model.timers.addMinute(timer.key)
    }

    func toggleWorkout() {
        guard let workout else { return }
        workout.pausedRemaining == nil ? model.workout.pause() : model.workout.resume()
    }

    /// "Terminer" hides the row at once and ends the session when the toast expires.
    func finishWorkout() {
        guard workout != nil else { return }
        withAnimation(HubMotion.spring) { isFinishingWorkout = true }
        model.toasts.show(ToastItem(
            MenuBarCopy.string("menubar.toast.workout_finished"), symbol: "flag.checkered", symbolColor: .hub.domainSport,
            action: { [weak self] in withAnimation(HubMotion.spring) { self?.isFinishingWorkout = false } },
            onExpire: { [weak self] in
                self?.model.workout.finish()
                self?.workoutOverride = nil
                self?.isFinishingWorkout = false
            }
        ))
    }
}

/// A row action of the popover. `ItemAction` keeps its parts to `HubDesign`, so the popover
/// holds its own and hands `ItemAction`s to the context menu and the row keys.
struct MenuBarAction: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let isPrimary: Bool
    let key: KeyEquivalent?
    let perform: @MainActor () -> Void

    init(_ key: String, symbol: String, primary: Bool = false, key shortcut: KeyEquivalent? = nil, perform: @escaping @MainActor () -> Void) {
        id = key
        title = MenuBarCopy.string(String.LocalizationValue(key))
        self.symbol = symbol
        isPrimary = primary
        self.key = shortcut
        self.perform = perform
    }

    var itemAction: ItemAction {
        ItemAction(title, symbol: symbol, role: isPrimary ? .primary : .neutral, key: key, perform: perform)
    }

    /// "Fait (E)", the key named as on the Mac's menus.
    var helpText: String {
        guard let key else { return title }
        return "\(title) (\(String(key.character).uppercased()))"
    }
}

// The helpers below carry a `menuBar` prefix: they extend shared types from this folder, and a
// later item adding the same unprefixed name would otherwise break the build.

extension AttentionItem {
    /// A reminder of "Aujourd'hui", as a row the field can find.
    init(menuBarReminder reminder: Reminder) {
        self.init(kind: .reminder, itemID: reminder.id, space: reminder.space, title: reminder.title, reason: .unknown, tone: .quiet)
    }

    var menuBarStatus: ItemStatus { ItemStatus(workStatus) }

    /// The sidebar item and the detail the main window opens on.
    var menuBarRoutes: (list: Route, detail: Route?) {
        switch kind {
        case .pr: (.dev(.pullRequests), .dev(.pullRequest(id: itemID)))
        case .review: (.dev(.reviews), .dev(.review(id: itemID)))
        case .build: (.dev(.pipelines), .dev(.run(id: itemID)))
        case .issue: (.dev(.issues), .dev(.issue(id: itemID)))
        case .reminder: (.reminders(.list(space: space)), .reminders(.detail(id: itemID)))
        case .handoff: (.handoffs(.list), .handoffs(.detail(id: itemID)))
        case .task: (.tasks(.list), nil)
        case .prompt: (.sessions(.list), sessionID.map { .sessions(.transcript(id: $0, message: nil)) })
        case .deployment: (.dev(.pipelines), .dev(.deployment(id: itemID)))
        case .terminal: (.sessions(.list), .sessions(.transcript(id: sessionID ?? itemID, message: nil)))
        case .channel: (.settings(.section(.assistant)), nil)
        case .tool: (.settings(.tools), nil)
        case .unknown: (.today(.inbox), nil)
        }
    }
}

extension ErrorCase {
    init(menuBar error: APIError) {
        switch error {
        case .unauthorized, .notPaired: self = .unauthorized
        case .notFound: self = .notFound
        case .runsByItself: self = .runsByItself
        case .hostUnreachable: self = .hostUnreachable
        case .hostRefused(let detail): self = .hostRefused(detail: detail)
        case .nameTaken: self = .nameTaken
        case .changedElsewhere: self = .changedElsewhere
        case .tooLarge: self = .tooLarge
        case .invalid(let field, let detail): self = .invalid(field: field, detail: detail)
        case .rateLimited: self = .rateLimited
        case .upstream: self = .upstream(dataFrom: nil)
        case .server, .timedOut: self = .server(lastSync: nil)
        case .offline, .transport: self = error.isConnectivity ? .offline : .unknown
        default: self = .unknown
        }
    }

    init(menuBar error: any Error) {
        self = (error as? APIError).map { ErrorCase(menuBar: $0) } ?? .unknown
    }
}

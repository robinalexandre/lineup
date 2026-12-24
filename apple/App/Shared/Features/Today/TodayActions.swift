import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// A dialog a Today row asks for before its write (DESIGN §4.3: "Relancer", "Arrêter"; §6.5:
/// the choices of "Reporter").
enum TodayConfirmation: Identifiable, Hashable {
    case rerun(AttentionItem)
    case stopReminder(AttentionItem)
    case snoozeReminder(AttentionItem)

    var id: String {
        switch self {
        case .rerun(let item): "rerun:\(item.id)"
        case .stopReminder(let item): "stop:\(item.id)"
        case .snoozeReminder(let item): "snooze:\(item.id)"
        }
    }
}

/// The actions of a Today row (DESIGN §4.3): as swipes, in the context menu with their key, as
/// VoiceOver custom actions, and for the Mac's menus. A quick write takes the row away and waits
/// behind the undo toast; anything that needs a form opens its sheet; what only the item's own
/// screen can do (reply to a handoff) opens it.
@MainActor
struct TodayActions {
    /// Where an action sits in the Mac menus and the keyboard map (DESIGN §3.4).
    enum Slot {
        case markDone
        case acknowledge
        case park
        case snooze
        case open
        case delete
        case other
    }

    struct Action {
        let slot: Slot
        let title: String
        let symbol: String
        var role: ItemAction.Role = .neutral
        var key: KeyEquivalent?
        /// False for what sits in the context menu and VoiceOver's actions only (the mutes).
        var swipes = true
        let perform: @MainActor () -> Void

        var item: ItemAction {
            ItemAction(title, symbol: symbol, role: role, key: key, swipes: swipes, perform: perform)
        }

        /// Takes the row away without answering it: what a row that waits for an answer never
        /// offers (hub-api.md §5, `needs_answer`).
        var dismisses: Bool {
            switch slot {
            case .markDone, .acknowledge, .park, .snooze, .delete: true
            case .open, .other: false
            }
        }
    }

    let router: Router
    let overview: OverviewStore
    let toasts: ToastCenter
    /// Pro is locked: its rows offer nothing, and nothing runs on them. Read as an action runs, so
    /// a dialog or a "Réessayer" from before the lock does nothing after it.
    let isProLocked: @MainActor () -> Bool
    /// Opens a pushed route in the detail (the pane beside the list, or pushed on its stack);
    /// sheets and covers go through the router.
    var open: @MainActor (Route) -> Void
    /// Whether a reminder repeats, when it is known.
    var repeats: @MainActor (AttentionItem) -> Bool? = { _ in nil }
    /// A reminder's own hour, which "Reporter" keeps.
    var reminderTime: @MainActor (AttentionItem) -> LocalTime? = { _ in nil }
    /// Asks for a dialog.
    var confirm: @MainActor (TodayConfirmation) -> Void = { _ in }
    /// Called just before a row is taken away, so the selection can move to its neighbour.
    var willClear: @MainActor (AttentionItem) -> Void = { _ in }
    /// The same for several rows at once ("Tout marquer lu").
    var willClearAll: @MainActor ([AttentionItem]) -> Void = { _ in }
    /// Bumped after each write, for the light haptic.
    var onWrite: @MainActor () -> Void = {}

    private func isHidden(_ item: AttentionItem) -> Bool { item.space == .pro && isProLocked() }

    func leading(for item: AttentionItem) -> [ItemAction] {
        actions(for: item).leading.map(\.item)
    }

    func trailing(for item: AttentionItem) -> [ItemAction] {
        actions(for: item).trailing.map(\.item)
    }

    func all(for item: AttentionItem) -> [ItemAction] {
        let both = actions(for: item)
        return (both.leading + both.trailing).map(\.item)
    }

    /// The Mac menus' view of the focused row (A17 reads it).
    func itemActions(for item: AttentionItem) -> ItemActions {
        let both = actions(for: item)
        var result = ItemActions()
        for action in both.leading + both.trailing {
            let perform = action.perform
            switch action.slot {
            case .markDone: result.markDone = result.markDone ?? perform
            case .acknowledge: result.acknowledge = result.acknowledge ?? perform
            case .park: result.park = result.park ?? perform
            case .snooze: result.snooze = result.snooze ?? perform
            case .delete: result.delete = result.delete ?? perform
            case .open, .other: break
            }
        }
        return result
    }

    // MARK: The table of DESIGN §4.3

    /// A row that waits for an answer (a session's prompt, a run that asked, a deployment)
    /// keeps only what opens or answers it; with "Needs you", every row of "À traiter" about a
    /// repository or a computer also offers to mute its pushes, in the menu only.
    private func actions(for item: AttentionItem) -> (leading: [Action], trailing: [Action]) {
        guard !isHidden(item) else { return ([], []) }
        var both = kindActions(for: item)
        if item.needsAnswer || item.answeredElsewhere {
            both = (both.leading.filter { !$0.dismisses }, both.trailing.filter { !$0.dismisses })
        }
        // Only rows of À traiter carry a version (hub-api.md §5.1): the inbox the mutes are for.
        if overview.readsSynced, item.version != nil { both.trailing += muteActions(for: item) }
        // Any row of À traiter can be marked handled, whatever its own actions are: it comes
        // back when something new happens on it.
        if overview.canMarkHandled(item) { both.trailing.append(handledAction(for: item)) }
        return both
    }

    /// "Marquer comme traité": the row leaves behind the undo toast, on every device.
    private func handledAction(for item: AttentionItem) -> Action {
        quick(.other, .markHandled, on: item)
    }

    /// The Mac's visible button on a row of À traiter; nil where the row cannot be handled, or
    /// still waits for an answer: there it stays in the menu.
    func handle(_ item: AttentionItem) -> (@MainActor () -> Void)? {
        guard !isHidden(item), overview.canMarkHandled(item), !item.needsAnswer, !item.answeredElsewhere else { return nil }
        return { run(.markHandled, on: item) }
    }

    /// The label of that button.
    var handledTitle: String { TodayCopy.string("today.action.handled") }

    /// "Couper les notifications de widgets" / "… de mac", or "Réactiver…" once muted: the row
    /// stays in Today, its pushes stop on every device (hub-api.md §5.1).
    private func muteActions(for item: AttentionItem) -> [Action] {
        let settings = overview.needsYouSettings
        var found: [Action] = []
        if let repo = item.repo, !repo.isEmpty {
            let muted = settings?.mutes(repo: repo) ?? (item.muted && item.machine == nil)
            found.append(muteAction(name: repo, muted: muted) { await overview.setMuted(repo: repo, !muted) })
        }
        if let machine = item.machine, !machine.isEmpty {
            let muted = settings?.mutes(machine: machine) ?? (item.muted && item.repo == nil)
            found.append(muteAction(name: machine, muted: muted) { await overview.setMuted(machine: machine, !muted) })
        }
        return found
    }

    private func muteAction(name: String, muted: Bool, perform: @escaping @MainActor () async -> Void) -> Action {
        Action(
            slot: .other,
            title: muted ? TodayCopy.string("today.action.unmute \(name)") : TodayCopy.string("today.action.mute \(name)"),
            symbol: muted ? "bell" : "bell.slash", swipes: false
        ) {
            Task { @MainActor in await perform() }
        }
    }

    private func kindActions(for item: AttentionItem) -> (leading: [Action], trailing: [Action]) {
        switch item.kind {
        case .pr:
            if item.tone == .attention {
                return (
                    [sheet(.acknowledge, "today.action.acknowledge", "eye.slash", key: "a", .dev(.ackPullRequest(id: item.itemID)), primary: true)],
                    [
                        // The ack sheet carries the "until" date; DevRoute has no way yet to open it
                        // on that field (reported to A7 and A9).
                        sheet(.snooze, "today.action.snooze", "clock.arrow.circlepath", key: "s", .dev(.ackPullRequest(id: item.itemID))),
                        sheet(.park, "today.action.park", "moon", key: "p", .dev(.park(pullRequest: item.itemID))),
                        // A red CI is diagnosed, the rest fixed (DESIGN §6.3).
                        delegate(item, kind: .pr, mode: item.hasFailingCI ? .diagnose : .fix),
                    ])
            }
            let read = item.unread || isNews(item) ? [quick(.markDone, .markRead, on: item, primary: true)] : []
            // A merged or closed PR: reading it ends its record, so nothing else is offered.
            if item.reason == .merged || item.reason == .closed { return (read, []) }
            // A followed PR whose review is asked: the review request's own delegation.
            var review = item.reason == .reviewRequested ? [delegate(item, kind: .pr, mode: .review)] : []
            if item.hasFailingCI { review.append(diagnose(item)) }
            return (
                read,
                review + [
                    sheet(.park, "today.action.park", "moon", key: "p", .dev(.park(pullRequest: item.itemID))),
                    quick(.delete, .unfollow, on: item),
                ])
        case .review:
            return (
                [openAction(item, primary: true)],
                [delegate(item, kind: .review, mode: .review)])
        case .build:
            switch item.reason {
            case .runFailed:
                var trailing: [Action] = []
                // A host action: never offline, and the hub cannot reach Azure DevOps's runs (409).
                if item.host != .ado, overview.state.error?.isConnectivity != true {
                    trailing.append(Action(slot: .other, title: TodayCopy.string("today.action.rerun"), symbol: "arrow.clockwise") {
                        confirm(.rerun(item))
                    })
                }
                trailing.append(delegate(item, kind: .build, mode: .diagnose))
                return ([quick(.acknowledge, .acknowledgeRun, on: item, primary: true)], trailing)
            case .running:
                return ([], [])
            default:
                return ([quick(.markDone, .markRead, on: item, primary: true)], [])
            }
        case .issue:
            return (
                item.unread || isNews(item) || item.reason == .commented || item.reason == .updated
                    ? [quick(.markDone, .markRead, on: item, primary: true)] : [],
                [quick(.delete, .unfollow, on: item)])
        case .reminder:
            let repeating = repeats(item)
            var trailing = [
                Action(slot: .snooze, title: TodayCopy.string("today.action.snooze"), symbol: "clock.arrow.circlepath", key: key(.snooze)) {
                    confirm(.snoozeReminder(item))
                },
            ]
            switch repeating {
            case true?:
                trailing.append(Action(slot: .delete, title: TodayCopy.string("today.action.stop"), symbol: "stop.circle", role: .destructive) {
                    confirm(.stopReminder(item))
                })
            case false?:
                trailing.append(quick(.delete, .reminderDelete, on: item))
            case nil:
                // Unknown until Rappels answers: "Supprimer" would end a repeating reminder for good.
                break
            }
            return ([quick(.markDone, .reminderDone, on: item, primary: true, repeating: repeating == true)], trailing)
        case .handoff:
            if item.reason == .running {
                return ([], [quick(.delete, .handoffCancel, on: item)])
            }
            var trailing: [Action] = []
            if item.reason == .needsYou, let route = TodayMapping.route(for: item) {
                // The reply composer lives in the handoff's own screen (A11); there is no reply sheet.
                trailing.append(Action(slot: .other, title: TodayCopy.string("today.action.reply"), symbol: "arrowshape.turn.up.left") {
                    open(route)
                })
            }
            trailing.append(quick(.delete, .handoffCancel, on: item))
            return ([quick(.markDone, .handoffDone, on: item, primary: true)], trailing)
        case .task:
            return (
                [quick(.markDone, .skipTask, on: item, primary: true)],
                [quick(.delete, .cancelTask, on: item)])
        case .prompt:
            // Answered on its session's card, which shows the command and the risk first (§8.4).
            guard let route = TodayMapping.route(for: item) else { return ([], []) }
            return (
                [Action(slot: .open, title: TodayCopy.string("today.action.reply"), symbol: "arrowshape.turn.up.left", role: .primary) {
                    open(route)
                }],
                [])
        case .deployment:
            return ([openAction(item, primary: true)], [])
        case .terminal:
            // Answered in its terminal, never here: the row only opens the session to read it.
            return ([openAction(item, primary: true)], [])
        case .channel:
            // Nothing to answer here: the row opens Settings, where the chat says what to do.
            return ([openAction(item, primary: true)], [])
        case .tool:
            // Never answered from the row: the exact text is read first, in Connected tools (§39).
            return ([openAction(item, primary: true)], [])
        case .unknown:
            guard TodayMapping.route(for: item) != nil else { return ([], []) }
            return ([openAction(item, primary: true)], [])
        }
    }

    /// A row of "Nouveautés": what "Marquer comme lu" is for, whatever its unread flag says.
    private func isNews(_ item: AttentionItem) -> Bool {
        overview.state.value?.news.contains { $0.id == item.id } == true
    }

    // MARK: Building blocks

    private func quick(
        _ slot: Slot, _ action: OverviewStore.QuickAction, on item: AttentionItem, primary: Bool = false,
        repeating: Bool = false
    ) -> Action {
        let role: ItemAction.Role = primary ? .primary : Self.isDestructive(action) ? .destructive : .neutral
        return Action(
            slot: slot, title: title(action, item: item, repeating: repeating), symbol: symbol(action), role: role, key: key(slot)
        ) {
            run(action, on: item, repeating: repeating)
        }
    }

    private func sheet(
        _ slot: Slot, _ title: String.LocalizationValue, _ symbol: String, key: KeyEquivalent?, _ route: Route,
        primary: Bool = false
    ) -> Action {
        Action(slot: slot, title: TodayCopy.string(title), symbol: symbol, role: primary ? .primary : .neutral, key: key) {
            router.open(route)
        }
    }

    /// The in-app detail. No "O" key: DESIGN §3.4 gives O to the browser, and an overview item
    /// carries no URL yet (reported to B8).
    private func openAction(_ item: AttentionItem, primary: Bool) -> Action {
        Action(slot: .open, title: CommonCopy.open, symbol: "arrow.forward.circle", role: primary ? .primary : .neutral) {
            if let route = TodayMapping.route(for: item) { open(route) }
        }
    }

    private func diagnose(_ item: AttentionItem) -> Action {
        Action(slot: .other, title: DevCopy.string("dev.action.diagnose"), symbol: "sparkles") {
            router.open(.dev(.delegate(HandoffDraftRequest.About(kind: .pr, id: item.itemID), mode: .diagnose)))
        }
    }

    private func delegate(_ item: AttentionItem, kind: HandoffDraftRequest.AboutKind, mode: HandoffDraftRequest.Mode) -> Action {
        Action(slot: .other, title: TodayCopy.string("today.action.delegate"), symbol: "sparkles") {
            router.open(.dev(.delegate(HandoffDraftRequest.About(kind: kind, id: item.itemID), mode: mode)))
        }
    }

    private func key(_ slot: Slot) -> KeyEquivalent? {
        switch slot {
        case .markDone: "e"
        case .acknowledge: "a"
        case .park: "p"
        case .snooze: "s"
        case .open, .delete, .other: nil
        }
    }

    // MARK: Running a quick write

    func run(_ action: OverviewStore.QuickAction, on item: AttentionItem, repeating: Bool = false) {
        guard !isHidden(item), overview.canHide(item, for: action) else { return }
        // "Marquer comme lu" keeps the row in place everywhere but "Nouveautés", so the selection
        // stays on it.
        let leaves = !action.onlyMarksRead || overview.state.value?.news.contains { $0.id == item.id } == true
        if leaves { willClear(item) }
        overview.hide(item, for: action)
        onWrite()
        toasts.show(
            ToastItem(
                toast(action, item: item, repeating: repeating), symbol: "checkmark.circle.fill", symbolColor: .hub.statusOk,
                action: { overview.unhide(item, for: action) },
                onExpire: { Task { @MainActor in await commit(action, on: item, repeating: repeating) } }))
    }

    private func commit(_ action: OverviewStore.QuickAction, on item: AttentionItem, repeating: Bool) async {
        do throws(APIError) {
            let outcome = try await overview.send(action, for: item)
            // Never over a live undo toast: showing one would send that toast's write early.
            if outcome == .queued, toasts.current == nil {
                toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", symbolColor: .secondary))
            }
        } catch {
            await failed(error) { run(action, on: item, repeating: repeating) }
        }
    }

    /// A write that did not go through: its rows are back, the toast says why and offers to try
    /// again when that can work.
    private func failed(_ error: APIError, retry: @escaping @MainActor () -> Void) async {
        let message = TodayMapping.writeFailure(error)
        let symbol = "exclamationmark.triangle.fill"
        if Self.retriesWrite(error) {
            showWhenFree(
                ToastItem(
                    message, symbol: symbol, symbolColor: .hub.statusAttention, actionTitle: CommonCopy.retry,
                    action: retry))
        } else {
            showWhenFree(ToastItem(message, symbol: symbol, symbolColor: .hub.statusAttention))
        }
        // Closed or changed elsewhere: the next overview shows it as it is now.
        switch error {
        case .notFound, .changedElsewhere: await overview.refresh()
        default: break
        }
    }

    // MARK: "Tout marquer lu"

    /// The rows of a "Nouveautés" list that "Tout marquer lu" reads; the header offers it only
    /// when there is one.
    static func readableNews(_ items: [AttentionItem]) -> [AttentionItem] {
        items.filter(OverviewStore.readsInBulk)
    }

    /// The header of "Nouveautés": every PR, issue and run row listed leaves at once behind one
    /// undo toast, then one write reads them all. Rows that arrive meanwhile stay unread.
    func markAllNewsRead(_ items: [AttentionItem]) {
        let readable = Self.readableNews(items).filter { !isHidden($0) && overview.canHide($0, for: .markRead) }
        guard !readable.isEmpty else { return }
        willClearAll(readable)
        let taken = overview.hideNews(readable)
        onWrite()
        toasts.show(
            ToastItem(
                TodayCopy.string("today.toast.news_read"), symbol: "checkmark.circle.fill", symbolColor: .hub.statusOk,
                action: { overview.unhideNews(taken) },
                onExpire: { Task { @MainActor in await commitNewsRead(taken) } }))
    }

    private func commitNewsRead(_ items: [AttentionItem]) async {
        do throws(APIError) {
            let outcome = try await overview.sendNewsRead(items, label: TodayCopy.sectionName(.news))
            if outcome == .queued, toasts.current == nil {
                toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", symbolColor: .secondary))
            }
        } catch {
            await failed(error) { markAllNewsRead(items) }
        }
    }

    /// Whether sending the same write again can work (DESIGN §10): not after a 404, a 401, a 409
    /// or a 422.
    static func retriesWrite(_ error: APIError) -> Bool {
        ErrorCopy.isRetryable(TodayMapping.errorCase(error, dataFrom: nil))
    }

    /// Shows a toast once the live one has ended: replacing an undo toast would send its write
    /// before its five seconds.
    func showWhenFree(_ item: ToastItem) {
        guard toasts.current != nil else {
            toasts.show(item)
            return
        }
        let toasts = toasts
        Task { @MainActor in
            while toasts.current != nil {
                try? await Task.sleep(for: .milliseconds(200))
            }
            toasts.show(item)
        }
    }

    /// After "Relancer" was confirmed.
    func rerun(_ item: AttentionItem) {
        guard !isHidden(item) else { return }
        onWrite()
        Task { @MainActor in
            do throws(APIError) {
                try await overview.rerun(item)
                showWhenFree(ToastItem(TodayCopy.string("today.toast.rerun"), symbol: "arrow.clockwise", symbolColor: .hub.statusPending))
            } catch {
                showWhenFree(
                    ToastItem(
                        TodayMapping.writeFailure(error), symbol: "exclamationmark.triangle.fill",
                        symbolColor: .hub.statusAttention))
            }
        }
    }

    // MARK: Words and symbols

    private static func isDestructive(_ action: OverviewStore.QuickAction) -> Bool {
        switch action {
        case .reminderDelete, .reminderStop, .unfollow, .cancelTask, .handoffCancel: true
        default: false
        }
    }

    private func title(_ action: OverviewStore.QuickAction, item: AttentionItem, repeating: Bool) -> String {
        switch action {
        case .reminderDone: repeating ? TodayCopy.string("today.action.done_today") : CommonCopy.done
        case .reminderStop: TodayCopy.string("today.action.stop")
        case .reminderSnooze: TodayCopy.string("today.action.snooze")
        case .reminderDelete: CommonCopy.delete
        case .markRead: TodayCopy.string("today.action.read")
        case .acknowledgeRun: TodayCopy.string("today.action.acknowledge")
        case .skipTask: TodayCopy.string("today.action.skip")
        case .cancelTask, .handoffCancel: CommonCopy.cancel
        case .handoffDone: TodayCopy.string("today.action.finish")
        case .unfollow: TodayCopy.string("today.action.unfollow")
        case .markHandled: TodayCopy.string("today.action.handled")
        }
    }

    private func symbol(_ action: OverviewStore.QuickAction) -> String {
        switch action {
        case .reminderDone, .handoffDone: "checkmark.circle"
        case .reminderStop: "stop.circle"
        case .reminderSnooze: "clock.arrow.circlepath"
        case .reminderDelete: "trash"
        case .markRead: "envelope.open"
        case .acknowledgeRun: "eye.slash"
        case .skipTask: "forward.end"
        case .cancelTask, .handoffCancel: "xmark.circle"
        case .unfollow: "eye.slash"
        // Not a tick: beside "Attend ton accord" it would read as an approval.
        case .markHandled: "archivebox"
        }
    }

    private func toast(_ action: OverviewStore.QuickAction, item: AttentionItem, repeating: Bool) -> String {
        switch action {
        case .reminderDone: TodayCopy.string(repeating ? "today.toast.done_today" : "today.toast.done")
        case .reminderStop: TodayCopy.string("today.toast.stopped")
        case .reminderSnooze(let on): Self.snoozedToast(on)
        case .reminderDelete: TodayCopy.string("today.toast.deleted")
        case .markRead: TodayCopy.string("today.toast.read")
        case .acknowledgeRun: TodayCopy.string("today.toast.acknowledged")
        case .skipTask: TodayCopy.string("today.toast.skipped")
        case .cancelTask: TodayCopy.string("today.toast.task_canceled")
        case .handoffDone: TodayCopy.string("today.toast.handoff_done")
        case .handoffCancel: TodayCopy.string("today.toast.handoff_canceled")
        case .unfollow: TodayCopy.string(item.kind == .issue ? "today.toast.unfollowed_issue" : "today.toast.unfollowed_pr")
        case .markHandled: TodayCopy.string("today.toast.handled")
        }
    }

    // MARK: Reporter (DESIGN §6.5)

    enum SnoozeChoice {
        case tomorrow
        case nextMonday
    }

    func snooze(_ item: AttentionItem, _ choice: SnoozeChoice) {
        run(.reminderSnooze(on: Self.snoozeMoment(choice, keeping: reminderTime(item))), on: item)
    }

    /// `YYYY-MM-DD HH:MM`: the chosen day, at the reminder's own hour, or 9 h, the reminders'
    /// default hour, for one with no time.
    static func snoozeMoment(_ choice: SnoozeChoice, keeping time: LocalTime?, now: Date = HubClock.now) -> String {
        let today = LocalDay.today(now: now)
        let day = switch choice {
        case .tomorrow: today.adding(days: 1)
        case .nextMonday: today.adding(days: daysToNextMonday(from: today))
        }
        return "\(day.description) \((time ?? LocalTime(hour: 9, minute: 0)).description)"
    }

    /// "Rappel reporté à demain à 19 h 30", "… à lundi à 9 h", or "Rappel reporté : le 7 déc.
    /// à 9 h" a week on: the moment actually written, worded like the sentence's next reminder.
    static func snoozedToast(_ moment: String, now: Date = HubClock.now, timeZone: TimeZone = .current) -> String {
        guard let parsed = LocalMoment(moment), let date = parsed.date(in: timeZone) else {
            return TodayCopy.string("today.toast.snoozed")
        }
        // "19 h 30" never breaks across lines in the toast.
        let when = TodaySentence.when(date, now: now, timeZone: timeZone)
            .replacingOccurrences(of: #"(\d) h"#, with: "$1\u{00A0}h", options: .regularExpression)
            .replacingOccurrences(of: #"h (\d)"#, with: "h\u{00A0}$1", options: .regularExpression)
        let withinWeek = (0...6).contains(LocalDay(now, in: timeZone).days(until: parsed.day))
        return withinWeek
            ? TodayCopy.string("today.toast.snoozed_to \(when)")
            : TodayCopy.string("today.toast.snoozed_on \(when)")
    }

    /// 1 to 7: a Monday goes to the Monday after.
    static func daysToNextMonday(from day: LocalDay) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let start = calendar.date(from: day.components) else { return 7 }
        let weekday = calendar.component(.weekday, from: start)
        let days = (9 - weekday) % 7
        return days == 0 ? 7 : days
    }

    // MARK: Dialogs

    static func confirmationTitle(_ confirmation: TodayConfirmation?) -> String {
        switch confirmation {
        case .rerun(let item): TodayCopy.string("today.confirm.rerun \(item.title)")
        case .stopReminder(let item): TodayCopy.string("today.confirm.stop \(item.title)")
        case .snoozeReminder(let item): TodayCopy.string("today.confirm.snooze \(item.title)")
        case nil: ""
        }
    }

    @ViewBuilder
    func confirmationButtons(_ confirmation: TodayConfirmation) -> some View {
        switch confirmation {
        case .rerun(let item):
            Button(TodayCopy.string("today.action.rerun")) { rerun(item) }
        case .stopReminder(let item):
            Button(TodayCopy.string("today.action.stop"), role: .destructive) {
                run(.reminderStop, on: item, repeating: true)
            }
        case .snoozeReminder(let item):
            Button(TodayCopy.string("today.snooze.tomorrow")) { snooze(item, .tomorrow) }
            Button(TodayCopy.string("today.snooze.next_monday")) { snooze(item, .nextMonday) }
            Button(TodayCopy.string("today.snooze.pick")) { router.open(.reminders(.edit(id: item.itemID))) }
        }
        Button(CommonCopy.cancel, role: .cancel) {}
    }
}

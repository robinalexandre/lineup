import Foundation
import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Runs what a palette or Recherche result says. Writes are optimistic and wait behind the undo
/// toast (DESIGN §4.4); a write that cannot reach the server goes to the outbox.
@MainActor
enum PalettePerformer {
    static func perform(_ command: PaletteCommand, model: AppModel, openURL: OpenURLAction) {
        switch command {
        case .open(let route):
            SearchNavigation.go(to: route, model: model)
        case .scope(let scope):
            model.scope = scope
        case .refresh:
            Task { await refreshEverything(model) }
        case .showShortcuts:
            SearchNavigation.go(to: .sessions(.list), model: model)
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                SessionShortcutBus.post(.help)
            }
        case .createReminder(let reminder):
            Task { await create(reminder, model: model) }
        case .startTimer(let timer):
            start(timer, model: model)
        case .searchSessions(let text):
            SearchNavigation.go(to: .sessions(.search(query: text)), model: model)
        case .openWeb(let link):
            if let url = URL(string: link) { openURL(url) }
        case .copyLink(let text), .copyCommand(let text):
            copy(text)
            model.toasts.show(ToastItem(CommonCopy.copied, symbol: "doc.on.doc"))
        case .reminderDone(let id, let title):
            if let reminder = model.reminders.reminder(id: id) {
                staged(.done(stop: false), on: reminder, message: SearchCopy.string("search.toast.done"), symbol: "checkmark", model: model)
            } else {
                later(SearchCopy.string("search.toast.done"), symbol: "checkmark", model: model) { () async throws(APIError) in
                    try await send(Routes.Reminders.done(id), label: title, model: model)
                }
            }
        case .reminderSnooze(let id, let title):
            let tomorrow = LocalMoment(day: HubClock.today(in: .current).adding(days: 1), time: LocalTime(hour: 9, minute: 0))
            if let reminder = model.reminders.reminder(id: id) {
                staged(
                    .snooze(tomorrow.description), on: reminder, message: SearchCopy.string("search.toast.snoozed"),
                    symbol: "clock.arrow.circlepath", model: model)
            } else {
                later(SearchCopy.string("search.toast.snoozed"), symbol: "clock.arrow.circlepath", model: model) { () async throws(APIError) in
                    try await send(Routes.Reminders.snooze(id, until: tomorrow.description), label: title, model: model)
                }
            }
        case .copyPrompt(let about, let mode):
            Task { await copyPrompt(about: about, mode: mode, model: model) }
        case .showActions:
            break
        }
    }

    /// Drafts the handoff (nothing is written on the server) and copies its prompt.
    private static func copyPrompt(about: HandoffDraftRequest.About, mode: HandoffDraftRequest.Mode, model: AppModel) async {
        do throws(APIError) {
            let draft = try await model.repository.client.send(Routes.Handoffs.draft(HandoffDraftRequest(about: about, mode: mode)))
            copy(draft.prompt)
            model.toasts.show(ToastItem(SearchCopy.string("search.toast.prompt_copied"), symbol: "doc.on.doc"))
        } catch {
            fail(error, model: model) { Task { await copyPrompt(about: about, mode: mode, model: model) } }
        }
    }

    /// ⌘R and "Actualiser": GitHub and the config repo on the server, then every list shown.
    /// Azure DevOps is never refreshed from the app (DESIGN §4.4).
    static func refreshEverything(_ model: AppModel) async {
        _ = try? await model.repository.client.send(Routes.refresh([.github, .notes, .kb]))
        await model.overview.refresh()
        await model.dev.refresh()
        await model.reminders.refresh()
        await model.handoffs.refresh()
        await model.tasks.refresh()
        await model.guides.refresh()
        await model.sessions.refresh()
        await model.knowledge.refresh()
        await model.meals.refresh()
        model.toasts.show(ToastItem(CommonCopy.refreshedWorkLater, symbol: "checkmark"))
    }

    private static func create(_ reminder: PaletteReminder, model: AppModel) async {
        let form = ReminderForm(title: reminder.title, on: reminder.on, space: model.scope.space ?? .perso)
        let when = reminder.when(today: HubClock.today(in: .current))
        do throws(APIError) {
            let result = try await model.repository.send(
                Routes.Reminders.create(form, idempotencyKey: UUID().uuidString), label: reminder.title
            )
            switch result {
            case .sent:
                model.toasts.show(ToastItem(SearchCopy.format("search.toast.reminder_created \(when)"), symbol: "bell.badge"))
            case .queued:
                model.toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath"))
            }
            await model.reminders.refresh()
            await model.overview.refresh()
        } catch {
            fail(error, model: model) { Task { await create(reminder, model: model) } }
        }
    }

    private static func start(_ timer: PaletteTimer, model: AppModel) {
        let label = timer.label ?? SearchCopy.string("search.timer.default")
        let key = "palette-\(UUID().uuidString.prefix(8))"
        if model.timers.start(key: key, label: label, guide: "", seconds: TimeInterval(timer.seconds)) != nil {
            model.toasts.show(ToastItem(SearchCopy.format("search.toast.timer \(Formatters.duration(timer.seconds))"), symbol: "timer"))
        } else {
            SearchNavigation.go(to: .timers(.board), model: model)
        }
    }

    /// A reminder the list holds changes on its row at once, like a row action (DESIGN §4.5):
    /// "Annuler" takes it back, the toast's end sends it, a refusal puts the row back with the
    /// one-line toast of a write taken back.
    private static func staged(_ write: ReminderWrite, on reminder: Reminder, message: String, symbol: String, model: AppModel) {
        let store = model.reminders
        store.stage(write, on: reminder)
        model.toasts.show(ToastItem(message, symbol: symbol, action: { store.unstage(reminder.id) }, onExpire: {
            Task {
                do throws(APIError) {
                    if case .queued = try await store.commit(write, on: reminder) {
                        model.toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath"))
                    }
                    await model.overview.refresh()
                } catch {
                    if error != .cancelled {
                        model.repository.rollbacks.report(Rollback(label: RemindersCopy.outboxLabel(reminder.title), error: error))
                    }
                }
            }
        }))
    }

    /// Shows the undo toast; the write is sent when it expires, dropped on "Annuler". For a
    /// reminder the list does not hold yet, so there is no row to change first.
    private static func later(
        _ message: String, symbol: String, model: AppModel,
        write: @escaping @MainActor () async throws(APIError) -> Void
    ) {
        model.toasts.show(ToastItem(message, symbol: symbol, action: {}, onExpire: {
            Task {
                do throws(APIError) {
                    try await write()
                    await model.reminders.refresh()
                    await model.overview.refresh()
                } catch {
                    fail(error, model: model, retry: nil)
                }
            }
        }))
    }

    private static func send<Response: Sendable>(_ endpoint: Endpoint<Response>, label: String, model: AppModel) async throws(APIError) {
        if case .queued = try await model.repository.send(endpoint, label: label) {
            model.toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath"))
        }
    }

    private static func fail(_ error: APIError, model: AppModel, retry: (@MainActor () -> Void)?) {
        model.toasts.show(ToastItem(
            SearchCopy.errorMessage(error), symbol: "exclamationmark.triangle.fill", symbolColor: .hub.statusAttention,
            actionTitle: CommonCopy.retry, action: retry
        ))
    }

    private static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

/// The one place a result moves the app.
@MainActor
enum SearchNavigation {
    static func go(to route: Route, model: AppModel) {
        model.router.open(route)
    }
}

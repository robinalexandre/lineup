import Foundation
import HubAPI
import HubCore
import HubFixtures
import Testing
@testable import HubStore

/// The screens moved to `Repository.mutate` in #451: each one's change, what the hub's answer
/// leaves, and what a refusal or an offline write puts back. The App target has no test bundle,
/// so the screens' own steps are rebuilt here from the same model helpers they call.
@Suite("Optimistic screens")
@MainActor
struct OptimisticScreensTests {
    final class Board {
        var commands: [RemoteCommand] = []
        var pending: [RemotePrompt] = []
        var followUps: [FollowUp] = []
        var reported: [Rollback] = []
    }

    func repository() -> (Repository, MockHubClient) {
        var options = MockOptions.fixed
        options.latency = .zero
        let client = MockHubClient(options: options)
        let stores = HubStores(location: .temporary(), keychain: KeychainStore(storage: MemorySecretStorage()))
        return (Repository(client: client, stores: stores), client)
    }

    let at = Date(timeIntervalSince1970: 1_800_000_000)
    let message = RemoteSend(sessionID: "s1", text: "Lance les tests")

    // MARK: Sessions: send

    /// `SessionsRemoteStore.send`: the message shows queued at once, then the hub's copy takes
    /// its place, once.
    @Test("A message shows at once and the hub's copy replaces it")
    func sendSettles() async {
        let (repository, _) = repository()
        let board = Board()
        let shown = RemoteCommand.shown(message, machine: "mac", key: "k1", at: at)
        let hub = RemoteCommand(id: "c9", machine: "mac", sessionID: "s1", text: "Lance les tests", state: .queued)
        var shownBeforeAnswer: [RemoteCommand] = []
        let outcome: OptimisticOutcome<RemoteCommandAnswer> = await repository.mutate(
            "Message", reports: false,
            apply: { board.commands = board.commands.upserting(shown) },
            rollback: { board.commands.removeAll { $0.id == shown.id } },
            settle: { board.commands = board.commands.upserting($0.command, replacing: shown.id) }
        ) { () async throws(APIError) -> Repository.WriteResult<RemoteCommandAnswer> in
            shownBeforeAnswer = board.commands
            // A poll that read the hub's copy meanwhile must not leave it twice.
            board.commands.append(hub)
            return .sent(RemoteCommandAnswer(command: hub))
        }
        #expect(outcome.response != nil)
        #expect(shownBeforeAnswer.map(\.id) == ["local-k1"])
        #expect(shownBeforeAnswer.first?.state == .queued)
        #expect(shownBeforeAnswer.first?.isShownOnly == true)
        #expect(board.commands.map(\.id) == ["c9"])
    }

    @Test("Offline, a message waits in the outbox with its idempotency key and stays shown")
    func sendQueued() async {
        let (repository, client) = repository()
        await client.setOffline(true)
        let board = Board()
        let shown = RemoteCommand.shown(message, machine: "mac", key: "k2", at: at)
        let outcome = await repository.mutate(
            "Message « Lance les tests »", Routes.SessionsRemote.send(message).idempotencyKey("k2"), reports: false,
            apply: { board.commands = board.commands.upserting(shown) },
            rollback: { board.commands.removeAll { $0.id == shown.id } })
        guard case .queued(let entry) = outcome else {
            Issue.record("expected the message to wait in the outbox")
            return
        }
        #expect(entry.idempotencyKey == "k2")
        #expect(entry.label == "Message « Lance les tests »")
        #expect(board.commands.map(\.id) == ["local-k2"])
    }

    @Test("A refused message leaves the list, and the composer says why instead of a toast")
    func sendRefused() async {
        let (repository, client) = repository()
        await client.fail("POST /sessions/remote/send", with: .server(status: 409, code: "computer_off", detail: nil))
        let board = Board()
        repository.rollbacks.onRollback = { board.reported.append($0) }
        let shown = RemoteCommand.shown(message, machine: "mac", key: "k3", at: at)
        let outcome = await repository.mutate(
            "Message", Routes.SessionsRemote.send(message).idempotencyKey("k3"), reports: false,
            apply: { board.commands = board.commands.upserting(shown) },
            rollback: { board.commands.removeAll { $0.id == shown.id } })
        guard case .rolledBack(let error) = outcome else {
            Issue.record("expected a rollback")
            return
        }
        #expect(error.sessionRemoteRefusal == .computerOff)
        #expect(board.commands.isEmpty)
        #expect(board.reported.isEmpty)
        #expect(await repository.stores.outbox.pending.isEmpty)
    }

    // MARK: Sessions: answer, cancel

    @Test("An answer that cannot go brings the prompt back in its place, never queued")
    func answerOffline() async {
        let (repository, client) = repository()
        await client.setOffline(true)
        let older = RemotePrompt(id: "p1", sessionID: "s1", machine: "mac", kind: .permission, createdAt: at)
        let newer = RemotePrompt(id: "p2", sessionID: "s1", machine: "mac", kind: .permission, createdAt: at.addingTimeInterval(60))
        let board = Board()
        board.pending = [newer, older]
        let outcome = await repository.mutate(
            "Réponse à Claude", Routes.SessionsRemote.answer("p1", RemoteAnswer(decision: .allow)), queues: false, reports: false,
            apply: { board.pending.removeAll { $0.id == "p1" } },
            rollback: { board.pending = board.pending.restoring(older) })
        #expect(outcome.isRolledBack)
        #expect(board.pending.map(\.id) == ["p2", "p1"])
        #expect(await repository.stores.outbox.pending.isEmpty)
    }

    @Test("Canceling shows a queued message canceled and a running one stopping")
    func cancelling() {
        let queued = RemoteCommand(id: "c1", machine: "mac", sessionID: "s1", state: .queued)
        let running = RemoteCommand(id: "c2", machine: "mac", sessionID: "s1", state: .running)
        let done = RemoteCommand(id: "c3", machine: "mac", sessionID: "s1", state: .done)
        #expect(queued.cancelling(at: at).state == .canceled)
        #expect(queued.cancelling(at: at).finishedAt == at)
        #expect(running.cancelling(at: at).state == .running)
        #expect(running.cancelling(at: at).stopRequested)
        #expect(done.cancelling(at: at) == done)
    }

    // MARK: Relances

    @Test("A follow-up's new day shows at once; a refusal puts the old one back with its toast")
    func followUpMoved() async throws {
        let (repository, client) = repository()
        let item = try #require(try await repository.client.send(Routes.FollowUps.list()).followups.first { !$0.status.isClosed })
        await client.fail("PATCH /followups/*", with: .changedElsewhere(current: nil))
        let board = Board()
        board.followUps = [item]
        repository.rollbacks.onRollback = { board.reported.append($0) }
        let day = LocalDay(year: 2030, month: 1, day: 15)
        var shownBeforeAnswer: FollowUp?
        let outcome = await repository.mutate(
            item.who, Routes.FollowUps.change(item.id, .due(day)), queues: false,
            apply: {
                board.followUps = [item.applying(.due(day))]
                shownBeforeAnswer = board.followUps.first
            },
            rollback: { board.followUps = [item] })
        #expect(shownBeforeAnswer?.due == day)
        #expect(outcome.isRolledBack)
        #expect(board.followUps == [item])
        #expect(board.reported.map(\.label) == [item.who])
    }

    @Test("Days after a sent email move the day it is asked")
    func followUpDays() {
        let sent = Date(timeIntervalSince1970: 1_800_000_000)
        let zone = TimeZone(identifier: "Europe/Paris")!
        let item = FollowUp(id: "f1", to: "a@b.c", subject: "Devis", status: .waitingReply, days: 3, createdAt: sent, sentAt: sent)
        let moved = item.applying(.days(5), in: zone)
        #expect(moved.days == 5)
        #expect(moved.due == LocalDay(sent, in: zone).adding(days: 5))
        let unsent = FollowUp(id: "f2", to: "a@b.c", subject: "Devis", status: .waitingSend, days: 3, createdAt: sent)
        #expect(unsent.applying(.days(5)).due == nil)
        #expect(FollowUpSettings(enabled: true, defaultDays: 3).applying(FollowUpSettingsUpdate(defaultDays: 7))
            == FollowUpSettings(enabled: true, defaultDays: 7))
    }

    // MARK: Projets, Nuit, Sport

    @Test("A step ticked and unticked, a proposed step removed and put back in its place")
    func projectSteps() {
        let plan = ProjectPlan(
            id: "p", title: "Déménagement",
            steps: [
                ProjectStep(id: "a", title: "Cartons", on: "2030-01-10", state: .validated),
                ProjectStep(id: "b", title: "Devis", on: "2030-01-11"),
                ProjectStep(id: "c", title: "Clés", on: "2030-01-12"),
            ])
        let done = plan.finishing("a", done: true)
        #expect(done.steps[0].state == .done)
        #expect(done.progress.done == 1)
        #expect(plan.finishing("b", done: true).steps[1].state == .draft)
        #expect(done.finishing("a", done: false).steps[0].state == .validated)

        let removed = plan.with(steps: plan.steps.filter { $0.id != "b" })
        #expect(removed.progress.drafts == 1)
        #expect(removed.restoring("b", from: plan).steps.map(\.id) == ["a", "b", "c"])
        let added = plan.with(steps: plan.steps + [ProjectStep(id: "pending-x", title: "Peinture", on: "2030-01-13")])
        #expect(added.restoring("pending-x", from: plan).steps.map(\.id) == ["a", "b", "c"])
    }

    @Test("A night's answer shows on its part only, last night included")
    func nightAnswers() {
        let day = LocalDay(year: 2030, month: 1, day: 9)
        let night = Night(
            night: day, text: "Un rêve", facts: [NightFact(id: "f1", text: "Aime le thé")],
            idea: NightIdea(morning: day.adding(days: 1), text: "Une idée"))
        let page = DreamsPage(today: day.adding(days: 1), lastNight: night, nights: [night])
        let kept = night.answering(.fact("f1"), with: .kept)
        #expect(kept.answer(of: .fact("f1")) == .kept)
        #expect(kept.answer(of: .dream) == nil)
        #expect(kept.answering(.fact("f1"), with: nil).facts.first?.answer == nil)
        #expect(night.answering(.idea, with: .dropped).idea?.answer == .dropped)
        let next = page.replacing(night.answering(.dream, with: .kept))
        #expect(next.nights.first?.answer == .kept)
        #expect(next.lastNight?.answer == .kept)
        #expect(next.night(day)?.answer == .kept)
    }

    @Test("A planned slot added or removed once, in order, and taken back alone")
    func scheduleSlots() {
        let monday = WorkoutSlot(weekday: 1, time: LocalTime(hour: 18, minute: 0))
        let friday = WorkoutSlot(weekday: 5, time: LocalTime(hour: 7, minute: 30))
        let schedule = WorkoutSchedule(slots: [friday])
        let added = schedule.adding(monday)
        #expect(added.slots == [monday, friday])
        #expect(added.adding(monday).slots == [monday, friday])
        #expect(added.removing(monday).slots == [friday])
    }

    // MARK: The helper

    @Test("`reports: false` takes the write back without a toast")
    func silentRollback() async {
        let (repository, client) = repository()
        await client.setOffline(true)
        var reported: [Rollback] = []
        repository.rollbacks.onRollback = { reported.append($0) }
        var shown = false
        let outcome = await repository.mutate(
            "Choix", Routes.SessionsRemote.cancel("c1"), queues: false, reports: false,
            apply: { shown = true }, rollback: { shown = false })
        #expect(outcome.isRolledBack)
        #expect(!shown)
        #expect(reported.isEmpty)
        #expect(repository.rollbacks.latest == nil)
    }
}

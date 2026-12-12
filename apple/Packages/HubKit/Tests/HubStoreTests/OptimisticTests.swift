import Foundation
import HubAPI
import HubCore
import HubFixtures
import Testing
@testable import HubStore

@Suite("Optimistic writes")
@MainActor
struct OptimisticTests {
    final class Screen {
        var done: Set<String> = []
        var reported: [Rollback] = []
    }

    func repository() -> (Repository, MockHubClient) {
        var options = MockOptions.fixed
        options.latency = .zero
        let client = MockHubClient(options: options)
        let stores = HubStores(location: .temporary(), keychain: KeychainStore(storage: MemorySecretStorage()))
        return (Repository(client: client, stores: stores), client)
    }

    func firstReminder(_ repository: Repository) async throws -> Reminder {
        try #require(try await repository.client.send(Routes.Reminders.list()).reminders.first)
    }

    func markDone(
        _ reminder: Reminder, on screen: Screen, through repository: Repository, queues: Bool = true,
        whileSending: (() -> Void)? = nil
    ) async -> OptimisticOutcome<ReminderResponse> {
        repository.rollbacks.onRollback = { screen.reported.append($0) }
        return await repository.mutate(
            "Rappel « \(reminder.title) »", Routes.Reminders.done(reminder.id), queues: queues,
            apply: {
                screen.done.insert(reminder.id)
                whileSending?()
            },
            rollback: { screen.done.remove(reminder.id) },
            settle: { response in
                if response.reminder.state == .past || response.reminder.done != nil { screen.done.insert(response.reminder.id) }
            }
        )
    }

    @Test("The change shows before the server answers, and stays once it does")
    func success() async throws {
        let (repository, _) = repository()
        let reminder = try await firstReminder(repository)
        let screen = Screen()
        var shownBeforeAnswer = false
        let outcome = await markDone(reminder, on: screen, through: repository) {
            shownBeforeAnswer = screen.done.contains(reminder.id)
        }
        #expect(shownBeforeAnswer)
        #expect(outcome.response != nil)
        #expect(screen.done == [reminder.id])
        #expect(screen.reported.isEmpty)
        #expect(repository.rollbacks.latest == nil)
    }

    @Test("A refusal puts the screen back and reports why, once")
    func refused() async throws {
        let (repository, client) = repository()
        let reminder = try await firstReminder(repository)
        await client.fail("POST /reminders/*/done", with: .changedElsewhere(current: nil))
        let screen = Screen()
        let outcome = await markDone(reminder, on: screen, through: repository)
        #expect(outcome.isRolledBack)
        #expect(screen.done.isEmpty)
        #expect(screen.reported.map(\.error.code) == ["changed_elsewhere"])
        #expect(screen.reported.first?.label == "Rappel « \(reminder.title) »")
        #expect(await repository.stores.outbox.pending.isEmpty)
    }

    @Test("Offline, a write that may wait is queued and stays shown")
    func offlineQueued() async throws {
        let (repository, client) = repository()
        let reminder = try await firstReminder(repository)
        await client.setOffline(true)
        let screen = Screen()
        let outcome = await markDone(reminder, on: screen, through: repository)
        guard case .queued(let entry) = outcome else {
            Issue.record("expected the write to wait in the outbox")
            return
        }
        #expect(entry.label == "Rappel « \(reminder.title) »")
        #expect(screen.done == [reminder.id])
        #expect(screen.reported.isEmpty)
    }

    @Test("Offline, a write that may not wait is rolled back with the offline reason")
    func offlineRolledBack() async throws {
        let (repository, client) = repository()
        let reminder = try await firstReminder(repository)
        await client.setOffline(true)
        let screen = Screen()
        let outcome = await markDone(reminder, on: screen, through: repository, queues: false)
        #expect(outcome.isRolledBack)
        #expect(screen.done.isEmpty)
        #expect(screen.reported.map(\.error) == [.offline])
        #expect(await repository.stores.outbox.pending.isEmpty)
    }

    @Test("A cancelled write rolls back without a toast")
    func cancelled() async {
        let (repository, _) = repository()
        let screen = Screen()
        repository.rollbacks.onRollback = { screen.reported.append($0) }
        let outcome: OptimisticOutcome<Int> = await repository.mutate(
            "Brouillon", apply: { screen.done.insert("x") }, rollback: { screen.done.remove("x") }
        ) { () async throws(APIError) -> Repository.WriteResult<Int> in throw .cancelled }
        #expect(outcome.isRolledBack)
        #expect(screen.done.isEmpty)
        #expect(screen.reported.isEmpty)
    }

    @Test("Loadable.updating changes the shown value and leaves an empty state alone")
    func updating() {
        let at = Date(timeIntervalSince1970: 0)
        #expect(Loadable<Int>.fresh(1, at: at).updating { $0 += 1 } == .fresh(2, at: at))
        #expect(Loadable<Int>.cached(1, at: at).updating { $0 += 1 } == .cached(2, at: at))
        #expect(Loadable<Int>.failed(.offline, lastValue: 1).updating { $0 += 1 } == .failed(.offline, lastValue: 2))
        #expect(Loadable<Int>.failed(.offline, lastValue: nil).updating { $0 += 1 } == .failed(.offline, lastValue: nil))
        #expect(Loadable<Int>.empty.updating { $0 += 1 } == .empty)
    }
}

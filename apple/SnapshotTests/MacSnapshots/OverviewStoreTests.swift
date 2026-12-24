import HubAPI
import HubCore
import HubStore
import XCTest

@testable import Lineup

/// `OverviewStore` on the mock (ARCHITECTURE §10): cached and fresh reads, and the quick
/// actions of Today, which keep a cleared row away whatever is published meanwhile.
@MainActor
final class OverviewStoreTests: XCTestCase {
    private func makeStore(_ options: MockOptions = .fixed) async -> (OverviewStore, AppModel, MockHubClient) {
        let model = AppModel.preview(options)
        let store = model.overview
        await store.refresh()
        return (store, model, model.repository.client as! MockHubClient)
    }

    private func dueReminders(_ store: OverviewStore) throws -> [AttentionItem] {
        let items = try XCTUnwrap(store.state.value).attention.filter { $0.kind == .reminder && $0.reason == .due }
        XCTAssertGreaterThanOrEqual(items.count, 2, "the fixtures have two due reminders")
        return items
    }

    private func shows(_ store: OverviewStore, _ item: AttentionItem) -> Bool {
        guard let value = store.state.value else { return false }
        return (value.attention + value.running + value.news + value.sinceYesterday + value.ready).contains { $0.id == item.id }
    }

    func testFreshReadThenCachedRead() async throws {
        let (store, model, _) = await makeStore()
        XCTAssertTrue(store.state.isFresh)
        let again = OverviewStore(repository: model.repository)
        again.servesNeedsYou = store.servesNeedsYou
        again.listsLiveSessions = store.listsLiveSessions
        await again.refresh()
        XCTAssertEqual(again.state.value?.attention.count, store.state.value?.attention.count)
    }

    func testFailedReadKeepsTheValue() async throws {
        let (store, _, client) = await makeStore()
        await client.fail("GET /overview", with: .server(status: 503, code: nil, detail: nil))
        await store.refresh()
        XCTAssertNotNil(store.state.error)
        XCTAssertNotNil(store.state.value)
    }

    func testTwoQuickClearsKeepTheSecondAwayWhileItsToastIsUp() async throws {
        let (store, _, _) = await makeStore()
        let rows = try dueReminders(store)
        let (a, b) = (rows[0], rows[1])
        store.hide(a, for: .reminderDone)
        store.hide(b, for: .reminderDone)
        // Showing B's toast sends A, and A's write ends with a refresh: B is still on the server.
        let outcome = try await store.send(.reminderDone, for: a)
        XCTAssertEqual(outcome, .sent)
        XCTAssertFalse(shows(store, a))
        XCTAssertFalse(shows(store, b), "B stays away while its own toast is up")
        XCTAssertFalse(store.isHidden(a), "A is confirmed by the refresh that followed it")
        try await store.send(.reminderDone, for: b)
        XCTAssertFalse(shows(store, b))
        XCTAssertFalse(store.isHidden(b))
    }

    func testARefreshDuringTheToastDoesNotBringTheRowBack() async throws {
        let (store, _, _) = await makeStore()
        let row = try dueReminders(store)[0]
        let before = try XCTUnwrap(store.state.value).counts
        store.hide(row, for: .reminderDone)
        await store.refresh()
        XCTAssertFalse(shows(store, row))
        let counts = try XCTUnwrap(store.state.value).counts
        XCTAssertEqual(counts.attention, before.attention - 1)
        XCTAssertEqual(counts.attention(in: row.space), before.attention(in: row.space) - 1)
    }

    func testUndoBringsTheRowBackAndSendsNothing() async throws {
        let (store, _, client) = await makeStore()
        let row = try dueReminders(store)[0]
        let before = try XCTUnwrap(store.state.value)
        store.hide(row, for: .reminderDone)
        XCTAssertFalse(shows(store, row))
        store.unhide(row)
        XCTAssertTrue(shows(store, row))
        XCTAssertEqual(store.state.value?.counts, before.counts)
        let sent = await client.recordedRequests().filter { $0.method == "POST" }
        XCTAssertTrue(sent.isEmpty)
        let outcome = try await store.send(.reminderDone, for: row)
        XCTAssertEqual(outcome, .sent, "a write undone is never sent")
        let after = await client.recordedRequests().filter { $0.method == "POST" }
        XCTAssertTrue(after.isEmpty)
    }

    func testUndoAfterAScopeSwitchKeepsTheNewScope() async throws {
        let (store, _, _) = await makeStore()
        let row = try dueReminders(store)[0]
        store.hide(row, for: .reminderDone)
        await store.refresh(scope: .pro)
        store.unhide(row)
        XCTAssertEqual(store.scope, .pro)
        XCTAssertEqual(store.state.value?.space, .pro)
        XCTAssertTrue(store.state.value?.attention.allSatisfy { $0.space == .pro } ?? false)
    }

    func testAFailedWriteBringsOnlyItsRowBack() async throws {
        let (store, _, client) = await makeStore()
        let rows = try dueReminders(store)
        let (a, b) = (rows[0], rows[1])
        await client.fail("POST /reminders/\(a.itemID)/done", with: .invalid(field: nil, detail: "no"))
        store.hide(a, for: .reminderDone)
        store.hide(b, for: .reminderDone)
        do {
            try await store.send(.reminderDone, for: a)
            XCTFail("the write should fail")
        } catch {
            XCTAssertEqual(error, .invalid(field: nil, detail: "no"))
        }
        XCTAssertTrue(shows(store, a))
        XCTAssertFalse(shows(store, b), "another row waiting behind its toast stays away")
    }

    func testAnOfflineWriteWaitsInTheOutboxWithItsRowAway() async throws {
        let (store, model, client) = await makeStore()
        let row = try dueReminders(store)[0]
        await client.setOffline(true)
        store.hide(row, for: .reminderDone)
        let outcome = try await store.send(.reminderDone, for: row)
        XCTAssertEqual(outcome, .queued)
        XCTAssertFalse(shows(store, row))

        await client.setOffline(false)
        await store.refresh()
        XCTAssertFalse(shows(store, row), "the server still has it until the outbox is sent")
        XCTAssertTrue(store.isHidden(row))

        let flushed = await model.repository.stores.outbox.flush(using: client)
        XCTAssertEqual(flushed.sent.count, 1)
        await store.refresh()
        XCTAssertFalse(shows(store, row))
        XCTAssertFalse(store.isHidden(row), "confirmed once the outbox no longer holds it")
    }

    func testPassingATaskTakesItOutOfToday() async throws {
        let (store, _, _) = await makeStore()
        let task = try XCTUnwrap(store.state.value?.today.tasks.first)
        let item = TodayMapping.item(task)
        store.hide(item, for: .skipTask)
        XCTAssertFalse(store.state.value?.today.tasks.contains { $0.id == task.id } ?? true)
        try await store.send(.skipTask, for: item)
        XCTAssertFalse(store.isHidden(item))
    }

    func testReadThenUnfollowOnTheSameRowSendsBothWrites() async throws {
        let (store, model, client) = await makeStore()
        let pr = try XCTUnwrap(store.state.value?.news.first { $0.kind == .pr })
        let actions = TodayActions(router: model.router, overview: store, toasts: model.toasts, isProLocked: { false }, open: { _ in })
        actions.run(.markRead, on: pr)
        // "Ne plus suivre" within the first toast: showing its toast sends "Lu".
        actions.run(.unfollow, on: pr)
        XCTAssertTrue(store.isHidden(pr))
        model.toasts.commit()
        for _ in 0..<60 {
            let writes = await client.recordedRequests().filter { $0.method != "GET" }
            if writes.count >= 2 { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        let writes = await client.recordedRequests().filter { $0.method == "POST" || $0.method == "DELETE" }
        XCTAssertTrue(writes.contains { $0.method == "POST" && $0.path.hasSuffix("/read") }, "Lu is sent")
        XCTAssertTrue(writes.contains { $0.method == "DELETE" && $0.path.hasPrefix("/dev/prs/") }, "Ne plus suivre is sent too")
    }

    func testUndoingTheSecondWriteKeepsTheFirst() async throws {
        let (store, _, client) = await makeStore()
        let pr = try XCTUnwrap(store.state.value?.news.first { $0.kind == .pr })
        store.hide(pr, for: .markRead)
        store.hide(pr, for: .unfollow)
        store.unhide(pr, for: .unfollow)
        XCTAssertTrue(store.isHidden(pr), "Lu still waits")
        try await store.send(.markRead, for: pr)
        let outcome = try await store.send(.unfollow, for: pr)
        XCTAssertEqual(outcome, .sent)
        let deletes = await client.recordedRequests().filter { $0.method == "DELETE" }
        XCTAssertTrue(deletes.isEmpty, "the undone unfollow is never sent")
    }

    func testReadingOnlyLeavesNouveautes() async throws {
        let (store, _, _) = await makeStore()
        let news = try XCTUnwrap(store.state.value?.news.first { $0.kind == .pr })
        store.hide(news, for: .markRead)
        XCTAssertFalse(store.state.value?.news.contains { $0.id == news.id } ?? true)
        try await store.send(.markRead, for: news)
        XCTAssertFalse(store.state.value?.news.contains { $0.id == news.id } ?? true)
    }
}

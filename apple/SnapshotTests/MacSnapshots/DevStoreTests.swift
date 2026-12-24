import HubAPI
import HubCore
import XCTest

@testable import Lineup

/// `DevStore` on the mock (ARCHITECTURE §10): cached, fresh, failed, optimistic writes, undo,
/// the outbox when offline, and the rules applied before the hub answers.
@MainActor
final class DevStoreTests: XCTestCase {
    private let pr = "widgets-412-117f2240"
    private let run = "b_29e80fbb"
    private let issue = "acme-widgets-9"

    func testRefreshPublishesTheFixtures() async {
        let store = AppModel.devPreview().dev
        await store.refresh()
        XCTAssertTrue(store.state.isFresh)
        XCTAssertEqual(store.activity?.prs.count, 12)
        XCTAssertEqual(store.pullRequest(pr)?.waitingCode, .ciFix)
    }

    func testAnUnreadCommentLeadsTheRowAndTheReadPRIsQuiet() async throws {
        let store = AppModel.devPreview().dev
        await store.refresh()
        let id = "shop-api-79-4c67ba3c"
        let pr = try XCTUnwrap(store.pullRequest(id))
        XCTAssertEqual(pr.ciState, .failed)
        XCTAssertEqual(pr.devStatus, .attention, "the mark is for what the row says it waits for")
        XCTAssertEqual(pr.attentionReason, "Commentaire de Jane Doe")
        XCTAssertEqual(pr.waitingStatus, .quiet)
        let outcome = try await store.markRead(pr: id).commit()
        XCTAssertEqual(outcome, .sent)
        XCTAssertNil(store.pullRequest(id)?.attentionReason)
        XCTAssertEqual(store.pullRequest(id)?.devStatus, .quiet)
    }

    func testFailingKeepsNoValue() async {
        let store = AppModel.devPreview(.failing).dev
        await store.refresh()
        XCTAssertNotNil(store.state.error)
        XCTAssertNil(store.activity)
    }

    func testOfflineShowsTheCachedSnapshot() async {
        let model = AppModel.devPreview()
        await model.dev.refresh()
        await mock(model).setOffline(true)
        let store = DevStore(repository: model.repository)
        await store.refresh()
        XCTAssertEqual(store.state.error?.isConnectivity, true)
        XCTAssertEqual(store.activity?.prs.count, 12)
    }

    func testAckIsOptimisticThenConfirmed() async throws {
        let store = AppModel.devPreview().dev
        await store.refresh()
        let write = store.acknowledge(pr: pr, until: nil, note: "plus tard", remindOn: nil)
        XCTAssertNotNil(store.pullRequest(pr)?.ack)
        XCTAssertEqual(store.pullRequest(pr)?.attention, false)
        XCTAssertEqual(store.pullRequest(pr)?.devStatus, .acknowledged)
        let outcome = try await write.commit()
        XCTAssertEqual(outcome, .sent)
        XCTAssertEqual(store.pullRequest(pr)?.ack?.note, "plus tard")
        XCTAssertFalse(store.pending.contains(pr))
    }

    func testUndoPutsThePRBack() async {
        let store = AppModel.devPreview().dev
        await store.refresh()
        let before = store.pullRequest(pr)
        let write = store.park(pr: pr, why: "décision")
        XCTAssertEqual(store.pullRequest(pr)?.devSection, .parked)
        write.revert()
        XCTAssertEqual(store.pullRequest(pr), before)
    }

    func testStopWatchingRemovesAndRevertRestoresInPlace() async {
        let store = AppModel.devPreview().dev
        await store.refresh()
        let index = store.activity?.prs.firstIndex { $0.id == pr }
        let write = store.stopWatching(pr: pr)
        XCTAssertNil(store.pullRequest(pr))
        write.revert()
        XCTAssertEqual(store.activity?.prs.firstIndex { $0.id == pr }, index)
    }

    func testStopWatchingStaysGoneOnceSent() async throws {
        let store = AppModel.devPreview().dev
        await store.refresh()
        _ = try await store.stopWatching(pr: pr).commit()
        XCTAssertNil(store.pullRequest(pr))
    }

    func testRefreshKeepsAChangeInItsUndoWindow() async {
        let store = AppModel.devPreview().dev
        await store.refresh()
        _ = store.park(pr: pr, why: nil)
        await store.refresh()
        XCTAssertEqual(store.pullRequest(pr)?.devSection, .parked)
    }

    func testMarkReadSettlesTheSection() async throws {
        let store = AppModel.devPreview().dev
        await store.refresh()
        // A PR that needs attention only for an unread comment leaves "À traiter" once read.
        let commented = store.activity?.prs.first { $0.attention && $0.isUnread && !$0.waitingCode.isOurs && !$0.conflicts }
        let unread = try XCTUnwrap(commented ?? store.activity?.prs.first(where: \.isUnread))
        _ = store.markRead(pr: unread.id)
        var expected = unread
        expected.unread = 0
        expected.settle()
        XCTAssertEqual(store.pullRequest(unread.id)?.attention, expected.attention)
        XCTAssertEqual(store.pullRequest(unread.id)?.unread, 0)
    }

    func testRunDetailShowsItsAck() async throws {
        let store = AppModel.devPreview().dev
        await store.refresh()
        await store.loadRun(run)
        XCTAssertNotNil(store.runDetails[run]?.value)
        let write = store.acknowledge(run: run, note: nil)
        XCTAssertNotNil(store.run(run)?.ack)
        _ = try await write.commit()
        XCTAssertNotNil(store.run(run)?.ack)
        write.revert()
        _ = store.unacknowledge(run: run)
        XCTAssertNil(store.run(run)?.ack)
    }

    func testSectionsFollowDesign() async throws {
        let store = AppModel.devPreview().dev
        await store.refresh()
        let activity = try XCTUnwrap(store.activity)
        let sections = PRListSection.build(activity, filter: PRFilter())
        XCTAssertEqual(sections.map(\.kind), [.attention, .review, .others, .ready, .parked, .recent])
        XCTAssertEqual(sections.first?.count, 4)
        let workOnly = PRListSection.build(activity, filter: PRFilter(host: .ado))
        XCTAssertTrue(workOnly.flatMap(\.groups).allSatisfy { $0.repo == "shop-api" })
    }

    func testOfflineWriteGoesToTheOutbox() async throws {
        let store = AppModel.devPreview(.offline).dev
        // Nothing is cached offline: the write still queues against the snapshot it has.
        let outcome = try await store.markRead(issue: issue).commit()
        XCTAssertEqual(outcome, .queued)
        XCTAssertTrue(store.pending.contains(issue))
    }

    func testPendingClearsOnceTheOutboxIsFlushed() async throws {
        let model = AppModel.devPreview()
        let store = model.dev
        await store.refresh()
        await mock(model).setOffline(true)
        let outcome = try await store.markRead(issue: issue).commit()
        XCTAssertEqual(outcome, .queued)
        XCTAssertTrue(store.pending.contains(issue))
        await store.refresh()
        XCTAssertEqual(store.issue(issue)?.unread, 0, "a refresh keeps the queued change")

        await mock(model).setOffline(false)
        let flushed = await model.repository.stores.outbox.flush(using: model.repository.client)
        XCTAssertEqual(flushed.sent.count, 1)
        await store.refresh()
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertEqual(store.issue(issue)?.unread, 0)
    }

    func testPendingSurvivesARelaunch() async throws {
        let model = AppModel.devPreview()
        await model.dev.refresh()
        await mock(model).setOffline(true)
        _ = try await model.dev.stopWatching(pr: pr).commit()
        let relaunched = DevStore(repository: model.repository)
        await relaunched.refresh()
        XCTAssertTrue(relaunched.pending.contains(pr))
        XCTAssertNil(relaunched.pullRequest(pr), "the queued change is rebuilt from the outbox")
    }

    func testQueuedAckSurvivesARelaunch() async throws {
        let model = AppModel.devPreview()
        await model.dev.refresh()
        await mock(model).setOffline(true)
        _ = try await model.dev.acknowledge(pr: pr, until: nil, note: "plus tard", remindOn: nil).commit()
        _ = try await model.dev.park(pr: "widgets-420-ad4b837e", why: "attente").commit()
        let relaunched = DevStore(repository: model.repository)
        await relaunched.refresh()
        XCTAssertEqual(relaunched.pullRequest(pr)?.ack?.note, "plus tard")
        XCTAssertNotEqual(relaunched.pullRequest(pr)?.devSection, .attention)
        XCTAssertEqual(relaunched.pullRequest("widgets-420-ad4b837e")?.parked?.why, "attente")
    }

    func testReconcileAfterAFlushKeepsTheChangeUntilTheHubAnswers() async throws {
        let model = AppModel.devPreview()
        let store = model.dev
        await store.refresh()
        await mock(model).setOffline(true)
        _ = try await store.markRead(issue: issue).commit()
        await mock(model).setOffline(false)
        _ = await model.repository.stores.outbox.flush(using: model.repository.client)
        await store.reconcileOutbox()
        XCTAssertEqual(store.issue(issue)?.unread, 0)
        XCTAssertTrue(store.pending.isEmpty)
        XCTAssertTrue(store.refused.isEmpty)
    }

    func testRefusedReplayIsReportedAndReverted() async throws {
        let model = AppModel.devPreview()
        let store = model.dev
        await store.refresh()
        let unread = try XCTUnwrap(store.issue(issue)?.unread)
        XCTAssertGreaterThan(unread, 0)
        await mock(model).setOffline(true)
        _ = try await store.markRead(issue: issue).commit()
        await mock(model).setOffline(false)
        await mock(model).fail("POST /dev/issues/*/read", with: .notFound)
        let flushed = await model.repository.stores.outbox.flush(using: model.repository.client)
        XCTAssertEqual(flushed.failed.count, 1)
        await mock(model).clearFailures()
        await store.reconcileOutbox()
        XCTAssertEqual(store.refused.count, 1)
        XCTAssertEqual(store.issue(issue)?.unread, unread)
        store.clearRefused()
        XCTAssertTrue(store.refused.isEmpty)
    }

    func testUnfoldedCommentSaysWhose() {
        let line = ChangeLine(Change(kind: .comment, text: "", author: "jane", excerpt: "Could you rename it?\nThanks"))
        XCTAssertEqual(line.headline, "jane")
        XCTAssertEqual(line.rowHeadline, "Commentaire de jane")
        XCTAssertEqual(line.rowExcerpt, "Could you rename it?")
        let bot = ChangeLine(Change(kind: .comment, text: "", author: "renovate", bot: true))
        XCTAssertEqual(bot.rowHeadline, "Commentaire de renovate (bot)")
        // "de" elides before a vowel only: "d’erin", but "de sam".
        XCTAssertEqual(ChangeLine(Change(kind: .comment, text: "", author: "erin")).rowHeadline, "Commentaire d’erin")
        XCTAssertEqual(ChangeLine(Change(kind: .comment, text: "", author: "sam")).rowHeadline, "Commentaire de sam")
        XCTAssertEqual(ChangeLine(Change(kind: .comment, text: "", author: "erin"), issue: true).rowHeadline, "nouveau commentaire d’erin")
    }

    func testOutboxPathsNameTheirItem() {
        XCTAssertEqual(DevStore.item(inPath: "/dev/prs/widgets-412-117f2240/ack"), pr)
        XCTAssertEqual(DevStore.item(inPath: "/dev/issues/acme-widgets-9"), issue)
        XCTAssertNil(DevStore.item(inPath: "/dev/prs/ack-all"))
        XCTAssertNil(DevStore.item(inPath: "/reminders/r1/done"))
    }

    func testChangeLinesNeverKeepLinks() {
        XCTAssertEqual(ChangeLine.machineLine("build passed -> failed https://github.com/a/b"), "build réussi → échoué")
    }

    func testIssueCommentElides() {
        XCTAssertEqual(ChangeLine.issueComment(by: "erin"), "nouveau commentaire d’erin")
        XCTAssertEqual(ChangeLine.issueComment(by: "Jane"), "nouveau commentaire de Jane")
    }

    private func mock(_ model: AppModel) -> MockHubClient {
        model.repository.client as! MockHubClient
    }
}

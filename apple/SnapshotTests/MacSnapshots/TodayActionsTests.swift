import HubAPI
import HubCore
import HubDesign
import XCTest

@testable import Lineup

/// The quick writes of Aujourd'hui (DESIGN §4.3, §10): what a refused write says, and the host
/// actions offered only where they can work.
@MainActor
final class TodayActionsTests: XCTestCase {
    private func make() async throws -> (AppModel, MockHubClient, TodayActions, [AttentionItem]) {
        let model = AppModel.preview()
        await model.overview.refresh()
        let actions = TodayActions(router: model.router, overview: model.overview, toasts: model.toasts, isProLocked: { false }, open: { _ in })
        let due = try XCTUnwrap(model.overview.state.value).attention.filter { $0.kind == .reminder && $0.reason == .due }
        XCTAssertGreaterThanOrEqual(due.count, 2, "the fixtures have two due reminders")
        return (model, model.repository.client as! MockHubClient, actions, due)
    }

    private func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<60 where !condition() {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func testARefusedWriteSaysWhyAndOffersNoRetryThatCannotWork() async throws {
        let (model, client, actions, due) = try await make()
        let row = due[0]
        await client.fail("POST /reminders/\(row.itemID)/done", with: .notFound)
        actions.run(.reminderDone, on: row)
        model.toasts.commit()
        let expected = ErrorCopy.message(for: .notFound)
        await waitFor { model.toasts.current?.message == expected }
        XCTAssertEqual(model.toasts.current?.message, expected)
        XCTAssertNil(model.toasts.current?.actionTitle, "a 404 never passes on retry")
    }

    func testATransientRefusalOffersRetry() async throws {
        let (model, client, actions, due) = try await make()
        let row = due[0]
        await client.fail("POST /reminders/\(row.itemID)/done", with: .rateLimited(retryAfter: nil))
        actions.run(.reminderDone, on: row)
        model.toasts.commit()
        await waitFor { model.toasts.current?.actionTitle != nil }
        XCTAssertEqual(model.toasts.current?.actionTitle, CommonCopy.retry)
    }

    func testAFailureWaitsBehindALiveUndoToast() async throws {
        let (model, client, actions, due) = try await make()
        let (a, b) = (due[0], due[1])
        await client.fail("POST /reminders/\(a.itemID)/done", with: .invalid(field: nil, detail: "no"))
        actions.run(.reminderDone, on: a)
        // B's toast sends A's write, which fails while B's toast is still up.
        actions.run(.reminderDone, on: b)
        let undo = try XCTUnwrap(model.toasts.current)
        try? await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(model.toasts.current?.id, undo.id, "the failure never replaces a live undo toast")
        XCTAssertTrue(model.overview.isHidden(b), "B still waits behind its toast")
        model.toasts.performAction()
        await waitFor { model.toasts.current != nil }
        XCTAssertNotEqual(model.toasts.current?.id, undo.id)
        XCTAssertFalse(model.overview.isHidden(b), "B was undone, not sent")
    }

    func testReporterKeepsTheReminderHour() {
        // Thursday 26 November 2026, Paris afternoon.
        let thursday = Date(timeIntervalSince1970: 1_795_703_400)
        XCTAssertEqual(TodayActions.snoozeMoment(.tomorrow, keeping: LocalTime(hour: 18, minute: 30), now: thursday), "2026-11-27 18:30")
        XCTAssertEqual(TodayActions.snoozeMoment(.tomorrow, keeping: nil, now: thursday), "2026-11-27 09:00")
        XCTAssertEqual(TodayActions.snoozeMoment(.nextMonday, keeping: LocalTime(hour: 8, minute: 5), now: thursday), "2026-11-30 08:05")
        XCTAssertEqual(TodayActions.daysToNextMonday(from: LocalDay(year: 2026, month: 11, day: 30)), 7, "a Monday goes a week on")
        XCTAssertEqual(TodayActions.daysToNextMonday(from: LocalDay(year: 2026, month: 11, day: 29)), 1)
    }

    func testReporterToastSaysTheMomentChosen() throws {
        let paris = try XCTUnwrap(TimeZone(identifier: "Europe/Paris"))
        // Thursday 26 November 2026, Paris afternoon.
        let thursday = Date(timeIntervalSince1970: 1_795_703_400)
        func toast(_ choice: TodayActions.SnoozeChoice, _ time: LocalTime?, now: Date = thursday) -> String {
            TodayActions.snoozedToast(TodayActions.snoozeMoment(choice, keeping: time, now: now), now: now, timeZone: paris)
                .replacingOccurrences(of: "\u{00A0}", with: " ")
        }
        XCTAssertEqual(toast(.tomorrow, LocalTime(hour: 19, minute: 30)), "Rappel reporté à demain à 19 h 30")
        XCTAssertEqual(toast(.tomorrow, nil), "Rappel reporté à demain à 9 h")
        XCTAssertEqual(toast(.nextMonday, LocalTime(hour: 19, minute: 30)), "Rappel reporté à lundi à 19 h 30")
        XCTAssertEqual(toast(.nextMonday, nil), "Rappel reporté à lundi à 9 h")
        // From a Monday, "Lundi prochain" is a week on: the date, not "lundi".
        let monday = thursday.addingTimeInterval(4 * 86_400)
        XCTAssertEqual(toast(.nextMonday, nil, now: monday), "Rappel reporté\u{202F}: le 7 déc. à 9 h")
    }

    func testReporterToastFollowsTheChoice() async throws {
        let (model, _, _, due) = try await make()
        let row = due[0]
        let time = LocalTime(hour: 19, minute: 30)
        let actions = TodayActions(
            router: model.router, overview: model.overview, toasts: model.toasts, isProLocked: { false }, open: { _ in }, reminderTime: { _ in time })
        actions.snooze(row, .nextMonday)
        let expected = TodayActions.snoozedToast(TodayActions.snoozeMoment(.nextMonday, keeping: time))
        XCTAssertEqual(model.toasts.current?.message, expected)
        XCTAssertNotEqual(expected, TodayCopy.string("today.toast.snoozed"))
        model.toasts.performAction()
    }

    func testAReminderOfUnknownRepeatOffersNoDelete() async throws {
        let (_, _, actions, due) = try await make()
        let titles = actions.all(for: due[0]).map(\.id)
        XCTAssertFalse(titles.contains(CommonCopy.delete), "Supprimer would end a repeating reminder for good")
        XCTAssertFalse(titles.contains(TodayCopy.string("today.action.stop")))
    }

    func testALockedWorkRowOffersAndRunsNothing() async throws {
        let model = AppModel.preview()
        _ = try await make()
        await model.overview.refresh(scope: .all)
        let value = try XCTUnwrap(model.overview.state.value)
        let work = value.attention.filter { $0.space == .pro }
        XCTAssertFalse(work.isEmpty)
        let open = TodayActions(router: model.router, overview: model.overview, toasts: model.toasts, isProLocked: { false }, open: { _ in })
        let locked = TodayActions(
            router: model.router, overview: model.overview, toasts: model.toasts, isProLocked: { true }, open: { _ in })
        XCTAssertTrue(work.contains { !open.all(for: $0).isEmpty })
        for item in work {
            XCTAssertTrue(locked.all(for: item).isEmpty)
            XCTAssertNil(locked.handle(item))
            locked.run(.markHandled, on: item)
            XCTAssertFalse(model.overview.isHidden(item))
        }
    }

    func testReporterAsksBeforeItWrites() async throws {
        let (_, _, _, due) = try await make()
        let row = due[0]
        var asked: TodayConfirmation?
        let model = AppModel.preview()
        let actions = TodayActions(router: model.router, overview: model.overview, toasts: model.toasts, isProLocked: { false }, open: { _ in }, confirm: { asked = $0 })
        let snooze = try XCTUnwrap(actions.itemActions(for: row).snooze)
        snooze()
        XCTAssertEqual(asked, .snoozeReminder(row))
        XCTAssertFalse(model.overview.isHidden(row), "nothing leaves before a choice")
    }

    // MARK: Marquer comme lu, Tout marquer lu

    private func news(_ model: AppModel) throws -> [AttentionItem] {
        let news = try XCTUnwrap(model.overview.state.value).news
        XCTAssertTrue(news.contains { $0.kind == .pr } && news.contains { $0.kind == .issue }, "the fixtures' news")
        XCTAssertTrue(news.contains { $0.kind == .handoff }, "and a handoff's run, which keeps its own Terminer")
        return news
    }

    private func readable(_ value: Overview?) -> [AttentionItem] {
        (value?.news ?? []).filter { [.pr, .issue, .build].contains($0.kind) }
    }

    func testEveryNewsRowOffersMarquerCommeLuMergedPRsIncluded() async throws {
        let (model, _, actions, _) = try await make()
        let read = TodayCopy.string("today.action.read")
        XCTAssertEqual(read, "Marquer comme lu")
        for item in readable(model.overview.state.value) {
            XCTAssertEqual(actions.leading(for: item).first?.id, read, "\(item.kind) \(item.reason)")
            XCTAssertNotNil(actions.itemActions(for: item).markDone, "E and the Mac's menu read it too")
        }
        let merged = try XCTUnwrap(try news(model).first { $0.kind == .pr && $0.reason == .merged })
        XCTAssertEqual(actions.all(for: merged).map(\.id), [read], "a merged PR is only read")
        let run = AttentionItem(kind: .build, itemID: "run-1", space: .pro, title: "CI", reason: .runDone, tone: .ok, host: .github)
        XCTAssertEqual(actions.leading(for: run).first?.id, read)
    }

    func testARunIsReadThroughItsAck() async throws {
        let (model, client, actions, _) = try await make()
        let run = AttentionItem(kind: .build, itemID: "run-1", space: .pro, title: "CI", reason: .runDone, tone: .ok, host: .github)
        actions.run(.markRead, on: run)
        model.toasts.commit()
        var writes: [MockServer.RecordedRequest] = []
        for _ in 0..<60 where writes.isEmpty {
            writes = await client.recordedRequests().filter { $0.method != "GET" }
            try? await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(writes.map { "\($0.method) \($0.path)" }, ["PUT /dev/builds/run-1/ack"])
    }

    func testToutMarquerLuTakesTheRowsAwayThenSendsOneWrite() async throws {
        let (model, client, actions, _) = try await make()
        let news = try news(model)
        actions.markAllNewsRead(news)
        let left = try XCTUnwrap(model.overview.state.value).news
        XCTAssertTrue(readable(model.overview.state.value).isEmpty, "every PR, issue and run left at once")
        XCTAssertEqual(left.map(\.kind), [.handoff], "the handoff's run stays")
        XCTAssertEqual(model.toasts.current?.message, "Nouveautés marquées comme lues")
        XCTAssertNotNil(model.toasts.current?.actionTitle, "behind an undo toast")
        let early = await client.recordedRequests().filter { $0.method == "POST" }
        XCTAssertTrue(early.isEmpty, "nothing sent yet")

        model.toasts.commit()
        await waitFor { !model.overview.isHidden(news[0]) }
        let posts = await client.recordedRequests().filter { $0.method == "POST" }
        XCTAssertEqual(posts.map(\.path), ["/dev/news/read"], "one write for the whole section")
        XCTAssertTrue(readable(model.overview.state.value).isEmpty, "the server read them")
    }

    func testToutMarquerLuUndoneSendsNothing() async throws {
        let (model, client, actions, _) = try await make()
        let news = try news(model)
        actions.markAllNewsRead(news)
        model.toasts.performAction()
        XCTAssertEqual(model.overview.state.value?.news.map(\.id), news.map(\.id), "the rows are back, in place")
        try? await Task.sleep(for: .milliseconds(300))
        let posts = await client.recordedRequests().filter { $0.method == "POST" }
        XCTAssertTrue(posts.isEmpty)
    }

    func testAFailedToutMarquerLuBringsTheRowsBackWithRetry() async throws {
        let (model, client, actions, _) = try await make()
        let news = try news(model)
        await client.fail("POST /dev/news/read", with: .rateLimited(retryAfter: nil))
        actions.markAllNewsRead(news)
        model.toasts.commit()
        await waitFor { model.toasts.current?.actionTitle == CommonCopy.retry }
        XCTAssertEqual(model.toasts.current?.actionTitle, CommonCopy.retry)
        XCTAssertEqual(model.overview.state.value?.news.map(\.id), news.map(\.id), "every row is back")
    }

    func testRelancerOnlyWhereTheHubCanRunIt() async throws {
        let (model, client, actions, _) = try await make()
        let rerun = TodayCopy.string("today.action.rerun")
        let github = AttentionItem(kind: .build, itemID: "run-1", space: .pro, title: "CI", reason: .runFailed, tone: .attention, host: .github)
        var work = github
        work.host = .ado
        XCTAssertTrue(actions.all(for: github).map(\.id).contains(rerun))
        XCTAssertFalse(actions.all(for: work).map(\.id).contains(rerun), "the hub cannot reach Work's runs")

        await client.setOffline(true)
        await model.overview.refresh()
        XCTAssertFalse(actions.all(for: github).map(\.id).contains(rerun), "a host action is never offered offline")
    }
}

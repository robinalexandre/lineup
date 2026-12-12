import HubAPI
import HubCore
import HubStore
import XCTest

@testable import Lineup

/// The stores moved to `Repository.mutate` in #451, on the mock: what each shows before the
/// hub answers, what the answer leaves, and what a refusal or an offline write puts back.
@MainActor
final class OptimisticStoresTests: XCTestCase {
    private func remote() async throws -> (SessionsRemoteStore, AppModel, MockHubClient, SessionSummary) {
        let model = AppModel.preview(.fixed)
        let client = model.repository.client as! MockHubClient
        let store = model.sessionsRemote
        await store.refreshOverview()
        await store.refreshPending()
        let sessions = try await client.send(Routes.Sessions.list()).sessions
        let session = try XCTUnwrap(sessions.first { store.canDrive($0) }, "the demo has a computer ready")
        await store.refresh(session: session.id)
        return (store, model, client, session)
    }

    private func message(to session: SessionSummary, _ text: String = "Lance les tests") -> RemoteSend {
        RemoteSend(sessionID: session.id, text: text)
    }

    // MARK: Sessions

    func testASentMessageIsReplacedByTheHubsCopy() async throws {
        let (store, _, _, session) = try await remote()
        let outcome = await store.send(message(to: session), key: "k-sent", machine: session.machine, label: "Message")
        let answer = try XCTUnwrap(outcome.response)
        let shown = store.commands(for: session.id)
        XCTAssertEqual(shown.first?.id, answer.command.id)
        XCTAssertFalse(shown.contains { $0.isShownOnly })
    }

    func testAnOfflineMessageWaitsAndSurvivesThePoll() async throws {
        let (store, model, client, session) = try await remote()
        await client.setOffline(true)
        let outcome = await store.send(message(to: session), key: "k-offline", machine: session.machine, label: "Message")
        guard case .queued(let entry) = outcome else { return XCTFail("expected the message to wait in the outbox") }
        XCTAssertEqual(entry.idempotencyKey, "k-offline")
        XCTAssertEqual(store.commands(for: session.id).first?.id, RemoteCommand.localID(key: "k-offline"))
        XCTAssertEqual(store.commands(for: session.id).first?.state, .queued)

        // Back online, the poll keeps it while the outbox still holds it, then takes the hub's copy.
        await client.setOffline(false)
        await store.refresh(session: session.id)
        XCTAssertEqual(store.commands(for: session.id).first?.id, RemoteCommand.localID(key: "k-offline"))
        _ = await model.repository.stores.outbox.flush(using: client)
        await store.refresh(session: session.id)
        let shown = store.commands(for: session.id)
        XCTAssertFalse(shown.contains { $0.isShownOnly })
        XCTAssertEqual(shown.filter { $0.text == "Lance les tests" }.count, 1, "sent once, shown once")
    }

    func testARefusedMessageLeavesTheListWithoutAToast() async throws {
        let (store, model, client, session) = try await remote()
        await client.fail("POST /sessions/remote/send", with: .server(status: 409, code: "computer_off", detail: nil))
        let before = store.commands(for: session.id)
        let outcome = await store.send(message(to: session), key: "k-refused", machine: session.machine, label: "Message")
        XCTAssertTrue(outcome.isRolledBack)
        XCTAssertEqual(store.commands(for: session.id), before)
        XCTAssertNil(model.repository.rollbacks.latest, "the composer says why, not a toast")
    }

    func testARefusedAnswerBringsThePromptBackWithWhy() async throws {
        let (store, model, client, _) = try await remote()
        let prompt = try XCTUnwrap(store.pending.first, "the demo has a prompt waiting")
        await client.setOffline(true)
        await store.answer(prompt, RemoteAnswer(decision: .deny), label: "Réponse à Claude")
        XCTAssertTrue(store.pending.contains { $0.id == prompt.id })
        XCTAssertNotNil(store.answerProblem(prompt.id))
        let waiting = await model.repository.stores.outbox.pending
        XCTAssertTrue(waiting.isEmpty, "an answer never waits in the outbox")
    }

    func testAnAnswerTakenLeavesThePromptAtOnce() async throws {
        let (store, _, _, _) = try await remote()
        let prompt = try XCTUnwrap(store.pending.first)
        await store.answer(prompt, RemoteAnswer(decision: .deny), label: "Réponse à Claude")
        XCTAssertFalse(store.pending.contains { $0.id == prompt.id })
        XCTAssertNil(store.answerProblem(prompt.id))
    }

    func testCancelShowsTheMessageCanceled() async throws {
        let (store, _, client, session) = try await remote()
        let outcome = await store.send(message(to: session, "Encore"), key: "k-cancel", machine: session.machine, label: "Message")
        let sent = try XCTUnwrap(outcome.response)
        await client.setOffline(true)
        await store.cancel(sent.command, label: "Message")
        let shown = try XCTUnwrap(store.commands(for: session.id).first { $0.id == sent.command.id })
        XCTAssertTrue(shown.state == .canceled || shown.stopRequested, "a cancel may wait in the outbox and stays shown")
    }

    func testTurningAComputerOffShowsAtOnceAndComesBackOnARefusal() async throws {
        let (store, _, client, session) = try await remote()
        await client.fail("PUT /sessions/remote/machines/*", with: .server(status: 503, code: "disabled", detail: nil))
        do {
            try await store.setEnabled(session.machine, false)
            XCTFail("the refusal is thrown for the section's line")
        } catch {
            XCTAssertEqual(store.machine(session.machine)?.enabled, true)
        }
    }

    // MARK: Sport

    func testAPlannedSlotIsTakenBackAloneOnARefusal() async throws {
        let model = AppModel.preview(.fixed)
        let client = model.repository.client as! MockHubClient
        let guides = model.guides
        await guides.refreshSchedule()
        let before = try XCTUnwrap(guides.schedule)
        let slot = WorkoutSlot(weekday: 7, time: LocalTime(hour: 6, minute: 45))
        XCTAssertFalse(before.slots.contains(slot))

        let added = await guides.addSlot(slot, label: "Créneau")
        XCTAssertTrue(added)
        XCTAssertTrue(guides.schedule?.slots.contains(slot) == true)

        await client.fail("PUT /workouts/schedule", with: .invalid(field: "slots", detail: "no"))
        let removed = await guides.removeSlot(slot, label: "Créneau")
        XCTAssertFalse(removed)
        XCTAssertTrue(guides.schedule?.slots.contains(slot) == true, "the refused removal puts the slot back")
        XCTAssertEqual(model.repository.rollbacks.latest?.label, "Créneau")
    }
}

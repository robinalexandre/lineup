import HubAPI
import HubCore
import HubDesign
import HubDesignGallery
import SwiftUI
import XCTest

@testable import Lineup

/// Handoffs and Tâches de l’assistant on the Mac (A11): the list, one note per case of DESIGN §6.6,
/// the editor, the form, and the tasks.
@MainActor
final class HandoffsSnapshots: XCTestCase {
    /// The fixtures moved to now, so ages and "aujourd'hui" read as they were written.
    private func model() -> AppModel { .preview(MockOptions()) }

    func testHandoffs() throws {
        try snapshotScreen(.handoffs(.list), named: "handoffs-list", model: loaded())
        try snapshotScreen(.handoffs(.detail(id: "2026-11-26-fix-the-importer")), named: "handoff-needs-you", model: loaded())
        try snapshotScreen(.handoffs(.detail(id: "2026-11-26-flaky-e2e")), named: "handoff-failed", model: loaded())
        try snapshotScreen(.handoffs(.detail(id: "2026-11-25-payments-review")), named: "handoff-plain", model: loaded())
        try snapshotScreen(.handoffs(.detail(id: "2026-11-26-upgrade-deps")), named: "handoff-running", model: loaded())
        try snapshotScreen(.handoffs(.detail(id: "2026-11-20-release-notes")), named: "handoff-closed", model: loaded())
        try snapshotScreen(.handoffs(.new), named: "handoff-new", model: loaded())
    }

    func testHandoffEditor() throws {
        let model = loaded()
        let id = "2026-11-25-payments-review"
        let handoff = try XCTUnwrap(model.handoffs.handoff(id))
        model.handoffs.editDrafts[id] = HandoffEdit(title: handoff.title, body: handoff.body)
        try snapshotScreen(.handoffs(.detail(id: id)), named: "handoff-edit", model: model)
    }

    func testTasks() throws {
        let model = model()
        wait { await model.tasks.refresh() }
        try snapshotScreen(.tasks(.list), named: "tasks-list", model: model)
    }

    func testEmptyStates() throws {
        let model = AppModel.preview(MockOptions(scenario: .empty))
        wait {
            await model.handoffs.refresh()
            await model.tasks.refresh()
        }
        try snapshotScreen(.handoffs(.list), named: "handoffs-empty", model: model)
        try snapshotScreen(.tasks(.list), named: "tasks-empty", model: model)
    }

    /// DESIGN §10 on both lists: the first load, offline with and without notes cached, GitHub
    /// down with and without them, and data past its freshness threshold.
    func testLoadingAndErrorStates() throws {
        let slow = AppModel.preview(MockOptions(latency: .seconds(60)))
        try snapshotScreen(.handoffs(.list), named: "handoffs-skeleton", model: slow)
        try snapshotScreen(.tasks(.list), named: "tasks-skeleton", model: slow)

        let offline = AppModel.preview(MockOptions(scenario: .offline))
        wait {
            await offline.handoffs.refresh()
            await offline.tasks.refresh()
        }
        try snapshotScreen(.handoffs(.list), named: "handoffs-offline-nocache", model: offline)
        try snapshotScreen(.tasks(.list), named: "tasks-offline-nocache", model: offline)

        let (cached, client) = clientModel()
        wait {
            await cached.handoffs.refresh()
            await cached.tasks.refresh()
            await client.setOffline(true)
            await cached.handoffs.refresh()
            await cached.tasks.refresh()
        }
        try snapshotScreen(.handoffs(.list), named: "handoffs-offline-cached", model: cached)
        try snapshotScreen(.tasks(.list), named: "tasks-offline-cached", model: cached)

        let failing = AppModel.preview(MockOptions(scenario: .failing))
        wait { await failing.handoffs.refresh() }
        try snapshotScreen(.handoffs(.list), named: "handoffs-failing-nocache", model: failing)

        let (upstream, upstreamClient) = clientModel()
        wait {
            await upstream.handoffs.refresh()
            await upstreamClient.fail("GET /handoffs", with: .upstream(detail: "GitHub"))
            await upstream.handoffs.refresh()
        }
        try snapshotScreen(.handoffs(.list), named: "handoffs-upstream-cached", model: upstream)
        try snapshotScreen(.handoffs(.detail(id: "2026-11-25-payments-review")), named: "handoff-upstream-readonly", model: upstream)

        // The fixtures as written, two days before the real now: past every threshold.
        let stale = AppModel.preview(.fixed)
        wait {
            await stale.handoffs.refresh()
            await stale.tasks.refresh()
        }
        try snapshotScreen(.handoffs(.list), named: "handoffs-stale", model: stale)
        try snapshotScreen(.tasks(.list), named: "tasks-stale", model: stale)
    }

    /// Terminés and Faites unfolded, a write waiting in the outbox, a note written offline, the
    /// undo toast over the list.
    func testListVariants() throws {
        let model = loaded()
        wait { await model.tasks.refresh() }
        try snapshot(HandoffsListScreen(showsClosed: true), named: "handoffs-closed-expanded", model: model)
        try snapshot(TasksListScreen(showsPast: true), named: "tasks-past-expanded", model: model)

        let (offline, client) = clientModel()
        wait {
            await offline.handoffs.refresh()
            await client.setOffline(true)
            if let applied = offline.handoffs.apply(.done, to: "2026-11-24-salon-ideas") {
                _ = await offline.handoffs.commit(.done, applied)
            }
            var form = NewHandoffForm()
            form.title = "Relire le module de paiement"
            form.repo = "acme/shop-api"
            form.goal = "Relire."
            form.nextSteps = "- Lire."
            if let new = form.request { _ = try? await offline.handoffs.create(new, idempotencyKey: "offline-1") }
        }
        try snapshot(HandoffsListScreen(showsClosed: true), named: "handoffs-pending", model: offline)
        try snapshotScreen(.handoffs(.detail(id: "local-offline-1")), named: "handoff-local", model: offline)

        let toasted = loaded()
        toasted.handoffs.perform(.delete, on: "2026-11-24-salon-ideas", toasts: toasted.toasts)
        try snapshot(HandoffsListScreen().undoToast(toasted.toasts), named: "handoffs-undo-toast", model: toasted)
    }

    /// The editor after a `412`, the form empty, filled and refused, and a reply on two lines.
    func testFormsAndConflict() throws {
        let model = loaded()
        let id = "2026-11-25-payments-review"
        let handoff = try XCTUnwrap(model.handoffs.handoff(id))
        let draft = HandoffEdit(title: handoff.title, body: handoff.body + "\n\n## Decisions\n- Keep the old endpoint until January.")
        try snapshot(
            HandoffEditor(draft: .constant(draft), current: handoff, error: .changedElsewhere(current: nil))
                .padding(Spacing.macDetailMargin)
                .navigationTitle(HandoffsCopy.string("handoffs.edit.title")),
            named: "handoff-edit-conflict", model: model)

        var filled = NewHandoffForm()
        filled.title = "Relire le module de paiement"
        filled.repo = "acme/shop-api"
        filled.branch = "feat/payments/retry"
        filled.goal = "Relire la gestion des remboursements partiels avant la mise en production."
        filled.whereItStands = "Les tests passent ; la revue de sécurité est faite."
        filled.nextSteps = "- Lire PaymentService.refund\n- Vérifier les montants arrondis"
        try snapshot(NewHandoffSheet(form: filled), named: "handoff-new-filled", model: model)

        var refused = NewHandoffForm()
        refused.title = "Relire"
        refused.repo = "shop api"
        try snapshot(NewHandoffSheet(form: refused, showsErrors: true), named: "handoff-new-errors", model: model)

        model.handoffs.replyDrafts["2026-11-26-fix-the-importer"] = "Only the new ones.\nThe old ones stay as they are."
        try snapshotScreen(.handoffs(.detail(id: "2026-11-26-fix-the-importer")), named: "handoff-reply-multiline", model: model)
    }

    private func loaded() -> AppModel {
        let model = model()
        wait { await model.handoffs.refresh() }
        return model
    }

    private func clientModel() -> (AppModel, MockHubClient) {
        let client = MockHubClient(options: MockOptions())
        let model = AppModel(mode: .mock(MockOptions()), client: client, stores: AppModel.preview().repository.stores, pairing: .paired(host: "mock"))
        return (model, client)
    }

    /// A view that no route reaches as it is, in the same frame as `snapshotScreen`.
    private func snapshot(_ view: some View, named name: String, model: AppModel) throws {
        let framed = NavigationStack { view }.lineupEnvironment(model)
        for scheme in [ColorScheme.light, .dark] {
            let data = try XCTUnwrap(MacSnapshot.png(of: framed, colorScheme: scheme), name)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "\(name)-mac-\(scheme == .dark ? "dark" : "light").png"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    private func wait(_ work: @escaping @MainActor () async -> Void) {
        let done = expectation(description: "loaded")
        Task {
            await work()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }
}

/// The two stores on the mock (ARCHITECTURE §10): cached, fresh, failed, the undo path and an
/// offline write that waits in the outbox.
@MainActor
final class HandoffsStoreTests: XCTestCase {
    private func run(_ work: @escaping @MainActor () async throws -> Void) throws {
        let done = expectation(description: "done")
        var failure: (any Error)?
        Task {
            do { try await work() } catch { failure = error }
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        if let failure { throw failure }
    }

    func testFreshThenCached() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            await model.handoffs.refresh()
            XCTAssertTrue(model.handoffs.state.isFresh)
            XCTAssertEqual(model.handoffs.handoffs.count, 9, "the list holds the closed notes too")
            let again = HandoffsStore(repository: model.repository)
            await again.refresh()
            XCTAssertNotNil(again.state.value)
        }
    }

    func testFailedKeepsNothingWithoutCache() throws {
        try run {
            let model = AppModel.preview(MockOptions(scenario: .failing))
            await model.handoffs.refresh()
            XCTAssertNotNil(model.handoffs.state.error)
            XCTAssertNil(model.handoffs.state.value)
        }
    }

    func testSectionsAndGroups() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            await model.handoffs.refresh()
            let notes = model.handoffs.handoffs
            let forYou = notes.grouped(in: .forYou).flatMap(\.handoffs).map(\.id)
            XCTAssertEqual(Set(forYou), ["2026-11-26-flaky-e2e", "2026-11-26-fix-the-importer", "2026-11-25-payments-review"])
            XCTAssertTrue(notes.grouped(in: .open).flatMap(\.handoffs).contains { $0.id == "2026-11-25-ops-notes" }, "a finished run waits for nobody")
            XCTAssertEqual(notes.grouped(in: .open).map(\.title), ["widgets", "Général"])
            XCTAssertEqual(notes.grouped(in: .closed).flatMap(\.handoffs).count, 2)
        }
    }

    func testDoneUndoAndCommit() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.handoffs
            await store.refresh()
            let id = "2026-11-25-payments-review"
            let applied = try XCTUnwrap(store.apply(.done, to: id))
            XCTAssertEqual(store.handoff(id)?.state, .done)
            store.revert(applied)
            XCTAssertEqual(store.handoff(id)?.state, .open)
            let again = try XCTUnwrap(store.apply(.done, to: id))
            guard case .sent = await store.commit(.done, again) else { return XCTFail("not sent") }
            XCTAssertEqual(store.handoff(id)?.state, .done)
            XCTAssertNotNil(store.handoff(id)?.closed)
        }
    }

    func testDeleteRevertsAtItsPlace() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.handoffs
            await store.refresh()
            let before = store.handoffs.map(\.id)
            let applied = try XCTUnwrap(store.apply(.delete, to: before[2]))
            XCTAssertFalse(store.handoffs.contains { $0.id == before[2] })
            store.revert(applied)
            XCTAssertEqual(store.handoffs.map(\.id), before)
        }
    }

    func testDeleteSurvivesARefreshBehindTheToast() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.handoffs
            await store.refresh()
            let id = "2026-11-24-salon-ideas"
            let applied = try XCTUnwrap(store.apply(.delete, to: id))
            await store.refresh()
            XCTAssertNil(store.handoff(id), "a refresh while the toast shows keeps the note deleted")
            guard case .sent = await store.commit(.delete, applied) else { return XCTFail("not sent") }
            XCTAssertNil(store.handoff(id))
            await store.refresh()
            XCTAssertNil(store.handoff(id), "the server no longer has it")
        }
    }

    func testUndoAfterARefreshPutsTheNoteBack() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.handoffs
            await store.refresh()
            let id = "2026-11-25-payments-review"
            let applied = try XCTUnwrap(store.apply(.done, to: id))
            await store.refresh()
            XCTAssertEqual(store.handoff(id)?.state, .done, "the change stays on top of the new list")
            store.revert(applied)
            XCTAssertEqual(store.handoff(id)?.state, .open)
            await store.refresh()
            XCTAssertEqual(store.handoff(id)?.state, .open, "undone, nothing is drawn again")
        }
    }

    func testQueuedChangeStaysUntilTheOutboxSendsIt() throws {
        try run {
            let client = MockHubClient(options: MockOptions())
            let model = AppModel(mode: .mock(MockOptions()), client: client, stores: AppModel.preview().repository.stores, pairing: .paired(host: "mock"))
            let store = model.handoffs
            await store.refresh()
            await client.setOffline(true)
            let id = "2026-11-24-salon-ideas"
            let applied = try XCTUnwrap(store.apply(.cancel, to: id))
            guard case .queued = await store.commit(.cancel, applied) else { return XCTFail("not queued") }
            await client.setOffline(false)
            await store.refresh()
            XCTAssertEqual(store.handoff(id)?.state, .canceled, "the server does not have it yet, the screen does")
            _ = await model.repository.stores.outbox.flush(using: client)
            await store.refresh()
            XCTAssertEqual(store.handoff(id)?.state, .canceled)
            XCTAssertFalse(store.pendingIDs.contains(id))
        }
    }

    func testNoteWrittenOfflineIsReadOnlyAndItsDeleteDropsTheCreate() throws {
        try run {
            let client = MockHubClient(options: MockOptions())
            let model = AppModel(mode: .mock(MockOptions()), client: client, stores: AppModel.preview().repository.stores, pairing: .paired(host: "mock"))
            let store = model.handoffs
            await store.refresh()
            await client.setOffline(true)
            let new = NewHandoff(title: "Relire", repo: nil, branch: nil, goal: "Relire.", whereItStands: nil, nextSteps: "- Lire.", space: .pro)
            let local = try await store.create(new, idempotencyKey: "k-offline")
            XCTAssertTrue(HandoffsStore.isLocal(local.id))
            XCTAssertFalse(local.editable)
            XCTAssertNil(store.apply(.done, to: local.id), "the server does not know the id yet")
            await store.refresh()
            XCTAssertNotNil(store.handoff(local.id), "a refresh keeps the note that waits to be sent")
            let applied = try XCTUnwrap(store.apply(.delete, to: local.id))
            guard case .sent = await store.commit(.delete, applied) else { return XCTFail("not dropped") }
            XCTAssertNil(store.handoff(local.id))
            let pending = await model.repository.stores.outbox.pending
            XCTAssertTrue(pending.isEmpty, "the create left the outbox")
        }
    }

    func testReadOnlyWhileGitHubIsDown() throws {
        try run {
            let client = MockHubClient(options: MockOptions())
            let model = AppModel(mode: .mock(MockOptions()), client: client, stores: AppModel.preview().repository.stores, pairing: .paired(host: "mock"))
            let store = model.handoffs
            await store.refresh()
            await client.fail("GET /handoffs", with: .upstream(detail: "GitHub"))
            await store.refresh()
            XCTAssertTrue(store.isReadOnly)
            store.perform(.done, on: "2026-11-25-payments-review", toasts: model.toasts)
            XCTAssertEqual(store.handoff("2026-11-25-payments-review")?.state, .open)
        }
    }

    func testOfflineWriteIsQueued() throws {
        try run {
            let client = MockHubClient(options: MockOptions())
            let model = AppModel(mode: .mock(MockOptions()), client: client, stores: AppModel.preview().repository.stores, pairing: .paired(host: "mock"))
            let store = model.handoffs
            await store.refresh()
            await client.setOffline(true)
            let id = "2026-11-24-salon-ideas"
            let applied = try XCTUnwrap(store.apply(.done, to: id))
            guard case .queued = await store.commit(.done, applied) else { return XCTFail("not queued") }
            XCTAssertEqual(store.handoff(id)?.state, .done, "the optimistic value stays")
            XCTAssertTrue(store.pendingIDs.contains(id))
        }
    }

    func testFailedWriteReverts() throws {
        try run {
            let client = MockHubClient(options: MockOptions())
            let model = AppModel(mode: .mock(MockOptions()), client: client, stores: AppModel.preview().repository.stores, pairing: .paired(host: "mock"))
            let store = model.handoffs
            await store.refresh()
            await client.fail("POST /handoffs/*/done", with: .rateLimited(retryAfter: nil))
            let id = "2026-11-24-salon-ideas"
            let applied = try XCTUnwrap(store.apply(.done, to: id))
            guard case .failed = await store.commit(.done, applied) else { return XCTFail("did not fail") }
            XCTAssertEqual(store.handoff(id)?.state, .open)
        }
    }

    /// As the hub answers (docs §6.2): the reply is in the note, the run is not queued again, the
    /// signature is gone and the note still waits in "À toi".
    func testReplyKeepsTheRunWaitingAndUnsigned() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.handoffs
            await store.refresh()
            let id = "2026-11-26-fix-the-importer"
            let before = try XCTUnwrap(store.handoff(id))
            store.replyDrafts[id] = "Only the new ones."
            guard case .sent = try await store.reply(to: id, text: "Only the new ones.") else { return XCTFail("not sent") }
            let note = try XCTUnwrap(store.handoff(id))
            XCTAssertTrue(note.body.contains("## Replies"))
            XCTAssertTrue(note.body.contains("· iphone: Only the new ones."))
            XCTAssertEqual(note.status, before.status)
            XCTAssertEqual(note.ended, before.ended)
            XCTAssertEqual(note.waitsForYou, before.waitsForYou)
            XCTAssertFalse(note.signed)
            XCTAssertTrue(note.needsSigning)
            XCTAssertNil(store.replyDrafts[id])
        }
    }

    func testAReplyIsSentWithAnIdempotencyKey() throws {
        try run {
            let client = MockHubClient(options: MockOptions())
            let model = AppModel(mode: .mock(MockOptions()), client: client, stores: AppModel.preview().repository.stores, pairing: .paired(host: "mock"))
            await model.handoffs.refresh()
            _ = try await model.handoffs.reply(to: "2026-11-26-fix-the-importer", text: "Once.")
            let sent = await client.recordedRequests().last { $0.path.hasSuffix("/reply") }
            XCTAssertNotNil(sent?.headers["Idempotency-Key"])
        }
    }

    func testEditOfASelfRunningNoteIsRefused() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.handoffs
            await store.refresh()
            do throws(APIError) {
                _ = try await store.save("2026-11-26-upgrade-deps", title: "x", body: "y")
                XCTFail("saved")
            } catch {
                XCTAssertEqual(error, .runsByItself)
            }
        }
    }

    func testCreate() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.handoffs
            await store.refresh()
            var form = NewHandoffForm()
            form.title = "Relire le module"
            form.repo = "acme widgets"
            XCTAssertNil(form.request)
            XCTAssertEqual(form.firstInvalid, .repo)
            form.repo = "acme/widgets"
            form.goal = "Relire."
            form.nextSteps = "- Lire."
            let new = try XCTUnwrap(form.request)
            let handoff = try await store.create(new, idempotencyKey: "k1")
            XCTAssertEqual(handoff.from, "iphone")
            XCTAssertNil(handoff.run)
            XCTAssertEqual(store.handoffs.first?.id, handoff.id)
        }
    }

    func testBodySegments() {
        let segments = HandoffBodySegment.parse("## Goal\nA.\n\n## Run on windows (2026-11-26 15:05)\nB.\n\n## Reply (2026-11-26 16:00)\nC.")
        XCTAssertEqual(segments, [
            .note("## Goal\nA."),
            .report(machine: "windows", stamp: "2026-11-26 15:05", text: "B."),
            .reply(stamp: "2026-11-26 16:00", text: "C."),
        ])
    }

    /// The headings `handoff.sh` writes: a report per run, one Replies section.
    func testBodySegmentsAsTheScriptWritesThem() {
        let body = "## Goal\nA.\n\n## Run on windows, 2026-11-26 15:05 · needs-you\nB.\n\n## Replies\n- 2026-11-26 16:00 · iphone: C.\n- 2026-11-26 17:10 · mac: D.\n\n## Run on windows, 2026-11-26 17:40 · done\nE."
        XCTAssertEqual(HandoffBodySegment.parse(body), [
            .note("## Goal\nA."),
            .report(machine: "windows", stamp: "2026-11-26 15:05", text: "B."),
            .reply(stamp: "2026-11-26 16:00", text: "C."),
            .reply(stamp: "2026-11-26 17:10", text: "D."),
            .report(machine: "windows", stamp: "2026-11-26 17:40", text: "E."),
        ])
    }

    func testHeadingsInsideAFenceOrWithoutAStampAreText() {
        let goal = "## Goal\nShow the format:\n\n```\n## Run on windows (2026-11-26 15:05)\n## Replies\n```"
        let body = goal + "\n\n## Run on staging\nThe author's own heading."
        XCTAssertEqual(HandoffBodySegment.parse(body), [.note(goal), .note("## Run on staging\nThe author's own heading.")])
    }

    /// One part per section of the author's text, so folding while reading Next steps lands
    /// on Next steps.
    func testAuthorsSectionsAreCutAtTheirHeadings() {
        let body = "Intro.\n\n## Goal\nA.\n\n### Detail\nB.\n\n## Next steps\n- C.\n\n## Run on windows, 2026-11-26 15:05 · done\nD."
        let segments = HandoffBodySegment.parse(body)
        XCTAssertEqual(segments, [
            .note("Intro."), .note("## Goal\nA."), .note("### Detail\nB."), .note("## Next steps\n- C."),
            .report(machine: "windows", stamp: "2026-11-26 15:05", text: "D."),
        ])
        XCTAssertEqual(Set(segments.map(\.id)).count, segments.count)
        XCTAssertEqual(HandoffBodySegment.parse("#hashtag line\n#### Four\nx"), [.note("#hashtag line"), .note("#### Four\nx")])
    }

    func testReplyWaitingInTheOutboxIsWrittenAsTheScriptDoes() {
        let first = HandoffBodySegment.appendingReply("Only\nthe new ones.", at: "2026-11-26 16:00", by: "iphone", to: "## Goal\nA.\n\n## Run on windows, 2026-11-26 15:05 · needs-you\nB.")
        XCTAssertTrue(first.hasSuffix("## Replies\n- 2026-11-26 16:00 · iphone: Only the new ones."))
        let second = HandoffBodySegment.appendingReply("Go.", at: "2026-11-26 17:00", by: "mac", to: first + "\n\n## Run on windows, 2026-11-26 16:30 · needs-you\nC.")
        XCTAssertTrue(second.contains("- 2026-11-26 17:00 · mac: Go."))
        XCTAssertEqual(HandoffBodySegment.parse(second).compactMap { if case .reply(let stamp, _) = $0 { stamp } else { nil } }, ["2026-11-26 16:00", "2026-11-26 17:00"])
    }

    /// The draft keeps the `rev` it started from: a change made on a computer and brought by a
    /// refresh while the draft is open is not overwritten.
    func testSaveAfterARefreshWithAChangeElsewhereIsRefused() throws {
        try run {
            let client = MockHubClient(options: MockOptions())
            let model = AppModel(mode: .mock(MockOptions()), client: client, stores: AppModel.preview().repository.stores, pairing: .paired(host: "mock"))
            let store = model.handoffs
            await store.refresh()
            let id = "2026-11-25-payments-review"
            store.beginEditing(id)
            _ = try await client.send(Routes.Handoffs.update(id, HandoffEdit(title: "Changed on windows", body: "Other."), rev: nil))
            await store.refresh()
            XCTAssertEqual(store.handoff(id)?.title, "Changed on windows")
            do throws(APIError) {
                _ = try await store.save(id, title: "Mine", body: "Mine.")
                XCTFail("saved over the other change")
            } catch {
                guard case .changedElsewhere = error else { return XCTFail("\(error)") }
            }
            guard case .sent = try await store.save(id, title: "Mine", body: "Mine.") else { return XCTFail("not sent") }
            XCTAssertEqual(store.handoff(id)?.title, "Mine", "after the 412 the draft is saved against the version shown")
        }
    }

    /// Terminer, then Restaurer before the first write lands: the response of the first does not
    /// draw the note done again.
    func testANewerChangeKeepsItsOverlayWhenTheOlderOneLands() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.handoffs
            await store.refresh()
            let id = "2026-11-25-payments-review"
            let done = try XCTUnwrap(store.apply(.done, to: id))
            let restore = try XCTUnwrap(store.apply(.restore, to: id))
            guard case .sent = await store.commit(.done, done) else { return XCTFail("not sent") }
            XCTAssertEqual(store.handoff(id)?.state, .open, "the restore waiting behind its toast stays on screen")
            await store.refresh()
            XCTAssertEqual(store.handoff(id)?.state, .open)
            guard case .sent = await store.commit(.restore, restore) else { return XCTFail("not sent") }
            XCTAssertEqual(store.handoff(id)?.state, .open)
        }
    }

    /// A note written offline carries this computer's name, and once sent its temporary id
    /// leads to the real note.
    func testNoteWrittenOfflineOnTheMacAndSent() throws {
        try run {
            let client = MockHubClient(options: MockOptions())
            let model = AppModel(mode: .mock(MockOptions()), client: client, stores: AppModel.preview().repository.stores, pairing: .paired(host: "mock"))
            let store = model.handoffs
            await store.refresh()
            await client.setOffline(true)
            let new = NewHandoff(title: "Relire hors ligne", repo: nil, branch: nil, goal: "Relire.", whereItStands: nil, nextSteps: "- Lire.", space: .pro)
            let local = try await store.create(new, idempotencyKey: "k-sent")
            XCTAssertEqual(local.from, store.author)
            XCTAssertNotEqual(local.from, "iphone", "the Mac never signs as the phone")
            await client.setOffline(false)
            _ = await model.repository.stores.outbox.flush(using: client)
            await store.refresh()
            let sent = try XCTUnwrap(store.handoff(local.id), "the temporary id still opens the note")
            XCTAssertFalse(HandoffsStore.isLocal(sent.id))
            XCTAssertEqual(sent.title, "Relire hors ligne")
        }
    }

    func testOldTasksDataReadsAsOverdueNotAhead() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.tasks
            await store.refresh()
            let later = try XCTUnwrap(LocalDay("2027-03-01"))
            for task in store.tasks where !task.repeats && task.state != .past {
                if task.isOverdue(today: later) {
                    XCTAssertEqual(task.section(today: later), .today)
                    XCTAssertTrue(task.contextWords(today: later).first?.hasPrefix("prévue") ?? false)
                }
            }
            XCTAssertTrue(store.tasks.contains { $0.isOverdue(today: later) }, "a fixture one-off is before March")
            for task in store.tasks where task.repeats && task.state != .past {
                XCTAssertFalse(task.contextWords(today: later).contains { $0.hasPrefix("prochaine") }, "no next run in the past")
            }
        }
    }

    func testRunPendingOffersCancelNotDone() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.handoffs
            await store.refresh()
            let running = try XCTUnwrap(store.handoff("2026-11-26-upgrade-deps"))
            let actions = HandoffActions(handoff: running, store: store, toasts: model.toasts) { _ in }
            XCTAssertFalse(actions.canMarkDone)
            XCTAssertTrue(actions.canCancel)
            XCTAssertFalse(actions.canCopyCommand, "a run note is never picked up by hand")
            let plain = try XCTUnwrap(store.handoff("2026-11-25-payments-review"))
            XCTAssertTrue(HandoffActions(handoff: plain, store: store, toasts: model.toasts) { _ in }.canCopyCommand)
        }
    }

    func testTaskCancelSurvivesARefreshBehindTheToast() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.tasks
            await store.refresh()
            let id = "2026-11-02-veille"
            let applied = try XCTUnwrap(store.apply(.cancel, to: id))
            await store.refresh()
            XCTAssertEqual(store.task(id)?.state, .past, "a refresh while the toast shows keeps it cancelled")
            guard case .sent = await store.commit(.cancel, applied) else { return XCTFail("not sent") }
            await store.refresh()
            XCTAssertEqual(store.task(id)?.state, .past)
            XCTAssertTrue(store.canceledIDs.contains(id))
            XCTAssertTrue(try XCTUnwrap(store.task(id)).contextWords(canceledHere: true).first?.hasPrefix("annulée") ?? false)
        }
    }

    func testTasks() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.tasks
            await store.refresh()
            let briefingSection = try XCTUnwrap(store.task("2026-11-01-briefing")).section()
            let lines = store.tasks.lines(in: briefingSection)
            let briefing = try XCTUnwrap(lines.firstIndex { $0.id == "2026-11-01-briefing" })
            XCTAssertTrue(lines[briefing + 1].isNested, "a folded task follows its digest")
            XCTAssertEqual(store.tasks.lines(in: .past).map(\.id), ["2026-11-15-impots"])
            let applied = try XCTUnwrap(store.apply(.cancel, to: "2026-11-02-veille"))
            XCTAssertEqual(store.task("2026-11-02-veille")?.state, .past)
            guard case .sent = await store.commit(.cancel, applied) else { return XCTFail("not sent") }
            XCTAssertNil(store.apply(.skip, to: "2026-11-26-gateau"), "a one-off cannot be skipped")
        }
    }

    func testANewerTaskChangeStaysWhenTheOlderOneLands() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.tasks
            await store.refresh()
            let task = try XCTUnwrap(store.tasks.first { $0.repeats && $0.state != .past && !$0.skippedToday })
            let target = task.space.other
            let skip = try XCTUnwrap(store.apply(.skip, to: task.id))
            _ = try XCTUnwrap(store.apply(.move(target), to: task.id))
            guard case .sent = await store.commit(.skip, skip) else { return XCTFail("not sent") }
            XCTAssertEqual(store.task(task.id)?.space, target, "the move waiting behind its toast stays on screen")
            await store.refresh()
            XCTAssertEqual(store.task(task.id)?.space, target)
        }
    }

    func testDeleteOfANoteAlreadyGoneCountsAsSent() throws {
        try run {
            let model = AppModel.preview(MockOptions())
            let store = model.handoffs
            await store.refresh()
            let id = "2026-11-24-salon-ideas"
            let applied = try XCTUnwrap(store.apply(.delete, to: id))
            guard case .sent = await store.commit(.delete, applied) else { return XCTFail("not sent") }
            guard case .sent = await store.commit(.delete, applied) else { return XCTFail("a 404 on delete is what was asked") }
            XCTAssertNil(store.handoff(id))
        }
    }

    func testOnlyRetryableFailuresOfferRetry() {
        XCTAssertTrue(NoteErrors.isRetryable(.offline))
        XCTAssertTrue(NoteErrors.isRetryable(.server(status: 500, code: nil, detail: nil)))
        XCTAssertFalse(NoteErrors.isRetryable(.notFound))
        XCTAssertFalse(NoteErrors.isRetryable(.runsByItself))
    }

    func testPeekIsTheFirstParagraphWithoutHeadings() {
        let note = Handoff(id: "n", space: .pro, title: "T", from: "mac", date: "2026-11-26 10:00", body: "## Goal\nFix the importer\nfor dates.\n\n## Next\n- step")
        XCTAssertEqual(note.peekText?.hasPrefix("Fix the importer for dates."), true)
    }

    func testRepeatLabels() {
        XCTAssertEqual(TasksCopy.repeatLabel("day"), "chaque jour")
        XCTAssertEqual(TasksCopy.repeatLabel("monday, thursday"), "chaque lundi et jeudi")
        XCTAssertEqual(TasksCopy.repeatLabel("3 days"), "tous les 3 jours")
        XCTAssertEqual(TasksCopy.repeatLabel("fortnight"), "fortnight")
    }
}

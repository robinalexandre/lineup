import HubAPI
import HubCore
import HubDesign
import HubDesignGallery
import HubStore
import SwiftUI
import XCTest

@testable import Lineup

/// A session's Modifications (DESIGN §6.7, hub-api.md §8.12) on the mock hub's demo session:
/// both lists with an image's two sides and the notes, lines picked for a note, a runner that
/// needs an update and one that does not answer, the turn's card in the transcript, and the
/// message "Envoyer les notes…" sends. `sessions-changes*-mac-<light|dark>.png`.
@MainActor
final class SessionChangesSnapshots: XCTestCase {
    private let importer = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"

    func testChangesWithNotes() async throws {
        let model = try await loaded()
        let answer = try XCTUnwrap(model.sessionChanges.answer(importer).value)
        XCTAssertEqual(answer.changes?.id, MockServer.demoChangesID)
        XCTAssertEqual(answer.notes.count, 3)
        XCTAssertEqual(answer.unresolved, 2)
        try shot(SessionChangesScreen(sessionID: importer), "sessions-changes", model, height: 1900)
    }

    func testLinesPickedAndAFileAskedFor() async throws {
        let model = try await loaded()
        var picked = DiffNoteSelection(path: "tests/test_statements.py", hunk: 0, side: .right, line: 24)
        picked = picked.extended(to: 26).selection
        try shot(
            SessionChangesScreen(sessionID: importer, focus: "tests/test_statements.py", selection: picked, in: .uncommitted),
            "sessions-changes-selection", model, height: 1100)
    }

    func testRunnerStates() async throws {
        let model = try await loaded()
        let offline = "offline-demo"
        var stale = SessionChangesAnswer(
            changes: MockServer.demoChanges(reportedAt: HubClock.now.addingTimeInterval(-3 * 3600)),
            request: ChangeRequest(id: "ch_1", state: .expired, createdAt: HubClock.now), runner: .offline)
        stale.changes?.uncommitted = ChangeList()
        model.sessionChanges.show(stale, session: offline)
        try shot(SessionChangesScreen(sessionID: offline), "sessions-changes-offline", model, height: 900)

        let older = "older-demo"
        model.sessionChanges.show(SessionChangesAnswer(runner: .needsUpdate), session: older)
        try shot(SessionChangesScreen(sessionID: older), "sessions-changes-needs-update", model, height: 500)
    }

    func testTurnCardAndSending() async throws {
        let model = try await loaded()
        let messages = try await model.repository.client.send(Routes.Sessions.messages(importer, limit: 100))
        XCTAssertEqual(TurnEdits.files(in: messages.messages)[5], ["src/importer/statements.py", "tests/test_statements.py"])
        // The transcript read once, as a visit before would have: the screen shows it at once.
        await TranscriptModel(target: .session(importer)).load(using: model.sessions)
        model.router.showDetail(TranscriptTarget.session(importer).route)
        try shot(TranscriptScreen(target: .session(importer)), "sessions-changes-turn", model, height: 1600, settle: 2)

        let draft = try await model.sessionChanges.draft(session: importer)
        XCTAssertEqual(draft.notes.count, 2)
        try shot(SessionChangesSendSheet(sessionID: importer, draft: draft), "sessions-changes-send", model, height: 800, width: 640)
        try await model.sessionChanges.send(draft, session: importer, key: "snapshot")
        XCTAssertEqual(model.sessionChanges.answer(importer).value?.note("sn_demo_naive")?.note.sentCount, 1)
    }

    // MARK: Helpers

    private func loaded() async throws -> AppModel {
        let model = AppModel.devPreview()
        XCTAssertTrue(model.capabilities.readsSessionChanges, "the demo serves it")
        await model.sessions.refresh()
        await model.sessions.loadDetail(importer)
        await model.sessionChanges.open(session: importer)
        return model
    }

    private func shot(
        _ view: some View, _ name: String, _ model: AppModel, height: CGFloat, width: CGFloat = 900, settle: TimeInterval = 1.2
    ) throws {
        let framed = NavigationStack { view }.lineupEnvironment(model).undoToast(model.toasts)
        for scheme in [ColorScheme.light, .dark] {
            let size = CGSize(width: width, height: height)
            let data = try XCTUnwrap(MacSnapshot.png(of: framed, size: size, colorScheme: scheme, settle: settle), name)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "\(name)-mac-\(scheme == .dark ? "dark" : "light").png"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

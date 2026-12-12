import HubAPI
import HubCore
import HubDesign
import HubDesignGallery
import SwiftUI
import XCTest

@testable import Lineup

/// "Fichiers modifiés" with review notes (DESIGN §6.3, hub-api.md §7.6), on the mock hub's
/// demo PR: the summary that sends them, a note pinned under its lines, a resolved one, one
/// whose lines changed since (off the diff), lines picked with the selection bar, and a note
/// that could not be saved. `dev-pr-files-notes*-mac-<light|dark>.png`.
@MainActor
final class PullRequestNotesSnapshots: XCTestCase {
    private let pr = MockServer.demoNotesPR

    func testFilesWithNotes() async throws {
        let model = try await loaded()
        XCTAssertEqual(model.dev.notes(pr: pr).value?.notes.count, 3)
        XCTAssertEqual(model.dev.notes(pr: pr).value?.unresolved, 2)
        try shot(PullRequestFilesView(id: pr), "dev-pr-files-notes", model)
    }

    func testLinesPickedForANote() async throws {
        let model = try await loaded()
        var picked = DiffNoteSelection(path: "src/widgets/export.py", hunk: 0, side: .right, line: 14)
        picked = picked.extended(to: 15).selection
        try shot(PullRequestFilesView(id: pr, selection: picked), "dev-pr-files-notes-selection", model)
    }

    func testANoteThatCouldNotBeSaved() async throws {
        let model = try await loaded()
        let client = try XCTUnwrap(model.repository.client as? MockHubClient)
        await client.setOffline(true)
        await model.dev.addNote(
            pr: pr,
            NewPullRequestNote(
                path: "tests/test_export.py", side: .right, startLine: 1, endLine: 2, head: MockServer.demoHead,
                text: "Name the test after what it checks."))
        XCTAssertNotNil(model.dev.noteDrafts(pr: pr).first?.failure)
        try shot(PullRequestFilesView(id: pr), "dev-pr-files-notes-failed", model)
    }

    func testWritesGoThroughTheHubAndShowAtOnce() async throws {
        let model = try await loaded()
        let note = try XCTUnwrap(model.dev.notes(pr: pr).value?.note("pn_demo_sorted"))
        await model.dev.setResolved(pr: pr, note: note, true)
        XCTAssertEqual(model.dev.notes(pr: pr).value?.unresolved, 1)
        await model.dev.addNote(
            pr: pr,
            NewPullRequestNote(path: "src/widgets/export.py", side: .left, startLine: 11, endLine: 12, head: MockServer.demoHead, text: "Why drop this?"))
        XCTAssertTrue(model.dev.noteDrafts(pr: pr).isEmpty)
        let added = try XCTUnwrap(model.dev.notes(pr: pr).value?.notes.last)
        XCTAssertEqual(added.code, ["-    for row in rows:", "-        writer.writerow(row)"])
        XCTAssertEqual(model.dev.notes(pr: pr).value?.unresolved, 2)
        await model.dev.deleteNote(pr: pr, note: added)
        XCTAssertEqual(model.dev.notes(pr: pr).value?.notes.count, 3)
        // Another device's change shows at the next read.
        await model.dev.markNotesSent(pr: pr, ids: ["pn_demo_sorted", "pn_demo_outdated"])
        XCTAssertEqual(model.dev.notes(pr: pr).value?.note("pn_demo_outdated")?.sentCount, 1)
        XCTAssertEqual(model.dev.notes(pr: pr).value?.note("pn_demo_sorted")?.sentCount, 1, "a resolved note is not marked sent")
    }

    // MARK: Helpers

    private func loaded() async throws -> AppModel {
        let model = AppModel.devPreview()
        model.capabilities.update(HubAbout(features: [
            "dev", "dev_pr_files", "dev_pr_notes", "sessions", "sessions_remote", "dev_to_session",
        ]))
        await model.dev.refresh()
        XCTAssertNotNil(model.dev.pullRequest(pr))
        await model.dev.loadFiles(pr: pr)
        await model.dev.loadNotes(pr: pr)
        return model
    }

    private func shot(_ view: some View, _ name: String, _ model: AppModel) throws {
        let framed = NavigationStack { view }.lineupEnvironment(model).undoToast(model.toasts)
        for scheme in [ColorScheme.light, .dark] {
            let data = try XCTUnwrap(MacSnapshot.png(of: framed, size: CGSize(width: 900, height: 1100), colorScheme: scheme), name)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "\(name)-mac-\(scheme == .dark ? "dark" : "light").png"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

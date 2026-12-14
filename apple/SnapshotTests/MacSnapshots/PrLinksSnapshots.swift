import HubAPI
import HubCore
import HubDesign
import HubDesignGallery
import HubStore
import SwiftUI
import XCTest

@testable import Lineup

/// A PR linked to a session, or unlinked, by hand (DESIGN §4.5, hub-api.md §8.8) on the demo hub:
/// the sheets, the session with a PR it was given, the PR with its sessions, and a write the hub
/// cannot take, put back. `sessions-prlinks-*-mac-<light|dark>.png`.
@MainActor
final class PrLinksSnapshots: XCTestCase {
    private let importer = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"
    private let pr = "widgets-412-117f2240"
    private let other = "widgets-420-ad4b837e"

    private func loaded() async throws -> AppModel {
        let model = AppModel.devPreview()
        XCTAssertTrue(model.capabilities.linksPullRequestsByHand, "the demo serves it")
        await model.dev.refresh()
        await model.sessions.refresh()
        await model.sessions.loadDetail(importer)
        XCTAssertNotNil(model.dev.activity)
        return model
    }

    func testLinkingAndUnlinking() async throws {
        let model = try await loaded()
        let session = try XCTUnwrap(model.sessions.summary(importer))
        let target = try XCTUnwrap(model.dev.pullRequest(other))
        let ref = PullRequestRef(target)
        XCTAssertEqual(ref.repo, "acme/widgets", "the owner comes from the PR's link")
        XCTAssertFalse(session.prs.contains { $0.names(repo: ref.repo, number: ref.number) })

        let tall = CGSize(width: 560, height: 1300)
        try snapshot(NavigationStack { LinkPullRequestSheet(session: session) }, model: model, named: "sessions-prlinks-sheet", size: tall)
        try snapshot(
            NavigationStack { LinkSessionSheet(pr: ref, linked: []) }, model: model, named: "sessions-prlinks-session-sheet",
            size: CGSize(width: 560, height: 700))

        // Linked from the session: shown at once, on the PR's row too, and kept once the hub answered.
        let outcome = await model.prLinks.link(ref, to: session)
        XCTAssertNotNil(outcome.response)
        let linked = try XCTUnwrap(model.sessions.summary(importer))
        XCTAssertEqual(linked.prs.last?.number, ref.number)
        XCTAssertEqual(linked.prs.last?.manual, true)
        XCTAssertEqual(linked.pr?.number, ref.number)
        XCTAssertEqual(model.dev.pullRequest(other)?.sessions?.first?.id, importer)

        model.router.showDetail(TranscriptTarget.session(importer).route)
        try snapshot(
            NavigationStack { TranscriptScreen(target: .session(importer)) }, model: model, named: "sessions-prlinks-session",
            size: CGSize(width: 920, height: 760))
        try snapshot(
            NavigationStack { PullRequestDetailView(id: other) }.navigationDestination(for: Route.self) { RouteView(route: $0) },
            model: model, named: "sessions-prlinks-pr")

        // Unlinked from the PR.
        let removed = await model.prLinks.unlink(PullRequestRef(try XCTUnwrap(model.dev.pullRequest(other))), from: linked)
        XCTAssertNotNil(removed.response)
        XCTAssertFalse(try XCTUnwrap(model.sessions.summary(importer)).prs.contains { $0.number == ref.number })
        XCTAssertEqual(model.dev.pullRequest(other)?.sessions?.contains { $0.id == importer }, false)
    }

    /// A hub that cannot be reached: the screen is as it was and the write says why.
    func testARefusedLinkIsPutBack() async throws {
        let model = try await loaded()
        let session = try XCTUnwrap(model.sessions.summary(importer))
        let ref = PullRequestRef(try XCTUnwrap(model.dev.pullRequest(other)))
        let before = session.prs
        let mock = try XCTUnwrap(model.repository.client as? MockHubClient)
        await mock.setOffline(true)
        let outcome = await model.prLinks.link(ref, to: session)
        XCTAssertTrue(outcome.isRolledBack)
        XCTAssertEqual(model.sessions.summary(importer)?.prs, before)
        XCTAssertNotEqual(model.dev.pullRequest(other)?.sessions?.first?.id, importer)
        XCTAssertNotNil(model.repository.rollbacks.latest)

        // A PR the session already had comes back where it was when its unlink is refused.
        let had = try XCTUnwrap(before.first)
        let gone = await model.prLinks.unlink(PullRequestRef(had), from: session)
        XCTAssertTrue(gone.isRolledBack)
        XCTAssertEqual(model.sessions.summary(importer)?.prs, before)
    }

    func testTypedNumbers() {
        XCTAssertTrue(PullRequestRef.isRepository("acme/widgets"))
        XCTAssertTrue(PullRequestRef.isRepository("a.b-c_d/e"))
        for bad in ["", "widgets", "acme/", "/widgets", "a/b/c", "acme/wid gets", "acme/wid#gets"] {
            XCTAssertFalse(PullRequestRef.isRepository(bad), bad)
        }
    }

    private func snapshot(_ view: some View, model: AppModel, named name: String, size: CGSize = CGSize(width: 560, height: 760)) throws {
        let root = view.lineupEnvironment(model).undoToast(model.toasts)
        for scheme in [ColorScheme.light, .dark] {
            let data = try XCTUnwrap(MacSnapshot.png(of: root, size: size, colorScheme: scheme, settle: 1.2), name)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "\(name)-mac-\(scheme == .dark ? "dark" : "light").png"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

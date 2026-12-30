import HubAPI
import HubCore
import XCTest

@testable import Lineup

/// The screen of the assistant's name, character and face, on the mock hub.
@MainActor
final class IdentityStoreTests: XCTestCase {
    private let client = MockHubClient(options: MockOptions())
    /// How many times the rest of the app was told to read `/about` again.
    private var told = 0

    private func loaded() async -> IdentityStore {
        let store = IdentityStore(client: client) { [weak self] in self?.told += 1 }
        await store.load()
        XCTAssertNil(store.loadError)
        return store
    }

    func testANameIsSavedTrimmedAndTold() async {
        let store = await loaded()
        XCTAssertEqual(store.draft.name, "Assistant")
        XCTAssertNil(store.patch, "nothing changed yet")
        store.draft.name = "Nova "
        store.draft.persona = "Brief and warm."
        let saved = await store.save()
        XCTAssertTrue(saved)
        XCTAssertEqual(store.draft.name, "Nova")
        XCTAssertNil(store.patch)
        XCTAssertEqual(store.identity?.personaSource, .app)
        XCTAssertEqual(told, 1)
    }

    func testARefusedNameKeepsWhatWasTyped() async {
        let store = await loaded()
        store.draft.name = "one two three four"
        let saved = await store.save()
        XCTAssertFalse(saved)
        XCTAssertEqual(store.draft.name, "one two three four")
        XCTAssertEqual(store.problem?.part, .identity)
        XCTAssertEqual(store.problem?.cause, .hub(.invalid(field: "name", detail: "This name is not valid.")))
        XCTAssertEqual(told, 0)
    }

    func testGivingTheNameBackKeepsThePersonaBeingTyped() async {
        let store = await loaded()
        store.draft.name = "Nova"
        await store.save()
        store.draft.persona = "Not saved yet"
        await store.takeServerName()
        XCTAssertEqual(store.draft.name, "Assistant")
        XCTAssertEqual(store.draft.persona, "Not saved yet")
        XCTAssertEqual(told, 2)
    }

    func testAPictureIsAPreviewUntilItIsChosen() async throws {
        let store = await loaded()
        store.request = " a calm fox "
        await store.generate(refining: false)
        let first = try XCTUnwrap(store.shown)
        XCTAssertEqual(first.description, "a calm fox")
        XCTAssertEqual(store.request, "")
        XCTAssertNil(store.identity?.face)
        XCTAssertFalse(store.showsCurrentFace)
        XCTAssertEqual(told, 0, "the face did not change")

        await store.useShown()
        XCTAssertTrue(store.showsCurrentFace)
        XCTAssertEqual(told, 1)

        store.request = "bluer"
        await store.generate(refining: true)
        let second = try XCTUnwrap(store.shown)
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertEqual(store.identity?.face, first.id)

        await store.delete(second)
        XCTAssertEqual(store.shown, first, "back to the face once the version looked at is gone")

        await store.removeFace()
        XCTAssertNil(store.identity?.face)
        XCTAssertEqual(store.identity?.versions, [first], "the versions stay")
        XCTAssertEqual(told, 2)
    }

    func testAnImportIsAVersionAndAFileThatIsNoPictureIsSaid() async {
        let store = await loaded()
        await store.importFace { FaceUpload(mimeType: "image/jpeg", data: Data([0xFF, 0xD8])) }
        XCTAssertEqual(store.identity?.versions.count, 1)
        XCTAssertEqual(store.picked, store.identity?.versions.first?.id)
        await store.importFace { nil }
        XCTAssertEqual(store.problem, IdentityStore.Problem(part: .face, cause: .unreadable))
        XCTAssertEqual(store.identity?.versions.count, 1)
        XCTAssertNil(store.work)
    }

    func testNothingIsGeneratedWithoutADescriptionOrAProvider() async {
        let store = await loaded()
        store.request = "  "
        await store.generate(refining: false)
        store.request = "a calm fox"
        await store.generate(refining: true)
        let asked = await client.recordedRequests().filter { $0.path == "/assistant/face/generate" }
        XCTAssertTrue(asked.isEmpty, "a blank description, then no version to change")

        await client.server.removeImageProvider()
        await store.load()
        XCTAssertEqual(store.identity?.generation.available, false)
        await store.generate(refining: false)
        XCTAssertEqual(
            store.problem?.cause,
            .hub(.server(status: 409, code: "not_available", detail: "No image provider is set up on this server.")))
        XCTAssertEqual(store.request, "a calm fox", "what was typed stays")
    }

    func testWordsTypedWhileASaveRunsStay() async {
        var typed: (@MainActor () -> Void)?
        let store = IdentityStore(client: client) { typed?() }
        await store.load()
        typed = { store.draft.persona = "Typed meanwhile" }
        store.draft.name = "Nova"
        await store.save()
        XCTAssertEqual(store.draft.name, "Nova")
        XCTAssertEqual(store.draft.persona, "Typed meanwhile")
        XCTAssertNotNil(store.patch)
    }

    func testAPictureWhoseAnswerWasLostIsShownOnceRead() async throws {
        let store = await loaded()
        store.request = "a calm fox"
        await client.setOffline(true)
        await store.generate(refining: false)
        XCTAssertEqual(store.problem?.cause, .hub(.offline))
        XCTAssertEqual(store.request, "a calm fox")

        await client.setOffline(false)
        let made = try await client.send(Routes.Identity.generateFace("a calm fox")).version
        await store.load()
        XCTAssertEqual(store.shown, made)
        XCTAssertNil(store.problem)
        XCTAssertEqual(store.request, "", "the same picture is not billed twice")
        XCTAssertEqual(told, 0)
    }

    func testAFaceChosenElsewhereIsToldOnceRead() async throws {
        let store = await loaded()
        let made = try await client.send(Routes.Identity.generateFace("a calm fox")).version
        _ = try await client.send(Routes.Identity.chooseFace(try XCTUnwrap(made).id))
        await store.load()
        XCTAssertEqual(told, 1)
    }

    func testAnOlderServerAndNoNetworkAreTold() async {
        await client.fail("GET /assistant/identity", with: .notFound)
        let store = IdentityStore(client: client) {}
        await store.load()
        XCTAssertEqual(store.loadError, .notFound)
        XCTAssertNil(store.identity)
        await client.clearFailures()
        await store.load()
        XCTAssertNil(store.loadError)
        XCTAssertNotNil(store.identity)
    }
}

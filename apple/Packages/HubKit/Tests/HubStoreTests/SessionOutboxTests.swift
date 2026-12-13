import Foundation
import HubAPI
import HubCore
import HubFixtures
import Testing
@testable import HubStore

@Suite("Messages to a session waiting in the outbox")
struct SessionOutboxTests {
    let location = StorageLocation.temporary()
    let sessionID = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"

    func mock() -> MockHubClient {
        var options = MockOptions.fixed
        options.latency = .zero
        return MockHubClient(options: options)
    }

    func message(_ text: String, key: String, mode: String? = nil) -> RequestDescriptor {
        Routes.SessionsRemote.send(RemoteSend(sessionID: sessionID, text: text, permissionMode: mode))
            .idempotencyKey(key).descriptor
    }

    @Test("A message typed offline is still queued, with its text and key, after a relaunch")
    func survivesARestart() async throws {
        let outbox = Outbox(location: location)
        try await outbox.enqueue(message("Lance les tests", key: "k-1", mode: "plan"), label: "Message")
        try await outbox.enqueue(Routes.Reminders.done("2026-11-20-appeler-le-comptable").descriptor, label: "Fait")

        let relaunched = Outbox(location: location)
        let queued = await relaunched.sessionMessages()
        #expect(queued.map(\.send.text) == ["Lance les tests"])
        #expect(queued.first?.key == "k-1")
        #expect(queued.first?.send.sessionID == sessionID)
        #expect(queued.first?.send.permissionMode == "plan")
        #expect(queued.first?.shownID == RemoteCommand.localID(key: "k-1"))
        #expect(queued.first?.isFailed == false)
    }

    @Test("Images ride along and come back with the message, even past the inline body limit")
    func imagesComeBack() async throws {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(count: Outbox.inlineBodyLimit)
        let image = try #require(RemoteImage(data: bytes))
        let send = RemoteSend(sessionID: sessionID, text: "Regarde ça", attachments: [image])
        let outbox = Outbox(location: location)
        try await outbox.enqueue(
            Routes.SessionsRemote.send(send).idempotencyKey("k-img").descriptor, label: "Message")
        let queued = await Outbox(location: location).sessionMessages()
        #expect(queued.first?.send.attachments == [image])
    }

    @Test("Dropping a queued message removes it for good; the others keep their order")
    func dropping() async throws {
        let outbox = Outbox(location: location)
        let first = try await outbox.enqueue(message("Un", key: "k-1"), label: "Un")
        try await outbox.enqueue(message("Deux", key: "k-2"), label: "Deux")
        try await outbox.abandon(first.id)
        #expect(await outbox.sessionMessages().map(\.send.text) == ["Deux"])
        #expect(await Outbox(location: location).sessionMessages().map(\.key) == ["k-2"])
    }

    @Test("Offline keeps every message in order; online sends each one once under its key")
    func sentOnceWhenBackOnline() async throws {
        let client = mock()
        let outbox = Outbox(location: location)
        try await outbox.enqueue(message("Un", key: "k-1"), label: "Un")
        try await outbox.enqueue(message("Deux", key: "k-2"), label: "Deux")
        await client.setOffline(true)
        let offline = await outbox.drain(using: client)
        #expect(offline.stoppedBy == .offline)
        #expect(await outbox.sessionMessages().count == 2)

        await client.setOffline(false)
        let online = await outbox.drain(using: client)
        #expect(online.stoppedBy == nil)
        #expect(await outbox.sessionMessages().isEmpty)
        // A send again under the same key, as after a restart that lost the answer, adds nothing.
        _ = try await client.perform(message("Un", key: "k-1"))
        let texts = try await client.send(Routes.SessionsRemote.commands(sessionID: sessionID)).commands.compactMap(\.text)
        #expect(texts.filter { $0 == "Un" }.count == 1)
        #expect(texts.filter { $0 == "Deux" }.count == 1)
    }

    @Test("A write that is no message to a session is not listed as one")
    func otherWritesAreLeftOut() async throws {
        let outbox = Outbox(location: location)
        try await outbox.enqueue(Routes.Reminders.done("2026-11-20-appeler-le-comptable").descriptor, label: "Fait")
        #expect(await outbox.sessionMessages().isEmpty)
    }

    @Test("What was typed to a session is kept per session across a relaunch, and emptied when cleared")
    func drafts() async throws {
        let state = LocalState(location: location)
        try await state.saveSessionDraft("À moitié écrit", for: "a")
        try await state.saveSessionDraft("Autre", for: "b")
        #expect(await LocalState(location: location).sessionDraft(for: "a") == "À moitié écrit")
        try await state.saveSessionDraft("  \n", for: "a")
        let again = LocalState(location: location)
        #expect(await again.sessionDraft(for: "a") == nil)
        #expect(await again.sessionDraft(for: "b") == "Autre")
    }
}

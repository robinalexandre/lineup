import HubAPI
import HubCore
import HubDesign
import HubFixtures
import HubStore
import SwiftUI
import XCTest

@testable import Lineup

/// The chat (DESIGN §7.13): the thread with its proposals card, a voice exchange and a choice,
/// on the Mac and at iPhone width, light and dark; the other chat's actions; the empty thread.
@MainActor
final class ChatSnapshots: XCTestCase {
    private func loaded(_ options: MockOptions = .fixed) -> AppModel {
        let model = AppModel.preview(options)
        wait {
            await model.chat.load()
            let loader = HubImageLoader { [images = model.images] name in try await images.data(for: name, kind: .chatFile) }
            for message in model.chat.messages {
                for file in message.files {
                    if let name = file.imageCacheName { await HubImage.preload(name, using: loader, maxPixelSize: 800) }
                    if file.isAudio { await model.chat.prepareNote(file) }
                }
            }
        }
        return model
    }

    private func phone(_ model: AppModel, _ route: ChatRoute = .thread) -> some View {
        NavigationStack { ChatRootView(route: route) }
            .environment(\.shellColumn, .single)
            .lineupEnvironment(model)
    }

    func testThreadOnTheMac() throws {
        let model = loaded()
        model.router.reveal(.chat(.thread))
        try snapshotShell(model, named: "chat-mac")
    }

    func testThreadAtPhoneWidth() throws {
        try snapshotView(phone(loaded()), named: "chat-phone", size: CGSize(width: 393, height: 852))
    }

    /// The whole demo thread at once: the briefing, a photo, the voice exchange, the card.
    func testWholeThreadAtPhoneWidth() throws {
        try snapshotView(phone(loaded()), named: "chat-phone-whole", size: CGSize(width: 393, height: 1820))
    }

    func testAnsweredCard() throws {
        let model = loaded()
        let card = try XCTUnwrap(model.chat.messages.first { $0.kind == .proposals })
        wait {
            _ = await model.chat.approve(Array(card.items.prefix(2)), on: card)
            _ = await model.chat.decline([card.items[2]], on: card)
        }
        try snapshotView(phone(model), named: "chat-phone-answered", size: CGSize(width: 393, height: 852))
    }

    /// The user's emoji under a reply, the assistant's under the user's message.
    func testReactions() throws {
        let model = loaded()
        let reply = try XCTUnwrap(model.chat.messages.last { $0.canReact })
        var mine = try XCTUnwrap(model.chat.messages.last { $0.isFromUser })
        mine.reaction = "❤️"
        model.chat.apply(.messageChanged(mine))
        wait { await model.chat.react("👍", to: reply) }
        try snapshotView(phone(model), named: "chat-phone-reactions", size: CGSize(width: 393, height: 1820))
    }

    func testOtherChatWaiting() throws {
        let model = loaded()
        try snapshotView(phone(model, .waiting(thread: "whatsapp")), named: "chat-whatsapp-waiting", size: CGSize(width: 560, height: 460))
    }

    /// "Parler à <name> avec Siri": the phrases that work, then the steps for the name.
    func testSheetForSiri() throws {
        let model = loaded()
        try snapshotView(SiriGuideSheet().lineupEnvironment(model), named: "chat-siri-guide", size: CGSize(width: 520, height: 620))
    }

    /// A long action: its short line with the exact one folded, then unfolded after a hostile read.
    func testLongActions() throws {
        let exact =
            "Lancer le job « Quittances » sur sam/shelf : Chaque mois, lire les quittances reçues par mail et les classer par "
            + "locataire. ⏎ Supprimer ensuite l’ancien export quittances.csv et ouvrir une pull request sans la fusionner."
        let short = "Lancer le job « Quittances » sur sam/shelf : Chaque mois, lire les quittances… (Supprimer, quittances.csv)"
        for read in [ChatRead.others, .hostile] {
            let items = [
                ChatItem(number: 1, rev: "a", summary: exact, short: short, read: read, status: .pending),
                ChatItem(number: 2, rev: "b", summary: "Classer le mail « Facture 42 » dans Factures", read: read, status: .pending),
                ChatItem(number: 3, rev: "c", summary: exact, short: short, read: read, status: .done),
            ]
            let poll = ProposalPoll(items: items, approve: { _ in }, decline: { _ in }).padding(Spacing.l).lineupEnvironment(loaded())
            try snapshotView(poll, named: "chat-long-actions-\(read.rawValue)", size: CGSize(width: 393, height: 760))
        }
    }

    /// A job's report: its title, what it asks and its pull request, the rest folded.
    func testJobReport() throws {
        let model = loaded()
        let report = ChatJobReport(
            head: "✅ Job a3f1 « Cache des prix » terminé", detail: "Le cache est en place.\n\n👉 Relire et fusionner la pull request.",
            pullRequest: "https://github.com/me/shop/pull/12", needs: "Relire et fusionner la pull request.")
        model.chat.apply(
            .message(ChatMessage(id: "m_job", seq: 999, role: .assistant, kind: .report, text: report.head, createdAt: Fixtures.now, job: report)))
        try snapshotView(phone(model), named: "chat-phone-job-report", size: CGSize(width: 393, height: 852))
    }

    func testEmptyThread() throws {
        let model = loaded(MockOptions(scenario: .empty, clock: .fixed(MockOptions.fixedNow)))
        try snapshotView(phone(model), named: "chat-phone-empty", size: CGSize(width: 393, height: 700))
    }

    private func wait(_ work: @escaping @MainActor () async -> Void) {
        let done = expectation(description: "loaded")
        Task {
            await work()
            done.fulfill()
        }
        wait(for: [done], timeout: 20)
    }
}

/// The store's rules: approvals by number and rev, the progress folding, the events.
@MainActor
final class ChatStoreTests: XCTestCase {
    private func store() -> (ChatStore, MockHubClient) {
        let client = MockHubClient(options: .fixed)
        let stores = HubStores(location: .temporary(), keychain: KeychainStore(storage: MemorySecretStorage()))
        return (ChatStore(repository: Repository(client: client, stores: stores, now: { Fixtures.now })), client)
    }

    func testApprovingASelectionRunsOnlyItAndShowsTheResult() async throws {
        let (store, client) = store()
        await store.load()
        let card = try XCTUnwrap(store.messages.first { $0.kind == .proposals })
        let answer = await store.approve([card.items[0]], on: card)
        guard case .sent = answer else { return XCTFail("not sent: \(answer)") }
        let updated = try XCTUnwrap(store.messages.first { $0.id == card.id })
        XCTAssertEqual(updated.items.map(\.status), [.done, .pending, .pending])
        XCTAssertEqual(store.messages.last?.kind, .result)
        XCTAssertEqual(store.approvals, 1)
        let sent = await client.recordedRequests().last { $0.path == "/chat/proposals/approve" }
        let body = try XCTUnwrap(sent?.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        XCTAssertEqual((body["items"] as? [[String: Any]])?.count, 1)
        XCTAssertNotNil(sent?.headers["Idempotency-Key"])
    }

    func testAStaleRevRunsNothingAndReloads() async throws {
        let (store, _) = store()
        await store.load()
        let card = try XCTUnwrap(store.messages.first { $0.kind == .proposals })
        var stale = card.items[0]
        stale.rev = "000000000000"
        let answer = await store.approve([stale], on: card)
        guard case .changed = answer else { return XCTFail("expected changed: \(answer)") }
        XCTAssertEqual(store.messages.first { $0.id == card.id }?.pendingItems.count, 3)
        XCTAssertEqual(store.approvals, 0)
    }

    func testProgressFoldsOnceTheReplyIsThere() async throws {
        let (store, _) = store()
        await store.load()
        XCTAssertFalse(store.shown.contains { $0.kind == .progress })
        let progress = ChatMessage(id: "m_p", seq: 99, role: .assistant, kind: .progress, text: "Je cherche", createdAt: Fixtures.now, turn: "t_new")
        store.apply(.message(progress))
        XCTAssertTrue(store.shown.contains { $0.id == "m_p" })
        store.apply(.message(ChatMessage(id: "m_r", seq: 100, role: .assistant, text: "Voilà", createdAt: Fixtures.now, turn: "t_new")))
        XCTAssertFalse(store.shown.contains { $0.id == "m_p" })
    }

    func testEventsUpdateMessagesInPlaceAndTheState() async throws {
        let (store, _) = store()
        await store.load()
        var voice = try XCTUnwrap(store.messages.first { $0.kind == .voice && $0.isFromUser })
        voice.transcript = "Autre chose"
        store.apply(.messageChanged(voice))
        XCTAssertEqual(store.messages.first { $0.id == voice.id }?.transcript, "Autre chose")
        store.apply(.state(ChatState(working: true, turn: "t_1", progress: "Je lis")))
        XCTAssertTrue(store.state.working)
        store.apply(.turn(ChatTurn(id: "t_1", status: .done, message: "m_x", createdAt: Fixtures.now)))
        XCTAssertFalse(store.state.working)
    }

    func testAReactionShowsAtOnceAndGoesBackWhenRefused() async throws {
        let (store, client) = store()
        await store.load()
        let reply = try XCTUnwrap(store.messages.last { $0.canReact })
        await store.react("👍", to: reply)
        XCTAssertEqual(store.messages.first { $0.id == reply.id }?.reaction, "👍")
        await client.setOffline(true)
        await store.react(nil, to: reply)
        XCTAssertEqual(store.messages.first { $0.id == reply.id }?.reaction, "👍")
        XCTAssertEqual(store.failures, 1)
        let card = try XCTUnwrap(store.messages.first { $0.kind == .proposals })
        await store.react("👍", to: card)
        XCTAssertNil(store.messages.first { $0.id == card.id }?.reaction)
        XCTAssertEqual(store.approvals, 0)
    }

    /// A link in a reply that read others' content asks first, until the user sends or opens
    /// its site; a link in a clean reply opens at once.
    func testLinksAskFirstAfterReadingOthersContent() async throws {
        let (store, _) = store()
        await store.load()
        let hostile = try XCTUnwrap(store.messages.first { $0.read == .hostile && $0.text.contains("espace-client") })
        let url = try XCTUnwrap(URL(string: "https://espace-client.example.net/facture"))
        let first = store.checkLink(url, text: "ton espace client", in: hostile)
        XCTAssertEqual(first.action, .ask)
        XCTAssertEqual(first.host, "espace-client.example.net")
        XCTAssertEqual(first.reasons, [.unfamiliar])

        store.opened(first.host)
        XCTAssertEqual(store.checkLink(url, text: nil, in: hostile).action, .open)

        let clean = try XCTUnwrap(store.messages.first { $0.read == .none && !$0.isFromUser })
        let other = try XCTUnwrap(URL(string: "https://shop.example.org/"))
        XCTAssertEqual(store.checkLink(other, text: nil, in: clean).action, .open)
        XCTAssertEqual(store.checkLink(other, text: "www.ma-banque.example", in: clean).reasons, [.mismatch])
    }

    func testAMessageThatCannotGoStaysWithRetry() async throws {
        let (store, client) = store()
        await store.load()
        await client.setOffline(true)
        let sent = await store.send(text: "Bonjour", attachments: [])
        XCTAssertFalse(sent)
        XCTAssertEqual(store.outgoing.count, 1)
        XCTAssertNotNil(store.outgoing.first?.failed)
        await client.setOffline(false)
        await store.retry(try XCTUnwrap(store.outgoing.first?.id))
        XCTAssertTrue(store.outgoing.isEmpty)
        XCTAssertEqual(store.messages.last?.text, "Bonjour")
        XCTAssertTrue(store.state.working)
    }
}

import Foundation
import HubFixtures
import Testing

@testable import HubAPI
@testable import HubCore

@Suite("The user's proof on an action's card")
struct ProofTests {
    private static let item = #"""
        {"number": 3, "rev": "9f2c4e1a7b3d", "summary": "Request a transfer", "read": "others", "status": "pending", "note": null,
         "proof": {"kind": "transfer", "action": "Request this transfer", "text": "120.50 EUR to Example Hosting\nIBAN: FR76 3000 6000 0112 3456 7890 189",
                   "expires_at": "2026-12-23T10:15:00Z", "later": {"x": 1}}}
        """#

    private func proofMock(_ card: MockOptions.ProofCard = .transfer) -> MockHubClient {
        MockHubClient(options: MockOptions(clock: .fixed(Fixtures.now), proof: card))
    }

    private func waiting(_ mock: MockHubClient) async throws -> ChatItem {
        let found = try await mock.send(Routes.Chat.messages()).messages.flatMap(\.items).first(where: \.needsProof)
        return try #require(found)
    }

    // MARK: Reading

    @Test("An item reads its proof, line breaks kept, and round-trips")
    func item() throws {
        let item = try HubJSON.decode(ChatItem.self, from: Data(Self.item.utf8))
        let proof = try #require(item.proof)
        #expect(item.needsProof && !item.sendsEmail)
        #expect(proof.kind == .transfer && proof.action == "Request this transfer")
        #expect(proof.text.split(separator: "\n").count == 2)
        #expect(try HubJSON.decode(ChatItem.self, from: HubJSON.encode(item)) == item)
    }

    @Test("An unknown kind still shows; a proof of another shape is never taken for an ordinary action")
    func tolerance() throws {
        let odd = Self.item.replacingOccurrences(of: #""kind": "transfer""#, with: #""kind": "boiler""#)
        let read = try HubJSON.decode(ChatItem.self, from: Data(odd.utf8))
        #expect(read.proof?.kind == .unknown && read.needsProof)
        for shape in [#"{"kind": "door"}"#, #""soon""#, #"{"kind": "door", "action": "", "text": "x", "expires_at": "2026-12-23T10:15:00Z"}"#] {
            let body = #"{"number": 1, "rev": "9f2c4e1a7b3d", "summary": "s", "status": "pending", "proof": \#(shape)}"#
            let item = try HubJSON.decode(ChatItem.self, from: Data(body.utf8))
            #expect(item.needsProof && item.proof == nil, "\(shape)")
        }
        let none = #"{"number": 1, "rev": "9f2c4e1a7b3d", "summary": "s", "status": "pending", "proof": null}"#
        #expect(try !HubJSON.decode(ChatItem.self, from: Data(none.utf8)).needsProof)
    }

    @Test("replaced is over; a status this build does not know is not")
    func statuses() throws {
        func status(_ raw: String) throws -> ChatItemStatus {
            try HubJSON.decode(ChatItem.self, from: Data(#"{"number": 1, "status": "\#(raw)"}"#.utf8)).status
        }
        #expect(try status("replaced") == .replaced && ChatItemStatus.replaced.isFinal)
        #expect(try status("paused") == .unknown && !ChatItemStatus.unknown.isFinal)
    }

    @Test("A proposal carries the proof to its item")
    func proposal() async throws {
        let found = try await proofMock().send(Routes.Chat.proposals()).proposals.first(where: \.needsProof)
        let proposal = try #require(found)
        #expect(proposal.item.proof == proposal.proof && proposal.item.needsProof)
    }

    // MARK: Which hubs know it

    @Test("proof_cards must be listed: a hub that says nothing, or lists others, has no proof card")
    func detection() {
        #expect(HubAbout(features: ["chat", "proof_cards"]).takesProofCards)
        #expect(!HubAbout(features: ["chat"]).takesProofCards)
        #expect(!HubAbout().takesProofCards)
    }

    @Test("cards travels only when given, and never with a decline")
    func cards() throws {
        #expect(bodyObject(try HubJSON.encode(ChatMessageIn(text: "x")))["cards"] == nil)
        #expect(bodyObject(try HubJSON.encode(ChatMessageIn(text: "x", cards: ChatCards.proof)))["cards"] as? [String] == ["proof"])
        #expect(bodyObject(Routes.Chat.choose("c_1", selected: ["A"]).body)["cards"] == nil)
        #expect(bodyObject(Routes.Chat.choose("c_1", selected: ["A"], cards: ChatCards.proof).body)["cards"] as? [String] == ["proof"])
        let selection = ChatProposalSelection(thread: "lineup", items: [.init(number: 1, rev: "r")], cards: ChatCards.proof)
        #expect(bodyObject(Routes.Chat.approve(selection).body)["cards"] as? [String] == ["proof"])
        #expect(bodyObject(Routes.Chat.decline(selection).body)["cards"] == nil)
    }

    // MARK: Requests

    @Test("Routes and bodies are the contract's")
    func routes() throws {
        let item = try HubJSON.decode(ChatItem.self, from: Data(Self.item.utf8))
        let ask = Routes.Chat.proof(ProofRequest(number: 3, rev: item.rev, way: .device))
        #expect(ask.routeDescription == "POST /chat/proposals/proof")
        let asked = bodyObject(ask.body)
        #expect(Set(asked.keys) == ["thread", "number", "rev", "way"] && asked["way"] as? String == "device")

        let approve = Routes.Chat.prove(item, with: .code("123 456"))
        #expect(approve.routeDescription == "POST /chat/proposals/approve" && approve.idempotencyKey != nil)
        let sent = try #require((bodyObject(approve.body)["items"] as? [[String: Any]])?.first)
        #expect(Set(sent.keys) == ["number", "rev", "proof"])
        #expect(sent["proof"] as? [String: String] == ["code": "123 456"])
        let signed = try #require((bodyObject(Routes.Chat.prove(item, with: .signature("abc")).body)["items"] as? [[String: Any]])?.first)
        #expect(signed["proof"] as? [String: String] == ["signature": "abc"])

        #expect(Routes.Proof.status().routeDescription == "GET /proof")
        #expect(Routes.Proof.enrollOptions().routeDescription == "POST /proof/device/options")
        #expect(Routes.Proof.forget().routeDescription == "DELETE /proof/device")
        let enroll = Routes.Proof.enroll(ProofEnrollment(publicKey: "k", signature: "s", code: "1"))
        #expect(enroll.routeDescription == "PUT /proof/device")
        #expect(Set(bodyObject(enroll.body).keys) == ["public_key", "signature", "code"])
    }

    @Test("What is signed, byte for byte")
    func signedText() {
        #expect(
            ProofMessage.card(challenge: "q83v", device: "d_3f2a9c81", thread: "lineup", number: 3, rev: "9f2c4e1a7b3d")
                == Data("lineup-proof-v1\nq83v\nd_3f2a9c81\nlineup\n3\n9f2c4e1a7b3d".utf8))
        #expect(
            ProofMessage.enroll(challenge: "q83v", device: "d_3f2a9c81") == Data("lineup-proof-enroll-v1\nq83v\nd_3f2a9c81".utf8))
    }

    @Test("The server's own format has not moved: hub_proof.py names the same versions and fields")
    func serverFormat() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../..").standardizedFileURL
        let source = try String(contentsOf: root.appending(path: "src/lineup_agent/hub_proof.py"), encoding: .utf8)
        #expect(source.contains(#"CARD_VERSION = "\#(ProofMessage.cardVersion)""#))
        #expect(source.contains(#"ENROLL_VERSION = "\#(ProofMessage.enrollVersion)""#))
        #expect(source.contains(#""\n".join([CARD_VERSION, challenge, device_id, thread, str(number), rev])"#))
        #expect(source.contains(#""\n".join([ENROLL_VERSION, challenge, device_id])"#))
        #expect(source.contains("PUBLIC_KEY_BYTES = 65"))
    }

    @Test("Base64url without padding, both ways")
    func base64() {
        for count in 0..<6 {
            let data = Data((0..<count).map { UInt8(250 + $0) })
            #expect(!data.base64URL.contains { "+/=".contains($0) })
            #expect(Data(base64URL: data.base64URL) == data)
        }
    }

    // MARK: Refusals

    @Test("No proof, a stale rev, a wrong code: nothing runs and the card still waits")
    func refusals() async throws {
        let mock = proofMock()
        let item = try await waiting(mock)
        await #expect(throws: APIError.server(status: 409, code: "proof_required", detail: "This action needs your proof, on its own card.")) {
            _ = try await mock.send(Routes.Chat.approve(ChatProposalSelection(cardItems: [item])))
        }
        var stale = item
        stale.rev = "000000000000"
        #expect(await code(of: mock, Routes.Chat.prove(stale, with: .code(MockServer.proofCode))) == "proposal_changed")
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .code("000000"))) == "proof_refused")
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .signature("AAAA"))) == "proof_refused")
        #expect(try await waiting(mock).status == .pending)
        let outcome = try await mock.send(Routes.Chat.prove(item, with: .code("123 456"))).outcome
        #expect(outcome.done.first?.note?.contains("Qonto") == true)
        #expect(await code(of: mock, Routes.Chat.prove(item, with: .code(MockServer.proofCode))) == "proposal_changed")
    }

    @Test("Five wrong codes block every code, with the wait the hub gives")
    func blocked() async throws {
        let mock = proofMock(.door)
        let item = try await waiting(mock)
        for _ in 0..<4 { _ = await code(of: mock, Routes.Chat.prove(item, with: .code("000000"))) }
        await #expect(throws: APIError.proofBlocked(retryAfter: .seconds(900))) {
            _ = try await mock.send(Routes.Chat.prove(item, with: .code("000000")))
        }
        await #expect(throws: APIError.proofBlocked(retryAfter: .seconds(900))) {
            _ = try await mock.send(Routes.Chat.proof(ProofRequest(number: item.number, rev: item.rev, way: .code)))
        }
    }

    @Test("A hub without proof cards answers 404 on their routes, and the demo has none")
    func olderHub() async throws {
        await #expect(throws: APIError.notFound) { _ = try await fixedMock().send(Routes.Proof.status()) }
        #expect(try await fixedMock().send(Routes.Chat.proposals()).proposals.allSatisfy { !$0.needsProof })
    }

    // MARK: The code is kept nowhere

    @Test("A code or a signature prints as dots, in every way to print it, and is recorded by no mock")
    func secrecy() async throws {
        let mock = proofMock()
        let item = try await waiting(mock)
        let typed = "654321"
        let selection = ChatProposalSelection(proving: item, with: .code(typed))
        let enrollment = ProofEnrollment(publicKey: "k", signature: "s", code: typed)
        var dumped = ""
        dump(selection, to: &dumped)
        dump(enrollment, to: &dumped)
        let endpoint = Routes.Chat.prove(item, with: .code(typed))
        dump(endpoint.descriptor, to: &dumped)
        for text in ["\(selection)", String(reflecting: selection), "\(enrollment)", String(reflecting: enrollment), dumped, "\(endpoint)"] {
            #expect(!text.contains(typed))
        }
        do {
            _ = try await mock.send(endpoint)
        } catch {
            #expect(!"\(error)".contains(typed) && !String(reflecting: error).contains(typed))
        }
        _ = try? await mock.send(Routes.Proof.enroll(enrollment))
        for request in await mock.recordedRequests() {
            #expect(!"\(request)".contains(typed))
            #expect(request.body.map { !String(decoding: $0, as: UTF8.self).contains(typed) } ?? true)
        }
        let messages = try HubJSON.encode(try await mock.send(Routes.Chat.messages()))
        #expect(!String(decoding: messages, as: UTF8.self).contains(typed))
    }

    private func code(of mock: MockHubClient, _ endpoint: Endpoint<ChatOutcomeResponse>) async -> String? {
        do {
            _ = try await mock.send(endpoint)
            return nil
        } catch {
            return error.code
        }
    }
}

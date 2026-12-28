import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Connected tools (hub-api.md §39)")
struct ConnectedToolsTests {
    private static let digest = String(repeating: "a", count: 64)
    private static let request = #"""
        {"id": "mr_0123456789abcdef", "token_id": "m_1a2b3c4d", "name": "My editor", "tool": "send_session_message",
         "session": {"id": "s1", "title": "Fix the importer", "machine": "mac"},
         "text": "Run **this**\n[now](https://example.com)", "digest": "\#(digest)", "state": "pending", "detail": null,
         "created_at": "2026-12-19T10:00:00Z", "expires_at": "2026-12-19T10:30:00Z", "answered_at": null}
        """#

    private func at(_ text: String) throws -> Date { try #require(ISO8601DateFormatter().date(from: text)) }

    @Test("The page reads the tools, the rights and the days; one bad item costs only itself")
    func page() throws {
        let json = #"""
            {"endpoint": "https://hub.example.com/mcp",
             "tokens": [{"id": "m_1a2b3c4d", "kind": "mcp", "name": "My editor", "scopes": ["sessions", "later"], "state": "live",
                         "created_by": "d_1", "created_at": "2026-12-01T10:00:00Z", "expires_at": "2027-03-01T10:00:00Z", "last_used_at": null},
                        {"id": "m_5e6f7a8b", "name": "Old", "scopes": [], "state": "something_new"}, {"name": "no id"}],
             "scopes": [{"name": "agenda", "writes": false, "available": true},
                        {"name": "sessions_send", "writes": true, "available": false}, {"name": "unsaid"}],
             "days": {"default": 45, "max": 200}}
            """#
        let page = try HubJSON.decode(ConnectedToolsPage.self, from: Data(json.utf8))
        #expect(page.tokens.map(\.id) == ["m_1a2b3c4d", "m_5e6f7a8b"])
        #expect(page.tokens[0].state == .live && page.tokens[0].scopes == ["sessions", "later"] && page.tokens[0].lastUsedAt == nil)
        #expect(page.tokens[1].state == .unknown)
        #expect(page.scopes.map(\.available) == [true, false, false])
        // Not said to only read: listed with what asks.
        #expect(page.scopes.map(\.writes) == [false, true, true])
        #expect(page.days.choices == [7, 30, 45, 90, 180])
        #expect(ConnectedToolDays(standard: 90, max: 0).choices.isEmpty)
    }

    @Test("A request keeps its text as it is, and is left out when what the user must read is missing")
    func requests() throws {
        let missing = ["text", "digest", "name", "session", "state"].map { key in
            Self.request.replacingOccurrences(of: "\"\(key)\":", with: "\"old_\(key)\":")
        }
        let json = #"{"requests": [\#(([Self.request] + missing).joined(separator: ", "))]}"#
        let page = try HubJSON.decode(ToolRequestsPage.self, from: Data(json.utf8))
        #expect(page.requests.count == 1)
        let request = try #require(page.requests.first)
        #expect(request.text == "Run **this**\n[now](https://example.com)" && request.digest == Self.digest)
        #expect(request.canBeAllowed)
        #expect(try request.isWaiting(at: at("2026-12-19T10:29:59Z")))
        #expect(try !request.isWaiting(at: at("2026-12-19T10:30:00Z")))
        var answered = request
        answered.state = .sent
        #expect(try !answered.isWaiting(at: at("2026-12-19T10:01:00Z")))
        var unreachable = request
        unreachable.session.title = nil
        #expect(!unreachable.canBeAllowed)
    }

    @Test("A new tool is sent with no idempotency key: the answer holds the secret, so none is ever kept")
    func create() {
        let endpoint = Routes.ConnectedTools.create(NewConnectedTool(name: "My editor", scopes: ["sessions"], expiresInDays: 30))
        #expect(endpoint.method == .post && endpoint.path == "/mcp/tokens" && endpoint.idempotencyKey == nil)
        let body = bodyObject(endpoint.body)
        #expect(body["name"] as? String == "My editor" && body["scopes"] as? [String] == ["sessions"])
        #expect(body["expires_in_days"] as? Int == 30 && body.count == 3)
    }

    @Test("The secret never shows in a description, a dump or a reflection")
    func secretStaysOut() {
        let created = CreatedConnectedTool(token: ConnectedTool(id: "m_1a2b3c4d", name: "My editor", scopes: []), secret: "hub_mcp_secret")
        var dumped = ""
        dump(created, to: &dumped)
        for text in ["\(created)", String(describing: created), String(reflecting: created), "\(Optional(created) as Any)", dumped] {
            #expect(!text.contains("hub_mcp_secret") && text.contains("m_1a2b3c4d"))
        }
        #expect(
            created.command(endpoint: "https://hub.example.com/mcp")
                == #"claude mcp add --transport http lineup https://hub.example.com/mcp --header "Authorization: Bearer hub_mcp_secret""#)
        #expect(created.variable(agent: "claude") == nil)
    }

    @Test("Codex is given the variable that holds the token, the others the header")
    func otherAgents() {
        let created = CreatedConnectedTool(token: ConnectedTool(id: "m_1a2b3c4d", name: "CLI", scopes: []), secret: "hub_mcp_secret")
        let codex = created.command(endpoint: "https://hub.example.com/mcp", agent: "codex")
        #expect(codex == "codex mcp add lineup --url https://hub.example.com/mcp --bearer-token-env-var LINEUP_TOKEN")
        #expect(created.variable(agent: "codex") == "LINEUP_TOKEN=hub_mcp_secret")
        for agent in CreatedConnectedTool.agents where agent != "codex" {
            let line = created.command(endpoint: "https://hub.example.com/mcp", agent: agent)
            #expect(line.hasPrefix("\(agent) mcp add ") && line.contains("Bearer hub_mcp_secret"))
        }
    }

    @Test("An answer carries the digest of the request that was shown")
    func answer() throws {
        let request = try HubJSON.decode(ToolRequest.self, from: Data(Self.request.utf8))
        let allow = Routes.ConnectedTools.answer(request, .allow)
        #expect(allow.method == .post && allow.path == "/mcp/requests/mr_0123456789abcdef/answer")
        #expect(bodyObject(allow.body) as? [String: String] == ["decision": "allow", "digest": Self.digest])
        #expect(bodyObject(Routes.ConnectedTools.answer(request, .deny).body)["decision"] as? String == "deny")
        #expect(Routes.ConnectedTools.calls("a/b").path == "/mcp/tokens/a%2Fb/calls")
        #expect(Routes.ConnectedTools.disconnect("m_1").method == .delete)
    }

    @Test("The hub's refusals keep their codes")
    func refusals() async throws {
        let request = try HubJSON.decode(ToolRequest.self, from: Data(Self.request.utf8))
        for (status, code) in [(403, "untrusted_pairing"), (409, "answered"), (409, "expired"), (409, "canceled"), (409, "not_available")] {
            let client = makeClient(StubTransport([.init(status: status, json: #"{"detail": "No.", "code": "\#(code)"}"#)]))
            await #expect(throws: APIError.server(status: status, code: code, detail: "No.")) {
                _ = try await client.send(Routes.ConnectedTools.answer(request, .allow))
            }
        }
    }

    @Test("The mock sends a message once, only for the text shown")
    func mockAnswers() async throws {
        let mock = MockHubClient()
        let waiting = try #require(try await mock.send(Routes.ConnectedTools.requests()).requests.first)
        #expect(waiting.state == .pending && waiting.canBeAllowed)
        var other = waiting
        other.digest = String(repeating: "b", count: 64)
        await #expect(throws: APIError.self) { _ = try await mock.send(Routes.ConnectedTools.answer(other, .allow)) }
        #expect(try await mock.send(Routes.ConnectedTools.answer(waiting, .allow)).request.state == .sent)
        for decision in [ToolRequestAnswer.Decision.allow, .deny] {
            await #expect(throws: APIError.server(status: 409, code: "answered", detail: "This request was already answered or expired.")) {
                _ = try await mock.send(Routes.ConnectedTools.answer(waiting, decision))
            }
        }
    }

    @Test("The mock's request waits in Needs you until it is answered, and goes with its tool")
    func mockRow() async throws {
        let mock = MockHubClient(options: MockOptions())
        #expect(!(try await mock.send(Routes.overview())).attention.contains { $0.kind == .tool })
        let row = try #require(try await mock.send(Routes.overview(needsYou: true)).attention.first { $0.kind == .tool })
        let waiting = try #require(try await mock.send(Routes.ConnectedTools.requests()).requests.first)
        #expect(row.itemID == waiting.id && row.title == waiting.name && row.reason == .toolRequest && row.needsAnswer)
        #expect(HubFeature(attention: row) == .mcpServer)
        _ = try await mock.send(Routes.ConnectedTools.disconnect(waiting.tokenID))
        #expect(!(try await mock.send(Routes.overview(needsYou: true))).attention.contains { $0.kind == .tool })
        #expect(try await mock.send(Routes.ConnectedTools.requests()).requests.first?.state == .canceled)
    }

    @Test("The mock creates a tool with what was asked, and refuses one that may do nothing")
    func mockCreate() async throws {
        let mock = MockHubClient()
        let created = try await mock.send(Routes.ConnectedTools.create(NewConnectedTool(name: " Notes ", scopes: ["agenda"], expiresInDays: 7)))
        #expect(created.token.name == "Notes" && created.token.scopes == ["agenda"])
        #expect(try await mock.send(Routes.ConnectedTools.list()).tokens.first?.id == created.token.id)
        #expect(try await mock.send(Routes.ConnectedTools.calls(created.token.id)).calls.isEmpty)
        await #expect(throws: APIError.invalid(field: "scopes", detail: "scopes lists at least one thing the tool may do.")) {
            _ = try await mock.send(Routes.ConnectedTools.create(NewConnectedTool(name: "Notes", scopes: [], expiresInDays: 7)))
        }
    }

    @Test("A sign-in's answers carry the code, and what is allowed only when it is")
    func signInRequests() throws {
        let tool = NewConnectedTool(name: "claude.ai", scopes: ["notes_save"], expiresInDays: 30)
        let allow = bodyObject(Routes.ConnectedTools.answerSignIn(.allow("ABCD 2345", as: tool)).body)
        #expect(allow["code"] as? String == "ABCD 2345" && allow["decision"] as? String == "allow")
        #expect(allow["name"] as? String == "claude.ai" && allow["scopes"] as? [String] == ["notes_save"])
        #expect(allow["expires_in_days"] as? Int == 30 && allow.count == 5)
        #expect(bodyObject(Routes.ConnectedTools.answerSignIn(.deny("X")).body) as? [String: String] == ["code": "X", "decision": "deny"])
        #expect(Routes.ConnectedTools.closeSignIn().method == .delete)
        #expect(Routes.ConnectedTools.deleteNote("a/b").path == "/mcp/notes/a%2Fb")
        // Where the access goes is never guessed.
        #expect(throws: (any Error).self) {
            try HubJSON.decode(ToolSignInAsk.self, from: Data(#"{"client": "Claude", "local": false}"#.utf8))
        }
        let notes = try HubJSON.decode(
            ToolNotesPage.self, from: Data(#"{"notes": [{"id": "mn_1", "tool": "claude.ai", "title": "Boiler", "at": "bad"}, {}]}"#.utf8))
        #expect(notes.notes == [ToolNote(id: "mn_1", tool: "claude.ai", title: "Boiler")])
    }

    @Test("The mock takes one sign-in while it is open, for its own code")
    func mockSignIn() async throws {
        let mock = MockHubClient()
        let wrong = APIError.invalid(field: "code", detail: "No connection waits with this code.")
        await #expect(throws: wrong) { _ = try await mock.send(Routes.ConnectedTools.readSignIn("DEMO2345")) }
        #expect(try await mock.send(Routes.ConnectedTools.openSignIn()).openUntil != nil)
        await #expect(throws: wrong) { _ = try await mock.send(Routes.ConnectedTools.readSignIn("AAAA2345")) }
        #expect(try await mock.send(Routes.ConnectedTools.readSignIn("demo 2345")).redirectHost == "claude.ai")
        let tool = NewConnectedTool(name: "claude.ai", scopes: ["notes_save"], expiresInDays: 30)
        #expect(try await mock.send(Routes.ConnectedTools.answerSignIn(.allow("DEMO2345", as: tool))).state == "allowed")
        #expect(try await mock.send(Routes.ConnectedTools.list()).tokens.first?.name == "claude.ai")
        await #expect(throws: wrong) { _ = try await mock.send(Routes.ConnectedTools.readSignIn("DEMO2345")) }
    }

    @Test("The mock lists a saved note and deletes it once")
    func mockNotes() async throws {
        let mock = MockHubClient()
        let note = try #require(try await mock.send(Routes.ConnectedTools.notes()).notes.first)
        _ = try await mock.send(Routes.ConnectedTools.deleteNote(note.id))
        #expect(try await mock.send(Routes.ConnectedTools.notes()).notes.isEmpty)
        await #expect(throws: APIError.notFound) { _ = try await mock.send(Routes.ConnectedTools.deleteNote(note.id)) }
    }
}

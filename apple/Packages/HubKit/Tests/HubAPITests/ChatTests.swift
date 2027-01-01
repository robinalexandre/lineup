import Foundation
import HubCore
import HubFixtures
import Testing
@testable import HubAPI

@Suite("Chat")
struct ChatTests {
    // MARK: Routes

    @Test("Routes: paths, the page query, the stream's descriptor")
    func routes() {
        #expect(Routes.Chat.overview().path == "/chat")
        #expect(query(Routes.Chat.messages(before: 40, limit: 500)) == ["before": "40", "limit": "100"])
        #expect(query(Routes.Chat.messages(after: 12)) == ["after": "12", "limit": "50"])
        let send = Routes.Chat.send(ChatMessageIn(text: "Salut"))
        #expect(send.method == .post && send.idempotencyKey != nil)
        #expect(Routes.Chat.cancel(turn: "t_1").path == "/chat/turns/t_1/cancel")
        #expect(query(Routes.Chat.proposals(thread: "all")) == ["thread": "all"])
        #expect(Routes.Chat.approve(ChatProposalSelection(thread: "lineup", items: [])).idempotencyKey != nil)
        let events = Routes.Chat.events(after: 42)
        #expect(events.path == "/chat/events" && events.accept == "text/event-stream")
        #expect(events.query == [QueryItem("after", "42")])
    }

    @Test("An upload travels as base64 and a text without files sends no files key")
    func uploads() throws {
        let body = ChatMessageIn(text: "", files: [ChatUpload(name: "a.m4a", mimetype: "audio/mp4", data: Data([1, 2, 3]))])
        let json = bodyObject(try HubJSON.encode(body))
        let files = try #require(json["files"] as? [[String: Any]])
        #expect(files.first?["data"] as? String == "AQID")
        #expect(bodyObject(try HubJSON.encode(ChatMessageIn(text: "x", files: [])))["files"] == nil)
    }

    @Test("A reply names the message it answers as reply_to, and a plain message sends no such key")
    func replyTo() throws {
        let reply = bodyObject(try HubJSON.encode(ChatMessageIn(text: "et le second ?", replyTo: "m_2")))
        #expect(reply["reply_to"] as? String == "m_2")
        #expect(bodyObject(try HubJSON.encode(ChatMessageIn(text: "x")))["reply_to"] == nil)
    }

    @Test("A message says what reaction it holds, and none from a hub that predates them")
    func reactionOfAMessage() throws {
        func decode(_ extra: String) throws -> ChatMessage {
            let json = #"{"id": "m_1", "seq": 1, "role": "user", "kind": "text", "text": "Merci", "created_at": "2026-12-07T09:12:03Z"\#(extra)}"#
            return try HubJSON.decode(ChatMessage.self, from: Data(json.utf8))
        }
        #expect(try decode(#", "reaction": "❤️""#).reaction == "❤️")
        #expect(try decode(#", "reaction": null"#).reaction == nil)
        // The look the assistant gave its face (§44.1): a name, or nothing from an older hub.
        #expect(try decode(#", "expression": "smile""#).expression == "smile")
        #expect(try decode(#", "expression": 4"#).expression == nil)
        #expect(try decode("").expression == nil)
        #expect(try decode("").reaction == nil)
    }

    @Test("A job's report comes in parts to fold, and whole from a hub that predates them")
    func jobReports() throws {
        func decode(_ extra: String) throws -> ChatMessage {
            let json = #"{"id": "m_1", "seq": 1, "role": "assistant", "kind": "report", "text": "**Job a3f1**", "created_at": "2026-12-07T09:12:03Z"\#(extra)}"#
            return try HubJSON.decode(ChatMessage.self, from: Data(json.utf8))
        }
        let sent = #", "job": {"id": "a3f1", "state": "later", "head": "Job a3f1", "detail": "Done.\n\nWhich branch?", "pull_request": "https://github.com/me/shop/pull/12", "needs": "Which branch?"}"#
        let job = try #require(try decode(sent).job)
        #expect(job.head == "Job a3f1")
        #expect(job.needs == "Which branch?")
        #expect(job.pullRequestLink == "[Pull request #12](https://github.com/me/shop/pull/12)")
        #expect(job.saysMore)
        #expect(try decode("").job == nil)
        #expect(try decode(#", "job": null"#).job == nil)
        #expect(try decode(#", "job": {"head": 3}"#).job == nil)
        #expect(ChatJobReport(head: "h", detail: "", pullRequest: "javascript:alert(1)").pullRequestLink == nil)
        #expect(!ChatJobReport(head: "h", detail: "").saysMore)
        #expect(!ChatJobReport(head: "h", detail: "Which branch?", needs: "Which branch?").saysMore)
    }

    @Test("Only what the assistant said takes an emoji: never a card, a question or the user's words")
    func whatTakesAReaction() {
        func takes(_ role: ChatRole, _ kind: ChatMessageKind) -> Bool {
            ChatMessage(id: "m_1", seq: 1, role: role, kind: kind, createdAt: Fixtures.now).canReact
        }
        #expect(ChatMessageKind.allCases.filter { takes(.assistant, $0) } == [.text, .voice, .report, .result])
        #expect(!ChatMessageKind.allCases.contains { takes(.user, $0) })
    }

    @Test("A reaction travels as emoji, null to take it back; only an app that shows them says so")
    func reactionBodies() throws {
        let put = Routes.Chat.react(to: "m_2", emoji: "👍")
        #expect(put.method == .put && put.path == "/chat/messages/m_2/reaction")
        let body = bodyObject(try HubJSON.encode(ChatReactionIn(emoji: "👍")))
        #expect(body["emoji"] as? String == "👍" && body["cards"] == nil)
        #expect(bodyObject(try HubJSON.encode(ChatReactionIn(emoji: nil)))["emoji"] is NSNull)
        #expect(bodyObject(try HubJSON.encode(ChatMessageIn(text: "x", reactions: true)))["reactions"] as? Bool == true)
        #expect(bodyObject(try HubJSON.encode(ChatMessageIn(text: "x")))["reactions"] == nil)
    }

    @Test("chat_reactions must be listed: a hub that says nothing, or lists others, takes no emoji")
    func reactionsFeature() {
        #expect(HubAbout(features: ["chat", "chat_reactions"]).takesChatReactions)
        #expect(!HubAbout(features: ["chat"]).takesChatReactions)
        #expect(!HubAbout().takesChatReactions)
    }

    @Test("The screen a message is written from goes as references, and only when given")
    func screenContext() throws {
        let context = ChatScreenContext(
            screen: "reminders", item: .init(type: "reminder", id: "r-12", title: "  Call\n Jo "),
            state: ["filter": .word("today"), "selection": .words(["r-12", "not ok", "r-13"]), "Bad": .word("x")])
        let body = bodyObject(try HubJSON.encode(ChatMessageIn(text: "x", context: context)))
        let sent = try #require(body["context"] as? [String: Any])
        #expect(sent["screen"] as? String == "reminders")
        #expect((sent["item"] as? [String: Any])?["title"] as? String == "Call Jo")
        #expect((sent["state"] as? [String: Any])?["filter"] as? String == "today")
        #expect((sent["state"] as? [String: Any])?["selection"] as? [String] == ["r-12", "r-13"])
        #expect((sent["state"] as? [String: Any])?["Bad"] == nil)
        #expect(bodyObject(try HubJSON.encode(ChatMessageIn(text: "x")))["context"] == nil)
    }

    @Test("A screen keeps what is a reference: no sentence as an id, nothing from a sensitive screen")
    func screenContextLimits() {
        #expect(ChatScreenContext(screen: "mails", item: .init(type: "email", id: "two words")).item == nil)
        #expect(ChatScreenContext(screen: "mails", state: ["filter": .word("send an email to sam")]).state == nil)
        #expect(ChatScreenContext(screen: "mails", item: .init(type: "email", id: "42", title: String(repeating: "x", count: 300))).item?.title?.count == 200)
        for screen in ChatScreenContext.nameOnly {
            let context = ChatScreenContext(
                screen: screen, item: .init(type: "card", id: "c1", title: "4111 1111 1111 1111"), state: ["tab": .word("keys")])
            #expect(context == ChatScreenContext(screen: screen))
            #expect(context.item == nil && context.state == nil)
        }
        #expect(ChatScreenContext.screenName("pullRequests") == "pull_requests")
        #expect(ChatScreenContext.screenName("today") == "today")
        #expect(ChatScreenContext.screenName("persoReminders") == "reminders")
        #expect(ChatScreenContext.screenName("proBanking") == "banking")
        #expect(ChatScreenContext.screenName("pro") == "pro")
        #expect(ChatScreenContext.screenName("profile") == "profile")
        #expect(ChatScreenContext.screenName("42!") == "app")
        #expect(ChatScreenContext.screenName("") == "app")
    }

    @Test("chat_context must be listed: a hub that says nothing takes no context")
    func contextFeature() {
        #expect(HubAbout(features: ["chat", "chat_context"]).sendsChatContext)
        #expect(!HubAbout(features: ["chat", "chat_reactions"]).sendsChatContext)
        #expect(!HubAbout().sendsChatContext)
    }

    // MARK: The event stream

    @Test("Server-sent events: names, data over lines, ids, comments and CRLF")
    func serverSentEvents() {
        var parser = ServerSentEventParser()
        let lines = [
            ": keep-alive", "", "id: 42", "event: message", "data: {\"a\":", "data: 1}", "",
            "event: state\r", "data: {}\r", "\r", "data: plain", "",
        ]
        let events = lines.compactMap { parser.feed($0) }
        #expect(events.count == 3)
        #expect(events[0] == .init(name: "message", data: "{\"a\":\n1}", id: "42"))
        #expect(events[1].name == "state" && events[1].id == nil)
        #expect(events[2].name == "message" && events[2].data == "plain")
        #expect(parser.lastEventID == "42")
    }

    @Test("Chat events decode by name; an unknown one is skipped")
    func chatEvents() throws {
        let state = Data(#"{"working": true, "turn": "t_1", "since": "2026-12-07T09:12:03Z", "progress": "Reading"}"#.utf8)
        #expect(ChatEvent(name: "state", data: state) == .state(ChatState(working: true, turn: "t_1", since: Instant.parse("2026-12-07T09:12:03Z"), progress: "Reading")))
        let page = try Fixtures.decode(ChatMessagesPage.self, from: "chat-messages")
        let message = try HubJSON.encode(page.messages[0])
        #expect(ChatEvent(name: "message", data: message) == .message(page.messages[0]))
        #expect(ChatEvent(name: "message_changed", data: message) == .messageChanged(page.messages[0]))
        let proposals = try Fixtures.data("chat-proposals")
        guard case .proposals(let thread, let list)? = ChatEvent(name: "proposals", data: proposals) else {
            Issue.record("proposals did not decode")
            return
        }
        #expect(thread == "lineup" && list.count == 3)
        #expect(ChatEvent(name: "typing", data: Data("{}".utf8)) == nil)
    }

    @Test("A warning level this build does not know warns at the strongest")
    func readLevels() throws {
        let unknown = Data(#"{"number": 1, "rev": "r", "summary": "s", "read": "aimed", "status": "pending", "note": null}"#.utf8)
        #expect(try HubJSON.decode(ChatItem.self, from: unknown).read == .hostile)
        let missing = Data(#"{"number": 1, "rev": "r", "summary": "s", "status": "pending", "note": null}"#.utf8)
        #expect(try HubJSON.decode(ChatItem.self, from: missing).read == .others)
    }

    @Test("An action's short line stands for its exact one only when it says less")
    func shortLines() throws {
        func item(_ fields: String) throws -> ChatItem {
            try HubJSON.decode(ChatItem.self, from: Data(#"{"number": 1, "rev": "r", "summary": "Start the job: all of it", "status": "pending"\#(fields)}"#.utf8))
        }
        let folded = try item(#", "short": "Start the job: all…""#)
        #expect(folded.foldedLine == "Start the job: all…" && folded.summary == "Start the job: all of it")
        #expect(try HubJSON.decode(ChatItem.self, from: HubJSON.encode(folded)) == folded)
        // An older hub, a line short already, a shape this build does not know: the exact line alone.
        for fields in ["", #", "short": null"#, #", "short": " ""#, #", "short": 7"#, #", "short": "Start the job: all of it""#] {
            #expect(try item(fields).foldedLine == nil, "\(fields)")
        }
        let proposal = ChatProposal(
            number: 1, rev: "r", summary: "Start the job: all of it", short: "Start the job: all…", tool: "start_job",
            createdAt: Fixtures.now, expiresAt: Fixtures.now)
        #expect(proposal.item.foldedLine == "Start the job: all…")
    }

    @Test("Pictures get a cache name from their hash; other files do not")
    func imageNames() {
        let sha = String(repeating: "a", count: 64)
        #expect(ChatFile(name: "a.png", mimetype: "image/png", size: 1, sha256: sha).imageCacheName == "\(sha).png")
        #expect(ChatFile(name: "a.pdf", mimetype: "application/pdf", size: 1, sha256: sha).imageCacheName == nil)
        #expect(ChatFile(name: "a.jpg", mimetype: "image/jpeg", size: 1, sha256: "../x").imageCacheName == nil)
    }

    // MARK: The client's stream

    @Test("The stream hands every line, blank ones included, with the token and Last-Event-ID")
    func clientStream() async throws {
        let transport = StreamingStub(status: 200, body: "id: 1\nevent: message\ndata: {}\n\n: ping\n")
        let client = HubClient(
            configuration: HubClient.Configuration(host: "hub.example.test")!, transport: transport, token: { "hub_test" })
        let lines = try await client.lines(Routes.Chat.events(after: 3), lastEventID: "7")
        var seen: [String] = []
        for try await line in lines { seen.append(line) }
        #expect(seen == ["id: 1", "event: message", "data: {}", "", ": ping"])
        let request = try #require(await transport.last)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer hub_test")
        #expect(request.value(forHTTPHeaderField: "Last-Event-ID") == "7")
        #expect(request.value(forHTTPHeaderField: "Accept") == "text/event-stream")
        #expect(request.url?.query == "after=3")
    }

    @Test("A refused stream throws the hub's error; a client that cannot stream says so")
    func clientStreamErrors() async throws {
        let transport = StreamingStub(status: 429, body: #"{"code": "rate_limited", "detail": "3 streams"}"#)
        let client = HubClient(
            configuration: HubClient.Configuration(host: "hub.example.test")!, transport: transport, token: { "hub_test" })
        await #expect(throws: APIError.rateLimited(retryAfter: nil)) {
            _ = try await client.lines(Routes.Chat.events(after: nil), lastEventID: nil)
        }
        await #expect(throws: APIError.streamUnsupported) {
            _ = try await fixedMock().lines(Routes.Chat.events(after: nil), lastEventID: nil)
        }
    }

    // MARK: The mock

    @Test("A message is kept, its turn runs, the reply comes after it")
    func sendAndAnswer() async throws {
        let mock = fixedMock()
        await mock.server.setChatAnswerDelay(0)
        let before = try await mock.send(Routes.Chat.messages())
        let last = try #require(before.messages.last?.seq)
        let sent = try await mock.send(Routes.Chat.send(ChatMessageIn(text: "Bonjour")))
        #expect(sent.message.seq == last + 1 && sent.turn.status == .queued)
        let turn = try await mock.send(Routes.Chat.turn(sent.turn.id)).turn
        #expect(turn.status == .done && turn.reply != nil)
        let after = try await mock.send(Routes.Chat.messages(after: sent.message.seq))
        #expect(after.messages.map(\.kind) == [.progress, .text])
        #expect(after.messages.last?.id == turn.reply)
    }

    @Test("A voice message goes alone; it is transcribed and answered aloud")
    func voice() async throws {
        let mock = fixedMock()
        await mock.server.setChatAnswerDelay(0)
        let note = ChatUpload(name: "note.m4a", mimetype: "audio/mp4", data: Data(repeating: 1, count: 64))
        await #expect(throws: APIError.invalid(field: "files", detail: "A voice message goes alone, with no text.")) {
            _ = try await mock.send(Routes.Chat.send(ChatMessageIn(text: "et ça", files: [note])))
        }
        let sent = try await mock.send(Routes.Chat.send(ChatMessageIn(text: "", files: [note])))
        #expect(sent.message.kind == .voice && sent.message.transcript == nil)
        _ = try await mock.send(Routes.Chat.turn(sent.turn.id))
        let after = try await mock.send(Routes.Chat.messages(after: sent.message.seq - 1)).messages
        #expect(after.first?.transcript != nil)
        let reply = try #require(after.last)
        #expect(reply.kind == .voice && reply.audio?.isAudio == true && reply.transcript != nil)
        let audio = try await mock.send(Routes.Chat.file(try #require(reply.audio).sha256))
        #expect(!audio.isEmpty)
    }

    @Test("Approving names number and rev: a stale rev runs nothing, a good one runs only those")
    func approve() async throws {
        let mock = fixedMock()
        let all = try await mock.send(Routes.Chat.proposals()).proposals
        let waiting = all.filter { !$0.sendsEmail }
        #expect(waiting.count == 3 && all.count == 4)
        var stale = ChatProposalSelection(waiting)
        stale.items[0].rev = "000000000000"
        await #expect(throws: APIError.server(status: 409, code: "proposal_changed", detail: "These actions changed: choose again.")) {
            _ = try await mock.send(Routes.Chat.approve(stale))
        }
        #expect(try await mock.send(Routes.Chat.proposals()).proposals.count == 4)

        let outcome = try await mock.send(Routes.Chat.approve(ChatProposalSelection(Array(waiting.prefix(2))))).outcome
        #expect(outcome.done.map(\.number) == [1, 2] && outcome.message?.kind == .result)
        let declined = try await mock.send(Routes.Chat.decline(ChatProposalSelection([waiting[2]]))).outcome
        #expect(declined.declined == [3])
        #expect(try await mock.send(Routes.Chat.proposals()).proposals.map(\.number) == [4])
        let card = try #require(try await mock.send(Routes.Chat.messages()).messages.first { $0.kind == .proposals })
        #expect(card.items.map(\.status) == [.done, .done, .declined] && card.mark == .done)
        await #expect(throws: APIError.server(status: 409, code: "proposal_changed", detail: "These actions changed: choose again.")) {
            _ = try await mock.send(Routes.Chat.approve(ChatProposalSelection([waiting[0]])))
        }
    }

    @Test("Another thread's actions are approved from the app, with no message in lineup")
    func otherThread() async throws {
        let mock = fixedMock()
        let overview = try await mock.send(Routes.Chat.overview())
        #expect(overview.othersWaiting.map(\.id) == ["whatsapp"])
        let waiting = try await mock.send(Routes.Chat.proposals(thread: "whatsapp")).proposals
        let outcome = try await mock.send(Routes.Chat.approve(ChatProposalSelection(waiting))).outcome
        #expect(outcome.thread == "whatsapp" && outcome.message == nil && outcome.done.count == 1)
    }

    @Test("A choice is answered once, among its options")
    func choice() async throws {
        let mock = fixedMock()
        await #expect(throws: APIError.invalid(field: "selected", detail: "Pick among the options.")) {
            _ = try await mock.send(Routes.Chat.choose("c_6b2e0f9a41d7", selected: ["Dimanche"]))
        }
        let answer = try await mock.send(Routes.Chat.choose("c_6b2e0f9a41d7", selected: ["Vendredi"]))
        #expect(answer.turn != nil)
        await #expect(throws: APIError.server(status: 409, code: "answered", detail: "This question is answered.")) {
            _ = try await mock.send(Routes.Chat.choose("c_6b2e0f9a41d7", selected: ["Lundi"]))
        }
    }

    @Test("A reaction is kept on the assistant's message, changed, then taken back; a card refuses it")
    func reaction() async throws {
        let mock = fixedMock()
        let page = try await mock.send(Routes.Chat.messages()).messages
        let message = try #require(page.last { $0.canReact })
        for emoji in ["👍", "❤️", nil] {
            let answer = try await mock.send(Routes.Chat.react(to: message.id, emoji: emoji))
            #expect(answer.message.reaction == emoji)
            #expect(try await mock.send(Routes.Chat.messages()).messages.first { $0.id == message.id }?.reaction == emoji)
        }
        let card = try #require(page.first { $0.kind == .proposals })
        let waiting = try await mock.send(Routes.Chat.proposals()).proposals
        await #expect(throws: APIError.invalid(field: "emoji", detail: "This message takes no reaction.")) {
            _ = try await mock.send(Routes.Chat.react(to: card.id, emoji: "👍"))
        }
        #expect(try await mock.send(Routes.Chat.proposals()).proposals == waiting)
        await #expect(throws: APIError.notFound) { _ = try await mock.send(Routes.Chat.react(to: "m_none", emoji: "👍")) }
    }

    @Test("Cancel stops a turn and says so")
    func cancel() async throws {
        let mock = fixedMock()
        await mock.server.setChatAnswerDelay(60)
        let sent = try await mock.send(Routes.Chat.send(ChatMessageIn(text: "Long travail")))
        let cancelled = try await mock.send(Routes.Chat.cancel(turn: sent.turn.id)).turn
        #expect(cancelled.status == .cancelled)
        #expect(try await mock.send(Routes.Chat.messages()).messages.last?.kind == .notice)
        #expect(try await mock.send(Routes.Chat.overview()).thread.working == false)
    }
}

/// A transport that streams a fixed body, or answers an error.
actor StreamingStub: HubStreamingTransport {
    let status: Int
    let body: String
    private(set) var last: URLRequest?

    init(status: Int, body: String) {
        self.status = status
        self.body = body
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        last = request
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func open(_ request: URLRequest) async throws -> (HTTPURLResponse, lines: AsyncThrowingStream<String, any Error>?, errorBody: Data) {
        last = request
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        guard (200..<300).contains(status) else { return (response, nil, Data(body.utf8)) }
        let bytes = AsyncStream<UInt8> { continuation in
            for byte in Data(body.utf8) { continuation.yield(byte) }
            continuation.finish()
        }
        return (response, LineSplitter.lines(of: bytes), Data())
    }
}

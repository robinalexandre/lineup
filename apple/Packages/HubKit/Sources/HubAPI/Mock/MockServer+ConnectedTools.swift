import Foundation
import HubCore

// Connected tools (docs/hub-api.md §39): the tokens, their history and what they ask to send. No
// secret is ever a working one: the mock makes a token that says so.

struct MockConnectedTools: Sendable {
    static let scopes = [
        ConnectedToolScope(name: "agenda"), ConnectedToolScope(name: "reminders"), ConnectedToolScope(name: "sessions"),
        ConnectedToolScope(name: "pull_requests"), ConnectedToolScope(name: "notes_read"),
        ConnectedToolScope(name: "sessions_send", writes: true),
        ConnectedToolScope(name: "notes_save", writes: true),
    ]

    var tools: [ConnectedTool] = []
    var calls: [String: [ConnectedToolCall]] = [:]
    var requests: [ToolRequest] = []
    var created = 0
    var signInOpenUntil: Date?
    var notes: [ToolNote] = []

    /// The code the demo's browser page would show.
    static let demoCode = "DEMO2345"

    /// Longer than a phone's screen, so that the demo shows a text read to its end before the go.
    static let demoText = """
        The importer now reads the new date column. Before you go on, here is what changed on my side:

        1. The column is called "due_on" and holds a day, never a time.
        2. An empty cell means no date: keep the row, and leave the date out.
        3. A day written 03/04/2026 is 3 April, not 4 March.
        4. A row with a date that does not exist (30 February) is skipped and counted.

        The sample files are in the fixtures folder:

        - dates-ok.csv, 12 rows, all imported
        - dates-empty.csv, 5 rows, 2 without a date
        - dates-wrong.csv, 4 rows, 1 skipped

        Please run the importer's tests again with these three files. For each one, say how many rows \
        were imported, how many were skipped, and why.

        If a test still fails, do not change the fixtures. Show the failing test and the line it stops \
        on, then propose a fix and wait.

        When everything passes, write two lines for the release notes: what the importer now accepts, \
        and what it skips.

        Nothing else needs to change: the export, the preview and the old column stay as they are.
        """

    static func demo(now: Date, session: SessionSummary?) -> MockConnectedTools {
        let day: TimeInterval = 24 * 3600
        var mock = MockConnectedTools()
        mock.tools = [
            ConnectedTool(
                id: "m_1a2b3c4d", name: "Sam's editor", scopes: ["sessions", "sessions_send"],
                createdAt: now.addingTimeInterval(-12 * day), expiresAt: now.addingTimeInterval(78 * day),
                lastUsedAt: now.addingTimeInterval(-4 * 60)),
            ConnectedTool(
                id: "m_5e6f7a8b", name: "Weekly notes", scopes: ["agenda", "reminders"], state: .expired,
                createdAt: now.addingTimeInterval(-40 * day), expiresAt: now.addingTimeInterval(-10 * day)),
        ]
        mock.calls["m_1a2b3c4d"] = [
            ConnectedToolCall(tool: "send_session_message", outcome: "asked", at: now.addingTimeInterval(-4 * 60)),
            ConnectedToolCall(tool: "list_sessions", outcome: "ok", at: now.addingTimeInterval(-5 * 60)),
        ]
        mock.notes = [
            ToolNote(
                id: "mn_0123456789abcdef", tool: "claude.ai", title: "The boiler is serviced each May",
                at: now.addingTimeInterval(-2 * day))
        ]
        if let session {
            mock.requests = [
                ToolRequest(
                    id: "mr_0123456789abcdef", tokenID: "m_1a2b3c4d", name: "Sam's editor",
                    session: ToolRequestSession(
                        id: session.id, title: session.displayTitle ?? session.machine, machine: session.machine),
                    text: demoText,
                    digest: String(repeating: "c", count: 64), createdAt: now.addingTimeInterval(-4 * 60),
                    expiresAt: now.addingTimeInterval(26 * 60))
            ]
        }
        return mock
    }
}

extension MockServer {
    /// `/mcp/tokens…` and `/mcp/requests…`. A request answers once, and only to its own digest.
    func connectedToolsRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        switch (request.method, parts.dropFirst().first, parts.count) {
        case ("GET", "tokens", 2):
            return .json(
                ConnectedToolsPage(
                    endpoint: "https://hub.example.com/mcp", tokens: db.connectedTools.tools, scopes: MockConnectedTools.scopes))

        case ("POST", "tokens", 2):
            return try createTool(request)

        case ("DELETE", "tokens", 3):
            guard db.connectedTools.tools.contains(where: { $0.id == parts[2] }) else { throw .notFound }
            db.connectedTools.tools.removeAll { $0.id == parts[2] }
            for index in db.connectedTools.requests.indices
            where db.connectedTools.requests[index].tokenID == parts[2] && db.connectedTools.requests[index].state == .pending {
                db.connectedTools.requests[index].state = .canceled
            }
            return .noContent

        case ("GET", "tokens", 4) where parts[3] == "calls":
            guard db.connectedTools.tools.contains(where: { $0.id == parts[2] }) else { throw .notFound }
            return .json(ConnectedToolCalls(calls: db.connectedTools.calls[parts[2]] ?? []))

        case ("GET", "requests", 2):
            expireToolRequests()
            return .json(ToolRequestsPage(requests: db.connectedTools.requests))

        case ("POST", "requests", 4) where parts[3] == "answer":
            return try answerToolRequest(request, id: parts[2])

        case (_, "sign-in", _):
            return try toolSignInRoute(request, parts: parts)

        case ("GET", "notes", 2):
            return .json(ToolNotesPage(notes: db.connectedTools.notes))

        case ("DELETE", "notes", 3):
            guard db.connectedTools.notes.contains(where: { $0.id == parts[2] }) else { throw .notFound }
            db.connectedTools.notes.removeAll { $0.id == parts[2] }
            return .noContent

        default:
            throw .notFound
        }
    }

    /// `/mcp/sign-in…`: one page waits, with `demoCode`, while the sign-in is open.
    private func toolSignInRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        let until = db.connectedTools.signInOpenUntil.flatMap { $0 > db.clock.now ? $0 : nil }
        switch (request.method, parts.count, parts.last) {
        case ("GET", 2, _):
            return .json(ToolSignIn(endpoint: "https://hub.example.com/mcp", openUntil: until))
        case ("POST", 2, _):
            db.connectedTools.signInOpenUntil = db.clock.now.addingTimeInterval(15 * 60)
            return .json(ToolSignIn(endpoint: "https://hub.example.com/mcp", openUntil: db.connectedTools.signInOpenUntil))
        case ("DELETE", 2, _):
            db.connectedTools.signInOpenUntil = nil
            return .noContent
        case ("POST", 3, "code"):
            try checkSignIn(request.decode(ToolSignInCode.self).code, until)
            return .json(ToolSignInAsk(client: "Claude", redirectHost: "claude.ai"))
        case ("POST", 3, "answer"):
            let answer = try request.decode(ToolSignInAnswer.self)
            try checkSignIn(answer.code, until)
            if answer.decision == .allow {
                try addTool(NewConnectedTool(name: answer.name ?? "", scopes: answer.scopes ?? [], expiresInDays: answer.expiresInDays ?? 90))
            }
            db.connectedTools.signInOpenUntil = nil
            return .json(ToolSignInState(state: answer.decision == .allow ? "allowed" : "denied"))
        default:
            throw .notFound
        }
    }

    private func checkSignIn(_ code: String, _ until: Date?) throws(APIError) {
        guard until != nil, code.uppercased().filter(\.isLetterOrDigit) == MockConnectedTools.demoCode else {
            throw .invalid(field: "code", detail: "No connection waits with this code.")
        }
    }

    private func createTool(_ request: MockRequest) throws(APIError) -> MockResponse {
        let tool = try addTool(request.decode(NewConnectedTool.self))
        return .json(CreatedConnectedTool(token: tool, secret: "hub_mcp_demo-token-that-opens-nothing"), status: 201)
    }

    @discardableResult
    private func addTool(_ asked: NewConnectedTool) throws(APIError) -> ConnectedTool {
        let name = asked.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= NewConnectedTool.nameLimit else {
            throw .invalid(field: "name", detail: "name is 1 to 60 characters.")
        }
        guard !asked.scopes.isEmpty, Set(asked.scopes).isSubset(of: MockConnectedTools.scopes.map(\.name)) else {
            throw .invalid(field: "scopes", detail: "scopes lists at least one thing the tool may do.")
        }
        guard (1...365).contains(asked.expiresInDays) else {
            throw .invalid(field: "expires_in_days", detail: "expires_in_days is 1 to 365.")
        }
        guard db.connectedTools.tools.count < 20 else {
            throw .server(status: 409, code: "too_many", detail: "20 tools at most are connected.")
        }
        db.connectedTools.created += 1
        let now = db.clock.now
        let tool = ConnectedTool(
            id: "m_" + String(format: "%08x", db.connectedTools.created), name: name, scopes: asked.scopes, createdAt: now,
            expiresAt: now.addingTimeInterval(TimeInterval(asked.expiresInDays) * 24 * 3600))
        db.connectedTools.tools.insert(tool, at: 0)
        return tool
    }

    private func expireToolRequests() {
        for index in db.connectedTools.requests.indices
        where db.connectedTools.requests[index].state == .pending && !db.connectedTools.requests[index].isWaiting(at: db.clock.now) {
            db.connectedTools.requests[index].state = .expired
        }
    }

    private func answerToolRequest(_ request: MockRequest, id: String) throws(APIError) -> MockResponse {
        expireToolRequests()
        guard let index = db.connectedTools.requests.firstIndex(where: { $0.id == id }) else { throw .notFound }
        let answer = try request.decode(ToolRequestAnswer.self)
        let held = db.connectedTools.requests[index]
        guard held.state == .pending else {
            let over = [ToolRequestState.expired, .canceled].contains(held.state)
            throw .server(
                status: 409, code: over ? held.state.rawValue : "answered", detail: "This request was already answered or expired.")
        }
        if answer.decision == .allow {
            guard answer.digest == held.digest else {
                throw .invalid(field: "digest", detail: "digest is the request's own: the text shown.")
            }
            guard held.canBeAllowed else {
                throw .server(status: 409, code: "not_available", detail: "This session can't be reached by a tool.")
            }
        }
        db.connectedTools.requests[index].state = answer.decision == .allow ? .sent : .denied
        return .json(ToolRequestResponse(request: db.connectedTools.requests[index]))
    }

    /// What the tools ask, as rows of "À traiter" for an app that asked for "Needs you" (§5.1).
    func toolRequestRows() -> [AttentionOut] {
        expireToolRequests()
        return db.connectedTools.requests.filter { $0.state == .pending }.map { request in
            AttentionOut(
                kind: "tool", id: request.id, space: .perso, title: request.name, ref: nil, reason: "tool_request", severity: 1,
                tone: .attention, host: nil, at: request.createdAt, unread: true, needsAnswer: true)
        }
    }
}

extension Character {
    fileprivate var isLetterOrDigit: Bool { isLetter || isNumber }
}

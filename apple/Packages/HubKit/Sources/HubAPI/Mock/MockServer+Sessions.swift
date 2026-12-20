import Foundation
import HubCore

// Sessions: list, detail, transcript pages and search (`docs/hub-api.md` §8.3).

extension MockServer {
    func sessionsRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        if parts == ["remote", "saved-prompts"] { return try savedPromptsRoute(request) }
        if parts.first == "remote" { return try sessionsRemoteRoute(request, parts: Array(parts.dropFirst())) }
        if parts.count == 2, parts[1] == "slash-commands" { return try slashCommandsRoute(request, session: parts[0]) }
        if ["PUT", "DELETE"].contains(request.method), parts.count >= 3, parts[1] == "pr-links" {
            return try prLinkRoute(request, parts: parts)
        }
        if ["PATCH", "DELETE"].contains(request.method), parts.count == 1 {
            return try manageRoute(request, id: parts[0])
        }
        if parts.count >= 2, parts[1] == "changes" { return try sessionChangesRoute(request, parts: parts) }
        if parts.count >= 2, parts[1] == "files" { return try sessionFilesRoute(request, parts: parts) }
        if parts.count >= 2, parts[1] == "git" { return try sessionGitRoute(request, parts: parts) }
        if parts.count >= 2, parts[1] == "rewind" || parts[1] == "fork" { return try sessionRewindRoute(request, parts: parts) }
        if parts == ["workers", "settings"] || (parts.count >= 2 && parts[1] == "workers") {
            return try sessionWorkersRoute(request, parts: parts)
        }
        if parts.first == "alerts" { return try sessionAlertsRoute(request, parts: parts) }
        if parts.count >= 3, parts[0] == "computers", parts[2] == "agent-accounts" {
            return try agentAccountsRoute(request, parts: parts)
        }
        guard request.method == "GET" else { throw .forbidden }
        let id = parts.first ?? ""
        if parts == ["stats"] {
            return .json(sessionStats(scope: request.value("space").flatMap(Scope.init(rawValue:)) ?? .all))
        }
        if parts.count == 2, parts[1] == "rights" { return try sessionRightsRoute(id) }
        if parts == ["usage"] { return .json(planUsage()) }
        if parts == ["computers"] { return .json(computersStatus()) }
        switch Self.shape(parts, words: ["facets", "search", "messages"]) {
        case "":
            let filtered = try filterSessions(request)
            let limit = min(max(Int(request.value("limit") ?? "") ?? 50, 1), 200)
            let offset = Int(request.value("cursor") ?? "") ?? 0
            let page = Array(filtered.dropFirst(offset).prefix(limit))
            let next = offset + limit < filtered.count ? String(offset + limit) : nil
            return .json(SessionListOut(sessions: page, nextCursor: next, sources: Sources(sessions: sessionsFreshness())))

        case "facets":
            return .json(db.facets)

        case "search":
            return .json(try search(request))

        case "*":
            guard let session = db.sessions.first(where: { $0.id == id }) else { throw .notFound }
            if let detail = db.sessionDetail, detail.session.id == id {
                var copy = detail
                copy.session = session
                copy.note = db.sessionNotes[id] ?? copy.note
                return .json(copy)
            }
            let outline = [SessionDetailOut.Entry(index: 0, ts: session.startedAt, text: session.title ?? "")]
            return .json(SessionDetailOut(session: session, outline: outline, agents: [], note: db.sessionNotes[id]))

        case "*/messages":
            guard let session = db.sessions.first(where: { $0.id == id }) else { throw .notFound }
            let stream = request.value("stream") ?? "main"
            let listed = withPromptIDs(messages(for: session, stream: stream), session: id)
            let all = stream == "main" ? visible(listed, session: id) : listed
            let limit = min(max(Int(request.value("limit") ?? "") ?? 100, 1), 500)
            let slice: ArraySlice<Message>
            if let after = request.value("after").flatMap(Int.init) {
                slice = all.filter { $0.index > after }.prefix(limit)
            } else if let before = request.value("before").flatMap(Int.init) {
                slice = all.filter { $0.index < before }.suffix(limit)
            } else if let around = request.value("around").flatMap(Int.init) {
                let position = all.firstIndex { $0.index >= around } ?? 0
                let start = max(0, position - limit / 2)
                slice = all[start..<min(all.count, start + limit)]
            } else {
                slice = all.prefix(limit)
            }
            return .json(
                MessagesPageOut(
                    messages: Array(slice), firstIndex: slice.first?.index, lastIndex: slice.last?.index,
                    total: all.count))

        default:
            throw .notFound
        }
    }

    /// `PUT` / `DELETE /sessions/{id}/pr-links/…` (§8.8), by PR id or by `owner/name/number`:
    /// the session's PRs change, and the PR rows of `GET /dev` name or drop the session.
    private func prLinkRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        guard let index = db.sessions.firstIndex(where: { $0.id == parts[0] }) else { throw .notFound }
        let linking = request.method == "PUT"
        let repo: String
        let number: Int
        var known: (id: String, status: String, title: String, url: String)?
        if parts.count == 3 {
            guard let pr = db.dev.prs.first(where: { $0.id == parts[2] }) else { throw .notFound }
            let owner = pr.url.split(separator: "/").dropFirst(2).first.map(String.init) ?? "acme"
            repo = "\(owner)/\(pr.repo)"
            number = pr.number
            known = (pr.id, pr.status.rawValue, pr.title, pr.url)
        } else if parts.count == 5, let value = Int(parts[4]), value > 0 {
            repo = "\(parts[2])/\(parts[3])"
            number = value
        } else {
            throw .badRequest(detail: "the PR is owner/name and a number")
        }
        if linking {
            var link = SessionPR(repo: repo, number: number, url: known?.url, id: known?.id, status: known?.status, title: known?.title)
            if known == nil { link.url = "https://github.com/\(repo)/pull/\(number)" }
            db.sessions[index].link(link)
        } else {
            db.sessions[index].unlink(repo: repo, number: number)
        }
        let session = db.sessions[index]
        if let id = known?.id, let place = db.dev.prs.firstIndex(where: { $0.id == id }) {
            var sessions = db.dev.prs[place].sessions ?? []
            sessions.removeAll { $0.id == session.id }
            if linking {
                sessions.insert(
                    PRSession(id: session.id, machine: session.machine, title: session.title, branch: session.branch, open: session.open), at: 0)
            }
            db.dev.prs[place].sessions = sessions
        }
        return .json(SessionPrLinks(sessionID: session.id, prs: session.prs, pr: session.pr, prState: session.prState))
    }

    /// `GET /sessions/usage` (§8.6): the first computer near its weekly limit, the next one
    /// between two windows (nothing running), seen by the mock's clock.
    func planUsage() -> PlanUsage {
        let now = db.clock.now
        let machines = Set(db.sessions.map(\.machine)).sorted()
        guard let first = machines.first else { return PlanUsage() }
        let windows = [
            PlanWindow(kind: "seven_day", usedPercentage: 83, resetsAt: now.addingTimeInterval(2.5 * 86_400)),
            PlanWindow(kind: "five_hour", usedPercentage: 41, resetsAt: now.addingTimeInterval(2.2 * 3_600)),
        ]
        var computers = [
            MachinePlanUsage(machine: first, observedAt: now.addingTimeInterval(-90), source: "statusline", windows: windows)
        ]
        for other in machines.dropFirst() {
            computers.append(MachinePlanUsage(machine: other, observedAt: now.addingTimeInterval(-26 * 3_600), source: "stream"))
        }
        let overall = windows.map { PlanWindow(kind: $0.kind, usedPercentage: $0.usedPercentage, resetsAt: $0.resetsAt, machine: first) }
        return PlanUsage(machines: computers, overall: PlanUsage.Overall(windows: overall))
    }

    /// `GET /sessions/computers` (§8.9): the first computer a laptop on its battery, the next one
    /// a desktop with a disk nearly full and no battery, seen by the mock's clock.
    func computersStatus() -> ComputersStatus {
        let now = db.clock.now
        let gib: Int64 = 1 << 30
        let machines = Set(db.sessions.map(\.machine)).sorted()
        var computers: [ComputerStatus] = []
        for (index, machine) in machines.enumerated() {
            if index == 0 {
                computers.append(ComputerStatus(
                    machine: machine, os: "macos", observedAt: now.addingTimeInterval(-240),
                    battery: .init(percent: 87, charging: false, plugged: false), cpu: .init(percent: 24, cores: 8),
                    memory: .init(total: 16 * gib, free: 6 * gib), disk: .init(total: 500 * gib, free: 212 * gib),
                    uptimeSeconds: 3 * 86_400, running: true, uploaderVersion: "1.6", runnerVersion: "1.3"
                ))
            } else {
                computers.append(ComputerStatus(
                    machine: machine, os: "linux", observedAt: now.addingTimeInterval(-3_000),
                    cpu: .init(percent: 6, cores: 4), memory: .init(total: 32 * gib, free: 30 * gib),
                    disk: .init(total: 500 * gib, free: 10 * gib), uptimeSeconds: 12 * 86_400, warnings: ["disk_low"],
                    uploaderVersion: "1.4", runnerVersion: "1.1", needsUpdate: ["uploader", "runner"]
                ))
            }
        }
        return ComputersStatus(computers: computers, expectedVersions: .init(uploader: "1.6", runner: "1.3"))
    }

    func sessionsFreshness() -> SessionUploads? {
        MockDatabase.make(
            SessionUploads.self,
            [
                "machines": Dictionary(grouping: db.sessions, by: \.machine).keys.sorted().map { machine in
                    [
                        "machine": machine,
                        "last_upload_at": db.sessions.filter { $0.machine == machine }.compactMap(\.lastAt).max()
                            .map(Instant.format) as Any,
                    ]
                }
            ])
    }

    private func filterSessions(_ request: MockRequest) throws(APIError) -> [SessionSummary] {
        let kind = request.value("kind") ?? "interactive"
        guard ["interactive", "automation", "all"].contains(kind) else { throw .badRequest(detail: "unknown kind") }
        let archived = request.value("archived") ?? (request.path.hasSuffix("/search") ? "include" : "exclude")
        return db.sessions.filter { session in
            (archived == "include" || session.isArchived == (archived == "only"))
                && (kind == "all" || session.kind.rawValue == kind)
                && (request.value("repo").map { $0 == session.repo } ?? true)
                && (request.value("machine").map { $0 == session.machine } ?? true)
                && (request.value("branch").map { $0 == session.branch } ?? true)
                && (request.value("from").map { db.clock.day(of: session.lastAt ?? .distantPast) >= $0 } ?? true)
                && (request.value("to").map { db.clock.day(of: session.startedAt ?? .distantPast) <= $0 } ?? true)
        }
        .sorted {
            $0.isPinned != $1.isPinned ? $0.isPinned : ($0.lastAt ?? .distantPast) > ($1.lastAt ?? .distantPast)
        }
    }

    /// `PATCH` / `DELETE /sessions/{id}` (§8.3, `sessions_manage`): the change shows on the session
    /// at once; a delete drops the hub's copy.
    private func manageRoute(_ request: MockRequest, id: String) throws(APIError) -> MockResponse {
        guard let index = db.sessions.firstIndex(where: { $0.id == id }) else { throw .notFound }
        if request.method == "DELETE" {
            db.sessions.remove(at: index)
            return .noContent
        }
        guard let body = request.body, let changes = try? HubJSON.decode(SessionEdit.self, from: body) else {
            throw .badRequest(detail: "send at least one of title, pinned, archived, note, done_means")
        }
        db.sessions[index] = changes.applied(to: db.sessions[index])
        if let note = changes.note { db.sessionNotes[id] = note }
        return .json(SessionDetailOut(session: db.sessions[index], outline: [], agents: [], note: db.sessionNotes[id] ?? ""))
    }

    /// The prompts of the main transcript, each with its id (§8.25), in order.
    func promptMessages(_ id: String) -> [Message] {
        guard let session = db.sessions.first(where: { $0.id == id }) else { return [] }
        return withPromptIDs(messages(for: session, stream: "main"), session: id)
            .filter { $0.role == .user && $0.kind == .prompt }
            .sorted { $0.index < $1.index }
    }

    /// A user's prompt carries the id a rewind or a fork names it by.
    func withPromptIDs(_ list: [Message], session: String) -> [Message] {
        list.map { message in
            guard message.role == .user, message.kind == .prompt else { return message }
            var copy = message
            copy.uuid = Self.promptUUID(session: session, index: message.index)
            return copy
        }
    }

    private func messages(for session: SessionSummary, stream: String) -> [Message] {
        let replies = stream == "main" ? db.sessionsRemote.replies[session.id] ?? [] : []
        if stream == "main", let page = db.sessionMessages, db.sessionDetail?.session.id == session.id {
            return page.messages + remoteMessages(replies, after: page.messages.last)
        }
        // A session started from the app has only what its runs said.
        let started = db.sessionsRemote.commands.contains { $0.sessionID == session.id && $0.startsSession }
        let lines: [MockTranscriptLine] =
            started
            ? []
            : [
                MockTranscriptLine(role: "user", kind: "prompt", text: session.lastPrompt ?? session.title ?? ""),
                MockTranscriptLine(role: "assistant", kind: "text", text: "I'll start by reading the code involved."),
                MockTranscriptLine(role: "assistant", kind: "text", text: "Done. The change is small and the tests pass."),
            ]
        return (lines + replies).enumerated().compactMap { index, line in
            MockDatabase.make(
                Message.self,
                [
                    "index": index, "ts": Instant.format((session.startedAt ?? db.clock.now).addingTimeInterval(Double(index) * 90)),
                    "role": line.role, "kind": line.kind, "text": line.text, "origin": line.role == "user" ? "human" : nil,
                    "images": 0, "ok": line.ok,
                ])
        }
    }

    /// What the app's runs added after the fixture's own transcript.
    private func remoteMessages(_ replies: [MockTranscriptLine], after last: Message?) -> [Message] {
        let start = (last?.index ?? -1) + 1
        let at = last?.ts ?? db.clock.now
        return replies.enumerated().compactMap { offset, line in
            MockDatabase.make(
                Message.self,
                [
                    "index": start + offset, "ts": Instant.format(line.at ?? at.addingTimeInterval(Double(offset + 1) * 30)),
                    "role": line.role, "kind": line.kind, "text": line.text, "origin": line.role == "user" ? "human" : nil,
                    "images": 0, "ok": line.ok,
                ])
        }
    }

    private func search(_ request: MockRequest) throws(APIError) -> SessionSearchOut {
        guard let q = request.value("q")?.trimmingCharacters(in: .whitespaces), (1...200).contains(q.count) else {
            throw .invalid(field: "q", detail: "q is 1 to 200 characters")
        }
        guard q.contains(where: { $0.isLetter || $0.isNumber }) else {
            throw .invalid(field: "q", detail: "q needs at least one letter or digit.")
        }
        let scope = request.value("in") ?? "all"
        let words = q.split(separator: " ").map { Self.fold(String($0)) }
        var results: [SessionSearchOut.Result] = []
        var totalMessages = 0
        for session in try filterSessionsForSearch(request) {
            var hits: [SessionSearchOut.Hit] = []
            let titleMatches = scope != "messages" && Self.mark(session.title ?? "", words: words) != nil
            if scope != "titles" {
                let agents = db.sessionDetail?.session.id == session.id ? db.sessionDetail?.agents.map(\.stream) ?? [] : []
                for stream in ["main"] + agents {
                    for message in messages(for: session, stream: stream) {
                        guard let text = message.text, let snippet = Self.mark(text, words: words) else { continue }
                        hits.append(
                            .init(index: message.index, stream: stream, role: message.role.rawValue, ts: message.ts, snippet: snippet))
                    }
                }
            }
            // A title match lists the session with no hit of its own: the row already shows the title.
            guard titleMatches || !hits.isEmpty else { continue }
            totalMessages += hits.count
            results.append(.init(session: session, hits: Array(hits.prefix(3))))
        }
        let limit = min(max(Int(request.value("limit") ?? "") ?? 20, 1), 200)
        return SessionSearchOut(
            q: q, totalMessages: totalMessages, totalSessions: results.count, results: Array(results.prefix(limit)),
            nextCursor: nil)
    }

    private func filterSessionsForSearch(_ request: MockRequest) throws(APIError) -> [SessionSummary] {
        var copy = request
        if copy.value("kind") == nil { copy.query["kind"] = ["all"] }
        return try filterSessions(copy)
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
    }

    /// The text with every word of the query that starts a word wrapped in « and », or `nil` when none does.
    static func mark(_ text: String, words: [String]) -> String? {
        let folded = fold(text)
        var ranges: [Range<String.Index>] = []
        for word in words where !word.isEmpty {
            var searchStart = folded.startIndex
            while let range = folded.range(of: word, range: searchStart..<folded.endIndex) {
                let atWordStart = range.lowerBound == folded.startIndex
                    || !folded[folded.index(before: range.lowerBound)].isLetter
                if atWordStart {
                    var end = range.upperBound
                    while end < folded.endIndex, folded[end].isLetter { end = folded.index(after: end) }
                    ranges.append(range.lowerBound..<end)
                }
                searchStart = range.upperBound
            }
        }
        guard !ranges.isEmpty, folded.count == text.count else { return ranges.isEmpty ? nil : text }
        var result = ""
        var cursor = text.startIndex
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let lower = text.index(text.startIndex, offsetBy: folded.distance(from: folded.startIndex, to: range.lowerBound))
            let upper = text.index(text.startIndex, offsetBy: folded.distance(from: folded.startIndex, to: range.upperBound))
            guard lower >= cursor else { continue }
            result += text[cursor..<lower] + "«" + text[lower..<upper] + "»"
            cursor = upper
        }
        return result + text[cursor...]
    }
}

struct SessionListOut: Encodable {
    var sessions: [SessionSummary]
    var nextCursor: String?
    var sources: Sources
}

struct SessionDetailOut: Encodable {
    struct Entry: Encodable {
        var index: Int
        var ts: Date?
        var text: String
    }

    var session: SessionSummary
    var outline: [Entry]
    var agents: [SessionAgent]
    var note: String?
}

struct MessagesPageOut: Encodable {
    var messages: [Message]
    var firstIndex: Int?
    var lastIndex: Int?
    var total: Int
}

struct SessionSearchOut: Encodable {
    struct Hit: Encodable {
        var index: Int
        var stream: String
        var role: String
        var ts: Date?
        var snippet: String
    }

    struct Result: Encodable {
        var session: SessionSummary
        var hits: [Hit]
    }

    var q: String
    var totalMessages: Int
    var totalSessions: Int
    var results: [Result]
    var nextCursor: String?
}

import Foundation
import HubCore

// Today's one "Needs you" inbox (`docs/hub-api.md` §5.1), as `hub_needs_you.py` serves it: the
// sessions' prompts in "À traiter" for an app that asks, what was opened, the mutes and sounds.

extension MockServer {
    /// The prompts still waiting, as rows of "À traiter" (`prompt_item`).
    func promptRows() -> [AttentionOut] {
        db.sessionsRemote.prompts.filter { $0.state == .pending }.map { prompt in
            let session = db.sessions.first { $0.id == prompt.sessionID }
            let repo = session?.repo
            let title: String
            switch prompt.kind {
            case .question: title = prompt.questions?.first?.question ?? prompt.machine
            default: title = [prompt.tool, prompt.summary].compactMap { $0 }.joined(separator: ": ")
            }
            let reason = switch prompt.kind {
            case .question: "question"
            case .plan: "plan"
            default: "prompt"
            }
            return AttentionOut(
                kind: "prompt", id: prompt.id, space: session?.space ?? .pro, title: title.isEmpty ? prompt.machine : title,
                ref: [repo, prompt.machine].compactMap { $0 }.joined(separator: " · "), reason: reason, severity: 1,
                tone: .attention, host: nil, at: prompt.createdAt, unread: true, repo: repo, machine: prompt.machine,
                needsAnswer: true, sessionId: prompt.sessionID)
        }
    }

    /// The terminal sessions waiting for the user, as informational rows (`live=1`): shown with
    /// their reason, answered in the terminal, never from the app.
    func terminalRows() -> [AttentionOut] {
        db.sessions.compactMap { session in
            guard let live = session.live, live.state == .needsYou else { return nil }
            let reason = live.reason.map(\.rawValue) ?? "input"
            let title = session.displayTitle ?? session.machine
            return AttentionOut(
                kind: "terminal", id: session.id, space: session.space, title: title,
                ref: [session.repo, session.machine].compactMap { $0 }.joined(separator: " · "), reason: reason,
                severity: 1, tone: .pending, host: nil, at: live.since ?? live.at, unread: true, repo: session.repo,
                machine: session.machine, needsAnswer: false, sessionId: session.id, informational: true,
                answerIn: "terminal", tool: live.tool)
        }
    }

    /// `with_needs_you`: the row's version, whether it was opened at it, whether it is muted.
    func withNeedsYou(_ item: AttentionOut) -> AttentionOut {
        var row = item
        let version = Self.version(of: item)
        row.version = version
        row.seen = db.needsYouSeen["\(item.kind):\(item.id)"] == version
        row.muted = db.needsYouSettings.mutes(repo: item.repo) || db.needsYouSettings.mutes(machine: item.machine)
        if row.needsAnswer == nil { row.needsAnswer = false }
        return row
    }

    /// Marked handled at the row's current version: the row is left out until it changes.
    func isHandled(_ item: AttentionOut) -> Bool {
        db.needsYouHandled["\(item.kind):\(item.id)"] == Self.version(of: item)
    }

    static func withoutNeedsYou(_ item: AttentionOut) -> AttentionOut {
        var row = item
        row.repo = nil
        row.machine = nil
        row.needsAnswer = nil
        return row
    }

    static func version(of item: AttentionOut) -> String {
        "\(item.reason)|\(item.at.map { versionStamp.string(from: $0) } ?? "")"
    }

    nonisolated(unsafe) private static let versionStamp: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// `POST /overview/seen`.
    func seenRoute(_ request: MockRequest) throws(APIError) -> MockResponse {
        guard request.method == "POST" else { throw .notFound }
        let body = try request.decode(SeenRequest.self)
        guard !body.items.isEmpty, body.items.count <= 100 else {
            throw .invalid(field: "items", detail: "items lists 1 to 100 rows of Today.")
        }
        for item in body.items {
            db.needsYouSeen["\(item.kind):\(item.id)"] = item.version
            if item.handled == true { db.needsYouHandled["\(item.kind):\(item.id)"] = item.version }
        }
        return .json(SeenResponse(seen: body.items.map { "\($0.kind):\($0.id)" }.sorted()))
    }

    /// `GET`/`PUT /needs-you/settings`: the fields sent replace the hub's, the others stay.
    func needsYouRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        guard parts == ["needs-you", "settings"] else { throw .notFound }
        switch request.method {
        case "GET":
            return .json(db.needsYouSettings)
        case "PUT":
            let update = try request.decode(NeedsYouSettingsUpdate.self)
            if let repos = update.mutedRepos { db.needsYouSettings.mutedRepos = repos }
            if let machines = update.mutedMachines { db.needsYouSettings.mutedMachines = machines }
            for (category, sound) in update.sounds ?? [:] {
                guard PushCategory(rawValue: category) != nil else {
                    throw .invalid(field: "sounds", detail: "\(category) is not a push category.")
                }
                db.needsYouSettings.sounds[category] = sound
            }
            return .json(db.needsYouSettings)
        default:
            throw .notFound
        }
    }
}

extension MockServer {
    /// `GET /sessions/alerts` and `PUT /sessions/alerts/{device_id}` (§11.3): each device's rules
    /// for the pushes of sessions; the switches sent change, the others stay.
    func sessionAlertsRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        switch (request.method, parts.count) {
        case ("GET", 1):
            return .json(SessionAlertsList(devices: db.sessionAlerts))
        case ("PUT", 2):
            guard let index = db.sessionAlerts.firstIndex(where: { $0.id == parts[1] }) else { throw .notFound }
            let update = try request.decode(SessionAlertsUpdate.self)
            var rules = db.sessionAlerts[index].rules
            rules.needsYou = update.needsYou ?? rules.needsYou
            rules.done = update.done ?? rules.done
            rules.failed = update.failed ?? rules.failed
            rules.onlyAway = update.onlyAway ?? rules.onlyAway
            rules.skipViewed = update.skipViewed ?? rules.skipViewed
            db.sessionAlerts[index].rules = rules
            return .json(SessionAlertAnswer(device: db.sessionAlerts[index]))
        default:
            throw .notFound
        }
    }
}

extension MockDatabase {
    /// The demo's waiting prompt: the open session asks to run its tests (§8.4), so Today's
    /// "Needs you" and the session's own card show it, and answering it clears both.
    func demoPrompt(in session: SessionSummary) -> RemotePrompt {
        let now = clock.now
        return RemotePrompt(
            id: "rp_0d3e5f7a9b1c2d4e", sessionID: session.id, machine: session.machine, kind: .permission,
            tool: "Bash", summary: words("Lancer les tests"), detail: "npm test", createdAt: now.addingTimeInterval(-4 * 60),
            expiresAt: now.addingTimeInterval(26 * 60), risk: RemoteRisk(level: .normal), defaultDecision: .allow,
            sessionRules: ["Bash(npm test:*)"], sessionDigest: String(repeating: "a", count: 64))
    }
}

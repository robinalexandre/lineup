import Foundation
import HubCore

// A computer's accounts per agent and the agents' stats (`docs/hub-api.md` §8.27). The demo's first
// computer has two Claude Code accounts (its own and "Travail", not signed in yet); a switch is a
// trusted device's, the runner answers at once, and nothing leaves the demo.

/// What the mock hub keeps of the accounts: the one each agent's next runs use.
struct MockAgentAccounts: Sendable {
    var active: [String: String] = ["claude": "default"]
}

extension MockServer {
    /// `computers/{machine}/agent-accounts…` (parts after `sessions`).
    func agentAccountsRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        // parts: ["computers", machine, "agent-accounts", …]
        let machine = parts[1]
        guard Set(db.sessions.map(\.machine)).contains(machine) else { throw .notFound }
        switch (request.method, Array(parts.dropFirst(3))) {
        case ("GET", []):
            return .json(accountsView(machine))
        case ("POST", ["refresh"]):
            return .json(AccountAnswer(request: .init(id: "ac_0000000000000001", kind: "scan", target: nil, state: "done")), status: 202)
        case ("POST", ["switch"]):
            guard db.sessionsRemote.trusted else {
                throw .server(status: 403, code: "untrusted_pairing", detail: "This device was paired with a browser's code.")
            }
            let body = try request.decode(AccountSwitch.self)
            guard body.agent == "claude", ["default", "work"].contains(body.account) else { throw .notFound }
            db.agentAccounts.active[body.agent] = body.account
            return .json(
                AccountAnswer(
                    request: .init(
                        id: "ac_0000000000000002", kind: "switch", target: "\(body.agent):\(body.account)", state: "done")),
                status: 202)
        default:
            throw .notFound
        }
    }

    private func accountsView(_ machine: String) -> AgentAccounts {
        let now = db.clock.now
        let active = db.agentAccounts.active["claude"] ?? "default"
        let own = AgentAccount(id: "default", label: nil, active: active == "default", signedIn: true)
        let work = AgentAccount(id: "work", label: "Travail", active: active == "work", signedIn: false)
        let event = AccountEvent(
            at: now.addingTimeInterval(-3_600), kind: .autoSwitch, agent: "claude", from: "default", to: "work",
            resetsAt: now.addingTimeInterval(2 * 3_600))
        return AgentAccounts(
            machine: machine, runner: .ready, reportedAt: now.addingTimeInterval(-120), auto: true,
            agents: [AgentAccountsOfAgent(agent: "claude", accounts: [own, work])], events: [event])
    }

    /// `GET /sessions/stats`: two weeks on the demo's computers; `perso` leaves out the
    /// confidential repository.
    func sessionStats(scope: Scope) -> SessionStats {
        var repos = [
            StatRepo(repo: "lineup", space: .perso, figures: StatFigures(agentSeconds: 9_300, sessions: 4, prs: 2)),
            StatRepo(repo: "client-portal", space: .pro, figures: StatFigures(agentSeconds: 3_900, sessions: 1, prs: 0)),
        ]
        switch scope {
        case .perso: repos.removeAll { $0.space == .pro }
        case .pro: repos.removeAll { $0.space == .perso }
        case .all: break
        }
        let seconds = repos.reduce(0) { $0 + $1.figures.agentSeconds }
        let sessions = repos.reduce(0) { $0 + $1.figures.sessions }
        let prs = repos.reduce(0) { $0 + $1.figures.prs }
        let machine = Set(db.sessions.map(\.machine)).sorted().first ?? "mac"
        let half = StatFigures(agentSeconds: seconds / 3, sessions: sessions / 3, prs: prs / 3)
        let rest = StatFigures(agentSeconds: seconds - half.agentSeconds, sessions: sessions - half.sessions, prs: prs - half.prs)
        return SessionStats(
            weeks: [StatWeek(start: "2026-12-07", figures: half), StatWeek(start: "2026-12-14", figures: rest)],
            totals: StatFigures(agentSeconds: seconds, sessions: sessions, prs: prs),
            machines: [StatMachine(machine: machine, figures: StatFigures(agentSeconds: seconds, sessions: sessions, prs: prs))],
            repos: repos, reposLeft: 0, idleGapSeconds: 600)
    }

    private struct AccountAnswer: Encodable {
        struct Request: Encodable {
            var id: String
            var kind: String
            var target: String?
            var state: String
        }
        var request: Request
    }
}

import Foundation
import HubCore

// What helps to write a message to a session (`docs/hub-api.md` §8.26): the demo session's commands
// and skills (the built-ins, one of the folder's, one of the user's, with a description that is
// plain text on purpose), and the prompts saved per repository or for all, kept in memory.

/// What the mock hub keeps of the saved prompts.
struct MockSessionAids: Sendable {
    var all: [SavedPrompt] = [SavedPrompt(serverID: "sp_00000001", label: "Réponds en français", text: "Réponds en français.", space: "perso")]
    var repos: [String: [SavedPrompt]] = [
        "importer": [
            SavedPrompt(
                serverID: "sp_00000002", label: "Relire le diff", text: "Relis le diff et liste les risques avant de proposer un correctif.",
                space: "perso")
        ]
    ]
    var limits = SavedPromptLimits(perScope: 12, repos: 100, text: 4000, label: 40)
}

extension MockServer {
    static let demoSlashItems = [
        SlashItem(name: "compact", kind: .command, scope: .builtin),
        SlashItem(name: "init", kind: .command, scope: .builtin),
        SlashItem(name: "review", kind: .command, scope: .builtin),
        SlashItem(name: "security-review", kind: .command, scope: .builtin),
        SlashItem(name: "ship", kind: .skill, scope: .project, description: "Ouvrir la pull request une fois les tests passés <b>vraiment</b>."),
        SlashItem(name: "fix-issue", kind: .command, scope: .user, description: "Corriger une issue GitHub"),
        SlashItem(name: "tools:lint", kind: .skill, scope: .plugin),
    ]

    /// `GET /sessions/{id}/slash-commands`
    func slashCommandsRoute(_ request: MockRequest, session id: String) throws(APIError) -> MockResponse {
        guard request.method == "GET", let summary = db.sessions.first(where: { $0.id == id }) else { throw .notFound }
        let agent = summary.agent ?? "claude"
        let token = ComposerMenus.commandSign(agent: agent).map(String.init)
        guard token != nil else { return .json(SlashMenu(sessionID: id, agent: agent, token: nil, items: [])) }
        try checkReady(summary.machine)
        let items = agent == "claude" ? Self.demoSlashItems : Self.demoSlashItems.filter { $0.kind == .skill && $0.scope != .plugin }
        return .json(SlashMenu(sessionID: id, agent: agent, token: token, items: items))
    }

    func savedPromptsRoute(_ request: MockRequest) throws(APIError) -> MockResponse {
        let state = db.sessionAids
        switch request.method {
        case "GET":
            let repos = state.repos.keys.sorted().map { RepoSavedPrompts(repo: $0, prompts: state.repos[$0] ?? []) }
            return .json(SavedPromptsPage(all: state.all, repos: repos, limits: state.limits))

        case "PUT":
            guard db.sessionsRemote.trusted else {
                throw .server(status: 403, code: "untrusted_pairing", detail: "This device was paired with a browser's code.")
            }
            struct Incoming: Decodable {
                var id: String?
                var label: String?
                var text: String
            }
            struct Body: Decodable {
                var repo: String?
                var prompts: [Incoming]?
            }
            let body = try request.decode(Body.self)
            let sent = body.prompts?.map { SavedPrompt(serverID: $0.id, label: $0.label ?? "", text: $0.text) }
            guard let prompts = sent, prompts.count <= state.limits.perScope else {
                throw .invalid(field: "prompts", detail: "prompts is a list of at most \(state.limits.perScope).")
            }
            for (index, prompt) in prompts.enumerated() {
                let field = "prompts[\(index)]"
                guard prompt.isValid(limits: state.limits) else { throw .invalid(field: field, detail: "text or label is out of bounds.") }
                if Self.looksLikeSecret(prompt.text) || Self.looksLikeSecret(prompt.label) {
                    throw .server(status: 422, code: "secret", detail: "This looks like a key or a token: nothing was saved.")
                }
            }
            let repo = body.repo?.trimmingCharacters(in: .whitespacesAndNewlines)
            if body.repo != nil, repo?.isEmpty != false { throw .invalid(field: "repo", detail: "repo is the session's repo, or null for all.") }
            let kept = prompts.map { prompt in
                SavedPrompt(serverID: prompt.serverID ?? "sp_" + db.nextHex(8), label: prompt.trimmedLabel ?? String(prompt.title.prefix(40)), text: prompt.text.trimmingCharacters(in: .whitespacesAndNewlines), space: "perso")
            }
            if let repo {
                if state.repos[repo] == nil, !kept.isEmpty, state.repos.count >= state.limits.repos {
                    throw .server(status: 409, code: "too_many", detail: "Too many repositories.")
                }
                db.sessionAids.repos[repo] = kept.isEmpty ? nil : kept
            } else {
                db.sessionAids.all = kept
            }
            return .json(SavedPromptsAnswer(repo: repo, prompts: kept))

        default:
            throw .notFound
        }
    }

    /// A stand-in for the hub's key and token check: the shapes the demo uses.
    static func looksLikeSecret(_ text: String) -> Bool {
        text.contains("ghp_") || text.contains("sk-") || text.contains("-----BEGIN")
    }
}

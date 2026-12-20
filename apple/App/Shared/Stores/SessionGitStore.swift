import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Commit, push and open a pull request from a session's folder (hub-api.md §8.19, feature
/// `sessions_git`): read on the hub, read again by the computer's runner on request. Every write
/// is a trusted-device `POST` that carries what the screen read and `confirmed: true`, answered
/// with a request this store follows until the runner settles it. Never queued for later, never
/// retried by itself: a write goes only when the user confirmed it, now.
@MainActor
@Observable
final class SessionGitStore {
    @ObservationIgnored let repository: Repository

    private(set) var answers: [String: Loadable<SessionGitAnswer>] = [:]
    private(set) var refreshing: Set<String> = []
    /// Why the last refresh could not be asked (`409 runner_offline`, a lost connection), by session.
    private(set) var refreshFailures: [String: APIError] = [:]
    /// The sessions a write is on its way for.
    private(set) var writing: Set<String> = []

    init(repository: Repository) {
        self.repository = repository
    }

    func answer(_ session: String) -> Loadable<SessionGitAnswer> { answers[session] ?? .empty }

    func isRefreshing(_ session: String) -> Bool { refreshing.contains(session) }

    func isWriting(_ session: String) -> Bool { writing.contains(session) }

    func refreshFailure(_ session: String) -> APIError? { refreshFailures[session] }

    /// Previews and snapshots: an answer shown as if the hub had sent it.
    func show(_ answer: SessionGitAnswer, session id: String) {
        answers[id] = .fresh(answer, at: HubClock.now)
    }

    func load(session id: String) async {
        await repository.load(Routes.SessionGit.state(session: id), current: answer(id)) { self.answers[id] = $0 }
    }

    /// Opening the screen: what the hub has, then one read of the folder when its runner can.
    func open(session id: String) async {
        await load(session: id)
        if answer(id).value?.runner == .ready { await refresh(session: id) }
    }

    /// Asks the runner to read the folder again, then follows the request.
    func refresh(session id: String) async {
        guard !refreshing.contains(id) else { return }
        refreshing.insert(id)
        refreshFailures[id] = nil
        defer { refreshing.remove(id) }
        do throws(APIError) {
            let accepted = try await repository.client.send(Routes.SessionGit.refresh(session: id))
            _ = await settle(accepted.request, session: id)
        } catch {
            guard error != .cancelled else { return }
            refreshFailures[id] = error
            if Self.runnerCode(error) != nil { await load(session: id) }
        }
    }

    /// `409 runner_offline` or `409 runner_too_old`.
    static func runnerCode(_ error: APIError) -> String? {
        if case .server(409, let code?, _) = error, code == "runner_offline" || code == "runner_too_old" { return code }
        return nil
    }

    // MARK: Writes

    /// Commits what the runner read, with the message the user typed. Returns the request once
    /// the runner settled it (or the last state of it after the wait ran out).
    func commit(session id: String, message: String, fingerprint: String, key: String) async throws(APIError) -> GitRequest {
        writing.insert(id)
        defer { writing.remove(id) }
        let accepted = try await repository.client.send(
            Routes.SessionGit.commit(session: id, GitCommitBody(message: message, fingerprint: fingerprint), idempotencyKey: key))
        return await settle(accepted.request, session: id)
    }

    /// Pushes the branch; `force` is `--force-with-lease`, a request of its own.
    func push(session id: String, head: String, force: Bool, key: String) async throws(APIError) -> GitRequest {
        writing.insert(id)
        defer { writing.remove(id) }
        let accepted = try await repository.client.send(
            Routes.SessionGit.push(session: id, GitPushBody(head: head, force: force), idempotencyKey: key))
        return await settle(accepted.request, session: id)
    }

    /// A text the server's model writes from the folder's diff, after the user agreed to send it.
    /// Returns the request once the model answered; the text is in `drafted`. Nothing is applied.
    func draftText(session id: String, _ body: GitDraftBody, key: String) async throws(APIError) -> GitRequest {
        writing.insert(id)
        defer { writing.remove(id) }
        let accepted = try await repository.client.send(Routes.SessionGit.draftText(session: id, body, idempotencyKey: key))
        return await settle(accepted.request, session: id)
    }

    /// The message "Ask the session to fix" would send for a failed commit or push.
    func fixText(session id: String, request requestID: String) async throws(APIError) -> GitFixDraft {
        try await repository.client.send(Routes.SessionGit.fixDraft(session: id, request: requestID))
    }

    /// The pull request the commits suggest; reads GitHub for the repository's template.
    func draft(session id: String) async throws(APIError) -> PullRequestDraft {
        try await repository.client.send(Routes.SessionGit.draft(session: id))
    }

    func openPullRequest(session id: String, _ body: NewSessionPullRequest, key: String) async throws(APIError) -> OpenedSessionPullRequest {
        writing.insert(id)
        defer { writing.remove(id) }
        let opened = try await repository.client.send(Routes.SessionGit.openPullRequest(session: id, body, idempotencyKey: key))
        await load(session: id)
        return opened
    }

    /// Follows a request on `GET …/git` until the runner settles it: every half second at first,
    /// then every second, for about 40 seconds. Returns the request as last seen; the state is
    /// read again at the end, so the screen shows the folder as it is now.
    private func settle(_ request: GitRequest, session id: String) async -> GitRequest {
        var current = request
        var tries = 0
        while current.isPending, tries < 45, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(tries < 4 ? 500 : 1000))
            await load(session: id)
            if let latest = answer(id).value?.request(request.id) { current = latest }
            tries += 1
        }
        await load(session: id)
        if let latest = answer(id).value?.request(request.id) { current = latest }
        return current
    }
}

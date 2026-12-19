import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Linear and Jira accounts, the teams or projects followed on each and the open issues of
/// everything followed (hub-api.md §37, served with `dev`). A hub with the dev activity off, or an
/// older one, answers `404`: then `isAbsent` is set and Réglages shows nothing of it. A token is
/// only ever in the body of the request that adds it; nothing here keeps one.
@MainActor
@Observable
final class TrackersStore {
    @ObservationIgnored let repository: Repository

    private(set) var providers: [TrackerProvider] = []
    private(set) var accounts: [TrackerAccount] = []
    private(set) var issues: [TrackerIssue] = []
    /// Accounts whose issues could not be read the last time; the others still answered.
    private(set) var failedAccounts: [TrackerIssueFailure] = []
    private(set) var accountsError: APIError?
    private(set) var issuesError: APIError?
    private(set) var isLoaded = false
    private(set) var isLoading = false
    /// The hub answered `404`: no trackers on this server.
    private(set) var isAbsent = false

    init(repository: Repository) {
        self.repository = repository
    }

    func provider(of account: TrackerAccount) -> TrackerProvider? {
        providers.first { $0.kind == account.provider }
    }

    /// The accounts only: enough to know whether the hub serves trackers at all.
    func probe() async {
        guard !isLoaded, !isLoading else { return }
        await loadAccounts()
    }

    /// The accounts, then the open issues of what they follow.
    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        await loadAccounts()
        guard accountsError == nil, !isAbsent else { return }
        await loadIssues()
    }

    private func loadAccounts() async {
        do throws(APIError) {
            let page = try await repository.client.send(Routes.Trackers.accounts())
            providers = page.providers
            accounts = page.accounts
            accountsError = nil
            isAbsent = false
            isLoaded = true
        } catch {
            guard error != .cancelled else { return }
            if error.isNotOnThisServer {
                isAbsent = true
                providers = []
                accounts = []
                issues = []
            }
            accountsError = error
        }
    }

    private func loadIssues() async {
        do throws(APIError) {
            let page = try await repository.client.send(Routes.Trackers.issues())
            issues = page.issues
            failedAccounts = page.errors
            if !page.accounts.isEmpty { accounts = page.accounts }
            issuesError = nil
        } catch {
            guard error != .cancelled else { return }
            issuesError = error
        }
    }

    /// Adds an account; a retry passes the same key. The token is checked with the tracker first.
    func add(_ account: NewTrackerAccount, key: String) async throws(APIError) {
        _ = try await repository.client.send(Routes.Trackers.add(account, idempotencyKey: key))
        await refresh()
    }

    func update(_ account: TrackerAccount, _ update: TrackerAccountUpdate) async throws(APIError) {
        let saved = try await repository.client.send(Routes.Trackers.update(account.id, update)).account
        if let index = accounts.firstIndex(where: { $0.id == saved.id }) { accounts[index] = saved }
        await loadIssues()
    }

    func remove(_ account: TrackerAccount) async throws(APIError) {
        _ = try await repository.client.send(Routes.Trackers.remove(account.id))
        await refresh()
    }

    /// What the account reaches, with what it follows.
    func scopes(of account: TrackerAccount) async throws(APIError) -> [TrackerScope] {
        try await repository.client.send(Routes.Trackers.scopes(account: account.id)).scopes
    }

    func follow(_ account: TrackerAccount, scopes: [String]) async throws(APIError) {
        let saved = try await repository.client.send(Routes.Trackers.follow(account: account.id, scopes: scopes)).account
        if let index = accounts.firstIndex(where: { $0.id == saved.id }) { accounts[index] = saved }
        await loadIssues()
    }

    func states(of issue: TrackerIssue) async throws(APIError) -> [TrackerState] {
        try await repository.client.send(Routes.Trackers.states(account: issue.account, ref: issue.ref)).states
    }

    /// What a session started from this issue begins with: its key, title and text (hub-api.md §37.2).
    func startSource(of issue: TrackerIssue) async throws(APIError) -> StartSource {
        try await repository.client.send(Routes.Trackers.start(account: issue.account, ref: issue.ref)).source
    }

    /// Moves an issue to a status; the issue as the tracker has it after replaces the row.
    @discardableResult
    func setStatus(of issue: TrackerIssue, to state: TrackerState) async throws(APIError) -> TrackerIssue? {
        let moved = try await repository.client.send(Routes.Trackers.setStatus(account: issue.account, ref: issue.ref, state: state.id)).issue
        if let moved, let index = issues.firstIndex(where: { $0.id == issue.id }) { issues[index] = moved }
        return moved
    }
}

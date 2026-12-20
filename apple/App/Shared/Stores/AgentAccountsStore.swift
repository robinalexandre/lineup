import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Each computer's accounts per agent as its runner listed them, and the requests the app makes
/// about them (hub-api.md §8.27, feature `computers_accounts`): look again, and make an account the
/// one the next runs use. The runner answers seconds later, so a request is followed on the hub
/// until it ends.
@MainActor
@Observable
final class AgentAccountsStore {
    @ObservationIgnored let repository: Repository

    private(set) var views: [String: AgentAccounts] = [:]
    private(set) var failures: [String: APIError] = [:]
    private(set) var loading: Set<String> = []

    @ObservationIgnored var pollInterval: Duration = .seconds(3)
    @ObservationIgnored var maxPolls = 100

    init(repository: Repository) {
        self.repository = repository
    }

    func view(for machine: String) -> AgentAccounts? { views[machine] }

    func failure(for machine: String) -> APIError? { failures[machine] }

    /// Previews and snapshots: a view shown as if the hub had sent it.
    func show(_ view: AgentAccounts) {
        views[view.machine] = view
    }

    func load(machine: String) async {
        loading.insert(machine)
        defer { loading.remove(machine) }
        do throws(APIError) {
            views[machine] = try await repository.client.send(Routes.AgentAccountsRoutes.view(machine: machine))
            failures[machine] = nil
        } catch {
            guard error != .cancelled else { return }
            failures[machine] = error
        }
    }

    /// Opening the page: what the hub has, and a fresh look by the runner when it can and none
    /// ran yet.
    func open(machine: String) async {
        await load(machine: machine)
        if let view = views[machine], view.canAsk, !view.hasWaitingRequest, view.reportedAt == nil {
            try? await refresh(machine: machine)
        } else {
            await follow(machine: machine)
        }
    }

    /// Looks at the accounts again, each agent's own sign-in status included.
    func refresh(machine: String) async throws(APIError) {
        _ = try await repository.client.send(Routes.AgentAccountsRoutes.refresh(machine: machine))
        await follow(machine: machine)
    }

    /// Makes an account the one the next runs of an agent use: a trusted device (`403` otherwise).
    /// ``key`` is the caller's, kept across a retry after a lost answer so the request is made once.
    func switchAccount(machine: String, agent: String, account: String, key: String) async throws(APIError) {
        _ = try await repository.client.send(
            Routes.AgentAccountsRoutes.switchAccount(machine: machine, agent: agent, account: account, idempotencyKey: key))
        await follow(machine: machine)
    }

    private func follow(machine: String) async {
        await load(machine: machine)
        var polls = 0
        while views[machine]?.hasWaitingRequest == true, polls < maxPolls {
            polls += 1
            do { try await Task.sleep(for: pollInterval) } catch { return }
            await load(machine: machine)
        }
    }
}

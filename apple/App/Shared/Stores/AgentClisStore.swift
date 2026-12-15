import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Each computer's agent programs as its runner describes them, and the requests the app makes
/// about them (hub-api.md §8.14, feature `computers_clis`): look again, run the checks, read the
/// log, update an agent. The runner answers seconds to minutes later, so a request is followed on
/// the hub until it ends.
@MainActor
@Observable
final class AgentClisStore {
    @ObservationIgnored let repository: Repository

    private(set) var views: [String: AgentClis] = [:]
    private(set) var failures: [String: APIError] = [:]
    private(set) var loading: Set<String> = []

    @ObservationIgnored var pollInterval: Duration = .seconds(3)
    @ObservationIgnored var maxPolls = 200

    init(repository: Repository) {
        self.repository = repository
    }

    func view(for machine: String) -> AgentClis? { views[machine] }

    func failure(for machine: String) -> APIError? { failures[machine] }

    /// Previews and snapshots: a view shown as if the hub had sent it.
    func show(_ view: AgentClis) {
        views[view.machine] = view
    }

    func load(machine: String) async {
        loading.insert(machine)
        defer { loading.remove(machine) }
        do throws(APIError) {
            views[machine] = try await repository.client.send(Routes.AgentCliRoutes.view(machine: machine))
            failures[machine] = nil
        } catch {
            guard error != .cancelled else { return }
            failures[machine] = error
        }
    }

    /// Opening the page: what the hub has, and one fresh read by the runner when it can.
    func open(machine: String) async {
        await load(machine: machine)
        if views[machine]?.canAsk == true, views[machine]?.hasWaitingRequest != true {
            try? await ask(machine: machine, "refresh")
        } else {
            await follow(machine: machine)
        }
    }

    /// `refresh`, `doctor` or `log`.
    func ask(machine: String, _ what: String) async throws(APIError) {
        _ = try await repository.client.send(Routes.AgentCliRoutes.ask(machine: machine, what))
        await follow(machine: machine)
    }

    /// Runs the agent's own update command: a trusted app, a computer that allows it.
    func update(machine: String, agent: String) async throws(APIError) {
        _ = try await repository.client.send(Routes.AgentCliRoutes.update(machine: machine, agent: agent))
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

import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Each computer's MCP servers and skills as its runner read them, and the requests the app makes
/// about them (hub-api.md §8.23, feature `computers_mcp`): read the agents' files again, turn a
/// server off for the runs the app starts, or back on. The runner answers seconds later, so a
/// request is followed on the hub until it ends.
@MainActor
@Observable
final class AgentMcpStore {
    @ObservationIgnored let repository: Repository

    private(set) var views: [String: AgentMcp] = [:]
    private(set) var failures: [String: APIError] = [:]
    private(set) var loading: Set<String> = []

    @ObservationIgnored var pollInterval: Duration = .seconds(3)
    @ObservationIgnored var maxPolls = 100

    init(repository: Repository) {
        self.repository = repository
    }

    func view(for machine: String) -> AgentMcp? { views[machine] }

    func failure(for machine: String) -> APIError? { failures[machine] }

    /// Previews and snapshots: a view shown as if the hub had sent it.
    func show(_ view: AgentMcp) {
        views[view.machine] = view
    }

    func load(machine: String) async {
        loading.insert(machine)
        defer { loading.remove(machine) }
        do throws(APIError) {
            views[machine] = try await repository.client.send(Routes.AgentMcpRoutes.view(machine: machine))
            failures[machine] = nil
        } catch {
            guard error != .cancelled else { return }
            failures[machine] = error
        }
    }

    /// Opening the page: what the hub has, and a fresh read by the runner when it can and none
    /// ran yet.
    func open(machine: String) async {
        await load(machine: machine)
        if let view = views[machine], view.canAsk, !view.hasWaitingRequest, view.reportedAt == nil {
            try? await refresh(machine: machine)
        } else {
            await follow(machine: machine)
        }
    }

    /// Reads the agents' files again.
    func refresh(machine: String) async throws(APIError) {
        _ = try await repository.client.send(Routes.AgentMcpRoutes.refresh(machine: machine))
        await follow(machine: machine)
    }

    /// Turns a server off for the runs the app starts, or back on: a trusted device, a computer
    /// that allows it (`409 mcp_set_off` otherwise).
    func setOff(machine: String, server: McpServer, off: Bool) async throws(APIError) {
        _ = try await repository.client.send(
            Routes.AgentMcpRoutes.setOff(machine: machine, agent: server.agent, name: server.name, off: off))
        await follow(machine: machine)
    }

    /// Checks one server for real (it is started on its computer for a few seconds): a trusted
    /// device, a computer that allows it (`409 health_off` otherwise).
    func check(machine: String, server: McpServer) async throws(APIError) {
        _ = try await repository.client.send(
            Routes.AgentMcpRoutes.check(machine: machine, server: McpCheckServer(agent: server.agent, name: server.name, folder: server.folder)))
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

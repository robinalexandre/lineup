import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// Each computer's worktrees as its runner lists them, and the requests the app makes about them
/// (hub-api.md §8.13, feature `sessions_worktrees`): list again, Remove now, Delete branch. The
/// runner answers a few seconds to a few minutes later, so a request is followed on the hub until
/// it ends.
@MainActor
@Observable
final class WorktreesStore {
    @ObservationIgnored let repository: Repository

    private(set) var lists: [String: ManagedWorktrees] = [:]
    private(set) var failures: [String: APIError] = [:]
    /// The computers being read and the worktrees or branches a request was just started for.
    private(set) var loading: Set<String> = []
    private(set) var acting: Set<String> = []

    /// How long the app waits between two reads while a request is waiting, and for how many.
    @ObservationIgnored var pollInterval: Duration = .seconds(3)
    @ObservationIgnored var maxPolls = 240

    init(repository: Repository) {
        self.repository = repository
    }

    func list(for machine: String) -> ManagedWorktrees? { lists[machine] }

    func failure(for machine: String) -> APIError? { failures[machine] }

    func isActing(_ target: String) -> Bool { acting.contains(target) }

    /// Previews and snapshots: a list shown as if the hub had sent it.
    func show(_ list: ManagedWorktrees) {
        lists[list.machine] = list
    }

    func load(machine: String) async {
        loading.insert(machine)
        defer { loading.remove(machine) }
        do throws(APIError) {
            lists[machine] = try await repository.client.send(Routes.Worktrees.list(machine: machine))
            failures[machine] = nil
        } catch {
            guard error != .cancelled else { return }
            failures[machine] = error
        }
    }

    /// Opening the list: what the hub has, and one fresh read by the runner when it can.
    func open(machine: String) async {
        await load(machine: machine)
        if lists[machine]?.canAsk == true, lists[machine]?.hasWaitingRequest != true { try? await refresh(machine: machine) }
        await follow(machine: machine)
    }

    /// Asks the runner to list again and follows the request.
    func refresh(machine: String) async throws(APIError) {
        _ = try await repository.client.send(Routes.Worktrees.refresh(machine: machine))
        await follow(machine: machine)
    }

    /// Remove now. Answers the request as it ended: `refused` with `needs_force` and what would
    /// be lost asks the user again; a forced removal needs a trusted app.
    func remove(machine: String, worktree id: String, force: Bool) async throws(APIError) -> WorktreeRequest? {
        acting.insert(id)
        defer { acting.remove(id) }
        _ = try await repository.client.send(Routes.Worktrees.remove(machine: machine, worktree: id, force: force))
        await follow(machine: machine)
        return lists[machine]?.request(for: id)
    }

    func deleteBranch(machine: String, branch id: String) async throws(APIError) -> WorktreeRequest? {
        acting.insert(id)
        defer { acting.remove(id) }
        _ = try await repository.client.send(Routes.Worktrees.deleteBranch(machine: machine, branch: id))
        await follow(machine: machine)
        return lists[machine]?.request(for: id)
    }

    /// Reads the list until no request waits for the computer any more (or the user left).
    private func follow(machine: String) async {
        await load(machine: machine)
        var polls = 0
        while lists[machine]?.hasWaitingRequest == true, polls < maxPolls {
            polls += 1
            do { try await Task.sleep(for: pollInterval) } catch { return }
            await load(machine: machine)
        }
    }

    /// `409 runner_offline` or `409 runner_too_old`.
    static func runnerCode(_ error: APIError) -> String? {
        if case .server(409, let code?, _) = error, code == "runner_offline" || code == "runner_too_old" { return code }
        return nil
    }
}

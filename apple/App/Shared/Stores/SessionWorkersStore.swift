import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// The workers of the coordinator sessions and the settings that allow them (hub-api.md §8.24,
/// feature `sessions_workers`). Read live: a dock or a settings change is never queued for later.
@MainActor
@Observable
final class SessionWorkersStore {
    @ObservationIgnored let repository: Repository

    private(set) var docks: [String: WorkersDock] = [:]
    private(set) var settings: WorkersSettings?
    private(set) var settingsError: APIError?
    /// The computers whose switch, and the limits whose value, wait for the hub.
    private(set) var switching: Set<String> = []

    /// Between two reads of a dock on screen while a worker is at work.
    @ObservationIgnored var pollInterval: Duration = .seconds(10)

    init(repository: Repository) {
        self.repository = repository
    }

    func dock(_ session: String) -> WorkersDock? { docks[session] }

    /// Reads the dock, then again while a worker is at work and the caller's task lives.
    func follow(_ session: String) async {
        await refresh(session)
        while !Task.isCancelled, (docks[session]?.running ?? 0) > 0 {
            do { try await Task.sleep(for: pollInterval) } catch { return }
            await refresh(session)
        }
    }

    /// A failure keeps what was read before: the strip is not where a lost connection is told.
    func refresh(_ session: String) async {
        do throws(APIError) {
            docks[session] = try await repository.client.send(Routes.SessionWorkers.dock(session: session))
        } catch {
            if error == .notFound { docks[session] = nil }
        }
    }

    /// Stops one worker, or every one at work under the session.
    func stop(_ session: String, worker: String?) async throws(APIError) {
        docks[session] = try await repository.client.send(Routes.SessionWorkers.stop(session: session, worker: worker))
    }

    func refreshSettings() async {
        do throws(APIError) {
            settings = try await repository.client.send(Routes.SessionWorkers.settings())
            settingsError = nil
        } catch {
            guard error != .cancelled else { return }
            settingsError = error
        }
    }

    /// Turning on and raising wait for the hub: they need a trusted device.
    func change(_ change: WorkersChange) async throws(APIError) {
        if case .machine(let name, _) = change { switching.insert(name) }
        defer { if case .machine(let name, _) = change { switching.remove(name) } }
        settings = try await repository.client.send(Routes.SessionWorkers.change(change))
    }
}

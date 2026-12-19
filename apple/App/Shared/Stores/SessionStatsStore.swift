import Foundation
import HubAPI
import HubCore
import HubStore
import Observation

/// The agents' stats card (hub-api.md §8.27, feature `sessions_stats`): the agent time, the
/// sessions started from the app and the pull requests per week, computer and repository, read
/// only once the user opens the card, for the weeks and the Pro / Perso scope asked.
@MainActor
@Observable
final class SessionStatsStore {
    /// The periods the card offers, in weeks.
    static let periods = [4, 8, 12, 26]

    @ObservationIgnored let repository: Repository

    private(set) var stats: SessionStats?
    private(set) var error: APIError?
    private(set) var loading = false
    private(set) var weeks = 8
    private(set) var scope: Scope = .all

    init(repository: Repository) {
        self.repository = repository
    }

    /// Reads the stats for a period and a scope, keeping what is shown while it loads.
    func load(weeks: Int? = nil, scope: Scope) async {
        if let weeks, Self.periods.contains(weeks) { self.weeks = weeks }
        self.scope = scope
        let asked = (self.weeks, scope)
        loading = true
        defer { loading = false }
        do throws(APIError) {
            let found = try await repository.client.send(Routes.SessionStatsRoutes.stats(weeks: asked.0, scope: asked.1))
            guard (self.weeks, self.scope) == asked else { return }
            stats = found
            error = nil
        } catch {
            guard error != .cancelled, (self.weeks, self.scope) == asked else { return }
            self.error = error
        }
    }

    /// Previews and snapshots: stats shown as if the hub had sent them.
    func show(_ stats: SessionStats) {
        self.stats = stats
        error = nil
    }
}

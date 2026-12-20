import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("The agents' stats")
struct SessionStatsTests {
    private static let json = #"""
        {"since": "2026-12-07T00:00:00Z",
         "weeks": [{"start": "2026-12-07", "agent_seconds": 7500, "sessions": 3, "prs": 1},
                   {"start": "2026-12-14", "agent_seconds": -5, "sessions": 1}, {"agent_seconds": 3}],
         "totals": {"agent_seconds": 7500.4, "sessions": 4, "prs": 1},
         "machines": [{"machine": "mac", "agent_seconds": 7500, "sessions": 4, "prs": 1}, {"agent_seconds": 1}],
         "repos": [{"repo": "lineup", "space": "perso", "agent_seconds": 6000, "sessions": 3, "prs": 1},
                   {"repo": null, "space": "pro", "agent_seconds": 1500, "sessions": 1, "prs": 0},
                   {"repo": "secret"}],
         "repos_left": 2, "idle_gap_seconds": 600, "space": "all"}
        """#

    private func decoded() throws -> SessionStats {
        try HubJSON.decode(SessionStats.self, from: Data(Self.json.utf8))
    }

    @Test("Totals, weeks, computers and repositories are read; an item without its key is dropped")
    func read() throws {
        let stats = try decoded()
        #expect(stats.weeks.map(\.start) == ["2026-12-07", "2026-12-14"])
        #expect(stats.weeks[0].figures == StatFigures(agentSeconds: 7500, sessions: 3, prs: 1))
        #expect(stats.totals.sessions == 4 && stats.totals.prs == 1 && !stats.isEmpty)
        #expect(stats.machines.map(\.machine) == ["mac"])
        #expect(stats.repos.map(\.repo) == ["lineup", nil, "secret"])
        #expect(stats.reposLeft == 2 && stats.idleGapSeconds == 600)
        #expect(stats.longestWeek == 7500)
    }

    @Test("A negative figure reads as none, and a repository without a space reads as confidential")
    func lenient() throws {
        let stats = try decoded()
        #expect(stats.weeks[1].figures.agentSeconds == 0)
        #expect(stats.repos[2].space == .pro && stats.repos[0].space == .perso)
    }

    @Test("A week is named by the Monday it starts on, at midnight UTC")
    func week() throws {
        let monday = try #require(try decoded().weeks.first?.date)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        #expect(calendar.component(.weekday, from: monday) == 2)
        #expect(StatWeek(start: "not a date").date == nil)
    }

    @Test("An empty answer, or an older hub's, says nothing to count")
    func empty() throws {
        let stats = try HubJSON.decode(SessionStats.self, from: Data("{}".utf8))
        #expect(stats.isEmpty && stats.weeks.isEmpty && stats.idleGapSeconds == 600 && stats.longestWeek == 0)
    }

    @Test("The route asks for the weeks and the space, within the hub's bounds")
    func route() {
        let route = Routes.SessionStatsRoutes.stats(weeks: 8, scope: .perso)
        #expect(route.path == "/sessions/stats")
        #expect(route.query == [QueryItem("weeks", "8"), QueryItem("space", "perso")])
        #expect(Routes.SessionStatsRoutes.stats(weeks: 99).query.first?.value == "26")
        #expect(Routes.SessionStatsRoutes.stats(weeks: 0).query.first?.value == "1")
    }

    @Test("Everything needs sessions_stats; an older hub lists none")
    func feature() {
        #expect(HubAbout(features: ["sessions", "sessions_stats"]).readsSessionStats)
        #expect(!HubAbout(features: ["sessions"]).readsSessionStats)
        #expect(HubFeature(rawValue: "sessions_stats") == .sessionsStats)
    }

    @Test("The demo hub counts per scope and leaves a confidential repository out of Perso")
    func demo() async throws {
        let client = MockHubClient()
        let all = try await client.send(Routes.SessionStatsRoutes.stats(scope: .all))
        let perso = try await client.send(Routes.SessionStatsRoutes.stats(scope: .perso))
        #expect(all.repos.count == 2 && perso.repos.map(\.repo) == ["lineup"])
        #expect(perso.totals.agentSeconds < all.totals.agentSeconds)
    }
}

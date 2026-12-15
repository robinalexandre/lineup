import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A session's PR news and its fix-by-itself switch (hub-api.md §8.13)")
struct CiWatchTests {
    @Test("The routes name the session, and the cap is kept to 1...5")
    func routes() throws {
        #expect(Routes.Sessions.ciWatch("s 1").routeDescription == "GET /sessions/s%201/ci-watch")
        let on = Routes.Sessions.setCiWatch("s1", enabled: true, maxAttempts: 99)
        #expect(on.routeDescription == "PUT /sessions/s1/ci-watch")
        #expect(on.idempotencyKey == nil)
        let body = try #require(on.body)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["enabled"] as? Bool == true && json["max_attempts"] as? Int == 5)
    }

    @Test("The answer reads, and a missing field takes its default")
    func answer() throws {
        let json = #"""
            {"watch": {"enabled": true, "max_attempts": 3, "attempts": 1, "since": "x", "stopped": null, "has_open_pr": true},
             "events": [{"id": 1, "at": "2026-12-15T10:00:00Z", "kind": "check_failed", "check": "build", "number": 4},
                        {"id": 2, "at": "2026-12-15T10:01:00Z", "kind": "auto_send", "check": "build", "attempt": 1, "max_attempts": 3},
                        {"id": 3, "at": "2026-12-15T10:02:00Z", "kind": "review", "verdict": "commented", "count": 2}]}
            """#
        let state = try HubJSON.decode(CiWatchState.self, from: Data(json.utf8))
        #expect(state.watch.enabled && state.watch.maxAttempts == 3 && state.watch.hasOpenPR)
        #expect(state.events.map(\.kind) == ["check_failed", "auto_send", "review"])
        #expect(state.events[1].maxAttempts == 3 && state.events[2].count == 2)
        let bare = try HubJSON.decode(CiWatch.self, from: Data("{}".utf8))
        #expect(!bare.enabled && bare.maxAttempts == CiWatch.defaultAttempts && bare.stopped == nil)
    }

    @Test("A hub that lists the feature is told apart from one that does not")
    func feature() throws {
        #expect(HubFeature(rawValue: "sessions_ci_watch") == .sessionsCiWatch)
    }
}

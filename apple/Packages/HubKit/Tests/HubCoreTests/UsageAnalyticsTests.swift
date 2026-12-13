import Foundation
import HubCore
import Testing

// The local usage summary and its settings (docs/hub-api.md §35).

@Test func theSummaryReadsEveryRankingSlowLoadAndNotification() throws {
    let body = """
        {"days": 30, "events": 412, "first_event_at": "2026-12-04T09:00:00Z",
         "screens": {"most": [{"name": "today", "count": 140}, {"name": "sessions.list", "count": 48}],
                     "least": [{"name": "watches.list", "count": 1}]},
         "actions": {"most": [{"name": "reminder.done", "count": 34}], "least": []},
         "slow": [{"name": "api.sessions", "count": 9, "median_ms": 1900, "p90_ms": 3100, "max_ms": 4200}],
         "notifications": [{"name": "pr.attention", "opened": 11, "followed": 9}]}
        """
    let summary = try HubJSON.decode(UsageSummary.self, from: Data(body.utf8))
    #expect(summary.days == 30 && summary.events == 412)
    #expect(summary.firstEventAt != nil)
    #expect(summary.screens.most.map(\.name) == ["today", "sessions.list"])
    #expect(summary.screens.most.first?.count == 140)
    #expect(summary.screens.least.map(\.name) == ["watches.list"])
    #expect(summary.actions.least.isEmpty)
    #expect(summary.slow.first == UsageSlow(name: "api.sessions", count: 9, medianMs: 1900, p90Ms: 3100, maxMs: 4200))
    let notification = try #require(summary.notifications.first)
    #expect(notification.followThrough == 9.0 / 11.0)
}

@Test func aSummaryWithMissingPartsIsStillASummary() throws {
    let summary = try HubJSON.decode(UsageSummary.self, from: Data(#"{"days": 7, "events": 0}"#.utf8))
    #expect(summary.events == 0 && summary.screens.most.isEmpty && summary.slow.isEmpty && summary.notifications.isEmpty)
    #expect(summary.firstEventAt == nil)

    let odd = #"{"days": 7, "events": 3, "screens": {"most": "nope"}, "slow": [{"name": 5}], "notifications": null}"#
    let skipped = try HubJSON.decode(UsageSummary.self, from: Data(odd.utf8))
    #expect(skipped.events == 3 && skipped.screens.most.isEmpty && skipped.slow.isEmpty)
}

@Test func theSettingsKeepTheHubsLimitsWithinWhatTheAppSends() throws {
    let body = #"{"retention_days": 30, "retention_options": [7, 30, 90], "max_batch": 5000, "slow_ms": 1500, "events": 12}"#
    let settings = try HubJSON.decode(UsageSettings.self, from: Data(body.utf8))
    #expect(settings.retentionDays == 30 && settings.retentionOptions == [7, 30, 90])
    #expect(settings.maxBatch == 100, "a batch is never larger than the hub's own limit")
    #expect(settings.events == 12 && settings.since == nil)

    let bare = try HubJSON.decode(UsageSettings.self, from: Data("{}".utf8))
    #expect(bare.retentionDays == 90 && bare.retentionOptions == UsageSettings.defaultOptions)
}

@Test func anEventCarriesOnlyTheFieldsOfItsKind() throws {
    let at = Date(timeIntervalSince1970: 1_765_000_000)
    let screen = UsageEvent(kind: .screenOpened, name: "today", at: at, id: "11111111-aaaa")
    let slow = UsageEvent(kind: .slowLoad, name: "api.dev", at: at, id: "22222222-bbbb", ms: 2300)
    let tap = UsageEvent(kind: .notificationOpened, name: "pr.attention", at: at, id: "33333333-cccc", target: "dev.pull_request")
    let data = try HubJSON.encode(UsageEventBatch(events: [screen, slow, tap]))
    let events = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])["events"] as? [[String: Any]]
    let keys = try #require(events).map { Set($0.keys) }
    #expect(keys[0] == ["kind", "name", "at", "id"])
    #expect(keys[1] == ["kind", "name", "at", "id", "ms"])
    #expect(keys[2] == ["kind", "name", "at", "id", "target"])
    #expect(events?[0]["kind"] as? String == "screen_opened")
    #expect((events?[0]["at"] as? String)?.hasSuffix("Z") == true)
}

@Test func theFeatureIsNamedAndFoundByItsSummaryRoute() {
    #expect(HubFeature(rawValue: "usage_analytics") == .usageAnalytics)
    #expect(HubFeature(rootPath: "/usage/summary") == .usageAnalytics)
}

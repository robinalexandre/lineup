import Foundation
import HubCore
import Testing

// The Claude plan's windows and a session's estimated cost (docs/hub-api.md §8.3, §8.6).

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func instant(_ hours: Double) -> String { Instant.format(now.addingTimeInterval(hours * 3_600)) }

@Test func planUsageReadsTheTightestWindowFirst() throws {
    let body = """
        {"warn_at": 80, "warning": true,
         "machines": [{"machine": "mac", "observed_at": "\(instant(-0.1))", "source": "statusline",
                       "windows": [{"kind": "five_hour", "used_percentage": 31, "resets_at": "\(instant(2))"},
                                   {"kind": "seven_day", "used_percentage": 84.5, "resets_at": "\(instant(50))"}]}],
         "overall": {"windows": [{"kind": "five_hour", "used_percentage": 31, "resets_at": "\(instant(2))", "machine": "mac"},
                                 {"kind": "seven_day", "used_percentage": 84.5, "resets_at": "\(instant(50))", "machine": "mac"}]}}
        """
    let usage = try HubJSON.decode(PlanUsage.self, from: Data(body.utf8))
    guard case .windows(let windows, let warning) = usage.state(now: now) else {
        Issue.record("expected windows")
        return
    }
    #expect(windows.map(\.kind) == ["seven_day", "five_hour"])
    #expect(warning)
    #expect(usage.machines.first?.source == "statusline")
}

@Test func planUsageIsOffWithoutAComputerAndUnavailableWithoutARunningWindow() throws {
    #expect(PlanUsage().state(now: now) == .off)
    let reset = PlanWindow(kind: "five_hour", usedPercentage: 99, resetsAt: now.addingTimeInterval(-60))
    let usage = PlanUsage(machines: [MachinePlanUsage(machine: "mac")], overall: .init(windows: [reset]))
    #expect(usage.state(now: now) == .unavailable)
}

@Test func aMalformedWindowOrComputerIsDroppedNotTheAnswer() throws {
    let body = """
        {"machines": [{"machine": "mac", "windows": [{"kind": "five_hour", "used_percentage": "a lot"},
                                                     {"kind": "seven_day", "used_percentage": 10, "resets_at": "\(instant(9))"}]},
                      {"windows": []}],
         "overall": null}
        """
    let usage = try HubJSON.decode(PlanUsage.self, from: Data(body.utf8))
    #expect(usage.warnAt == PlanUsage.defaultWarnAt)
    #expect(usage.machines.map(\.machine) == ["mac"])
    #expect(usage.machines[0].windows.map(\.kind) == ["seven_day"])
}

@Test func theCodexPlanIsReadBesideClaudesAndAbsentOnAnOlderHub() throws {
    let body = """
        {"warn_at": 80, "machines": [{"machine": "mac", "windows": []}], "overall": null,
         "codex": {"warn_at": 70, "warning": true,
                   "machines": [{"machine": "mac", "observed_at": "\(instant(-0.1))", "source": "codex",
                                 "windows": [{"kind": "five_hour", "used_percentage": 75, "resets_at": "\(instant(2))"}]}],
                   "overall": {"windows": [{"kind": "five_hour", "used_percentage": 75, "resets_at": "\(instant(2))", "machine": "mac"}]}}}
        """
    let usage = try HubJSON.decode(PlanUsage.self, from: Data(body.utf8))
    let codex = try #require(usage.codex)
    #expect(codex.warnAt == 70)
    #expect(codex.machines.first?.source == "codex")
    guard case .windows(let windows, let warning) = codex.state(now: now) else {
        Issue.record("expected windows")
        return
    }
    #expect(windows.map(\.kind) == ["five_hour"])
    #expect(warning)
    #expect(usage.state(now: now) == .unavailable)

    let older = try HubJSON.decode(PlanUsage.self, from: Data(#"{"machines": [], "overall": null}"#.utf8))
    #expect(older.codex == nil)
    let broken = try HubJSON.decode(PlanUsage.self, from: Data(#"{"machines": [], "codex": "soon"}"#.utf8))
    #expect(broken.codex == nil)
}

@Test func aSessionReadsItsUsageAndAnOlderHubsSessionHasNone() throws {
    let counted = """
        {"id": "s1", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 3, "prompts": 1,
         "prs": [], "open": false, "agents": 0,
         "usage": {"input_tokens": 12, "output_tokens": 3400, "cache_read_tokens": 90000, "cache_write_tokens": 5000,
                   "cost_usd": 0.42, "estimated": true, "unpriced": false, "partial": true, "models": ["claude-opus-5-5"],
                   "lines_added": 30, "lines_removed": 4}}
        """
    let session = try HubJSON.decode(SessionSummary.self, from: Data(counted.utf8))
    let usage = try #require(session.usage)
    #expect(usage.costUSD == 0.42)
    #expect(usage.partial)
    #expect(usage.linesAdded == 30)
    #expect(usage.isShown)

    let older = counted.replacingOccurrences(of: #""usage": {"#, with: #""ignored": {"#)
    #expect(try HubJSON.decode(SessionSummary.self, from: Data(older.utf8)).usage == nil)

    let odd = """
        {"id": "s1", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 3, "prompts": 1,
         "prs": [], "open": false, "agents": 0, "usage": {"cost_usd": "free", "lines_added": -4}}
        """
    let read = try #require(try HubJSON.decode(SessionSummary.self, from: Data(odd.utf8)).usage)
    #expect(read.costUSD == nil)
    #expect(read.linesAdded == 0)
    #expect(!read.isShown)
    #expect(read.quota.isEmpty)
}

private func usage(quota: String) throws -> SessionUsage {
    let body = #"{"cost_usd": 2.31, "lines_added": 1, "quota": \#(quota)}"#
    return try HubJSON.decode(SessionUsage.self, from: Data(body.utf8))
}

@Test func aSessionReadsItsShareOfEachWindow() throws {
    let read = try usage(quota: #"{"seven_day": {"share": 4.2, "partial": false}, "five_hour": {"share": 12.4, "partial": true}}"#)
    #expect(read.quota["seven_day"] == QuotaShare(share: 4.2))
    #expect(read.quotaPartial)
    #expect(read.quotaAll.map(\.kind) == ["seven_day", "five_hour"])
    // The weekly share leads; the 5-hour one joins while that window is the tightest.
    #expect(read.quotaShown(tightest: nil).map(\.kind) == ["seven_day"])
    #expect(read.quotaShown(tightest: "seven_day").map(\.kind) == ["seven_day"])
    #expect(read.quotaShown(tightest: "five_hour").map(\.kind) == ["seven_day", "five_hour"])
    let alone = try usage(quota: #"{"five_hour": {"share": 0.4}}"#)
    #expect(alone.quotaShown(tightest: nil).map(\.kind) == ["five_hour"])
}

@Test func noReadingIsNoShareNeverZero() throws {
    #expect(try usage(quota: "null").quota.isEmpty)
    #expect(try usage(quota: "{}").quotaShown(tightest: "five_hour").isEmpty)
    #expect(try usage(quota: #"{"seven_day": {"share": "a lot"}}"#).quota.isEmpty)
    #expect(try usage(quota: #"{"seven_day": {"share": -1}}"#).quota.isEmpty)
    #expect(try HubJSON.decode(SessionUsage.self, from: Data(#"{"cost_usd": 1}"#.utf8)).quota.isEmpty)
}

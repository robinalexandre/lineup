import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Racing agents on one task")
struct RaceTests {
    @Test("A race decodes with its runs' diffs, tests and outcomes; odd or unknown fields are skipped")
    func race() throws {
        let json = #"""
            {"race": {"id": "race_0123456789abcdef", "machine": "mac", "repo": "widgets", "title": "Add a CSV export",
              "permission_mode": "acceptEdits", "created_at": "2026-12-13T10:00:00Z", "kept": null, "kept_at": null,
              "later": {"x": 1},
              "runs": [
                {"index": 2, "agent": "claude", "model": null, "branch": "race/1a2b3c-2",
                 "session_id": "3f2a9c1e-0000-4000-8000-000000000002", "session": null, "command": null,
                 "state": "queued", "outcome": null, "diff": null, "tests": null},
                {"index": 1, "agent": "claude", "model": "sonnet", "branch": "race/1a2b3c-1",
                 "session_id": "3f2a9c1e-0000-4000-8000-000000000001",
                 "state": "done", "outcome": "kept", "future": true,
                 "diff": {"base": "3f9c3f9c", "reported_at": "2026-12-13T10:05:00Z", "additions": 2, "deletions": 0,
                          "changed_files": 2, "truncated": false,
                          "files": [{"path": "src/export.py", "status": "added", "additions": 2, "deletions": 0,
                                     "no_patch": false, "truncated": false,
                                     "hunks": [{"index": 0, "old_start": 0, "old_lines": 0, "new_start": 1, "new_lines": 2,
                                                "section": null, "lines": ["+a = 1", "+print(a)"]}]},
                                    {"path": "logo.png", "status": "shiny", "no_patch": true}]},
                 "tests": {"label": "npm test", "ok": false, "at": "2026-12-13T10:04:00Z"}},
                {"agent": "claude"}]}}
            """#
        let race = try HubJSON.decode(RaceAnswer.self, from: Data(json.utf8)).race
        #expect(race.id == "race_0123456789abcdef" && race.kept == nil)
        #expect(race.runs.map(\.index) == [1, 2], "by index; a run without a session id is left out")
        let first = race.runs[0]
        #expect(first.label == "Claude Code · sonnet" && first.outcome == .kept && first.workStatus == .done)
        let diff = try #require(first.diff)
        #expect(diff.additions == 2 && diff.changedFiles == 2)
        let files = try #require(diff.files)
        #expect(files.map(\.path) == ["src/export.py", "logo.png"])
        #expect(files[0].hunks.first?.numberedLines.map(\.new) == [1, 2])
        #expect(files[1].status == .unknown && files[1].noPatch)
        #expect(first.tests == RaceTestResult(label: "npm test", ok: false, at: first.tests?.at))
        let second = race.runs[1]
        #expect(second.diff == nil && second.tests == nil && second.label == "Claude Code")
        #expect(second.workStatus == .idle && second.isActive && race.isActive)
    }

    @Test("The list's diffs carry counts without files")
    func listed() throws {
        let page = try HubJSON.decode(RacesPage.self, from: Data(#"""
            {"races": [{"id": "race_1", "machine": "mac", "runs": [
               {"index": 1, "session_id": "s1", "state": "running",
                "diff": {"additions": 3, "deletions": 1, "changed_files": 1, "files": null}}]},
              {"machine": "no id"}]}
            """#.utf8))
        #expect(page.races.map(\.id) == ["race_1"])
        let diff = try #require(page.races[0].runs[0].diff)
        #expect(diff.files == nil && diff.additions == 3)
        #expect(page.races[0].runs[0].workStatus == .working)
    }

    @Test("An agent lists the models its runner offers; an older one offers its default only")
    func models() throws {
        let overview = try HubJSON.decode(RemoteOverview.self, from: Data(#"""
            {"machines": [{"machine": "mac", "ready": true, "agents": [
                {"id": "claude", "supports": {}, "models": ["opus", "sonnet", 3, ""]},
                {"id": "codex", "supports": {}}]}]}
            """#.utf8))
        let mac = try #require(overview.machine("mac"))
        #expect(mac.models(for: "claude") == ["opus", "sonnet"])
        #expect(mac.models(for: "codex") == [] && mac.models(for: "gemini") == [])
        let command = try HubJSON.decode(RemoteCommand.self, from: Data(#"{"id": "rc_1", "model": "opus"}"#.utf8))
        #expect(command.model == "opus")
        let older = try HubJSON.decode(RemoteCommand.self, from: Data(#"{"id": "rc_2"}"#.utf8))
        #expect(older.model == nil)
    }

    @Test("A race's start names each run's agent, and its model only when one was picked")
    func startBody() {
        let start = RaceStart(
            machine: "mac", text: "Go", permissionMode: "acceptEdits",
            runs: [RaceStart.Run(model: "sonnet"), RaceStart.Run(model: "")])
        let body = bodyObject(Routes.SessionsRemote.startRace(start).body)
        let runs = body["runs"] as? [[String: Any]] ?? []
        #expect(runs.count == 2 && runs[0]["model"] as? String == "sonnet" && runs[1]["model"] == nil)
        #expect(runs.allSatisfy { $0["agent"] as? String == "claude" })
        #expect(body["permission_mode"] as? String == "acceptEdits")
        let keep = bodyObject(Routes.SessionsRemote.keepRaceRun("race_1", sessionID: "s1").body)
        #expect(keep["session_id"] as? String == "s1")
    }

    @Test("The feature is read from /about")
    func feature() {
        #expect(HubFeature(rawValue: "sessions_race") == .sessionsRace)
        #expect(HubAbout(features: ["sessions", "sessions_race"]).racesAgents)
        #expect(!HubAbout(features: ["sessions"]).racesAgents)
    }

    @Test("The demo's mock races, then keeps one run and stops the others")
    func mockRace() async throws {
        let mock = fixedMock()
        let overview = try await mock.send(Routes.SessionsRemote.overview())
        #expect(overview.machine("mac")?.models(for: "claude") == ["opus", "sonnet", "haiku"])
        let start = RaceStart(machine: "mac", text: "Add a CSV export", runs: [RaceStart.Run(model: "sonnet"), RaceStart.Run()])
        let race = try await mock.send(Routes.SessionsRemote.startRace(start).idempotencyKey("k1")).race
        #expect(race.runs.count == 2 && race.runs[0].model == "sonnet")
        let listed = try await mock.send(Routes.SessionsRemote.races())
        #expect(listed.races.map(\.id) == [race.id])
        let kept = try await mock.send(Routes.SessionsRemote.keepRaceRun(race.id, sessionID: race.runs[0].sessionID)).race
        #expect(kept.kept == race.runs[0].sessionID)
        #expect(kept.runs.map(\.outcome) == [.kept, .discarded])
        #expect(kept.runs[1].state == .canceled || kept.runs[1].command?.stopRequested == true)
    }
}

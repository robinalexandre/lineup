import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A coordinator session and its workers")
struct SessionWorkersTests {
    private let coordinator = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"

    private func json(_ data: Data?) -> NSDictionary {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? NSDictionary else { return [:] }
        return object
    }

    private func session(_ id: String, machine: String = "mac", branch: String = "main", of parent: String? = nil) -> SessionSummary {
        SessionSummary(
            id: id, machine: machine, repo: "widgets", branch: branch, workerOf: parent.map { SessionWorkerLink(id: $0) })
    }

    // MARK: Routes

    @Test("The routes name the session, one segment, and send what the hub reads")
    func routes() {
        #expect(Routes.SessionWorkers.dock(session: "s/1").routeDescription == "GET /sessions/s%2F1/workers")
        let one = Routes.SessionWorkers.stop(session: "s", worker: "w")
        #expect(one.routeDescription == "POST /sessions/s/workers/stop" && json(one.body) == ["worker": "w"])
        #expect(json(Routes.SessionWorkers.stop(session: "s", worker: nil).body) == [:])
        let on = Routes.SessionWorkers.change(.machine("mac", enabled: true))
        #expect(on.routeDescription == "PUT /sessions/workers/settings" && json(on.body) == ["machine": "mac", "enabled": true])
        #expect(json(Routes.SessionWorkers.change(.limit(.depth, 1)).body) == ["max_depth": 1])
    }

    // MARK: Decoding

    @Test("A dock is read leniently: an unknown state is not at work, a bad worker is skipped")
    func decodingDock() throws {
        let body = #"""
            {"coordinator": {"id": "c", "title": null}, "running": 1, "total": 4, "limits": {}, "later": 1,
             "workers": [
               {"id": "a", "title": "Tests", "agent": "codex", "branch": "worker/a", "there": true, "state": "running", "run": "queued"},
               {"id": "b", "state": "asking", "outcome": "ask", "report": " Which one? ", "there": false},
               {"title": "no id"},
               {"id": "c", "state": "paused", "ended": "later", "report": "  "}]}
            """#
        let dock = try HubJSON.decode(WorkersDock.self, from: Data(body.utf8))
        #expect(dock.coordinator?.id == "c" && dock.running == 1 && dock.total == 4 && !dock.isEmpty)
        #expect(dock.workers.map(\.id) == ["a", "b", "c"])
        #expect(dock.workers[0].isQueued && dock.workers[0].state.workStatus == .working)
        #expect(dock.workers[1].isQuestion && dock.workers[1].report == "Which one?" && !dock.workers[1].there)
        #expect(dock.workers[2].state == .unknown && !dock.workers[2].state.isAtWork && dock.workers[2].report == nil)
        #expect(dock.workers[2].ended == .unknown)
        #expect(try HubJSON.decode(WorkersDock.self, from: Data("{}".utf8)).isEmpty)
        #expect(WorkerState.silent.workStatus == .failed && WorkerState.stopped.workStatus == .idle)
    }

    @Test("A session carries its coordinator and its count; an older hub and a malformed field never fail it")
    func decodingSession() throws {
        func read(_ extra: String) throws -> SessionSummary {
            let body = """
                {"id": "s", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 1, "prompts": 1, "prs": [],
                 "open": false, "agents": 0\(extra)}
                """
            return try HubJSON.decode(SessionSummary.self, from: Data(body.utf8))
        }
        let worker = try read(#", "worker_of": {"id": "c", "title": "Split it", "state": "done"}, "workers": {"running": 1, "total": 2}"#)
        #expect(worker.workerOf == SessionWorkerLink(id: "c", title: "Split it", state: .done))
        #expect(worker.workers == SessionWorkerCount(running: 1, total: 2))
        let older = try read("")
        #expect(older.workerOf == nil && older.workers == nil)
        #expect(try read(#", "worker_of": null, "workers": null"#).workerOf == nil)
        let odd = try read(#", "worker_of": {"id": 3}, "workers": {"running": "x"}"#)
        #expect(odd.workerOf?.id == "" && odd.workers?.total == 0)
        let again = try JSONDecoder().decode(SessionSummary.self, from: JSONEncoder().encode(worker))
        #expect(again.workerOf == worker.workerOf && again.workers == worker.workers, "kept in the offline cache")
    }

    @Test("The settings keep each limit in the hub's range")
    func decodingSettings() throws {
        let body = #"""
            {"computers": ["mac"], "max_parallel": 40, "max_total": 5, "ranges": {"max_parallel": {"min": 1, "max": 8}, "max_total": {"min": 9, "max": 2}},
             "machines": [{"machine": "mac", "enabled": true, "runner": "ready", "allowed": false}, {"enabled": true},
                          {"machine": "pc", "enabled": false, "runner": "later", "allowed": null}]}
            """#
        let settings = try HubJSON.decode(WorkersSettings.self, from: Data(body.utf8))
        #expect(settings.machines.map(\.machine) == ["mac", "pc"])
        #expect(settings.machines[0].allowed == false && settings.machines[1].allowed == nil && settings.machines[1].runner == .unknown)
        #expect(settings.value(.parallel) == 8 && settings.value(.depth) == 2 && settings.value(.total) == 5)
        #expect(settings.range(.total) == 1...100)
    }

    // MARK: Gating

    @Test("The dock and the settings need sessions_workers")
    func gating() {
        #expect(HubAbout(features: ["sessions", "sessions_workers"]).runsSessionWorkers)
        #expect(!HubAbout(features: ["sessions"]).runsSessionWorkers && !HubAbout().runsSessionWorkers)
    }

    // MARK: The list

    @Test("Workers go under their coordinator, a worker's own right after it, whatever their branch")
    func nesting() {
        let sessions = [
            session("c"), session("w1", branch: "worker/1", of: "c"), session("other"), session("w2", branch: "worker/2", of: "c"),
            session("w11", branch: "worker/11", of: "w1"),
        ]
        let nesting = SessionNesting(sessions)
        #expect(nesting.roots.map(\.id) == ["c", "other"])
        #expect(nesting.under["c"]?.map(\.id) == ["w1", "w11", "w2"] && nesting.under["c"]?.map(\.level) == [1, 2, 1])

        let tree = SessionTree(sessions) { $0.id == "w11" ? .needsYou : .idle }
        let branches = tree.computers[0].repos[0].branches
        #expect(branches.map(\.branch) == ["main"] && branches[0].status == .needsYou)
        #expect(tree.computers[0].sessions.count == 5)
        #expect(tree.visibleSessions(SessionFolds()).map(\.id) == ["c", "w1", "w11", "w2", "other"])
        var folds = SessionFolds()
        folds.toggle(.workers("c"))
        #expect(tree.visibleSessions(folds).map(\.id) == ["c", "other"])
        #expect(SessionFolds(rawValue: folds.rawValue) == folds)
    }

    @Test("A worker keeps its place without its coordinator, and no link loses a session")
    func nestingAlone() {
        let alone = SessionNesting([session("w", of: "gone"), session("self", of: "self"), session("c", machine: "pc"), session("far", of: "c")])
        #expect(alone.roots.map(\.id) == ["w", "self", "c", "far"] && alone.under.isEmpty)
        let circle = SessionNesting([session("a", of: "b"), session("b", of: "a")])
        #expect(Set(circle.roots.map(\.id)) == ["a", "b"])
    }

    // MARK: The mock hub

    @Test("The demo's coordinator has two workers, and stopping one leaves the other's report")
    func mockDock() async throws {
        let mock = MockHubClient()
        let dock = try await mock.send(Routes.SessionWorkers.dock(session: coordinator))
        #expect(dock.workers.map(\.state) == [.running, .done] && dock.running == 1 && dock.coordinator == nil)
        let first = try #require(dock.workers.first)
        let its = try await mock.send(Routes.SessionWorkers.dock(session: first.id))
        #expect(its.coordinator?.id == coordinator && its.workers.isEmpty)
        let listed = try await mock.send(Routes.Sessions.get(first.id)).session
        #expect(listed.workerOf?.id == coordinator)

        let after = try await mock.send(Routes.SessionWorkers.stop(session: coordinator, worker: first.id))
        #expect(after.workers.map(\.state) == [.stopped, .done] && after.workers[0].ended == .stoppedByUser && after.workers[1].report != nil)
        #expect(try await mock.send(Routes.Sessions.get(coordinator)).session.workers == SessionWorkerCount(running: 0, total: 2))
        await #expect(throws: APIError.notFound) {
            try await mock.send(Routes.SessionWorkers.stop(session: coordinator, worker: "someone-else"))
        }
        await #expect(throws: APIError.notFound) { try await mock.send(Routes.SessionWorkers.dock(session: "nope")) }
    }

    @Test("The settings change a computer or a limit, inside its range")
    func mockSettings() async throws {
        let mock = MockHubClient()
        let before = try await mock.send(Routes.SessionWorkers.settings())
        #expect(before.machines.first { $0.machine == "mac" }?.enabled == true)
        let off = try await mock.send(Routes.SessionWorkers.change(.machine("mac", enabled: false)))
        #expect(off.machines.first { $0.machine == "mac" }?.enabled == false)
        let lower = try await mock.send(Routes.SessionWorkers.change(.limit(.parallel, 2)))
        #expect(lower.value(.parallel) == 2 && lower.value(.total) == 12)
        await #expect(throws: APIError.self) { try await mock.send(Routes.SessionWorkers.change(.limit(.depth, 9))) }
    }
}

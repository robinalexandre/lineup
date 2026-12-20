import Foundation
import HubCore

// A coordinator session and its workers (`docs/hub-api.md` §8.24): one demo session started two
// others of the list; one works, one sent its report.

/// What the mock hub keeps of the workers: each coordinator's, and the settings.
struct MockSessionWorkers: Sendable {
    var docks: [String: [SessionWorker]] = [:]
    var enabled: Set<String> = ["mac"]
    var limits: [WorkerLimit: Int] = [:]

    /// The session that started a worker.
    func coordinator(of id: String) -> String? {
        docks.first { $0.value.contains { $0.id == id } }?.key
    }

    /// The list's two fields of §8.24, as the docks stand.
    func linked(_ session: SessionSummary, titles: [String: String]) -> SessionSummary {
        var linked = session
        let mine = docks[session.id] ?? []
        linked.workers = mine.isEmpty ? nil : SessionWorkerCount(running: mine.count { $0.state.isAtWork }, total: mine.count)
        if let parent = coordinator(of: session.id), let worker = docks[parent]?.first(where: { $0.id == session.id }) {
            linked.workerOf = SessionWorkerLink(id: parent, title: titles[parent], state: worker.state)
        }
        return linked
    }
}

extension MockDatabase {
    static let demoCoordinator = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"

    /// Two sessions of the coordinator's computer become its workers.
    mutating func seedWorkers() {
        guard let coordinator = sessions.first(where: { $0.id == Self.demoCoordinator }) else { return }
        let others = sessions.filter {
            $0.id != coordinator.id && $0.machine == coordinator.machine && $0.kind == .interactive && $0.live == nil && !$0.isPinned
        }.prefix(2)
        guard others.count == 2, let first = others.first, let second = others.last else { return }
        sessionWorkers.docks[coordinator.id] = [
            SessionWorker(id: first.id, title: first.title, agent: "claude", branch: first.branch, state: .running),
            SessionWorker(
                id: second.id, title: second.title, agent: "codex", branch: second.branch, state: .done,
                report: "Parser done on its branch, 14 tests pass. Left: the empty file case, which needs a decision."),
        ]
        linkWorkers()
    }

    mutating func linkWorkers() {
        let titles = Dictionary(sessions.compactMap { session in session.title.map { (session.id, $0) } }, uniquingKeysWith: { first, _ in first })
        sessions = sessions.map { sessionWorkers.linked($0, titles: titles) }
    }
}

extension MockServer {
    func sessionWorkersRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        if parts == ["workers", "settings"] {
            if request.method == "PUT" {
                let body = try request.decode(SettingsIn.self)
                if let machine = body.machine {
                    guard let enabled = body.enabled else { throw .invalid(field: "enabled", detail: "enabled is true or false.") }
                    if enabled { db.sessionWorkers.enabled.insert(machine) } else { db.sessionWorkers.enabled.remove(machine) }
                }
                for (limit, value) in body.limits {
                    guard WorkersSettings().range(limit).contains(value) else {
                        throw .invalid(field: limit.rawValue, detail: "Out of range.")
                    }
                    db.sessionWorkers.limits[limit] = value
                }
            }
            return .json(workersSettings())
        }
        guard let session = db.sessions.first(where: { $0.id == parts[0] }) else { throw .notFound }
        if parts.dropFirst() == ["workers", "stop"], request.method == "POST" {
            let only = try request.decode(StopIn.self).worker
            if let only, db.sessionWorkers.docks[session.id]?.contains(where: { $0.id == only }) != true { throw .notFound }
            for index in (db.sessionWorkers.docks[session.id] ?? []).indices {
                guard let worker = db.sessionWorkers.docks[session.id]?[index], worker.state.isAtWork, only == nil || worker.id == only
                else { continue }
                db.sessionWorkers.docks[session.id]?[index].state = .stopped
                db.sessionWorkers.docks[session.id]?[index].ended = .stoppedByUser
            }
            db.linkWorkers()
        } else if parts.count != 2 || request.method != "GET" {
            throw .notFound
        }
        let parent = db.sessionWorkers.coordinator(of: session.id)
        return .json(
            WorkersDock(
                coordinator: parent.map { id in .init(id: id, title: db.sessions.first { $0.id == id }?.title) },
                workers: db.sessionWorkers.docks[session.id] ?? []))
    }

    private func workersSettings() -> SettingsOut {
        let settings = WorkersSettings(limits: db.sessionWorkers.limits)
        return SettingsOut(
            computers: db.sessionWorkers.enabled.sorted(),
            machines: db.sessionsRemote.machines.sorted { $0.name < $1.name }.map { machine in
                .init(
                    machine: machine.name, enabled: db.sessionWorkers.enabled.contains(machine.name),
                    runner: !machine.runner ? "none" : machine.shell == nil ? "needs_update" : machine.computer == .on ? "ready" : "offline",
                    allowed: machine.runner && machine.shell != nil ? true : nil)
            },
            parallel: settings.value(.parallel), depth: settings.value(.depth), total: settings.value(.total))
    }

    private struct StopIn: Decodable { var worker: String? }

    private struct SettingsIn: Decodable {
        var machine: String?
        var enabled: Bool?
        var limits: [WorkerLimit: Int]

        enum CodingKeys: String, CodingKey, CaseIterable {
            case machine, enabled
            case parallel = "max_parallel"
            case depth = "max_depth"
            case total = "max_total"
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            machine = try c.decodeIfPresent(String.self, forKey: .machine)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
            limits = [:]
            limits[.parallel] = try c.decodeIfPresent(Int.self, forKey: .parallel)
            limits[.depth] = try c.decodeIfPresent(Int.self, forKey: .depth)
            limits[.total] = try c.decodeIfPresent(Int.self, forKey: .total)
        }
    }

    private struct SettingsOut: Encodable {
        struct Machine: Encodable {
            var machine: String
            var enabled: Bool
            var runner: String
            var allowed: Bool?
        }
        var computers: [String]
        var machines: [Machine]
        var parallel: Int
        var depth: Int
        var total: Int

        enum CodingKeys: String, CodingKey {
            case computers, machines
            case parallel = "max_parallel"
            case depth = "max_depth"
            case total = "max_total"
        }
    }
}

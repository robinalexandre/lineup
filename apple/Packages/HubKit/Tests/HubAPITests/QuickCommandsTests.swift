import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Quick commands, the resume line and client versions")
struct QuickCommandsTests {
    private static let open = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"

    // MARK: Reading what the hub says

    @Test("The list reads repos, commands with their ids, and the limits; an odd item is left out")
    func list() throws {
        let json = #"""
            {"repos": [
              {"repo": "widgets", "commands": [
                {"id": "qc_1a2b3c4d", "label": "Tests", "command": "npm test"},
                {"id": "qc_5e6f7a8b", "command": "git status"},
                {"id": "qc_bad", "label": "No command"}]},
              {"repo": 3, "commands": []}],
             "limits": {"per_repo": 12, "repos": 100, "command": 4000, "label": 40}}
            """#
        let page = try HubJSON.decode(QuickCommandsPage.self, from: Data(json.utf8))
        #expect(page.repos.map(\.repo) == ["widgets"])
        let commands = page.commands(for: "widgets")
        #expect(commands.map(\.serverID) == ["qc_1a2b3c4d", "qc_5e6f7a8b"])
        #expect(commands.map(\.label) == ["Tests", nil])
        #expect(commands.map(\.title) == ["Tests", "git status"])
        #expect(page.limits == QuickCommandLimits(perRepo: 12, repos: 100, command: 4000, label: 40))
        #expect(page.commands(for: "other").isEmpty)
    }

    @Test("Missing or odd limits fall back on the hub's defaults")
    func limits() throws {
        let page = try HubJSON.decode(QuickCommandsPage.self, from: Data(#"{"repos": [], "limits": {"per_repo": "x", "label": 20}}"#.utf8))
        #expect(page.limits == QuickCommandLimits(perRepo: 12, repos: 100, command: 4000, label: 20))
        #expect(try HubJSON.decode(QuickCommandsPage.self, from: Data("{}".utf8)).limits == QuickCommandLimits())
    }

    @Test("The body sends the repo and the commands, an id only for a saved one, a label only when there is one")
    func body() throws {
        let saved = QuickCommand(serverID: "qc_1", label: " Tests ", command: "npm test")
        let fresh = QuickCommand(label: "  ", command: "ls")
        let endpoint = Routes.SessionsRemote.saveQuickCommands(QuickCommandsSave(repo: "widgets", commands: [saved, fresh]))
        #expect(endpoint.routeDescription == "PUT /sessions/remote/quick-commands")
        let object = bodyObject(endpoint.body)
        #expect(object["repo"] as? String == "widgets")
        let commands = try #require(object["commands"] as? [[String: Any]])
        #expect(commands[0]["id"] as? String == "qc_1" && commands[0]["label"] as? String == "Tests")
        #expect(commands[1].keys.sorted() == ["command"])
        #expect(Routes.SessionsRemote.quickCommands().routeDescription == "GET /sessions/remote/quick-commands")
    }

    @Test("A command is valid with something besides blanks, within the limits")
    func validity() {
        let limits = QuickCommandLimits()
        #expect(QuickCommand(command: "ls").isValid(limits: limits))
        #expect(!QuickCommand(command: " \n").isValid(limits: limits))
        #expect(!QuickCommand(command: String(repeating: "a", count: 4001)).isValid(limits: limits))
        #expect(QuickCommand(label: String(repeating: "a", count: 40), command: "ls").isValid(limits: limits))
        #expect(!QuickCommand(label: String(repeating: "a", count: 41), command: "ls").isValid(limits: limits))
    }

    @Test("A session reads its folder; an older hub sends none")
    func sessionFolder() throws {
        let with = try HubJSON.decode(
            SessionSummary.self,
            from: Data(#"{"id": "s", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 0, "prompts": 0, "prs": [], "open": false, "agents": 0, "cwd": "/Users/me/dev/widgets"}"#.utf8))
        #expect(with.cwd == "/Users/me/dev/widgets")
        #expect(with.resumeCommand == "cd '/Users/me/dev/widgets' && claude --resume s")
        let without = try HubJSON.decode(
            SessionSummary.self, from: Data(#"{"id": "s", "space": "pro", "kind": "interactive", "machine": "mac", "messages": 0, "prompts": 0, "prs": [], "open": false, "agents": 0}"#.utf8))
        #expect(without.cwd == nil && without.resumeCommand == "claude --resume s")
    }

    @Test("A computer reads its versions and what needs an update; an older hub sends neither")
    func computerVersions() throws {
        let json = #"""
            {"computers": [
              {"machine": "mac", "uploader_version": "1.6", "runner_version": "1.3", "needs_update": []},
              {"machine": "tower", "uploader_version": "1.4", "runner_version": null, "needs_update": ["uploader", "runner"]},
              {"machine": "old"},
              {"machine": "odd", "uploader_version": 2, "needs_update": "uploader"}],
             "expected_versions": {"uploader": "1.6", "runner": "1.3"}}
            """#
        let status = try HubJSON.decode(ComputersStatus.self, from: Data(json.utf8))
        #expect(status.expectedVersions == .init(uploader: "1.6", runner: "1.3"))
        let computers = status.computers
        #expect(computers.map(\.uploaderVersion) == ["1.6", "1.4", nil, nil])
        #expect(computers.map(\.runnerVersion) == ["1.3", nil, nil, nil])
        #expect(computers.map(\.needsUpdate) == [[], ["uploader", "runner"], [], []])
        #expect(computers.map(\.needsClientUpdate) == [false, true, false, false])
        #expect(try HubJSON.decode(ComputersStatus.self, from: Data("{}".utf8)).expectedVersions == nil)
    }

    @Test("A machine says its runner needs an update; an older hub says nothing, which reads as no")
    func machineRunnerUpdate() throws {
        let json = #"""
            {"machines": [
              {"machine": "a", "runner_needs_update": true},
              {"machine": "b", "runner_needs_update": false},
              {"machine": "c"},
              {"machine": "d", "runner_needs_update": "yes"}]}
            """#
        let machines = try HubJSON.decode(RemoteOverview.self, from: Data(json.utf8)).machines
        #expect(machines.map(\.runnerNeedsUpdate) == [true, false, false, false])
    }

    @Test("The feature is named sessions_quick_commands and counts only with the shell mode")
    func feature() {
        #expect(HubFeature(rawValue: "sessions_quick_commands") == .sessionsQuickCommands)
        let all = ["sessions", "sessions_remote", "sessions_shell", "sessions_quick_commands"]
        #expect(HubAbout(features: all).keepsQuickCommands)
        #expect(!HubAbout(features: ["sessions", "sessions_remote", "sessions_quick_commands"]).keepsQuickCommands)
        #expect(!HubAbout(features: ["sessions", "sessions_remote", "sessions_shell"]).keepsQuickCommands)
        #expect(!HubAbout().keepsQuickCommands)
    }

    // MARK: The resume line

    @Test("The resume line without a folder is the bare command")
    func resumeWithoutFolder() {
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: nil) == "claude --resume abc")
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: "") == "claude --resume abc")
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: "   ") == "claude --resume abc")
    }

    @Test("A POSIX folder goes in single quotes, a quote inside as '\\''")
    func resumePosix() {
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: "/Users/me/dev/widgets") == "cd '/Users/me/dev/widgets' && claude --resume abc")
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: "/Users/me/my proj") == "cd '/Users/me/my proj' && claude --resume abc")
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: "/tmp/it's") == #"cd '/tmp/it'\''s' && claude --resume abc"#)
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: "/tmp/$(rm -rf ~)`x`") == "cd '/tmp/$(rm -rf ~)`x`' && claude --resume abc")
    }

    @Test("A Windows-looking folder (drive letter or backslashes) goes in double quotes")
    func resumeWindows() {
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: #"C:\Users\me\widgets"#) == #"cd "C:\Users\me\widgets" && claude --resume abc"#)
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: "D:/work/my app") == #"cd "D:/work/my app" && claude --resume abc"#)
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: #"\\server\share\x"#) == #"cd "\\server\share\x" && claude --resume abc"#)
        #expect(SessionResumeCommand.looksLikeWindows("c:/x"))
        #expect(!SessionResumeCommand.looksLikeWindows("/c:/x"))
        #expect(!SessionResumeCommand.looksLikeWindows("1:/x"))
    }

    @Test("A folder a line could not carry safely is left out")
    func resumeUnsafe() {
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: "/tmp/a\nrm -rf ~") == "claude --resume abc")
        #expect(SessionResumeCommand.line(sessionID: "abc", cwd: #"C:\a" & calc & ""#) == "claude --resume abc")
    }

    // MARK: The mock hub

    @Test("Mock: the demo lists the widgets commands, with the limits")
    func mockList() async throws {
        let mock = fixedMock()
        let page = try await mock.send(Routes.SessionsRemote.quickCommands())
        #expect(page.commands(for: "widgets").map(\.title) == ["Tests", "Lint", "git status --short"])
        #expect(page.limits.perRepo == 12)
    }

    @Test("Mock: a save replaces the repo's whole list, keeps known ids and gives new ones")
    func mockSave() async throws {
        let mock = fixedMock()
        let before = try await mock.send(Routes.SessionsRemote.quickCommands()).commands(for: "widgets")
        let kept = try #require(before.first)
        let save = QuickCommandsSave(
            repo: "widgets", commands: [QuickCommand(command: "npm run build"), QuickCommand(serverID: kept.serverID, label: "Run tests", command: kept.command)])
        let answer = try await mock.send(Routes.SessionsRemote.saveQuickCommands(save))
        #expect(answer.repo == "widgets" && answer.commands.map(\.command) == ["npm run build", "npm test"])
        #expect(answer.commands[1].serverID == kept.serverID && answer.commands[1].label == "Run tests")
        let fresh = try #require(answer.commands[0].serverID)
        #expect(fresh.hasPrefix("qc_") && fresh != kept.serverID)
        let after = try await mock.send(Routes.SessionsRemote.quickCommands()).commands(for: "widgets")
        #expect(after.map(\.command) == ["npm run build", "npm test"])
    }

    @Test("Mock: an empty list forgets the repo; a new repo is added")
    func mockForget() async throws {
        let mock = fixedMock()
        _ = try await mock.send(Routes.SessionsRemote.saveQuickCommands(QuickCommandsSave(repo: "lineup", commands: [QuickCommand(command: "make")])))
        var page = try await mock.send(Routes.SessionsRemote.quickCommands())
        #expect(page.repos.map(\.repo) == ["lineup", "widgets"])
        let answer = try await mock.send(Routes.SessionsRemote.saveQuickCommands(QuickCommandsSave(repo: "widgets", commands: [])))
        #expect(answer.commands.isEmpty)
        page = try await mock.send(Routes.SessionsRemote.quickCommands())
        #expect(page.repos.map(\.repo) == ["lineup"])
    }

    @Test("Mock: refused past the limits, for a blank command, a long label or no repo; too_many past 12")
    func mockLimits() async throws {
        let mock = fixedMock()
        let blank = await #expect(throws: APIError.self) {
            _ = try await mock.send(Routes.SessionsRemote.saveQuickCommands(QuickCommandsSave(repo: "widgets", commands: [QuickCommand(command: " ")])))
        }
        guard case .invalid(let field, _)? = blank else { Issue.record("\(String(describing: blank))"); return }
        #expect(field == "commands[0].command")

        let label = String(repeating: "a", count: 41)
        let long = await #expect(throws: APIError.self) {
            _ = try await mock.send(Routes.SessionsRemote.saveQuickCommands(QuickCommandsSave(repo: "widgets", commands: [QuickCommand(label: label, command: "ls")])))
        }
        guard case .invalid(let labelField, _)? = long else { Issue.record("\(String(describing: long))"); return }
        #expect(labelField == "commands[0].label")

        let noRepo = await #expect(throws: APIError.self) {
            _ = try await mock.send(Routes.SessionsRemote.saveQuickCommands(QuickCommandsSave(repo: " ", commands: [])))
        }
        guard case .invalid(let repoField, _)? = noRepo else { Issue.record("\(String(describing: noRepo))"); return }
        #expect(repoField == "repo")

        let many = (0..<13).map { QuickCommand(command: "echo \($0)") }
        let tooMany = await #expect(throws: APIError.self) {
            _ = try await mock.send(Routes.SessionsRemote.saveQuickCommands(QuickCommandsSave(repo: "widgets", commands: many)))
        }
        #expect(tooMany == .server(status: 409, code: "too_many", detail: "Too many quick commands."))
        let page = try await mock.send(Routes.SessionsRemote.quickCommands())
        #expect(page.commands(for: "widgets").count == 3, "nothing was saved")
    }

    @Test("Mock: a browser's pairing may read the list but not save")
    func mockUntrusted() async throws {
        let mock = fixedMock()
        await mock.server.edit { $0.sessionsRemote.trusted = false }
        _ = try await mock.send(Routes.SessionsRemote.quickCommands())
        let refused = await #expect(throws: APIError.self) {
            _ = try await mock.send(Routes.SessionsRemote.saveQuickCommands(QuickCommandsSave(repo: "widgets", commands: [])))
        }
        #expect(refused?.sessionRemoteRefusal == .untrustedPairing)
    }

    @Test("Mock: the demo's sessions carry their folder, the computers their versions, a runner its update flag")
    func mockVersions() async throws {
        let mock = fixedMock()
        let session = try await mock.send(Routes.Sessions.get(Self.open)).session
        #expect(session.cwd?.hasSuffix("/dev/\(session.repo ?? "")") == true)
        let computers = try await mock.send(Routes.Sessions.computers())
        #expect(computers.expectedVersions == .init(uploader: "1.6", runner: "1.3"))
        #expect(computers.computers.contains { $0.needsClientUpdate && $0.uploaderVersion == "1.4" })
        #expect(computers.computers.contains { !$0.needsClientUpdate && $0.runnerVersion == "1.3" })
        let overview = try await mock.send(Routes.SessionsRemote.overview())
        #expect(overview.machine("mac")?.runnerNeedsUpdate == false)
    }
}

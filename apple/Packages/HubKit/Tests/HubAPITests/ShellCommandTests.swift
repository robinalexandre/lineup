import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Shell commands from the app")
struct ShellCommandTests {
    private static let open = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"
    private static let windows = "b7c8d9e0-f1a2-4b3c-8d4e-5f6a7b8c9d0e"
    private static let tests = "e5f6a7b8-c9d0-4e1f-8a2b-3c4d5e6f7a8b"

    // MARK: Reading what the hub says

    @Test("A computer's shell switch reads on, off, not said, or a value a later hub adds as off")
    func machineShell() throws {
        let json = #"""
            {"machines": [
               {"machine": "a", "ready": true, "shell": "on"},
               {"machine": "b", "ready": true, "shell": "off"},
               {"machine": "c", "ready": true, "shell": null},
               {"machine": "d", "ready": true, "shell": "asleep"},
               {"machine": "e", "ready": true},
               {"machine": "f", "ready": true, "shell": 3}]}
            """#
        let machines = try HubJSON.decode(RemoteOverview.self, from: Data(json.utf8)).machines
        #expect(machines.map(\.shell) == [.on, .off, nil, .unknown, nil, nil])
        #expect(machines.map(\.runsShell) == [true, false, false, false, false, false])
    }

    @Test("A shell command reads its kind and time limit; another kind stays as named; older ones have no limit")
    func command() throws {
        let json = #"""
            {"commands": [
              {"id": "rc_1", "machine": "mac", "kind": "shell", "session_id": "s", "text": "npm test",
               "state": "running", "timeout_seconds": 120, "detail": null},
              {"id": "rc_2", "machine": "mac", "kind": "shell", "session_id": "s", "text": null,
               "state": "done", "timeout_seconds": 60, "detail": "exit 0 in 2 s"},
              {"id": "rc_3", "machine": "mac", "kind": "review", "session_id": "s", "state": "queued", "timeout_seconds": "soon"},
              {"id": "rc_4", "machine": "mac", "kind": "send", "session_id": "s", "state": "done"}]}
            """#
        let commands = try HubJSON.decode(RemoteCommandsPage.self, from: Data(json.utf8)).commands
        #expect(commands.map(\.id) == ["rc_1", "rc_2", "rc_3", "rc_4"])
        #expect(commands[0].isShell && commands[0].timeoutSeconds == 120 && commands[0].text == "npm test")
        #expect(commands[1].isShell && commands[1].detail == "exit 0 in 2 s" && commands[1].text == nil)
        #expect(commands[2].kind == "review" && !commands[2].isShell && commands[2].timeoutSeconds == nil)
        #expect(!commands[3].isShell && commands[3].timeoutSeconds == nil)
    }

    @Test("The rights read the shell object when the hub sends it, and none from an older hub")
    func rights() throws {
        let json = #"""
            {"session_id": "s", "machine": null, "command_id": null, "reported_at": null, "rights": null,
             "shell": {"computer": "on", "timeout_seconds": {"default": 60, "max": 600}, "output_chars": 30000,
                       "shared_confirm": true, "later": 1}}
            """#
        let report = try HubJSON.decode(SessionRightsReport.self, from: Data(json.utf8))
        #expect(report.rights == nil)
        let shell = try #require(report.shell)
        #expect(shell.isOn && shell.computer == .on)
        #expect(shell.timeoutSeconds == ShellRights.Timeouts(default: 60, max: 600))
        #expect(shell.outputChars == 30_000 && shell.sharedConfirm)

        let off = try HubJSON.decode(
            SessionRightsReport.self,
            from: Data(#"{"session_id": "s", "rights": null, "shell": {"computer": null, "timeout_seconds": "x"}}"#.utf8))
        #expect(off.shell?.computer == nil && off.shell?.isOn == false)
        #expect(off.shell?.timeoutSeconds == ShellRights.Timeouts() && off.shell?.sharedConfirm == false)

        let older = try HubJSON.decode(SessionRightsReport.self, from: Data(#"{"session_id": "s", "rights": null}"#.utf8))
        #expect(older.shell == nil)
    }

    @Test("A shell output reads its exit status; other messages have none; an unknown kind stays unknown")
    func transcript() throws {
        let json = #"""
            {"messages": [
              {"index": 0, "role": "user", "kind": "shell", "text": "npm test"},
              {"index": 1, "role": "user", "kind": "shell_output", "text": "FAIL cart\n1 failed", "ok": false},
              {"index": 2, "role": "user", "kind": "shell_output", "text": "ok", "ok": true},
              {"index": 3, "role": "user", "kind": "shell_output", "text": "?", "ok": "yes"},
              {"index": 4, "role": "assistant", "kind": "text", "text": "Fixed."},
              {"index": 5, "role": "user", "kind": "voice_note", "text": "later"}],
             "total": 6}
            """#
        let messages = try HubJSON.decode(MessagesPage.self, from: Data(json.utf8)).messages
        #expect(messages.map(\.kind) == [.shell, .shellOutput, .shellOutput, .shellOutput, .text, .unknown])
        #expect(messages[1].ok == false && messages[1].text == "FAIL cart\n1 failed")
        #expect(messages[2].ok == true)
        #expect(messages[3].ok == nil, "a status of another shape is left out")
        #expect(messages[0].ok == nil && messages[4].ok == nil)
    }

    @Test("The feature is named sessions_shell and only counts listed with sessions_remote")
    func feature() {
        #expect(HubFeature(rawValue: "sessions_shell") == .sessionsShell)
        #expect(HubAbout(features: ["sessions", "sessions_remote", "sessions_shell"]).runsShellCommands)
        #expect(!HubAbout(features: ["sessions", "sessions_shell"]).runsShellCommands)
        #expect(!HubAbout(features: ["sessions", "sessions_remote"]).runsShellCommands)
        #expect(!HubAbout().runsShellCommands, "a hub that lists no features has no ! mode")
    }

    // MARK: The request

    @Test("The body is the command as typed, confirmed, with its time limit and an idempotency key")
    func request() throws {
        let endpoint = Routes.SessionsRemote.shell(RemoteShell(sessionID: "s1", command: "npm test\n  -- --watch=false", timeoutSeconds: 120))
        #expect(endpoint.routeDescription == "POST /sessions/remote/shell")
        let key = try #require(endpoint.idempotencyKey)
        #expect(!key.isEmpty)
        #expect(endpoint.idempotencyKey("k-1").idempotencyKey == "k-1")
        let body = bodyObject(endpoint.body)
        #expect(body.keys.sorted() == ["command", "confirmed", "session_id", "timeout_seconds"])
        #expect(body["session_id"] as? String == "s1")
        #expect(body["command"] as? String == "npm test\n  -- --watch=false")
        #expect(body["confirmed"] as? Bool == true)
        #expect(body["timeout_seconds"] as? Int == 120)

        let defaults = bodyObject(Routes.SessionsRemote.shell(RemoteShell(sessionID: "s1", command: "ls")).body)
        #expect(defaults["timeout_seconds"] as? Int == 60)
        #expect(RemoteShell(sessionID: "s", command: "ls", timeoutSeconds: 9000).timeoutSeconds == 600)
        #expect(RemoteShell.timeouts == [30, 60, 120, 300, 600])
    }

    @Test("A command is sendable with something besides blanks, up to 4000 characters")
    func sendable() {
        #expect(RemoteShell.isSendable("ls"))
        #expect(!RemoteShell.isSendable(" \n\t"))
        #expect(RemoteShell.isSendable(String(repeating: "a", count: 4000)))
        #expect(!RemoteShell.isSendable(String(repeating: "a", count: 4001)))
    }

    @Test("shell_off is a refusal to drive a session")
    func refusal() {
        let error = APIError.from(status: 409, body: Data(#"{"code": "shell_off", "detail": "x"}"#.utf8), retryAfter: nil)
        #expect(error.sessionRemoteRefusal == .shellOff)
        #expect(SessionRemoteRefusal.shellOff.isTrust == false)
    }

    // MARK: The mock hub

    private func quickMock() async -> MockHubClient {
        let mock = fixedMock()
        await mock.server.edit { $0.sessionsRemote.step = 0 }
        return mock
    }

    private func send(_ mock: MockHubClient, _ shell: RemoteShell) async throws -> RemoteCommand {
        try await mock.send(Routes.SessionsRemote.shell(shell)).command
    }

    @Test("Mock: mac runs shell commands, windows does not; the rights say so")
    func mockMachines() async throws {
        let mock = await quickMock()
        let overview = try await mock.send(Routes.SessionsRemote.overview())
        #expect(overview.machine("mac")?.runsShell == true)
        #expect(overview.machine("windows")?.runsShell == false)
        let rights = try await mock.send(Routes.Sessions.rights(Self.open))
        #expect(rights.shell?.isOn == true && rights.shell?.timeoutSeconds.max == 600 && rights.shell?.sharedConfirm == true)
    }

    @Test("Mock: a shell command runs, ends with its exit, and its command and output join the transcript")
    func mockRun() async throws {
        let mock = await quickMock()
        let before = try await mock.send(Routes.Sessions.messages(Self.open, limit: 500)).total
        let queued = try await send(mock, RemoteShell(sessionID: Self.open, command: "git status --short", timeoutSeconds: 30))
        #expect(queued.isShell && queued.state == .queued && queued.timeoutSeconds == 30 && queued.text == "git status --short")
        var command = queued
        for _ in 0..<4 where command.state.isActive {
            command = try await mock.send(Routes.SessionsRemote.command(queued.id)).command
        }
        #expect(command.state == .done && command.detail == "exit 0 in 1 s" && command.text == nil)
        let after = try await mock.send(Routes.Sessions.messages(Self.open, limit: 500))
        #expect(after.total == before + 2)
        let lines = Array(after.messages.suffix(2))
        #expect(lines.map(\.kind) == [.shell, .shellOutput])
        #expect(lines[0].text == "git status --short" && lines[1].ok == true)
    }

    @Test("Mock: a command changing the shared folders asks a second time, Deny first, and ends canceled when denied")
    func mockSharedFolders() async throws {
        let mock = await quickMock()
        let before = try await mock.send(Routes.Sessions.messages(Self.open, limit: 500)).total
        let queued = try await send(mock, RemoteShell(sessionID: Self.open, command: "npm install left-pad"))
        var prompt: RemotePrompt?
        for _ in 0..<4 where prompt == nil {
            prompt = try await mock.send(Routes.SessionsRemote.prompts(sessionID: Self.open)).prompts.first { $0.commandID == queued.id }
        }
        let asked = try #require(prompt)
        #expect(asked.kind == .permission && asked.tool == "Shell" && asked.detail == "npm install left-pad")
        #expect(asked.isRisky && asked.preselected == .deny && !asked.offersSessionScope)
        #expect(asked.risk?.reasons.first == "changes node_modules/.venv shared with your main checkout")
        _ = try await mock.send(Routes.SessionsRemote.answer(asked.id, RemoteAnswer(decision: .deny)))
        var command = queued
        for _ in 0..<4 where command.state.isActive {
            command = try await mock.send(Routes.SessionsRemote.command(queued.id)).command
        }
        #expect(command.state == .canceled)
        #expect(try await mock.send(Routes.Sessions.messages(Self.open, limit: 500)).total == before, "nothing ran")
    }

    @Test("Mock: refused without confirmed, without a command, past the time limit, and for an unknown session")
    func mockInvalid() async throws {
        let mock = await quickMock()
        struct Unconfirmed: Encodable {
            var session_id = ShellCommandTests.open
            var command = "ls"
        }
        let unconfirmed = Endpoint<RemoteCommandAnswer>.send(.post, "/sessions/remote/shell", body: Unconfirmed(), creating: true)
        let missing = await #expect(throws: APIError.self) { _ = try await mock.send(unconfirmed) }
        #expect(missing == .invalid(field: "confirmed", detail: "confirmed is true once the user saw the exact command and confirmed it."))

        let blank = await #expect(throws: APIError.self) { _ = try await send(mock, RemoteShell(sessionID: Self.open, command: "  ")) }
        guard case .invalid(let field, _)? = blank else { Issue.record("\(String(describing: blank))"); return }
        #expect(field == "command")

        struct TooLong: Encodable {
            var session_id = ShellCommandTests.open
            var command = "ls"
            var confirmed = true
            var timeout_seconds = 601
        }
        let long = await #expect(throws: APIError.self) {
            _ = try await mock.send(Endpoint<RemoteCommandAnswer>.send(.post, "/sessions/remote/shell", body: TooLong(), creating: true))
        }
        #expect(long == .invalid(field: "timeout_seconds", detail: "timeout_seconds is 1 to 600."))

        await #expect(throws: APIError.notFound) {
            _ = try await send(mock, RemoteShell(sessionID: "00000000-0000-4000-8000-000000000000", command: "ls"))
        }
    }

    @Test("Mock: shell_off while the computer's switch is off, the computer's refusals first, untrusted_pairing for a browser's code")
    func mockRefusals() async throws {
        let mock = await quickMock()
        await mock.server.edit { db in
            if let index = db.sessionsRemote.machines.firstIndex(where: { $0.name == "mac" }) { db.sessionsRemote.machines[index].shell = .off }
        }
        let off = await #expect(throws: APIError.self) { _ = try await send(mock, RemoteShell(sessionID: Self.open, command: "ls")) }
        #expect(off?.sessionRemoteRefusal == .shellOff)

        await mock.server.edit { db in
            if let index = db.sessionsRemote.machines.firstIndex(where: { $0.name == "mac" }) { db.sessionsRemote.machines[index].shell = nil }
        }
        let older = await #expect(throws: APIError.self) { _ = try await send(mock, RemoteShell(sessionID: Self.open, command: "ls")) }
        #expect(older?.sessionRemoteRefusal == .shellOff, "a runner that never said is off")

        let remoteOff = await #expect(throws: APIError.self) { _ = try await send(mock, RemoteShell(sessionID: Self.windows, command: "ls")) }
        #expect(remoteOff?.sessionRemoteRefusal == .remoteOff)

        await mock.server.edit { $0.sessionsRemote.trusted = false }
        let untrusted = await #expect(throws: APIError.self) { _ = try await send(mock, RemoteShell(sessionID: Self.open, command: "ls")) }
        #expect(untrusted?.sessionRemoteRefusal == .untrustedPairing)
        let commands = try await mock.send(Routes.SessionsRemote.commands(sessionID: Self.open)).commands
        #expect(!commands.contains { $0.isShell }, "nothing was queued")
    }

    @Test("Mock: the demo has a shell command that ended, and its output in the transcript")
    func mockSeed() async throws {
        let mock = fixedMock()
        let commands = try await mock.send(Routes.SessionsRemote.commands(sessionID: Self.tests)).commands
        let shell = try #require(commands.first { $0.isShell })
        #expect(shell.state == .failed && shell.detail == "exit 1 in 3 s" && shell.timeoutSeconds == 60)
        let messages = try await mock.send(Routes.Sessions.messages(Self.tests, limit: 500)).messages
        let outputs = messages.filter { $0.kind == .shellOutput }
        #expect(outputs.map(\.ok) == [true, false])
        let first = try #require(messages.firstIndex { $0.kind == .shellOutput })
        #expect(messages[first - 1].kind == .shell, "the output follows its command")
    }
}

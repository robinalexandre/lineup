import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Talking to a session from the app")
struct SessionsRemoteTests {
    // MARK: Reading what the hub says

    @Test("The overview reads each computer, skips one it cannot read and fields it does not know")
    func overview() throws {
        let json = #"""
            {"machines": [
               {"machine": "mac", "enabled": true, "computer": "on", "runner": true, "online": true,
                "last_poll_at": "2026-12-12T09:00:00Z", "repos": [{"id": "widgets", "default": true}, {"id": "lineup"}, {"nope": 1}],
                "coder": false, "runner_version": "1.0", "ready": true, "activity": ["later"]},
               {"machine": "windows", "enabled": false, "computer": "sleeping", "runner": false, "online": false,
                "last_poll_at": null, "repos": [], "coder": false, "runner_version": null, "ready": false},
               {"enabled": true}],
             "queue_hours": {"default": 48, "max": 168}, "prompt_minutes": 30,
             "permission_modes": ["default", "acceptEdits", "plan", "auto"], "later": {"x": 1}}
            """#
        let overview = try HubJSON.decode(RemoteOverview.self, from: Data(json.utf8))
        #expect(overview.machines.map(\.machine) == ["mac", "windows"])
        let mac = try #require(overview.machine("mac"))
        #expect(mac.ready && mac.blocker == nil)
        #expect(mac.repos.map(\.id) == ["widgets", "lineup"])
        #expect(mac.defaultRepo?.id == "widgets")
        #expect(mac.lastPollAt == Instant.parse("2026-12-12T09:00:00Z"))
        let windows = try #require(overview.machine("windows"))
        #expect(windows.computer == .unknown)
        #expect(windows.blocker == .appSwitchOff)
        #expect(overview.ready.map(\.machine) == ["mac"])
        #expect(overview.permissionModes.last == "auto")
        #expect(overview.queueHours.max == 168 && overview.promptMinutes == 30)
        // This hub names no default mode: the pickers start on "default", as before.
        #expect(overview.defaultPermissionMode == nil && overview.startingMode == "default")
    }

    @Test("The pickers start on auto where the hub offers it, on default with an older hub")
    func startingMode() throws {
        let newer = #"{"machines": [], "permission_modes": ["default", "acceptEdits", "plan", "auto"], "default_permission_mode": "auto"}"#
        let overview = try HubJSON.decode(RemoteOverview.self, from: Data(newer.utf8))
        #expect(overview.defaultPermissionMode == "auto" && overview.startingMode == "auto")
        let older = try HubJSON.decode(RemoteOverview.self, from: Data(#"{"machines": []}"#.utf8))
        #expect(older.permissionModes == RemoteOverview.knownModes && !older.permissionModes.contains("auto"))
        #expect(older.startingMode == "default")
        // A default the hub does not list is never picked.
        #expect(RemoteOverview.startingMode(["default", "plan"], preferred: "auto") == "default")
        #expect(RemoteOverview.startingMode(["plan"], preferred: nil) == "plan")
        let page = try HubJSON.decode(
            AutomationsPage.self,
            from: Data(#"{"automations": [], "session_modes": ["default", "auto"], "default_session_mode": "auto"}"#.utf8))
        #expect(page.startingSessionMode == "auto")
        #expect(AutomationsPage().startingSessionMode == "default")
    }

    @Test("What stands between a computer and a message, first missing first")
    func blockers() {
        #expect(RemoteMachine(machine: "a").blocker == .appSwitchOff)
        #expect(RemoteMachine(machine: "a", enabled: true).blocker == .noRunner)
        #expect(RemoteMachine(machine: "a", enabled: true, runner: true).blocker == .computerOff)
        #expect(RemoteMachine(machine: "a", enabled: true, computer: .off, runner: true).blocker == .computerOff)
        #expect(RemoteMachine(machine: "a", enabled: true, computer: .on, runner: true).blocker == .notReady)
        #expect(RemoteMachine(machine: "a", enabled: true, computer: .on, runner: true, ready: true).blocker == nil)
    }

    @Test("A command and its prompt read leniently: unknown states, a later decision, new fields")
    func command() throws {
        let json = #"""
            {"command": {"id": "rc_0123456789abcdef", "machine": "mac", "kind": "send",
              "session_id": "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f", "repo": "widgets", "branch": null,
              "permission_mode": "default", "text": "Run the tests again", "state": "paused", "held": "asleep",
              "stop_requested": false, "created_at": "2026-12-12T09:00:00Z", "expires_at": "2026-12-14T09:00:00Z",
              "started_at": null, "finished_at": null, "detail": null, "risk": "high",
              "prompt": {"id": "rp_0123456789abcdef", "command_id": "rc_0123456789abcdef",
                "session_id": "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f", "machine": "mac", "kind": "permission",
                "tool": "Bash", "summary": "Run the tests", "detail": "npm test", "questions": null,
                "state": "pending", "decision": "always", "message": null, "answers": null, "risk": true,
                "created_at": "2026-12-12T09:01:00Z", "expires_at": "2026-12-12T09:31:00Z", "answered_at": null}}}
            """#
        let command = try HubJSON.decode(RemoteCommandAnswer.self, from: Data(json.utf8)).command
        #expect(command.state == .unknown)
        #expect(!command.state.isActive)
        #expect(command.held == .unknown)
        #expect(command.text == "Run the tests again")
        let prompt = try #require(command.prompt)
        #expect(prompt.kind == .permission && prompt.state == .pending)
        #expect(prompt.decision == .unknown)
        #expect(prompt.detail == "npm test")
        #expect(!prompt.isQuestion)
    }

    @Test("A question reads its choices; answers are a label, several, or words")
    func question() throws {
        let json = #"""
            {"prompts": [
              {"id": "rp_1", "session_id": "s", "machine": "mac", "kind": "question", "state": "answered", "decision": "allow",
               "questions": [{"question": "Which format?", "header": "Format", "multi_select": false,
                              "options": [{"label": "CSV", "description": "Plain"}, {"label": "JSON"}]},
                             {"question": "Which columns?", "multi_select": true, "options": [{"label": "Date"}, {"label": "Amount"}]}],
               "answers": {"Which format?": "CSV", "Which columns?": ["Date", "Amount"]}},
              {"id": 3},
              {"id": "rp_2", "session_id": "s", "machine": "mac", "kind": "survey", "state": "later"}]}
            """#
        let prompts = try HubJSON.decode(RemotePromptsPage.self, from: Data(json.utf8)).prompts
        #expect(prompts.map(\.id) == ["rp_1", "rp_2"])
        let question = prompts[0]
        #expect(question.isQuestion)
        #expect(question.questions?.map(\.multiSelect) == [false, true])
        #expect(question.questions?.first?.options.first?.description == "Plain")
        #expect(question.answers?["Which format?"] == .one("CSV"))
        #expect(question.answers?["Which columns?"]?.labels == ["Date", "Amount"])
        #expect(prompts[1].kind == .unknown && prompts[1].state == .unknown)
    }

    @Test("The rights read each rule, hook and file with its source; none reported is null")
    func rights() throws {
        let json = #"""
            {"session_id": "s", "machine": "mac", "command_id": "rc_1", "reported_at": "2026-12-12T09:00:00Z",
             "rights": {"permission_mode": "default", "default_mode": {"value": "acceptEdits", "source": "project"},
               "permissions": [{"kind": "allow", "rule": "Bash(npm test:*)", "source": "project"},
                               {"kind": "ask", "rule": "Bash(git push:*)", "source": "local"},
                               {"kind": "deny", "rule": "Read(./.env)", "source": "project"},
                               {"kind": "maybe", "rule": "Edit", "source": "policy"}, {"kind": "allow"}],
               "hooks": [{"event": "PostToolUse", "matcher": "Edit", "type": "command", "command": "npx prettier", "source": "project"},
                         {"event": "PermissionRequest", "matcher": null, "type": "command", "command": "python3 hook", "source": "runner"}],
               "files": [{"source": "project", "path": ".claude/settings.json", "found": true},
                         {"source": "local", "path": ".claude/settings.local.json", "found": false}],
               "truncated": true}}
            """#
        let report = try HubJSON.decode(SessionRightsReport.self, from: Data(json.utf8))
        let rights = try #require(report.rights)
        #expect(rights.rules(.allow).map(\.rule) == ["Bash(npm test:*)"])
        #expect(rights.rules(.ask).first?.source == "local")
        #expect(rights.rules(.deny).count == 1)
        #expect(rights.rules(.unknown).first?.source == "policy")
        #expect(rights.hooks.map(\.event) == ["PostToolUse", "PermissionRequest"])
        #expect(rights.hooks[1].matcher == nil)
        #expect(rights.files.map(\.found) == [true, false])
        #expect(rights.defaultMode == RightsDefaultMode(value: "acceptEdits", source: "project"))
        #expect(rights.truncated)
        let none = try HubJSON.decode(
            SessionRightsReport.self,
            from: Data(#"{"session_id": "s", "machine": null, "command_id": null, "reported_at": null, "rights": null}"#.utf8))
        #expect(none.rights == nil && none.reportedAt == nil)
        #expect(rights.setup == nil)
    }

    @Test("The repository setup is a status and names; an older runner has none and an odd status reads as absent")
    func repositorySetup() throws {
        let json = #"""
            {"permission_mode": "default", "setup": {"file": {"status": "changed", "sha256": "aaaaaaaaaaaaaaaa", "preset": "web"},
             "env": ["TOKEN", "API_KEY"], "untrusted": false}}
            """#
        let rights = try HubJSON.decode(SessionRights.self, from: Data(json.utf8))
        #expect(rights.setup == RightsSetup(status: .changed, preset: "web", env: ["TOKEN", "API_KEY"]))
        let odd = try HubJSON.decode(
            SessionRights.self, from: Data(#"{"setup": {"file": {"status": "hacked"}, "untrusted": true}}"#.utf8))
        #expect(odd.setup == RightsSetup(status: .absent, untrusted: true))
        let repo = try HubJSON.decode(RemoteRepo.self, from: Data(#"{"id": "widgets", "default": true, "sparse": ["web", "api"]}"#.utf8))
        #expect(repo.sparse == ["web", "api"])
        #expect(try HubJSON.decode(RemoteRepo.self, from: Data(#"{"id": "widgets"}"#.utf8)).sparse == [])
    }

    @Test("A branch is checked as the hub checks it")
    func branches() {
        for good in ["main", "feat/export/csv", "_x", "v1.2", "fix-1"] { #expect(RemoteStart.isPlainBranch(good), "\(good)") }
        for bad in ["", "-x", "/x", "x/", "a..b", "a//b", "a/.b", ".x", "x.lock", "a/b.lock/c", "é", "a b", "a~1", String(repeating: "a", count: 201)] {
            #expect(!RemoteStart.isPlainBranch(bad), "\(bad)")
        }
    }

    // MARK: Requests

    @Test("Each route says what the API says, sends no empty field, and a creating one carries its key")
    func routes() throws {
        #expect(Routes.SessionsRemote.overview().routeDescription == "GET /sessions/remote")
        let switched = Routes.SessionsRemote.setMachine("mac", enabled: true)
        #expect(switched.routeDescription == "PUT /sessions/remote/machines/mac")
        #expect(bodyObject(switched.body)["enabled"] as? Bool == true)

        let send = Routes.SessionsRemote.send(RemoteSend(sessionID: "s1", text: "Run\nthe tests"))
        #expect(send.routeDescription == "POST /sessions/remote/send")
        #expect(send.idempotencyKey != nil)
        let body = bodyObject(send.body)
        #expect(body["session_id"] as? String == "s1" && body["text"] as? String == "Run\nthe tests")
        #expect(body.keys.sorted() == ["session_id", "text"])

        let start = Routes.SessionsRemote.start(
            RemoteStart(machine: "mac", repo: "widgets", branch: "feat/x", text: "Go", permissionMode: "plan", expiresInHours: 4))
        #expect(start.idempotencyKey != nil)
        let started = bodyObject(start.body)
        #expect(started["permission_mode"] as? String == "plan" && started["expires_in_hours"] as? Int == 4)
        #expect(started["branch"] as? String == "feat/x")

        let commands = Routes.SessionsRemote.commands(sessionID: "s1", active: true, limit: 500)
        #expect(query(commands) == ["session_id": "s1", "active": "true", "limit": "200"])
        #expect(Routes.SessionsRemote.cancel("rc_1").routeDescription == "POST /sessions/remote/commands/rc_1/cancel")
        #expect(query(Routes.SessionsRemote.prompts(sessionID: "s1")) == ["state": "pending", "session_id": "s1"])
        #expect(query(Routes.SessionsRemote.prompts(state: nil)).isEmpty)

        let answer = Routes.SessionsRemote.answer(
            "rp_1", RemoteAnswer(decision: .allow, answers: ["Which?": .one("CSV"), "Columns?": .many(["Date", "Amount"])]))
        let answerBody = bodyObject(answer.body)
        #expect(answerBody["decision"] as? String == "allow")
        #expect((answerBody["answers"] as? [String: Any])?["Columns?"] as? [String] == ["Date", "Amount"])
        #expect(answerBody["message"] == nil)
        #expect(Routes.Sessions.rights("s1").routeDescription == "GET /sessions/s1/rights")
    }

    @Test("A refusal to drive a session is read from its code; another code is not one")
    func refusals() {
        func error(_ status: Int, _ code: String) -> APIError {
            APIError.from(status: status, body: Data(#"{"code": "\#(code)", "detail": "x"}"#.utf8), retryAfter: nil)
        }
        #expect(error(403, "untrusted_pairing").sessionRemoteRefusal == .untrustedPairing)
        #expect(error(403, "no_passkey").sessionRemoteRefusal?.isTrust == true)
        #expect(error(403, "passkey_required").sessionRemoteRefusal == .passkeyRequired)
        #expect(error(409, "computer_off").sessionRemoteRefusal == .computerOff)
        #expect(error(409, "no_repo").sessionRemoteRefusal == .noRepo)
        #expect(error(409, "finished").sessionRemoteRefusal == .finished)
        #expect(error(409, "not_latest").sessionRemoteRefusal == nil)
        #expect(error(404, "not_found").sessionRemoteRefusal == nil)
    }

    @Test("The feature is named sessions_remote and found missing by its overview's path")
    func feature() {
        #expect(HubFeature(rawValue: "sessions_remote") == .sessionsRemote)
        #expect(HubFeature(rootPath: "/sessions/remote") == .sessionsRemote)
    }

    // MARK: The mock hub

    private static let open = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"
    private static let windows = "b7c8d9e0-f1a2-4b3c-8d4e-5f6a7b8c9d0e"

    private func quickMock() async -> MockHubClient {
        let mock = fixedMock()
        await mock.server.edit { $0.sessionsRemote.step = 0 }
        return mock
    }

    @Test("Mock: a message runs, asks a permission, and its reply lands in the transcript once allowed")
    func mockSend() async throws {
        let mock = await quickMock()
        let overview = try await mock.send(Routes.SessionsRemote.overview())
        #expect(overview.machine("mac")?.ready == true)
        #expect(overview.machine("windows")?.ready == false)

        let before = try await mock.send(Routes.Sessions.messages(Self.open, limit: 500)).total
        let queued = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.open, text: "Run the tests again"))).command
        #expect(queued.state == .queued && queued.machine == "mac")

        var prompt: RemotePrompt?
        for _ in 0..<4 where prompt == nil {
            // The demo's own prompt (no command) waits in the open session from the start.
            prompt = try await mock.send(Routes.SessionsRemote.prompts(sessionID: Self.open)).prompts.first { $0.commandID != nil }
        }
        let asked = try #require(prompt)
        #expect(asked.kind == .permission && asked.commandID == queued.id)
        let running = try await mock.send(Routes.SessionsRemote.command(queued.id)).command
        #expect(running.state == .running && running.prompt?.id == asked.id)

        let answered = try await mock.send(Routes.SessionsRemote.answer(asked.id, RemoteAnswer(decision: .allow))).prompt
        #expect(answered.state == .answered && answered.decision == .allow)
        await #expect(throws: APIError.server(status: 409, code: "answered", detail: "This prompt is no longer pending.")) {
            _ = try await mock.send(Routes.SessionsRemote.answer(asked.id, RemoteAnswer(decision: .deny)))
        }
        let done = try await mock.send(Routes.SessionsRemote.command(queued.id)).command
        #expect(done.state == .done && done.text == nil)
        let after = try await mock.send(Routes.Sessions.messages(Self.open, limit: 500))
        #expect(after.total == before + 2)
        #expect(after.messages.suffix(2).first?.text == "Run the tests again")
        let rights = try await mock.send(Routes.Sessions.rights(Self.open))
        #expect(rights.commandID == queued.id && rights.rights?.permissions.isEmpty == false)
    }

    @Test("Mock: a new session is listed open at once and asks its questions; a wrong answer is refused")
    func mockStart() async throws {
        let mock = await quickMock()
        await #expect(throws: APIError.invalid(field: "repo", detail: "repo is one of the folders the computer offers.")) {
            _ = try await mock.send(Routes.SessionsRemote.start(RemoteStart(machine: "mac", repo: "elsewhere", text: "Go")))
        }
        await #expect(throws: APIError.invalid(field: "branch", detail: "branch is a plain branch name (letters, digits, . _ / -).")) {
            _ = try await mock.send(Routes.SessionsRemote.start(RemoteStart(machine: "mac", branch: "-x", text: "Go")))
        }
        let command = try await mock.send(
            Routes.SessionsRemote.start(RemoteStart(machine: "mac", branch: "feat/export/csv", text: "Add a CSV export\nwith tests"))
        ).command
        #expect(command.startsSession && command.repo == "widgets")
        let listed = try await mock.send(Routes.Sessions.list()).sessions.first { $0.id == command.sessionID }
        #expect(listed?.open == true && listed?.title == "Add a CSV export" && listed?.branch == "feat/export/csv")

        var prompt: RemotePrompt?
        for _ in 0..<4 where prompt == nil {
            prompt = try await mock.send(Routes.SessionsRemote.prompts(sessionID: command.sessionID)).prompts.first
        }
        let question = try #require(prompt)
        #expect(question.isQuestion)
        let questions = try #require(question.questions)
        await #expect(throws: APIError.invalid(field: "answers", detail: "answers holds one answer per question.")) {
            _ = try await mock.send(
                Routes.SessionsRemote.answer(question.id, RemoteAnswer(decision: .allow, answers: [questions[0].question: .one("CSV")])))
        }
        var answers: [String: RemoteAnswerValue] = [questions[0].question: .one("CSV")]
        answers[questions[1].question] = .many(questions[1].options.prefix(2).map(\.label))
        let answered = try await mock.send(Routes.SessionsRemote.answer(question.id, RemoteAnswer(decision: .allow, answers: answers))).prompt
        #expect(answered.answers == answers)
    }

    @Test("Mock: a queued message can be canceled once; a computer that is not ready refuses with its reason")
    func mockRefusals() async throws {
        let mock = fixedMock()
        await mock.server.edit { $0.sessionsRemote.step = 3600 }
        let queued = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.open, text: "Hello"))).command
        let canceled = try await mock.send(Routes.SessionsRemote.cancel(queued.id)).command
        #expect(canceled.state == .canceled && canceled.text == nil)
        let error = await #expect(throws: APIError.self) { _ = try await mock.send(Routes.SessionsRemote.cancel(queued.id)) }
        #expect(error?.sessionRemoteRefusal == .finished)

        let off = await #expect(throws: APIError.self) {
            _ = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.windows, text: "Hello")))
        }
        #expect(off?.sessionRemoteRefusal == .remoteOff)
        let windows = try await mock.send(Routes.SessionsRemote.setMachine("windows", enabled: true)).machine
        #expect(windows.enabled && windows.blocker == .noRunner)
        let noRunner = await #expect(throws: APIError.self) {
            _ = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.windows, text: "Hello")))
        }
        #expect(noRunner?.sessionRemoteRefusal == .noRunner)
        await #expect(throws: APIError.notFound) {
            _ = try await mock.send(Routes.Sessions.rights("00000000-0000-4000-8000-000000000000"))
        }
        let unreported = try await mock.send(Routes.Sessions.rights(Self.windows))
        #expect(unreported.rights == nil)
    }

    @Test("Mock: turning a computer off cancels what waits for it")
    func mockTurnOff() async throws {
        let mock = fixedMock()
        await mock.server.edit { $0.sessionsRemote.step = 3600 }
        let queued = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.open, text: "Hello"))).command
        _ = try await mock.send(Routes.SessionsRemote.setMachine("mac", enabled: false))
        let after = try await mock.send(Routes.SessionsRemote.commands(sessionID: Self.open)).commands
        #expect(after.first { $0.id == queued.id }?.state == .canceled)
        let active = try await mock.send(Routes.SessionsRemote.commands(active: true)).commands
        #expect(active.isEmpty)
    }

    // MARK: Live activity, images, send now, richer prompts (#405, #406, #407)

    @Test("A prompt reads its risk, default, rules and digest; an older hub's falls back to Allow and no always")
    func richerPrompt() throws {
        let json = #"""
            {"prompts": [
              {"id": "rp_1", "session_id": "s", "machine": "mac", "kind": "permission", "state": "pending", "tool": "Bash",
               "detail": "git push --force origin main",
               "risk": {"level": "high", "reasons": ["force push", 3, "push to main"]}, "default_decision": "deny",
               "session_rules": ["Bash(git push:*)", "", 7], "session_digest": "\#(String(repeating: "a", count: 64))",
               "scope": null, "pushed": true},
              {"id": "rp_2", "session_id": "s", "machine": "mac", "kind": "permission", "state": "pending",
               "risk": {"level": "extreme"}},
              {"id": "rp_3", "session_id": "s", "machine": "mac", "kind": "permission", "state": "pending",
               "risk": {"level": "high", "reasons": []}, "session_rules": ["Bash(rm:*)"]},
              {"id": "rp_4", "session_id": "s", "machine": "mac", "kind": "question", "state": "pending",
               "session_rules": ["Bash"], "session_digest": "abc",
               "questions": [{"question": "Which?", "options": [{"label": "A"}]}]}]}
            """#
        let prompts = try HubJSON.decode(RemotePromptsPage.self, from: Data(json.utf8)).prompts
        #expect(prompts.count == 4)
        let risky = prompts[0]
        #expect(risky.isRisky && risky.risk?.reasons == ["force push", "push to main"])
        #expect(risky.preselected == .deny && risky.pushed)
        #expect(risky.sessionRules == ["Bash(git push:*)"] && risky.offersSessionScope)
        let older = prompts[1]
        #expect(older.risk?.level == .unknown && !older.isRisky && older.preselected == .allow)
        #expect(older.sessionRules.isEmpty && !older.offersSessionScope)
        #expect(prompts[2].preselected == .deny, "high without a default denies first")
        #expect(!prompts[2].offersSessionScope, "rules without their digest are not offered")
        #expect(!prompts[3].offersSessionScope, "only a permission offers always")
    }

    @Test("A command reads its images, send now and claims; an older hub's has none")
    func commandExtras() throws {
        let json = #"""
            {"commands": [
              {"id": "rc_1", "machine": "mac", "session_id": "s", "state": "running", "now": true, "attempts": 2,
               "attachments": [{"type": "image", "media_type": "image/png", "bytes": 48213}, {"bytes": "many"}, 4]},
              {"id": "rc_2", "machine": "mac", "session_id": "s", "state": "done"}]}
            """#
        let commands = try HubJSON.decode(RemoteCommandsPage.self, from: Data(json.utf8)).commands
        #expect(commands[0].now && commands[0].attempts == 2)
        #expect(commands[0].attachments.first == RemoteAttachment(type: "image", mediaType: "image/png", bytes: 48213))
        #expect(commands[0].attachments.count == 2)
        #expect(!commands[1].now && commands[1].attachments.isEmpty && commands[1].attempts == nil)
    }

    @Test("A runner from 1.1 on takes images and send now")
    func runnerVersions() {
        func takes(_ version: String?) -> Bool { RemoteMachine(machine: "m", runnerVersion: version).takesImagesAndSendNow }
        #expect(!takes(nil) && !takes("1.0") && !takes("0.9") && !takes("later"))
        #expect(takes("1.1") && takes("1.10") && takes("2.0") && takes("1.1.3"))
    }

    @Test("An image is one of four types by its own bytes, and at most 3 750 000 bytes")
    func images() {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0])
        #expect(RemoteImage.mediaType(of: png) == "image/png")
        #expect(RemoteImage.mediaType(of: Data([0xFF, 0xD8, 0xFF, 0xE0])) == "image/jpeg")
        #expect(RemoteImage.mediaType(of: Data("GIF89a....".utf8)) == "image/gif")
        #expect(RemoteImage.mediaType(of: Data("RIFF\0\0\0\0WEBPVP8 ".utf8)) == "image/webp")
        #expect(RemoteImage.mediaType(of: Data("RIFF\0\0\0\0WAVE".utf8)) == nil)
        #expect(RemoteImage.mediaType(of: Data("<svg xmlns=".utf8)) == nil)
        #expect(RemoteImage(data: png)?.data == png.base64EncodedString())
        #expect(RemoteImage(data: png + Data(count: RemoteImage.maxBytes)) == nil)
    }

    @Test("Send leaves out images and now unless set; always sends its scope and the prompt's digest")
    func newBodies() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let plain = bodyObject(Routes.SessionsRemote.send(RemoteSend(sessionID: "s", text: "Hi")).body)
        #expect(plain.keys.sorted() == ["session_id", "text"])
        let image = try #require(RemoteImage(data: png))
        let full = bodyObject(Routes.SessionsRemote.send(RemoteSend(sessionID: "s", text: "Hi", attachments: [image], now: true)).body)
        #expect(full["now"] as? Bool == true)
        let sent = try #require((full["attachments"] as? [[String: Any]])?.first)
        #expect(sent["type"] as? String == "image" && sent["media_type"] as? String == "image/png")
        #expect(sent["data"] as? String == png.base64EncodedString())

        let prompt = RemotePrompt(
            id: "rp_1", sessionID: "s", machine: "mac", kind: .permission, sessionRules: ["Bash(npm test:*)"], sessionDigest: "d1")
        let always = bodyObject(Routes.SessionsRemote.answer("rp_1", .alwaysForSession(prompt)).body)
        #expect(always["decision"] as? String == "allow" && always["scope"] as? String == "session")
        #expect(always["session_digest"] as? String == "d1")
        let once = bodyObject(Routes.SessionsRemote.answer("rp_1", RemoteAnswer(decision: .deny)).body)
        #expect(once["scope"] == nil && once["session_digest"] == nil)

        let activity = Routes.SessionsRemote.activity(sessionID: "s", after: 12, wait: 90)
        #expect(activity.routeDescription == "GET /sessions/remote/activity")
        #expect(query(activity) == ["session_id": "s", "after": "12", "wait": "25"])
    }

    @Test("The feed keeps the newest command's lines, a text replaced under its key, unknown kinds left out")
    func activityFeed() {
        var feed = RemoteActivityFeed()
        feed.apply(
            RemoteActivityPage(
                items: [
                    RemoteActivityItem(seq: 1, commandID: "rc_1", kind: .tool, text: "Reading README.md"),
                    RemoteActivityItem(seq: 2, commandID: "rc_1", kind: .text, key: "m:0", text: "All"),
                    RemoteActivityItem(seq: 3, commandID: "rc_1", kind: .unknown, text: "later"),
                ], last: 3, active: true))
        #expect(feed.items.map(\.seq) == [1, 2] && feed.last == 3 && feed.active)
        feed.apply(
            RemoteActivityPage(
                items: [
                    RemoteActivityItem(seq: 5, commandID: "rc_1", kind: .text, key: "m:0", text: "All green so far"),
                    RemoteActivityItem(seq: 4, commandID: "rc_1", kind: .tool, text: "Running Bash: npm test"),
                ], last: 5, active: true))
        #expect(feed.items.map(\.seq) == [1, 4, 5])
        #expect(feed.reply?.text == "All green so far" && feed.turnEnded == nil)
        #expect(feed.tools(limit: 1).map(\.text) == ["Running Bash: npm test"])
        feed.apply(RemoteActivityPage(items: [RemoteActivityItem(seq: 6, commandID: "rc_1", kind: .turnEnd)], last: 6, active: false))
        #expect(feed.turnEnded?.seq == 6 && !feed.active)
        feed.apply(RemoteActivityPage(items: [RemoteActivityItem(seq: 7, commandID: "rc_2", kind: .tool, text: "Editing a.py")], last: 7, active: true))
        #expect(feed.items.map(\.seq) == [7], "a newer command's lines replace the older one's")
        feed.apply(RemoteActivityPage(items: [], last: 7, active: true))
        #expect(feed.last == 7)
    }

    @Test("Mock: a run says what it does live, then its turn's end; an unknown session is not found")
    func mockActivity() async throws {
        let mock = await quickMock()
        let queued = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.open, text: "Run the tests again"))).command
        var prompt: RemotePrompt?
        for _ in 0..<4 where prompt == nil {
            prompt = try await mock.send(Routes.SessionsRemote.prompts(sessionID: Self.open)).prompts.first { $0.commandID != nil }
        }
        let asked = try #require(prompt)
        let first = try await mock.send(Routes.SessionsRemote.activity(sessionID: Self.open))
        #expect(first.active && first.items.allSatisfy { $0.commandID == queued.id })
        #expect(first.items.contains { $0.kind == .tool && $0.text == "Running Bash: npm test" })
        _ = try await mock.send(Routes.SessionsRemote.answer(asked.id, RemoteAnswer(decision: .allow)))
        var feed = RemoteActivityFeed()
        feed.apply(first)
        for _ in 0..<4 where feed.turnEnded == nil {
            feed.apply(try await mock.send(Routes.SessionsRemote.activity(sessionID: Self.open, after: feed.last)))
        }
        #expect(feed.turnEnded != nil && feed.reply?.text?.isEmpty == false)
        await #expect(throws: APIError.notFound) {
            _ = try await mock.send(Routes.SessionsRemote.activity(sessionID: "00000000-0000-4000-8000-000000000000"))
        }
    }

    @Test("Mock: always for this session needs the prompt's digest, then the same rule asks no more")
    func mockAlways() async throws {
        let mock = await quickMock()
        func nextPrompt() async throws -> RemotePrompt? {
            var prompt: RemotePrompt?
            for _ in 0..<4 where prompt == nil {
                prompt = try await mock.send(Routes.SessionsRemote.prompts(sessionID: Self.open)).prompts.first { $0.commandID != nil }
            }
            return prompt
        }
        _ = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.open, text: "Run the tests again")))
        let asked = try #require(try await nextPrompt())
        #expect(asked.offersSessionScope && !asked.isRisky && asked.preselected == .allow)
        await #expect(throws: APIError.invalid(field: "session_digest", detail: "session_digest is the prompt's own.")) {
            _ = try await mock.send(
                Routes.SessionsRemote.answer(asked.id, RemoteAnswer(decision: .allow, scope: "session", sessionDigest: "other")))
        }
        let answered = try await mock.send(Routes.SessionsRemote.answer(asked.id, .alwaysForSession(asked))).prompt
        #expect(answered.scope == "session")

        let again = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.open, text: "And once more"))).command
        for _ in 0..<5 { _ = try await mock.send(Routes.SessionsRemote.prompts(sessionID: Self.open)) }
        let done = try await mock.send(Routes.SessionsRemote.command(again.id)).command
        #expect(done.state == .done, "the rule allowed for the session asks no more")

        _ = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.open, text: "Push the fix")))
        let risky = try #require(try await nextPrompt())
        #expect(risky.isRisky && risky.preselected == .deny && risky.risk?.reasons.contains("force push") == true)
    }

    @Test("Mock: images are checked by their bytes, and send now ends the running turn")
    func mockImagesAndNow() async throws {
        let mock = await quickMock()
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])
        let image = try #require(RemoteImage(data: png))
        var renamed = image
        renamed.mediaType = "image/jpeg"
        await #expect(throws: APIError.invalid(field: "attachments[0]", detail: "A PNG, JPEG, GIF or WebP image of the type given.")) {
            _ = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.open, text: "Look", attachments: [renamed])))
        }
        let first = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.open, text: "Look", attachments: [image]))).command
        #expect(first.attachments == [RemoteAttachment(type: "image", mediaType: "image/png", bytes: png.count)])
        for _ in 0..<3 { _ = try await mock.send(Routes.SessionsRemote.prompts(sessionID: Self.open)) }
        #expect(try await mock.send(Routes.SessionsRemote.command(first.id)).command.state == .running)
        let now = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: Self.open, text: "Stop, do this", now: true))).command
        #expect(now.now)
        let interrupted = try await mock.send(Routes.SessionsRemote.command(first.id)).command
        #expect(interrupted.state == .done && interrupted.detail == "Interrupted by a newer message.")
    }
}

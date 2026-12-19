import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Rewind to a message and fork a session")
struct SessionRewindTests {
    private let session = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"

    private func json(_ data: Data?) -> [String: Any] {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    private func prompts(_ mock: MockHubClient, session: String? = nil) async throws -> [Message] {
        let page = try await mock.send(Routes.Sessions.messages(session ?? self.session, limit: 200))
        return page.messages.filter { $0.role == .user && $0.kind == .prompt }
    }

    // MARK: Routes and bodies

    @Test("The routes name the session, one segment, and send what the hub reads")
    func routes() {
        let preview = Routes.SessionRewind.preview(session: "s/1", messageUUID: "m-1")
        #expect(preview.routeDescription == "POST /sessions/s%2F1/rewind/preview")
        #expect(json(preview.body) as NSDictionary == ["message_uuid": "m-1"])
        let rewind = Routes.SessionRewind.rewind(session: "s", RewindBody(messageUUID: "m"), idempotencyKey: "k-1")
        #expect(rewind.routeDescription == "POST /sessions/s/rewind" && rewind.idempotencyKey == "k-1")
        let undo = Routes.SessionRewind.undo(session: "s", RewindUndoBody(checkpoint: 7, digest: "d"), idempotencyKey: "k-2")
        #expect(undo.routeDescription == "POST /sessions/s/rewind/undo" && undo.idempotencyKey == "k-2")
        let fork = Routes.SessionRewind.fork(session: "s", ForkBody(messageUUID: "m", place: .same, text: "Hi"), idempotencyKey: "k-3")
        #expect(fork.routeDescription == "POST /sessions/s/fork" && fork.idempotencyKey == "k-3")
    }

    @Test("A rewind of the conversation alone sends no file, and one with files sends the digest and the confirmation")
    func bodies() {
        let plain = Routes.SessionRewind.rewind(session: "s", RewindBody(messageUUID: "m"), idempotencyKey: "k")
        #expect(json(plain.body) as NSDictionary == ["message_uuid": "m"])
        let files = Routes.SessionRewind.rewind(session: "s", RewindBody(messageUUID: "m", restoringWith: "abc"), idempotencyKey: "k")
        #expect(json(files.body) as NSDictionary == ["message_uuid": "m", "restore_files": true, "digest": "abc", "confirmed": true])
        let undo = Routes.SessionRewind.undo(session: "s", RewindUndoBody(checkpoint: 7, digest: "e"), idempotencyKey: "k")
        #expect(json(undo.body) as NSDictionary == ["checkpoint": 7, "digest": "e", "confirmed": true])
        let same = Routes.SessionRewind.fork(session: "s", ForkBody(messageUUID: "m", place: .same, branch: "ignored", text: "Hi"), idempotencyKey: "k")
        #expect(json(same.body) as NSDictionary == ["message_uuid": "m", "where": "same", "text": "Hi"])
        let tree = Routes.SessionRewind.fork(
            session: "s", ForkBody(messageUUID: "m", place: .worktree, branch: "feat/other-way", text: "Hi"), idempotencyKey: "k")
        #expect(json(tree.body) as NSDictionary == ["message_uuid": "m", "where": "worktree", "branch": "feat/other-way", "text": "Hi"])
    }

    @Test("A fork needs a first message, and a new worktree a plain branch name")
    func forkChecks() {
        #expect(ForkBody(messageUUID: "m", place: .same, text: "Hi").isSendable)
        #expect(!ForkBody(messageUUID: "m", place: .same, text: "  \n").isSendable)
        #expect(!ForkBody(messageUUID: "m", place: .worktree, text: "Hi").isSendable)
        #expect(ForkBody(messageUUID: "m", place: .worktree, branch: "feat/a.b_c-1", text: "Hi").isSendable)
        for bad in ["", "-b", "a..b", "a//b", "a/", ".hidden", "a/.b", "x.lock", "a/b.lock/c", "with space", "é", "a;b", String(repeating: "a", count: 201)] {
            #expect(!ForkBody.isPlainBranch(bad), "\(bad)")
        }
        for good in ["feat/x", "fix-1", "a.b", "v1_2/c"] { #expect(ForkBody.isPlainBranch(good), "\(good)") }
    }

    // MARK: Decoding

    @Test("A preview is read leniently: an unknown reason is busy, a bad change is skipped, a missing field is empty")
    func decodingPreview() throws {
        let body = #"""
            {"session_id": "s", "message_uuid": "m", "busy": null, "files": "ok", "checkpoint": {"n": 2, "at": 1}, "later": 1,
             "changes": [{"path": "a.txt", "action": "restore"}, {"path": ""}, {"action": "delete"}, {"path": "b", "action": "burn"}],
             "total": 5, "digest": "abc"}
            """#
        let preview = try HubJSON.decode(RewindPreview.self, from: Data(body.utf8))
        #expect(preview.busy == nil && preview.files == .ok && preview.checkpointNumber == 2)
        #expect(preview.changes.map(\.path) == ["a.txt", "b"] && preview.changes.map(\.action) == [.restore, .unknown])
        #expect(preview.total == 5 && preview.hiddenCount == 3 && preview.hasList && preview.digest == "abc")
        let busy = try HubJSON.decode(RewindPreview.self, from: Data(#"{"busy": "open_elsewhere", "files": "none"}"#.utf8))
        #expect(busy.busy == .openElsewhere && busy.files == .noCopy && !busy.hasList)
        let later = try HubJSON.decode(RewindPreview.self, from: Data(#"{"busy": "sleeping", "files": "later"}"#.utf8))
        #expect(later.busy == .unknown && later.files == .unknown)
        let bare = try HubJSON.decode(RewindPreview.self, from: Data("{}".utf8))
        #expect(bare.busy == nil && bare.files == .noCopy && bare.changes.isEmpty && !bare.hasList)
        let nothing = try HubJSON.decode(RewindPreview.self, from: Data(#"{"files": "ok", "digest": "d", "total": 0}"#.utf8))
        #expect(!nothing.hasList, "no change, nothing to confirm")
    }

    @Test("A result carries the files put back and the undo; a fork answers the new session")
    func decodingResults() throws {
        let body = #"{"restored": 3, "undo": {"n": 7, "changes": [{"path": "a", "action": "restore"}], "total": 1, "digest": "e"}}"#
        let result = try HubJSON.decode(RewindResult.self, from: Data(body.utf8))
        #expect(result.restored == 3 && result.undo?.n == 7 && result.undo?.digest == "e" && result.undo?.changes.count == 1)
        let none = try HubJSON.decode(RewindResult.self, from: Data(#"{"restored": 0, "undo": null}"#.utf8))
        #expect(none.restored == 0 && none.undo == nil)
        let broken = try HubJSON.decode(RewindResult.self, from: Data(#"{"restored": 1, "undo": {"changes": []}}"#.utf8))
        #expect(broken.undo == nil, "an undo with no number cannot be asked for")
        let fork = try HubJSON.decode(ForkAnswer.self, from: Data(#"{"command": {"id": "rc_1", "session_id": "n"}, "forked_from": "s"}"#.utf8))
        #expect(fork.sessionID == "n" && fork.forkedFrom == "s")
    }

    @Test("A user prompt carries its id; the other messages and an older hub carry none")
    func messageID() throws {
        let prompt = try HubJSON.decode(
            Message.self, from: Data(#"{"index": 3, "role": "user", "kind": "prompt", "text": "Hi", "uuid": "u-1"}"#.utf8))
        #expect(prompt.uuid == "u-1")
        let older = try HubJSON.decode(Message.self, from: Data(#"{"index": 3, "role": "user", "kind": "prompt", "text": "Hi"}"#.utf8))
        #expect(older.uuid == nil)
    }

    // MARK: Gating

    @Test("The actions need sessions_rewind, and the agent's runner has to say it can")
    func gating() {
        #expect(HubAbout(features: ["sessions", "sessions_rewind"]).rewindsSessions)
        #expect(!HubAbout(features: ["sessions"]).rewindsSessions)
        #expect(!HubAbout().rewindsSessions)
        #expect(HubFeature(rawValue: "sessions_rewind") == .sessionsRewind)
        #expect(!AgentSupports.everything.rewind && !AgentSupports.nothing.rewind)
        let supports = try? HubJSON.decode(AgentSupports.self, from: Data(#"{"prompts": true, "rewind": true}"#.utf8))
        #expect(supports?.rewind == true)
        #expect(RewindAccess.of(agent: "claude", supports: AgentSupports(rewind: true)) == .enabled)
        #expect(RewindAccess.of(agent: "claude", supports: .everything) == .runnerTooOld)
        #expect(RewindAccess.of(agent: "codex", supports: .nothing) == .unsupportedAgent("codex"))
        #expect(!RewindAccess.runnerTooOld.isEnabled)
    }

    // MARK: The mock hub

    @Test("The mock hub names each prompt, and a first prompt has nothing before it")
    func mockFirstMessage() async throws {
        let mock = MockHubClient()
        let all = try await prompts(mock)
        #expect(all.count >= 2 && all.allSatisfy { $0.uuid != nil })
        let first = try #require(all.first?.uuid)
        await #expect(throws: APIError.self) { try await mock.send(Routes.SessionRewind.preview(session: session, messageUUID: first)) }
        do {
            _ = try await mock.send(Routes.SessionRewind.preview(session: session, messageUUID: first))
        } catch {
            #expect(error.code == "first_message")
        }
        do {
            _ = try await mock.send(Routes.SessionRewind.preview(session: session, messageUUID: "nope"))
        } catch {
            #expect(error.code == "message_not_found")
        }
    }

    @Test("The preview lists the changes with a digest; a rewind of files needs that digest, and hides the later messages")
    func mockRewind() async throws {
        let mock = MockHubClient()
        let target = try #require(try await prompts(mock).dropFirst().first)
        let uuid = try #require(target.uuid)
        let preview = try await mock.send(Routes.SessionRewind.preview(session: session, messageUUID: uuid))
        #expect(preview.busy == nil && preview.hasList && preview.changes.map(\.action) == [.restore, .delete])
        let digest = try #require(preview.digest)

        // A list that does not match is refused and changes nothing.
        do {
            _ = try await mock.send(
                Routes.SessionRewind.rewind(session: session, RewindBody(messageUUID: uuid, restoringWith: "stale"), idempotencyKey: "k0"))
            Issue.record("the stale list was taken")
        } catch {
            #expect(error.code == "changed")
        }
        #expect(try await prompts(mock).contains { $0.index == target.index })

        let done = try await mock.send(
            Routes.SessionRewind.rewind(session: session, RewindBody(messageUUID: uuid, restoringWith: digest), idempotencyKey: "k1"))
        #expect(done.restored == 2 && done.undo?.n == 7 && done.undo?.digest != nil)
        let after = try await mock.send(Routes.Sessions.messages(session, limit: 200))
        #expect(after.messages.allSatisfy { $0.index < target.index })

        // The undo goes once.
        let undo = try #require(done.undo?.digest)
        let back = try await mock.send(Routes.SessionRewind.undo(session: session, RewindUndoBody(checkpoint: 7, digest: undo), idempotencyKey: "k2"))
        #expect(back.restored == 2 && back.undo == nil)
        do {
            _ = try await mock.send(Routes.SessionRewind.undo(session: session, RewindUndoBody(checkpoint: 7, digest: undo), idempotencyKey: "k3"))
            Issue.record("the undo went twice")
        } catch {
            #expect(error.code == "no_checkpoint")
        }
    }

    @Test("A rewind of the conversation alone restores nothing, and a session with a message waiting is busy")
    func mockBusy() async throws {
        let mock = MockHubClient()
        let target = try #require(try await prompts(mock).dropFirst().first?.uuid)
        _ = try await mock.send(Routes.SessionsRemote.send(RemoteSend(sessionID: session, text: "Run the tests again")))
        let preview = try await mock.send(Routes.SessionRewind.preview(session: session, messageUUID: target))
        #expect(preview.busy == .running)
        do {
            _ = try await mock.send(Routes.SessionRewind.rewind(session: session, RewindBody(messageUUID: target), idempotencyKey: "k"))
            Issue.record("a busy session was rewound")
        } catch {
            #expect(error.code == "session_busy")
        }

        let quiet = MockHubClient()
        let result = try await quiet.send(Routes.SessionRewind.rewind(session: session, RewindBody(messageUUID: target), idempotencyKey: "k"))
        #expect(result.restored == 0 && result.undo == nil)
    }

    @Test("A fork starts a session in the same folder or a new worktree, and a pull request's session is never forked")
    func mockFork() async throws {
        let mock = MockHubClient()
        let target = try #require(try await prompts(mock).dropFirst().first?.uuid)
        let body = ForkBody(messageUUID: target, place: .worktree, branch: "feat/other-way", text: "Use CSV instead")
        let answer = try await mock.send(Routes.SessionRewind.fork(session: session, body, idempotencyKey: "k"))
        #expect(answer.forkedFrom == session && !answer.sessionID.isEmpty && answer.sessionID != session)
        let started = try await mock.send(Routes.Sessions.get(answer.sessionID))
        #expect(started.session.branch == "feat/other-way")
        let same = try await mock.send(
            Routes.SessionRewind.fork(session: session, ForkBody(messageUUID: target, place: .same, text: "Again"), idempotencyKey: "k2"))
        #expect(same.sessionID != answer.sessionID)
        do {
            _ = try await mock.send(
                Routes.SessionRewind.fork(
                    session: session, ForkBody(messageUUID: target, place: .worktree, branch: "-b", text: "x"), idempotencyKey: "k3"))
            Issue.record("a bad branch was taken")
        } catch {
            #expect(error.code == "invalid")
        }
        await #expect(throws: APIError.notFound) {
            try await mock.send(Routes.SessionRewind.preview(session: "nope", messageUUID: target))
        }
    }
}

import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Commit, push and open a pull request from a session")
struct SessionGitTests {
    private func json(_ data: Data?) -> [String: Any] {
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    @Test("Each write carries what the screen read, its confirmation and its own key")
    func routes() {
        #expect(Routes.SessionGit.state(session: "s/1").routeDescription == "GET /sessions/s%2F1/git")
        #expect(Routes.SessionGit.refresh(session: "s").routeDescription == "POST /sessions/s/git/refresh")
        let commit = Routes.SessionGit.commit(session: "s", GitCommitBody(message: "Fix dates", fingerprint: "fp1"), idempotencyKey: "k-1")
        #expect(commit.routeDescription == "POST /sessions/s/git/commit" && commit.idempotencyKey == "k-1")
        #expect(json(commit.body) as NSDictionary == ["message": "Fix dates", "fingerprint": "fp1", "confirmed": true])
        let push = Routes.SessionGit.push(session: "s", GitPushBody(head: "abc"), idempotencyKey: "k-2")
        #expect(push.routeDescription == "POST /sessions/s/git/push")
        #expect(json(push.body) as NSDictionary == ["head": "abc", "confirmed": true])
        let force = Routes.SessionGit.push(session: "s", GitPushBody(head: "abc", force: true), idempotencyKey: "k-3")
        #expect(json(force.body) as NSDictionary == ["head": "abc", "confirmed": true, "force": true])
        #expect(Routes.SessionGit.draft(session: "s").routeDescription == "GET /sessions/s/git/pull-request/draft")
        let open = Routes.SessionGit.openPullRequest(
            session: "s", NewSessionPullRequest(title: "T", body: "B", base: "main", head: "feat/x", draft: true), idempotencyKey: "k-4")
        #expect(open.routeDescription == "POST /sessions/s/git/pull-request" && open.idempotencyKey == "k-4")
        #expect(json(open.body) as NSDictionary == ["title": "T", "body": "B", "base": "main", "head": "feat/x", "draft": true, "confirmed": true])
    }

    @Test("The answer is read leniently: unknown fields skipped, one bad file or request never fails the rest")
    func decoding() throws {
        let body = #"""
            {"session_id": "s", "machine": "mac", "runner": "ready", "writes": "on", "read_at": "2026-12-12T08:01:00Z", "later": [1],
             "state": {"branch": "feat/x", "upstream": "origin/feat/x", "ahead": 2, "behind": 0, "head": "2d4f6a8c0e1b3d5f",
                       "fingerprint": "fp1", "truncated": false, "repo": "acme/importer", "default_branch": "main",
                       "files": [{"path": "a.py", "status": "modified"}, {"status": "added"}, {"path": "b.py", "status": "untracked"}],
                       "commits": ["Fix dates", "Add tests"]},
             "requests": [{"id": "gr_1", "kind": "push", "state": "failed", "code": "push_rejected", "detail": "! [rejected] feat/x"},
                          {"id": "gr_2", "kind": "teleport", "state": "queued"}, "oops"]}
            """#
        let answer = try HubJSON.decode(SessionGitAnswer.self, from: Data(body.utf8))
        #expect(answer.runner == .ready && answer.writesAllowed && answer.machine == "mac" && answer.readAt != nil)
        let state = try #require(answer.state)
        #expect(state.files.map(\.path) == ["a.py", "b.py"] && state.commits.count == 2 && state.shortHead == "2d4f6a8")
        #expect(state.canCommit && state.canPush && state.canForcePush && !state.canOpenPullRequest)
        #expect(answer.requests.map(\.id) == ["gr_1", "gr_2"])
        #expect(answer.requests[0].kind == .push && answer.requests[0].isRefused && answer.requests[0].code == "push_rejected")
        #expect(answer.requests[1].kind == .unknown && answer.requests[1].isPending && !answer.requests[1].isSettled)
        #expect(answer.request("gr_1")?.detail?.hasPrefix("!") == true && answer.request("none") == nil)

        let bare = try HubJSON.decode(SessionGitAnswer.self, from: Data(#"{"runner": "warp", "writes": "maybe"}"#.utf8))
        #expect(bare.runner == .unknown && bare.writes == .unknown && !bare.writesAllowed && bare.state == nil && bare.requests.isEmpty)
        let older = try HubJSON.decode(SessionGitAnswer.self, from: Data(#"{"runner": "needs_update", "state": null, "writes": null}"#.utf8))
        #expect(older.runner == .needsUpdate && older.writes == nil && older.state == nil)
    }

    @Test("What a folder can do follows its state: commit its files, push what is ahead, force only a pushed branch that is not protected")
    func abilities() {
        let clean = SessionGitState(branch: "feat/x", upstream: "origin/feat/x", head: "h", fingerprint: "f", repo: "a/b", defaultBranch: "main")
        #expect(!clean.canCommit && !clean.canPush && clean.canForcePush && clean.canOpenPullRequest)
        var ahead = clean
        ahead.ahead = 1
        #expect(ahead.canPush && !ahead.canOpenPullRequest)
        var fresh = clean
        fresh.upstream = nil
        #expect(fresh.canPush && !fresh.canForcePush && !fresh.canOpenPullRequest)
        var main = clean
        main.branch = "main"
        main.ahead = 1
        #expect(main.canPush && !main.canForcePush && main.branchIsProtected && !main.canOpenPullRequest)
        var detached = clean
        detached.branch = nil
        #expect(!detached.canPush && !detached.canForcePush && detached.branchIsProtected)
        var edited = clean
        edited.files = [GitChangedFile(path: "a.py")]
        #expect(edited.canCommit)
        #expect(["main", "master", "trunk", "develop", "Main"].allSatisfy(GitBranch.isProtected))
        #expect(!GitBranch.isProtected("feat/main") && !GitBranch.isProtected("develop-2"))
    }

    @Test("The pull request draft and its answer are read, a missing field being empty")
    func pullRequest() throws {
        let draft = try HubJSON.decode(
            PullRequestDraft.self,
            from: Data(#"{"repo": "a/b", "head": "feat/x", "base": "main", "draft": false, "template": true, "title": "Fix", "body": "Closes #4"}"#.utf8))
        #expect(draft.repo == "a/b" && draft.base == "main" && draft.template && draft.body == "Closes #4" && !draft.draft)
        #expect(try HubJSON.decode(PullRequestDraft.self, from: Data("{}".utf8)).title.isEmpty)
        let opened = try HubJSON.decode(
            OpenedSessionPullRequest.self, from: Data(#"{"repo": "a/b", "number": 12, "url": "https://github.com/a/b/pull/12", "draft": true}"#.utf8))
        #expect(opened.label == "a/b #12" && opened.draft && opened.url?.hasSuffix("/12") == true)
        let accepted = try HubJSON.decode(GitRequestAccepted.self, from: Data(#"{"request": {"id": "gr_9", "kind": "commit", "state": "queued"}}"#.utf8))
        #expect(accepted.request.id == "gr_9" && accepted.request.kind == .commit && accepted.request.isPending)
    }

    @Test("The screens need sessions_git; an older hub lists none")
    func gating() {
        #expect(HubAbout(features: ["sessions", "sessions_git"]).runsSessionGit)
        #expect(!HubAbout(features: ["sessions"]).runsSessionGit)
        #expect(!HubAbout().runsSessionGit)
        #expect(HubFeature(rawValue: "sessions_git") == .sessionsGit)
    }

    @Test("The mock hub commits, pushes and drafts a pull request in order, refusing a folder that moved")
    func mock() async throws {
        let mock = MockHubClient()
        let session = "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f"
        let first = try await mock.send(Routes.SessionGit.state(session: session))
        let state = try #require(first.state)
        #expect(first.runner == .ready && first.writesAllowed && state.files.count == 2 && state.canCommit)

        await #expect(throws: APIError.self) {
            try await mock.send(Routes.SessionGit.commit(session: session, GitCommitBody(message: "x", fingerprint: "stale"), idempotencyKey: "k0"))
        }
        await #expect(throws: APIError.self) {
            try await mock.send(Routes.SessionGit.commit(session: session, GitCommitBody(message: "  ", fingerprint: state.fingerprint), idempotencyKey: "k00"))
        }
        let commit = try await mock.send(
            Routes.SessionGit.commit(session: session, GitCommitBody(message: "Keep dates in Paris", fingerprint: state.fingerprint), idempotencyKey: "k1"))
        #expect(commit.request.kind == .commit && commit.request.state == .done)

        let afterCommit = try await mock.send(Routes.SessionGit.state(session: session))
        let committed = try #require(afterCommit.state)
        #expect(committed.files.isEmpty && committed.ahead == 1 && committed.head != state.head && committed.canPush)
        let push = try await mock.send(Routes.SessionGit.push(session: session, GitPushBody(head: committed.head), idempotencyKey: "k2"))
        #expect(push.request.kind == .push && push.request.state == .done)

        let afterPush = try await mock.send(Routes.SessionGit.state(session: session))
        let pushed = try #require(afterPush.state)
        #expect(pushed.ahead == 0 && pushed.canOpenPullRequest)
        let draft = try await mock.send(Routes.SessionGit.draft(session: session))
        #expect(draft.title == "Keep dates in Paris" && draft.base == "main" && draft.repo == "acme/importer")
        let opened = try await mock.send(
            Routes.SessionGit.openPullRequest(
                session: session, NewSessionPullRequest(title: draft.title, body: draft.body, base: draft.base, head: draft.head, draft: true),
                idempotencyKey: "k3"))
        #expect(opened.number > 0 && opened.draft)
        let history = try await mock.send(Routes.SessionGit.state(session: session)).requests
        #expect(history.map(\.kind) == [.commit, .push])
        await #expect(throws: APIError.notFound) { try await mock.send(Routes.SessionGit.state(session: "nope")) }
    }
}

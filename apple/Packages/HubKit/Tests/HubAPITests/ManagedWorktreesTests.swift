import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("Managing a computer's worktrees")
struct ManagedWorktreesTests {
    private static let json = #"""
        {"machine": "mac", "runner": "ready", "runner_version": "1.14", "manage": "on",
         "reported_at": "2026-12-14T10:00:00Z",
         "worktrees": [
           {"id": "wt_1", "repo": "widgets", "branch": "feat/a", "sessions": ["s1"], "size_bytes": 1250000000,
            "size_complete": true, "last_activity": "2026-12-14T09:00:00Z", "local": "uncommitted",
            "uncommitted": 2, "unpushed": 1, "ignored_files": 0, "prs": [{"state": "open"}]},
           {"id": "wt_2", "repo": "widgets", "branch": "feat/b", "local": "brand-new"},
           {"nope": 1}],
         "branches": [{"id": "br_1", "repo": "widgets", "branch": "feat/old", "commits": 3}, 7],
         "requests": [
           {"id": "wm_1", "kind": "remove", "target": "wt_9", "state": "done", "freed_bytes": 2000},
           {"id": "wm_2", "kind": "remove", "target": "wt_1", "state": "refused", "code": "needs_force",
            "lost": {"uncommitted": 2, "unpushed": 1, "ignored_files": 0}},
           {"id": "wm_3", "kind": "list", "state": "sent"}]}
        """#

    private func decoded() throws -> ManagedWorktrees {
        try HubJSON.decode(ManagedWorktrees.self, from: Data(Self.json.utf8))
    }

    @Test("A list reads each worktree's size, git state and what a removal would lose")
    func list() throws {
        let list = try decoded()
        #expect(list.runner == .ready && list.canAsk && list.manage == .on)
        #expect(list.reportedAt != nil)
        #expect(list.worktrees.map(\.id) == ["wt_1", "wt_2"])
        let first = try #require(list.worktrees.first)
        #expect(first.sizeBytes == 1_250_000_000 && first.sizeComplete)
        #expect(first.local == .uncommitted && !first.local.blocksRemoval)
        #expect(first.lost == WorktreeLost(uncommitted: 2, unpushed: 1, ignoredFiles: 0))
        #expect(first.sessions == ["s1"] && first.lastActivity != nil)
        #expect(list.worktrees.last?.local == .other && list.worktrees.last?.local.blocksRemoval == true)
        #expect(list.branches == [KeptBranch(id: "br_1", repo: "widgets", branch: "feat/old", commits: 3)])
    }

    @Test("Requests say how they went, and the disk freed adds up")
    func requests() throws {
        let list = try decoded()
        #expect(list.freedBytes == 2000)
        #expect(list.hasWaitingRequest)
        let refused = try #require(list.request(for: "wt_1"))
        #expect(refused.state == .refused && refused.state.isFailure && refused.code == "needs_force")
        #expect(refused.lost?.unpushed == 1)
        #expect(list.request(for: "wt_404") == nil)
    }

    @Test("A runner or a state this app does not know reads as other, never as a failure")
    func lenient() throws {
        let list = try HubJSON.decode(
            ManagedWorktrees.self, from: Data(#"{"runner": "later", "requests": [{"id": "x", "state": "odd"}]}"#.utf8))
        #expect(list.runner == .other && !list.canAsk)
        #expect(list.requests.first?.state == .other)
        #expect(list.worktrees.isEmpty && list.manage == nil)
    }

    @Test("The routes name the worktree by id and never send a path; a forced removal says so")
    func routes() throws {
        let plain = Routes.Worktrees.remove(machine: "mac", worktree: "wt_1", force: false)
        #expect(plain.path == "/sessions/computers/mac/worktrees/wt_1/remove")
        #expect(try #require(plain.body).count > 0)
        #expect(String(decoding: try #require(plain.body), as: UTF8.self) == #"{"confirmed":true}"#)
        let forced = Routes.Worktrees.remove(machine: "mac", worktree: "wt_1", force: true)
        #expect(String(decoding: try #require(forced.body), as: UTF8.self).contains(#""force":true"#))
        #expect(Routes.Worktrees.deleteBranch(machine: "mac", branch: "br_1").path == "/sessions/computers/mac/branches/br_1/delete")
        #expect(Routes.Worktrees.list(machine: "mac").path == "/sessions/computers/mac/worktrees")
        #expect(Routes.Worktrees.refresh(machine: "mac").path.hasSuffix("/worktrees/refresh"))
    }

    @Test("The list needs sessions_worktrees; an older hub lists none")
    func feature() {
        #expect(HubAbout(features: ["sessions", "sessions_worktrees"]).managesWorktrees)
        #expect(!HubAbout(features: ["sessions", "sessions_changes"]).managesWorktrees)
        #expect(HubFeature(rawValue: "sessions_worktrees") == .sessionsWorktrees)
    }
}

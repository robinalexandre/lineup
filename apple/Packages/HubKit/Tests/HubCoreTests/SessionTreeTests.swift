import Foundation
import Testing

@testable import HubCore

struct SessionTreeTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(
        _ id: String, on machine: String = "mac", repo: String? = "widgets", worktree: String? = nil,
        branch: String? = "main", minutesAgo: Double = 0, state: String? = nil
    ) -> SessionSummary {
        SessionSummary(
            id: id, machine: machine, repo: repo, worktree: worktree, branch: branch,
            lastAt: start.addingTimeInterval(-minutesAgo * 60), state: state)
    }

    @Test func groupsByComputerThenRepoThenCheckout() {
        let sessions = [
            session("a", branch: "main", minutesAgo: 1),
            session("b", worktree: "hub-app", branch: "feat/x", minutesAgo: 2),
            session("c", branch: "main", minutesAgo: 3),
            session("d", repo: "shop-api", minutesAgo: 4),
            session("e", on: "windows", repo: nil, branch: nil, minutesAgo: 5),
        ]
        let tree = SessionTree(sessions) { $0.workStatus }
        #expect(tree.computers.map(\.machine) == ["mac", "windows"])
        let mac = tree.computers[0]
        #expect(mac.repos.map(\.repo) == ["widgets", "shop-api"])
        #expect(mac.repos[0].branches.map(\.branch) == ["main", "feat/x"])
        #expect(mac.repos[0].branches[0].sessions.map(\.id) == ["a", "c"], "a checkout keeps the list's order")
        #expect(mac.repos[0].branches[1].worktree == "hub-app")
        #expect(tree.computers[1].repos.map(\.repo) == [nil], "outside a repository is its own group")
        #expect(Set(tree.computers.flatMap(\.sessions).map(\.id)) == Set(sessions.map(\.id)))
    }

    @Test func whatNeedsAHandComesFirstAtEveryLevel() {
        let sessions = [
            session("recent", minutesAgo: 1),
            session("running", repo: "shop-api", minutesAgo: 30, state: "running"),
            session("waiting", on: "windows", branch: "fix/y", minutesAgo: 90, state: "waiting"),
            session("old", on: "windows", branch: "main", minutesAgo: 2),
        ]
        let tree = SessionTree(sessions) { $0.workStatus }
        #expect(tree.computers.map(\.machine) == ["windows", "mac"])
        #expect(tree.computers[0].repos[0].branches.map(\.branch) == ["fix/y", "main"])
        #expect(tree.computers[0].repos[0].branches[0].status == .needsYou)
        #expect(tree.computers[1].repos.map(\.repo) == ["shop-api", "widgets"], "working before idle, whatever the age")
    }

    @Test func whatWaitsForTheUserComesFirstAndOnlyOnce() {
        var pinned = session("pinned", minutesAgo: 1)
        pinned.pinned = true
        var pinnedWaiting = session("pinned-waiting", minutesAgo: 2, state: "waiting")
        pinnedWaiting.pinned = true
        var archived = session("archived", minutesAgo: 3, state: "waiting")
        archived.archived = true
        let sessions = [
            session("cut", minutesAgo: 0, state: "cut"), pinned, pinnedWaiting, archived,
            session("running", minutesAgo: 4, state: "running"), session("asks", on: "windows", minutesAgo: 9, state: "waiting"),
        ]
        let sections = SessionSections(sessions, archivedOnly: false) { $0.workStatus }
        #expect(sections.waiting.map(\.id) == ["pinned-waiting", "asks", "cut"], "a question before a failure")
        #expect(sections.pinned.map(\.id) == ["pinned"])
        #expect(sections.tree.computers.flatMap(\.sessions).map(\.id) == ["running"])
        #expect(sections.visibleSessions(SessionFolds()).map(\.id) == ["pinned-waiting", "asks", "cut", "pinned", "running"])
        let old = SessionSections(sessions, archivedOnly: true) { $0.workStatus }
        #expect(old.waiting.isEmpty && old.pinned.isEmpty)
        #expect(old.visibleSessions(SessionFolds()).map(\.id) == ["archived"])
    }

    @Test func theStatusComesFromTheCaller() {
        let tree = SessionTree([session("a"), session("b", branch: "feat/x")]) { $0.id == "b" ? .failed : .idle }
        #expect(tree.computers[0].repos[0].branches.map(\.status) == [.failed, .idle])
    }

    @Test func subAgentsNestUnderTheOneThatLaunchedThem() {
        let agents = [
            SessionAgent(stream: "a", state: .done),
            SessionAgent(stream: "b", state: .working),
            SessionAgent(stream: "c", state: .failed, parent: "b"),
            SessionAgent(stream: "d", parent: "gone"),
            SessionAgent(stream: "e", parent: "c"),
        ]
        let tree = SessionAgentNode.tree(agents)
        #expect(tree.map(\.id) == ["a", "b", "d"])
        #expect(tree[1].flattened.map(\.id) == ["b", "c", "e"])
        #expect(tree[1].flattened.map(\.depth) == [0, 1, 2])
        #expect(agents.overallStatus == .working)
        #expect(agents.count(.idle) == 2)

        let loop = [SessionAgent(stream: "x", parent: "y"), SessionAgent(stream: "y", parent: "x")]
        #expect(SessionAgentNode.tree(loop).map(\.id) == ["x", "y"], "a cycle is listed flat, never lost")
    }

    @Test func theClaudeAppLinkIsAnHTTPSLinkOnClaudeAIOrNothing() {
        func link(_ raw: String?) -> String? {
            SessionSummary(id: "a", machine: "mac", remoteControlURL: raw).claudeAppURL?.absoluteString
        }
        #expect(link("https://claude.ai/code/session_01Fake") == "https://claude.ai/code/session_01Fake")
        #expect(link(nil) == nil)
        #expect(link("http://claude.ai/code/x") == nil)
        #expect(link("https://claude.ai.evil.example/code/x") == nil)
        #expect(link("https://claude.ai@evil.example/code/x") == nil)
        #expect(link("javascript:alert(1)") == nil)
        #expect(link("not a link") == nil)
    }

    @Test func anOlderHubSendsNoStateAndANewerOneAStateWeDoNotKnow() throws {
        let decoder = JSONDecoder()
        let old = try decoder.decode(SessionAgent.self, from: Data(#"{"stream":"agent-1","messages":2}"#.utf8))
        #expect(old.state == nil)
        #expect(old.workStatus == .idle)
        let newer = try decoder.decode(
            SessionAgent.self, from: Data(#"{"stream":"agent-1","messages":2,"state":"paused","parent":null,"activity":"Bash: ls"}"#.utf8))
        #expect(newer.state == .unknown)
        #expect(newer.workStatus == .idle)
        #expect(newer.activity == "Bash: ls")
        #expect([SessionAgent(stream: "a", state: .done)].overallStatus == .done)
    }

    @Test("A folded group hides its sessions, at every level, and is remembered")
    func folds() {
        let sessions = [
            SessionSummary(id: "a", machine: "mac", repo: "widgets", branch: "main"),
            SessionSummary(id: "b", machine: "mac", repo: "widgets", branch: "fix"),
            SessionSummary(id: "c", machine: "mac", repo: "lineup", branch: "main"),
            SessionSummary(id: "d", machine: "windows", repo: "widgets", branch: "main"),
        ]
        let tree = SessionTree(sessions) { $0.id == "b" ? .needsYou : .idle }
        func shown(_ folds: SessionFolds) -> Set<String> { Set(tree.visibleSessions(folds).map(\.id)) }
        let mac = tree.computers.first { $0.machine == "mac" }!
        let widgets = mac.repos.first { $0.repo == "widgets" }!
        #expect(mac.status == .needsYou && widgets.status == .needsYou)

        var folds = SessionFolds()
        #expect(shown(folds) == ["a", "b", "c", "d"])
        folds.toggle(.branch(widgets.branches.first { $0.branch == "fix" }!.id))
        #expect(shown(folds) == ["a", "c", "d"])
        folds.toggle(.repo(widgets.id))
        #expect(shown(folds) == ["c", "d"])
        folds.toggle(.computer(mac.id))
        #expect(shown(folds) == ["d"])
        #expect(SessionFolds(rawValue: folds.rawValue) == folds)
        folds.toggle(.computer(mac.id))
        folds.toggle(.repo(widgets.id))
        #expect(shown(folds) == ["a", "c", "d"], "a branch folded before stays folded")
    }
}

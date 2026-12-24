import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A pull request's viewed files, merge queue, stack and threads resolved after a push")
struct PullRequestReviewTests {
    private func json(_ data: Data?) -> NSDictionary {
        guard let data else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? NSDictionary ?? [:]
    }

    @Test("Viewed files: a read, and a POST at the head shown with one key")
    func viewedRoutes() throws {
        let read = Routes.Dev.viewed(pr: "p")
        #expect(read.routeDescription == "GET /dev/prs/p/viewed" && read.body == nil)
        let write = Routes.Dev.setViewed(pr: "p", PullRequestViewedRequest(head: "h", paths: ["a.py", "b/c.md"], viewed: true))
        #expect(write.routeDescription == "POST /dev/prs/p/viewed")
        #expect(json(write.body) == ["head": "h", "paths": ["a.py", "b/c.md"], "viewed": true])
        #expect(write.idempotencyKey?.isEmpty == false)
        #expect(Routes.Dev.setViewed(pr: "p", PullRequestViewedRequest(head: "h", paths: ["a"], viewed: false), idempotencyKey: "k").idempotencyKey == "k")

        let listing = try HubJSON.decode(PullRequestViewedFiles.self, from: Data(#"{"head": "h", "viewed": ["a.py", "b.py"], "truncated": true, "x": 1}"#.utf8))
        #expect(listing.contains("a.py") && !listing.contains("c.py") && listing.truncated)
        #expect(try HubJSON.decode(PullRequestViewedFiles.self, from: Data("{}".utf8)).viewed.isEmpty)
        let answer = try HubJSON.decode(PullRequestViewedResponse.self, from: Data(#"{"head": "h", "viewed": ["a.py"], "changed": 1}"#.utf8))
        #expect(answer.viewed == ["a.py"] && answer.changed == 1)
    }

    @Test("The merge queue is offered only where the repository has one and the PR is not in it")
    func mergeQueue() throws {
        let body = #"{"head": "h", "base": "main", "available": true, "in_queue": false, "position": null, "state": null}"#
        let queue = try HubJSON.decode(PullRequestMergeQueue.self, from: Data(body.utf8))
        #expect(queue.base == "main" && queue.canJoin && queue.position == nil)
        let queued = try HubJSON.decode(
            PullRequestMergeQueue.self, from: Data(#"{"available": true, "in_queue": true, "position": 2, "state": "QUEUED"}"#.utf8))
        #expect(!queued.canJoin && queued.inQueue && queued.position == 2 && queued.state == "QUEUED")
        // No queue, or an older answer: nothing to offer.
        #expect(try !HubJSON.decode(PullRequestMergeQueue.self, from: Data(#"{"available": false}"#.utf8)).canJoin)
        #expect(try !HubJSON.decode(PullRequestMergeQueue.self, from: Data("{}".utf8)).canJoin)

        #expect(Routes.Dev.mergeQueue(pr: "p").routeDescription == "GET /dev/prs/p/merge-queue")
        let write = Routes.Dev.setMergeQueue(pr: "p", PullRequestMergeQueueRequest(head: "h", enqueued: true))
        #expect(write.routeDescription == "POST /dev/prs/p/merge-queue")
        #expect(json(write.body) == ["head": "h", "enqueued": true] && write.idempotencyKey?.isEmpty == false)
    }

    @Test("A stack is read leniently, root first, with the PR the hub follows linked")
    func stack() throws {
        let body = #"""
            {"stack": [
               {"number": 411, "title": "Base", "state": "merged", "draft": false, "url": "https://github.com/o/r/pull/411",
                "head": "feat/one", "base": "main", "id": null, "current": false, "parent": null, "depth": 0},
               {"number": 412, "title": "This", "state": "open", "draft": true, "url": "https://github.com/o/r/pull/412",
                "head": "feat/two", "base": "feat/one", "id": "widgets-412-ab12cd34", "current": true, "parent": 411, "depth": 1},
               {"number": 413, "state": "a_new_state", "parent": 412, "depth": 2},
               {"title": "no number"}
             ], "forks": true, "cycle": false, "truncated": false, "base_gone": true}
            """#
        let stack = try HubJSON.decode(PullRequestStack.self, from: Data(body.utf8))
        #expect(stack.members.map(\.number) == [411, 412, 413] && stack.isStacked)
        #expect(stack.members[0].state == .merged && stack.members[0].hubID == nil)
        #expect(stack.members[1].isCurrent && stack.members[1].hubID == "widgets-412-ab12cd34" && stack.members[1].draft)
        #expect(stack.members[2].state == .unknown && stack.members[2].parent == 412 && stack.members[2].depth == 2)
        #expect(stack.forks && !stack.cycle && stack.baseGone)
        #expect(try !HubJSON.decode(PullRequestStack.self, from: Data("{}".utf8)).isStacked)
        #expect(Routes.Dev.stack(pr: "p").routeDescription == "GET /dev/prs/p/stack")
    }

    @Test("Opening a PR on top sends only what is set, with one key")
    func openOnTop() throws {
        let plain = Routes.Dev.openOnTop(pr: "p", StackOnTopRequest(head: "h", branch: "feat/next", title: "Next"))
        #expect(plain.routeDescription == "POST /dev/prs/p/stack" && plain.idempotencyKey?.isEmpty == false)
        #expect(json(plain.body) == ["head": "h", "branch": "feat/next", "title": "Next"])
        let full = Routes.Dev.openOnTop(
            pr: "p", StackOnTopRequest(head: "h", branch: "b", title: "T", description: "Why.", draft: true), idempotencyKey: "k")
        #expect(json(full.body) == ["head": "h", "branch": "b", "title": "T", "description": "Why.", "draft": true])
        #expect(full.idempotencyKey == "k")
        let made = try HubJSON.decode(StackOnTopResponse.self, from: Data(#"{"pull": {"number": 500, "title": "T", "state": "open"}}"#.utf8))
        #expect(made.pull.number == 500)
    }

    @Test("A branch name is checked as the hub checks it")
    func branchNames() {
        for good in ["feat/next", "a", "fix_1.2-x", "release/1.0"] { #expect(StackOnTopLimits.isValid(branch: good), "\(good)") }
        for bad in ["", "-x", "/x", "x/", "a..b", "a//b", "x.lock", "x.", "a b", "é", String(repeating: "a", count: 201)] {
            #expect(!StackOnTopLimits.isValid(branch: bad), "\(bad)")
        }
    }

    @Test("Threads resolved after a push: the states, the opt-in POST and its answer")
    func threads() throws {
        let body = #"""
            {"head": "h", "threads": [{"comment": "review/7", "resolved": false, "after_push": true},
                                       {"comment": "review/9", "resolved": true}, {"nope": 1}]}
            """#
        let states = try HubJSON.decode(PullRequestThreadStates.self, from: Data(body.utf8))
        #expect(states.threads.map(\.comment) == ["review/7", "review/9"])
        #expect(states.state(of: "review/7")?.afterPush == true && states.state(of: "review/9")?.resolved == true)
        #expect(states.state(of: "review/1") == nil)
        #expect(Routes.Dev.threads(pr: "p").routeDescription == "GET /dev/prs/p/threads")

        let write = Routes.Dev.resolveAfterPush(pr: "p", ResolveAfterPushRequest(head: "h", comments: ["review/7"], enabled: true))
        #expect(write.routeDescription == "POST /dev/prs/p/threads/resolve-after-push")
        #expect(json(write.body) == ["head": "h", "comments": ["review/7"], "enabled": true])
        #expect(write.idempotencyKey?.isEmpty == false)
        let answer = try HubJSON.decode(
            ResolveAfterPushResponse.self, from: Data(#"{"pending": [{"comment": "review/7", "head": "h", "added": "x"}, {"z": 1}]}"#.utf8))
        #expect(answer.pending.map(\.comment) == ["review/7"])
    }

    @Test("A merge before the rules are met: what is missing, sent back at the head shown")
    func forceMerge() throws {
        let body = #"""
            {"head": "h", "base": "main", "available": true, "reason": null, "bypass": true,
             "unmet": [{"code": "checks_failed", "names": ["build"], "count": 3}, {"code": "a_new_rule"}]}
            """#
        let force = try HubJSON.decode(PullRequestForceMerge.self, from: Data(body.utf8))
        #expect(force.available && force.bypass && force.base == "main" && force.reason == nil)
        #expect(force.unmet.map(\.code) == ["checks_failed", "a_new_rule"] && force.unmet.map(\.unnamed) == [2, 0])
        #expect(try !HubJSON.decode(PullRequestForceMerge.self, from: Data(#"{"available": true}"#.utf8)).available)

        #expect(Routes.Dev.forceMerge(pr: "p").routeDescription == "GET /dev/prs/p/force-merge")
        let write = Routes.Dev.forceMerge(pr: "p", PullRequestForceMergeRequest(force))
        #expect(write.routeDescription == "POST /dev/prs/p/force-merge" && write.idempotencyKey?.isEmpty == false)
        #expect(json(write.body) == ["head": "h", "unmet": ["checks_failed", "a_new_rule"], "confirmed": true])

        #expect(HubAbout(features: ["dev", "dev_pr_actions", "dev_force_merge"]).forcesMerges)
        #expect(!HubAbout(features: ["dev", "dev_pr_actions"]).forcesMerges)
        #expect(HubFeature(rawValue: "dev_force_merge") == .devForceMerge)
    }

    @Test("Each feature is a name on top of the PR actions; an older hub lists none of them")
    func gating() {
        let all = ["dev", "dev_pr_actions", "dev_pr_viewed", "dev_merge_queue", "dev_pr_stacks", "dev_thread_resolve"]
        let about = HubAbout(features: all)
        #expect(about.marksFilesViewed && about.queuesPullRequests && about.stacksPullRequests && about.resolvesThreadsAfterPush)
        let older = HubAbout(features: ["dev", "dev_pr_actions", "dev_pr_manage"])
        #expect(!older.marksFilesViewed && !older.queuesPullRequests && !older.stacksPullRequests && !older.resolvesThreadsAfterPush)
        // Without the PR actions, none of them counts.
        let bare = HubAbout(features: ["dev", "dev_pr_viewed", "dev_merge_queue", "dev_pr_stacks", "dev_thread_resolve"])
        #expect(!bare.marksFilesViewed && !bare.queuesPullRequests && !bare.stacksPullRequests && !bare.resolvesThreadsAfterPush)
        #expect(!HubAbout().marksFilesViewed)
        #expect(HubFeature(rawValue: "dev_pr_viewed") == .devPrViewed && HubFeature(rawValue: "dev_merge_queue") == .devMergeQueue)
        #expect(HubFeature(rawValue: "dev_pr_stacks") == .devPrStacks && HubFeature(rawValue: "dev_thread_resolve") == .devThreadResolve)
    }
}

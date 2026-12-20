import Foundation
import HubCore
import Testing

@testable import HubAPI

@Suite("A pull request's conversation and its actions")
struct PullRequestConversationTests {
    private func json(_ data: Data?) -> NSDictionary {
        guard let data else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? NSDictionary ?? [:]
    }

    @Test("The conversation is a read of one PR, its id one segment")
    func route() {
        let endpoint = Routes.Dev.conversation(pr: "widgets-412-ab12cd34")
        #expect(endpoint.routeDescription == "GET /dev/prs/widgets-412-ab12cd34/conversation")
        #expect(endpoint.body == nil && endpoint.idempotencyKey == nil)
    }

    @Test("The answer is read leniently: unknown values fall back, missing fields take their defaults")
    func decoding() throws {
        let body = #"""
            {"head": "3f9c0123456789abcdef0123456789abcdef0123", "state": "open", "draft": true, "author": "ana",
             "me": null, "can_act": true, "truncated": false, "fetched": "2026-12-12T10:00:00Z", "later": {"x": 1},
             "comments": [
               {"id": "issue/1", "kind": "issue", "author": "jane", "bot": false, "text": "Looks good", "at": "2026-12-12T09:00:00Z",
                "url": "https://github.com/o/r/pull/1#issuecomment-1", "file": null, "line": null, "start_line": null, "side": null,
                "reply_to": null, "outdated": false, "reactions": {"+1": 2, "heart": 1, "a_new_one": 3, "eyes": 0}},
               {"id": "review/7", "kind": "review", "author": "dependabot[bot]", "bot": true, "text": "Why?", "at": null,
                "file": "src/a.py", "line": 12, "start_line": 10, "side": "LEFT", "reply_to": null, "outdated": true},
               {"id": "review/8", "kind": "a_new_kind", "author": "ana", "text": "Because.", "side": "BOTH", "reply_to": "review/7"},
               {"no_id": true}
             ]}
            """#
        let talk = try HubJSON.decode(PullRequestConversation.self, from: Data(body.utf8))
        #expect(talk.head.hasPrefix("3f9c") && talk.shortHead == "3f9c012" && talk.state == .open && talk.draft)
        #expect(talk.author == "ana" && talk.me == nil && talk.canAct && !talk.truncated && talk.fetched != nil)
        #expect(talk.comments.map(\.id) == ["issue/1", "review/7", "review/8"])
        let first = talk.comments[0]
        #expect(first.kind == .issue && first.at != nil && first.url != nil && first.file == nil && first.side == nil)
        #expect(first.reactions == ["+1": 2, "heart": 1, "a_new_one": 3])
        #expect(first.shownReactions.map(\.reaction) == [.thumbsUp, .heart] && first.count(.thumbsUp) == 2)
        let review = talk.comments[1]
        #expect(review.bot && review.file == "src/a.py" && review.line == 12 && review.startLine == 10)
        #expect(review.side == .left && review.outdated && review.at == nil && review.reactions.isEmpty)
        let reply = talk.comments[2]
        #expect(reply.kind == .unknown && reply.side == nil && reply.replyTo == "review/7" && !reply.bot)
        #expect(talk.actsOnOpenPR && !talk.canReopen)

        let bare = try HubJSON.decode(PullRequestConversation.self, from: Data(#"{"state": "reopened_later", "can_act": true}"#.utf8))
        #expect(bare.head.isEmpty && bare.state == .unknown && !bare.draft && bare.comments.isEmpty)
        // No head to send back: nothing can be done.
        #expect(!bare.canAct && !bare.actsOnOpenPR)

        let closed = try HubJSON.decode(PullRequestConversation.self, from: Data(#"{"head": "abc", "state": "closed", "can_act": true}"#.utf8))
        #expect(closed.canReopen && !closed.actsOnOpenPR)
        let readOnly = try HubJSON.decode(PullRequestConversation.self, from: Data(#"{"head": "abc", "state": "open"}"#.utf8))
        #expect(!readOnly.canAct && !readOnly.actsOnOpenPR)
    }

    @Test("A review thread is its first comment and the replies naming it; conversation comments stand alone")
    func grouping() {
        let comments = [
            PullRequestComment(id: "issue/1", kind: .issue),
            PullRequestComment(id: "review/7", kind: .review, file: "a.py", line: 3),
            PullRequestComment(id: "issue/2", kind: .issue),
            PullRequestComment(id: "review/8", kind: .review, replyTo: "review/7"),
            PullRequestComment(id: "review/9", kind: .review, file: "b.py", line: 1),
            PullRequestComment(id: "review/10", kind: .review, replyTo: "review/7"),
            // Its thread was left out of the list: it stands alone.
            PullRequestComment(id: "review/12", kind: .review, replyTo: "review/11"),
            // It names a reply: it joins that reply's thread.
            PullRequestComment(id: "review/13", kind: .review, replyTo: "review/8"),
        ]
        let threads = PullRequestThread.group(comments)
        #expect(threads.map(\.id) == ["issue/1", "review/7", "issue/2", "review/9", "review/12"])
        #expect(threads[1].comments.map(\.id) == ["review/7", "review/8", "review/10", "review/13"])
        #expect(threads.map(\.isReview) == [false, true, false, true, true])
        #expect(PullRequestThread.group([]).isEmpty)
        #expect(PullRequestConversation(head: "h", comments: comments).threads == threads)
    }

    @Test("A comment carries the head and only what its target names")
    func commentBodies() {
        let conversation = Routes.Dev.comment(pr: "p", PullRequestCommentTarget.conversation.request(head: "h1", text: "Thanks"))
        #expect(conversation.routeDescription == "POST /dev/prs/p/comments")
        #expect(json(conversation.body) == ["head": "h1", "text": "Thanks"])
        #expect(conversation.idempotencyKey?.isEmpty == false)

        let reply = Routes.Dev.comment(
            pr: "p", PullRequestCommentTarget.reply(to: "review/7").request(head: "h1", text: "Done"), idempotencyKey: "k-1")
        #expect(json(reply.body) == ["head": "h1", "text": "Done", "reply_to": "review/7"])
        #expect(reply.idempotencyKey == "k-1")

        let line = Routes.Dev.comment(
            pr: "p", PullRequestCommentTarget.line(path: "src/a.py", line: 12, side: .left).request(head: "h2", text: "Gone?"))
        #expect(json(line.body) == ["head": "h2", "text": "Gone?", "path": "src/a.py", "line": 12, "side": "LEFT"])
    }

    @Test("A diff line is commented on its new number, a removed line on its old number on the left")
    func lineTargets() {
        let lines = DiffHunk(index: 0, oldStart: 10, oldLines: 2, newStart: 20, newLines: 2, lines: [" a", "-b", "+B", "\\ x"])
            .numberedLines
        #expect(PullRequestCommentTarget.line(lines[0], path: "f") == .line(path: "f", line: 20, side: .right))
        #expect(PullRequestCommentTarget.line(lines[1], path: "f") == .line(path: "f", line: 11, side: .left))
        #expect(PullRequestCommentTarget.line(lines[2], path: "f") == .line(path: "f", line: 21, side: .right))
        #expect(PullRequestCommentTarget.line(lines[3], path: "f") == nil)
    }

    @Test("A long comment is cut at 10 000 scalars, as the hub counts")
    func clipping() {
        #expect(PullRequestCommentLimits.clip("short") == "short")
        #expect(PullRequestCommentLimits.clip(String(repeating: "é", count: 12_000)).unicodeScalars.count == 10_000)
    }

    @Test("A reaction, ready or draft, close or reopen each carry the head and a key")
    func actionBodies() throws {
        let react = Routes.Dev.react(pr: "p", PullRequestReactionRequest(head: "h", on: PullRequestReactionRequest.onPullRequest, content: .thumbsUp))
        #expect(react.routeDescription == "POST /dev/prs/p/reactions")
        #expect(json(react.body) == ["head": "h", "on": "pr", "content": "+1"])
        #expect(react.idempotencyKey?.isEmpty == false)
        let onComment = Routes.Dev.react(pr: "p", PullRequestReactionRequest(head: "h", on: "review/7", content: .eyes), idempotencyKey: "k")
        #expect(json(onComment.body) == ["head": "h", "on": "review/7", "content": "eyes"] && onComment.idempotencyKey == "k")
        #expect(PullRequestReaction.allCases.map(\.rawValue) == ["+1", "-1", "laugh", "confused", "heart", "hooray", "rocket", "eyes"])

        let ready = Routes.Dev.ready(pr: "p", PullRequestReadyRequest(head: "h", draft: false))
        #expect(ready.routeDescription == "POST /dev/prs/p/ready")
        #expect(json(ready.body) == ["head": "h", "draft": false] && ready.idempotencyKey?.isEmpty == false)
        #expect(json(Routes.Dev.ready(pr: "p", PullRequestReadyRequest(head: "h", draft: true)).body) == ["head": "h", "draft": true])

        let close = Routes.Dev.state(pr: "p", PullRequestStateRequest(head: "h", state: .closed))
        #expect(close.routeDescription == "POST /dev/prs/p/state")
        #expect(json(close.body) == ["head": "h", "state": "closed"] && close.idempotencyKey?.isEmpty == false)
        #expect(json(Routes.Dev.state(pr: "p", PullRequestStateRequest(head: "h", state: .open)).body) == ["head": "h", "state": "open"])
    }

    @Test("Auto-merge is one POST naming the head shown; the conversation says whether it is on")
    func autoMerge() throws {
        let on = Routes.Dev.autoMerge(pr: "p", PullRequestAutoMergeRequest(head: "h", enabled: true))
        #expect(on.routeDescription == "POST /dev/prs/p/auto-merge")
        #expect(json(on.body) == ["head": "h", "enabled": true] && on.idempotencyKey?.isEmpty == false)
        #expect(json(Routes.Dev.autoMerge(pr: "p", PullRequestAutoMergeRequest(head: "h", enabled: false)).body) == ["head": "h", "enabled": false])

        let talk = try HubJSON.decode(PullRequestConversation.self, from: Data(#"{"head": "abc", "state": "open", "auto_merge": true}"#.utf8))
        #expect(talk.autoMerge)
        // An older hub says nothing of it.
        let older = try HubJSON.decode(PullRequestConversation.self, from: Data(#"{"head": "abc", "state": "open"}"#.utf8))
        #expect(!older.autoMerge)

        #expect(HubAbout(features: ["dev", "dev_pr_actions", "dev_auto_merge"]).togglesAutoMerge)
        #expect(!HubAbout(features: ["dev", "dev_pr_actions"]).togglesAutoMerge)
        #expect(!HubAbout(features: ["dev", "dev_auto_merge"]).togglesAutoMerge)
        #expect(HubFeature(rawValue: "dev_auto_merge") == .devAutoMerge)
    }

    @Test("Threads can be listed by their latest comment, the newest first; a tie keeps the order they started in")
    func newestFirst() {
        let comments = [
            PullRequestComment(id: "review/1", kind: .review),
            PullRequestComment(id: "review/2", kind: .review),
            PullRequestComment(id: "review/3", kind: .review, replyTo: "review/1"),
            PullRequestComment(id: "issue/4", kind: .issue),
        ]
        let threads = PullRequestThread.group(comments)
        #expect(threads.map(\.id) == ["review/1", "review/2", "issue/4"])
        #expect(PullRequestThread.newestFirst(threads, of: comments).map(\.id) == ["issue/4", "review/1", "review/2"])
        #expect(PullRequestThread.newestFirst([], of: []).isEmpty)
    }

    @Test("The comment answer is read leniently")
    func commentAnswer() throws {
        let posted = try HubJSON.decode(
            PullRequestCommentResponse.self, from: Data(#"{"comment": {"id": "review/9", "kind": "review", "text": "ok"}}"#.utf8))
        #expect(posted.comment?.id == "review/9")
        #expect(try HubJSON.decode(PullRequestCommentResponse.self, from: Data(#"{"comment": {"x": 1}}"#.utf8)).comment == nil)
        #expect(try HubJSON.decode(PullRequestCommentResponse.self, from: Data("{}".utf8)).comment == nil)
    }

    @Test("Only a hub that lists dev_pr_actions, with dev, shows the conversation; an older one shows nothing of it")
    func gating() {
        #expect(HubAbout(features: ["dev", "dev_pr_actions"]).actsOnPullRequests)
        #expect(!HubAbout(features: ["dev", "dev_pr_files", "dev_to_session", "sessions"]).actsOnPullRequests)
        #expect(!HubAbout(features: ["dev_pr_actions"]).actsOnPullRequests)
        #expect(!HubAbout().actsOnPullRequests)
        #expect(HubFeature(rawValue: "dev_pr_actions") == .devPrActions)
    }

    @Test("Managing a PR: the conversation gives title, description and reviewers; a null description is locked")
    func manageDecoding() throws {
        let body = #"""
            {"head": "abc", "state": "open", "can_act": true, "title": "Fix it", "description": "Why.\n\nHow.",
             "reviewers": ["jane", "", "Ana-Dev"]}
            """#
        let talk = try HubJSON.decode(PullRequestConversation.self, from: Data(body.utf8))
        #expect(talk.title == "Fix it" && talk.description == "Why.\n\nHow.")
        #expect(talk.reviewers == ["jane", "Ana-Dev"] && !talk.descriptionLocked && talk.managesOpenPR)

        let locked = try HubJSON.decode(
            PullRequestConversation.self, from: Data(#"{"head": "abc", "state": "open", "title": "T", "description": null}"#.utf8))
        #expect(locked.descriptionLocked && locked.description == nil && locked.title == "T" && locked.reviewers.isEmpty)
        // An older hub says nothing of it.
        let older = try HubJSON.decode(PullRequestConversation.self, from: Data(#"{"head": "abc", "state": "open"}"#.utf8))
        #expect(older.title == nil && older.reviewers.isEmpty)
        // Read-only or closed: nothing to change.
        let closed = try HubJSON.decode(PullRequestConversation.self, from: Data(#"{"head": "abc", "state": "closed", "can_act": true}"#.utf8))
        #expect(!closed.managesOpenPR)
    }

    @Test("Reviewers and edit are POSTs at the head shown, one key each, sending only what is set")
    func manageRoutes() {
        let reviewers = Routes.Dev.reviewers(pr: "p", PullRequestReviewersRequest(head: "h", add: ["jane"]))
        #expect(reviewers.routeDescription == "POST /dev/prs/p/reviewers")
        #expect(json(reviewers.body) == ["head": "h", "add": ["jane"]] && reviewers.idempotencyKey?.isEmpty == false)
        let both = Routes.Dev.reviewers(pr: "p", PullRequestReviewersRequest(head: "h", add: ["a"], remove: ["b", "c"]))
        #expect(json(both.body) == ["head": "h", "add": ["a"], "remove": ["b", "c"]])
        #expect(json(Routes.Dev.reviewers(pr: "p", PullRequestReviewersRequest(head: "h"), idempotencyKey: "k").body) == ["head": "h"])
        #expect(Routes.Dev.reviewers(pr: "p", PullRequestReviewersRequest(head: "h"), idempotencyKey: "k").idempotencyKey == "k")

        let title = Routes.Dev.edit(pr: "p", PullRequestEditRequest(head: "h", title: "New"))
        #expect(title.routeDescription == "POST /dev/prs/p/edit")
        #expect(json(title.body) == ["head": "h", "title": "New"] && title.idempotencyKey?.isEmpty == false)
        let text = Routes.Dev.edit(pr: "p", PullRequestEditRequest(head: "h", description: ""))
        #expect(json(text.body) == ["head": "h", "description": ""])
    }

    @Test("Re-running only the failed jobs sends failed_only; the whole re-run sends no body")
    func rerunFailed() {
        let failed = Routes.Dev.rerun(failedJobsOf: "b")
        #expect(failed.routeDescription == "POST /dev/builds/b/rerun")
        #expect(json(failed.body) == ["failed_only": true])
        #expect(Routes.Dev.rerun(build: "b").body == nil)
    }

    @Test("Reviewer logins typed in a line are split, cleaned of @ and duplicates")
    func parseLogins() {
        #expect(PullRequestManageLimits.parse("jane, @ana  bob;Jane\nzed,,") == ["jane", "ana", "bob", "zed"])
        #expect(PullRequestManageLimits.parse("  ,; ").isEmpty)
    }

    @Test("dev_pr_manage is a feature on top of the PR actions")
    func manageFeature() {
        #expect(HubAbout(features: ["dev", "dev_pr_actions", "dev_pr_manage"]).managesPullRequests)
        #expect(!HubAbout(features: ["dev", "dev_pr_actions"]).managesPullRequests)
        #expect(!HubAbout(features: ["dev", "dev_pr_manage"]).managesPullRequests)
        #expect(!HubAbout().managesPullRequests)
        #expect(HubFeature(rawValue: "dev_pr_manage") == .devPrManage)
    }
}

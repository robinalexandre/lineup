import Foundation
import HubCore

extension Routes.Dev {
    // A GitHub PR's conversation and its actions (hub-api.md §7.4, feature `dev_pr_actions`).
    // Every write names the head commit the app showed: a push in between answers `409 head_moved`.

    /// The comments and review threads as GitHub shows them now, with the head and `can_act`.
    public static func conversation(pr id: String) -> Endpoint<PullRequestConversation> {
        .get("/dev/prs/\(segment(id))/conversation")
    }

    /// A conversation comment, a reply in a review thread, or a line comment. One key per text:
    /// a second tap posts nothing more.
    public static func comment(
        pr id: String, _ request: PullRequestCommentRequest, idempotencyKey: String? = nil
    ) -> Endpoint<PullRequestCommentResponse> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/comments", body: request, creating: true), idempotencyKey)
    }

    public static func react(
        pr id: String, _ request: PullRequestReactionRequest, idempotencyKey: String? = nil
    ) -> Endpoint<NoContent> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/reactions", body: request, creating: true), idempotencyKey)
    }

    /// Ready for review (`draft` false) or back to draft (`draft` true).
    public static func ready(
        pr id: String, _ request: PullRequestReadyRequest, idempotencyKey: String? = nil
    ) -> Endpoint<PRResponse> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/ready", body: request, creating: true), idempotencyKey)
    }

    /// Close or reopen.
    public static func state(
        pr id: String, _ request: PullRequestStateRequest, idempotencyKey: String? = nil
    ) -> Endpoint<PRResponse> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/state", body: request, creating: true), idempotencyKey)
    }

    /// GitHub's auto-merge on (`enabled` true) or off, at the head the app showed (feature
    /// `dev_auto_merge`). Answers the PR.
    public static func autoMerge(
        pr id: String, _ request: PullRequestAutoMergeRequest, idempotencyKey: String? = nil
    ) -> Endpoint<PRResponse> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/auto-merge", body: request, creating: true), idempotencyKey)
    }

    /// Ask reviewers (`add`) and stop asking others (`remove`), at the head the app showed
    /// (feature `dev_pr_manage`). Answers the PR.
    public static func reviewers(
        pr id: String, _ request: PullRequestReviewersRequest, idempotencyKey: String? = nil
    ) -> Endpoint<PRResponse> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/reviewers", body: request, creating: true), idempotencyKey)
    }

    /// Change the title and/or the description, at the head the app showed (feature
    /// `dev_pr_manage`). Answers the PR.
    public static func edit(
        pr id: String, _ request: PullRequestEditRequest, idempotencyKey: String? = nil
    ) -> Endpoint<PRResponse> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/edit", body: request, creating: true), idempotencyKey)
    }

    private static func keyed<Response>(_ endpoint: Endpoint<Response>, _ key: String?) -> Endpoint<Response> {
        key.map { endpoint.idempotencyKey($0) } ?? endpoint
    }
}

extension HubAbout {
    /// The hub reads a GitHub PR's conversation and acts in it: it lists `dev_pr_actions` (with
    /// `dev`). An older hub, or one that lists no features, shows nothing of it.
    public var actsOnPullRequests: Bool {
        guard let features else { return false }
        return [HubFeature.devPrActions, .dev].allSatisfy { features.contains($0.rawValue) }
    }

    /// The hub edits a PR's title and description, asks and removes reviewers, and re-runs a
    /// run's failed jobs alone: it lists `dev_pr_manage` besides the PR actions.
    public var managesPullRequests: Bool {
        guard let features else { return false }
        return actsOnPullRequests && features.contains(HubFeature.devPrManage.rawValue)
    }

    /// The hub syncs the files marked viewed with GitHub: it lists `dev_pr_viewed` besides the PR actions.
    public var marksFilesViewed: Bool { listsWithPullRequestActions(.devPrViewed) }

    /// The hub adds a PR to the merge queue: it lists `dev_merge_queue` besides the PR actions.
    public var queuesPullRequests: Bool { listsWithPullRequestActions(.devMergeQueue) }

    /// The hub shows a PR's stack and opens a PR on top: it lists `dev_pr_stacks` besides the PR actions.
    public var stacksPullRequests: Bool { listsWithPullRequestActions(.devPrStacks) }

    /// The hub resolves review threads after a push: it lists `dev_thread_resolve` besides the PR actions.
    public var resolvesThreadsAfterPush: Bool { listsWithPullRequestActions(.devThreadResolve) }

    /// The hub merges a PR before its branch rules are met, where GitHub lets the user: it lists
    /// `dev_force_merge` besides the PR actions.
    public var forcesMerges: Bool { listsWithPullRequestActions(.devForceMerge) }

    private func listsWithPullRequestActions(_ feature: HubFeature) -> Bool {
        guard let features else { return false }
        return actsOnPullRequests && features.contains(feature.rawValue)
    }

    /// The hub turns GitHub's auto-merge on and off: it lists `dev_auto_merge` besides the PR
    /// actions. An older hub shows no such toggle.
    public var togglesAutoMerge: Bool {
        guard let features else { return false }
        return actsOnPullRequests && features.contains(HubFeature.devAutoMerge.rawValue)
    }
}

import Foundation
import HubCore

extension Routes.Dev {
    // A GitHub PR's viewed files, merge queue, stack and threads resolved after a push (hub-api.md
    // §7.4). Reads need no actions switch; every write names the head commit the app showed: a
    // push in between answers `409 head_moved`.

    /// The files the hub's GitHub user marked viewed (feature `dev_pr_viewed`).
    public static func viewed(pr id: String) -> Endpoint<PullRequestViewedFiles> {
        .get("/dev/prs/\(segment(id))/viewed")
    }

    /// Mark files viewed (`viewed` true) or not, on GitHub (feature `dev_pr_viewed`).
    public static func setViewed(
        pr id: String, _ request: PullRequestViewedRequest, idempotencyKey: String? = nil
    ) -> Endpoint<PullRequestViewedResponse> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/viewed", body: request, creating: true), idempotencyKey)
    }

    /// Whether the base branch has a merge queue, and the PR's place in it (feature `dev_merge_queue`).
    public static func mergeQueue(pr id: String) -> Endpoint<PullRequestMergeQueue> {
        .get("/dev/prs/\(segment(id))/merge-queue")
    }

    /// Add the PR to the merge queue (`enqueued` true) or take it out. Answers the PR.
    public static func setMergeQueue(
        pr id: String, _ request: PullRequestMergeQueueRequest, idempotencyKey: String? = nil
    ) -> Endpoint<PullRequestMergeQueueResponse> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/merge-queue", body: request, creating: true), idempotencyKey)
    }

    /// Whether GitHub lets the user merge the PR before its branch rules are met, and what is
    /// missing (feature `dev_force_merge`).
    public static func forceMerge(pr id: String) -> Endpoint<PullRequestForceMerge> {
        .get("/dev/prs/\(segment(id))/force-merge")
    }

    /// Merge at the head shown, skipping what the confirmation named and nothing more. A trusted
    /// app only (`403 untrusted_pairing`).
    public static func forceMerge(
        pr id: String, _ request: PullRequestForceMergeRequest, idempotencyKey: String? = nil
    ) -> Endpoint<PRResponse> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/force-merge", body: request, creating: true), idempotencyKey)
    }

    /// The stack the PR is in (feature `dev_pr_stacks`).
    public static func stack(pr id: String) -> Endpoint<PullRequestStack> {
        .get("/dev/prs/\(segment(id))/stack")
    }

    /// Open a PR from a branch onto this PR's branch (feature `dev_pr_stacks`). One key per sheet:
    /// a second tap opens nothing more.
    public static func openOnTop(
        pr id: String, _ request: StackOnTopRequest, idempotencyKey: String? = nil
    ) -> Endpoint<StackOnTopResponse> {
        keyed(Endpoint.send(.post, "/dev/prs/\(segment(id))/stack", body: request, creating: true), idempotencyKey)
    }

    /// The PR's review threads, and the ones set to resolve after a push (feature `dev_thread_resolve`).
    public static func threads(pr id: String) -> Endpoint<PullRequestThreadStates> {
        .get("/dev/prs/\(segment(id))/threads")
    }

    /// Opt threads in to be resolved once a new commit follows, or out again.
    public static func resolveAfterPush(
        pr id: String, _ request: ResolveAfterPushRequest, idempotencyKey: String? = nil
    ) -> Endpoint<ResolveAfterPushResponse> {
        keyed(
            Endpoint.send(.post, "/dev/prs/\(segment(id))/threads/resolve-after-push", body: request, creating: true),
            idempotencyKey)
    }

    private static func keyed<Response>(_ endpoint: Endpoint<Response>, _ key: String?) -> Endpoint<Response> {
        key.map { endpoint.idempotencyKey($0) } ?? endpoint
    }
}

import Foundation
import HubCore

extension Routes.Dev {
    // GitHub deployments waiting for a review (hub-api.md §7.5, feature `dev_deployments`).

    /// The runs waiting on a protected environment, with who may review each environment.
    public static func deployments() -> Endpoint<DeploymentsResponse> {
        .get("/dev/deployments")
    }

    /// Approve or reject at the head shown: a push in between answers `409 head_moved`. One key
    /// per review, so a second tap sends nothing more.
    public static func reviewDeployment(
        _ id: String, _ request: DeploymentReviewRequest, idempotencyKey: String? = nil
    ) -> Endpoint<DeploymentReviewResponse> {
        let endpoint = Endpoint<DeploymentReviewResponse>.send(.post, "/dev/deployments/\(segment(id))/review", body: request, creating: true)
        return idempotencyKey.map { endpoint.idempotencyKey($0) } ?? endpoint
    }

    /// Let a run GitHub holds start (feature `dev_run_approvals`), at the head shown.
    public static func approveRun(_ id: String, head: String) -> Endpoint<RunApprovalResponse> {
        .send(.post, "/dev/deployments/\(segment(id))/approve-run", body: RunApprovalRequest(head: head), creating: true)
    }
}

extension HubAbout {
    /// The hub lists the deployments waiting for a review: it lists `dev_deployments` (with
    /// `dev`). An older hub, or one that lists no features, shows nothing of them.
    public var reviewsDeployments: Bool {
        guard let features else { return false }
        return [HubFeature.devDeployments, .dev].allSatisfy { features.contains($0.rawValue) }
    }

    /// The hub lists and approves the runs GitHub holds: it lists `dev_run_approvals` besides
    /// the deployments, which carry them.
    public var approvesRuns: Bool {
        reviewsDeployments && features?.contains(HubFeature.devRunApprovals.rawValue) == true
    }
}

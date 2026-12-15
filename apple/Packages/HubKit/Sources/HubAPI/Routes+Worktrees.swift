import Foundation
import HubCore

extension Routes {
    /// A computer's worktrees, managed from the app (hub-api.md §8.13, feature
    /// `sessions_worktrees`). The runner does the work and re-checks it; a request names a
    /// worktree or a branch by the id its runner gave it, never a path or a command.
    public enum Worktrees {
        /// The worktrees as the runner last listed them, its kept branches and the latest requests
        /// with how they went. `404` for an unknown computer or a hub without the feature.
        public static func list(machine: String) -> Endpoint<ManagedWorktrees> {
            .get("/sessions/computers/\(segment(machine))/worktrees")
        }

        /// Asks the runner to list again, with each worktree's size and git state.
        /// `409 runner_too_old`, `409 runner_offline`.
        public static func refresh(machine: String) -> Endpoint<WorktreeRequestAnswer> {
            .send(.post, "/sessions/computers/\(segment(machine))/worktrees/refresh")
        }

        /// Remove now: the folder's archive script, then the worktree. `force` removes one with
        /// work that would be lost and needs a trusted app (`403` otherwise).
        public static func remove(machine: String, worktree id: String, force: Bool) -> Endpoint<WorktreeRequestAnswer> {
            .send(
                .post, "/sessions/computers/\(segment(machine))/worktrees/\(segment(id))/remove", body: WorktreeRemoval(force: force))
        }

        /// Delete branch: a branch the runner made and kept. A trusted app only.
        public static func deleteBranch(machine: String, branch id: String) -> Endpoint<WorktreeRequestAnswer> {
            .send(.post, "/sessions/computers/\(segment(machine))/branches/\(segment(id))/delete", body: BranchDeletion())
        }
    }
}

import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of the worktrees list (`Worktrees.xcstrings`).
enum WorktreesCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Worktrees", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String { string(String.LocalizationValue(key)) }

    static func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    /// Why a request did not remove anything, in words; a code this app does not know reads as a generic line.
    static func failure(_ request: WorktreeRequest) -> String {
        let code = request.state == .expired ? "expired" : (request.code ?? "")
        let known = ["manage_off", "archive_failed", "open_session", "locked", "other_branch", "busy", "checked_out", "git_refused", "not_found", "expired"]
        return named("worktrees.failure.\(known.contains(code) ? code : "other")")
    }

    static func lostLines(_ lost: WorktreeLost) -> [String] {
        var lines: [String] = []
        if lost.uncommitted > 0 { lines.append(string("worktrees.lost.uncommitted \(lost.uncommitted)")) }
        if lost.unpushed > 0 { lines.append(string("worktrees.lost.unpushed \(lost.unpushed)")) }
        if lost.ignoredFiles > 0 { lines.append(string("worktrees.lost.ignored \(lost.ignoredFiles)")) }
        return lines
    }
}

/// Réglages › Sessions, one block per computer with a runner: its worktrees with their size and
/// git state, "Remove now" (a second confirmation when work would be lost), the disk space freed
/// and the branches its runner kept, with "Delete branch". The runner does the work and re-checks it.
struct WorktreesSection: View {
    let machine: RemoteMachine
    @Environment(WorktreesStore.self) private var store
    @State private var expanded = false
    @State private var asking: ManagedWorktree?
    @State private var forcing: (worktree: ManagedWorktree, lost: WorktreeLost)?
    @State private var deleting: KeptBranch?
    @State private var problem: String?

    var body: some View {
        Section {
            Button {
                expanded.toggle()
            } label: {
                Label(WorktreesCopy.string(expanded ? "worktrees.hide" : "worktrees.show"), systemImage: "externaldrive")
            }
            .frame(minHeight: 44, alignment: .leading)
            .accessibilityIdentifier("Worktrees.toggle.\(machine.machine)")
            if expanded {
                content
            }
        } header: {
            Text(WorktreesCopy.string("worktrees.header \(machine.machine)"))
        }
        .task(id: expanded) {
            if expanded { await store.open(machine: machine.machine) }
        }
        .confirmationDialog(
            asking.map { WorktreesCopy.string("worktrees.remove.title \($0.repo) \($0.branch)") } ?? "",
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking
        ) { worktree in
            Button(WorktreesCopy.string("worktrees.remove"), role: .destructive) { remove(worktree, force: false) }
        } message: { worktree in
            Text(WorktreesCopy.string("worktrees.remove.message \(WorktreesCopy.bytes(worktree.sizeBytes ?? 0))"))
        }
        .confirmationDialog(
            WorktreesCopy.string("worktrees.lost.title"),
            isPresented: Binding(get: { forcing != nil }, set: { if !$0 { forcing = nil } }), titleVisibility: .visible,
            presenting: forcing?.worktree
        ) { worktree in
            Button(WorktreesCopy.string("worktrees.remove.anyway"), role: .destructive) { remove(worktree, force: true) }
        } message: { _ in
            Text((forcing.map { WorktreesCopy.lostLines($0.lost) } ?? []).joined(separator: "\n"))
        }
        .confirmationDialog(
            deleting.map { WorktreesCopy.string("worktrees.delete.title \($0.branch)") } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting
        ) { branch in
            Button(WorktreesCopy.string("worktrees.delete"), role: .destructive) { delete(branch) }
        } message: { branch in
            Text(WorktreesCopy.string("worktrees.delete.message \(branch.branch)"))
        }
        .accessibilityIdentifier("Worktrees.\(machine.machine)")
    }

    @ViewBuilder private var content: some View {
        if let list = store.list(for: machine.machine) {
            notices(list)
            if let reported = list.reportedAt {
                Text(WorktreesCopy.string("worktrees.reported \(RelativeAge().ago(reported, now: HubClock.now))"))
                    .font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            } else {
                Text(WorktreesCopy.string("worktrees.never")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            if list.freedBytes > 0 {
                Text(WorktreesCopy.string("worktrees.freed \(WorktreesCopy.bytes(list.freedBytes))")).font(.hub.footnote)
            }
            if let problem {
                Text(problem).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            }
            Button {
                Task { await refresh() }
            } label: {
                Label(WorktreesCopy.string(list.requests.contains { $0.kind == "list" && $0.state.isWaiting } ? "worktrees.refreshing" : "worktrees.refresh"), systemImage: "arrow.clockwise")
            }
            .disabled(!list.canAsk || list.requests.contains { $0.kind == "list" && $0.state.isWaiting })
            .frame(minHeight: 44, alignment: .leading)
            if list.worktrees.isEmpty, list.reportedAt != nil {
                Text(WorktreesCopy.string("worktrees.empty")).font(.hub.rowContext).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(list.worktrees) { worktree in
                row(worktree, list: list)
            }
            if !list.branches.isEmpty {
                Text(WorktreesCopy.string("worktrees.kept.title")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                    .textCase(nil).accessibilityAddTraits(.isHeader)
                Text(WorktreesCopy.string("worktrees.kept.hint")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                ForEach(list.branches) { branch in
                    branchRow(branch, list: list)
                }
            }
        } else if let error = store.failure(for: machine.machine) {
            Text(SessionsRemoteCopy.message(for: error)).font(.hub.rowContext).foregroundStyle(Color.hub.rowSecondary)
        } else {
            ProgressView()
        }
    }

    @ViewBuilder private func notices(_ list: ManagedWorktrees) -> some View {
        if list.runner == .needsUpdate {
            notice("worktrees.notice.needs_update")
        } else if list.runner == .offline {
            notice("worktrees.notice.offline")
        }
        if list.manage == .off { notice("worktrees.notice.manage_off") }
    }

    private func notice(_ key: String) -> some View {
        Text(SessionsRemoteCopy.markdown(WorktreesCopy.named(key)))
            .font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ worktree: ManagedWorktree, list: ManagedWorktrees) -> some View {
        let request = list.request(for: worktree.id)
        let working = store.isActing(worktree.id) || request?.state.isWaiting == true
        var facts: [String] = []
        if let size = worktree.sizeBytes {
            facts.append(WorktreesCopy.string(worktree.sizeComplete ? "worktrees.size \(WorktreesCopy.bytes(size))" : "worktrees.size.atleast \(WorktreesCopy.bytes(size))"))
        }
        if !worktree.sessions.isEmpty { facts.append(WorktreesCopy.string("worktrees.sessions \(worktree.sessions.count)")) }
        if let active = worktree.lastActivity {
            facts.append(WorktreesCopy.string("worktrees.activity \(RelativeAge().ago(active, now: HubClock.now))"))
        }
        facts.append(worktree.local == .clean ? WorktreesCopy.string("worktrees.clean") : WorktreesCopy.named("worktrees.state.\(worktree.local.rawValue)"))
        return VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(worktree.repo).font(.hub.rowTitle)
            Text(worktree.branch).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            ForEach(facts, id: \.self) { Text($0).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary) }
            if let request, request.state.isFailure, request.code != "needs_force", Date.now.timeIntervalSince(request.createdAt ?? .now) < 600 {
                Text(WorktreesCopy.failure(request)).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            }
            if working {
                Text(WorktreesCopy.string("worktrees.removing")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            } else {
                Button(WorktreesCopy.string("worktrees.remove"), role: .destructive) { asking = worktree }
                    .disabled(!list.canAsk || list.manage == .off || worktree.local.blocksRemoval)
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func branchRow(_ branch: KeptBranch, list: ManagedWorktrees) -> some View {
        let request = list.request(for: branch.id)
        let working = store.isActing(branch.id) || request?.state.isWaiting == true
        return VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(branch.repo).font(.hub.rowTitle)
            Text(branch.branch).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            Text(WorktreesCopy.string("worktrees.commits \(branch.commits)")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            if let request, request.state.isFailure {
                Text(WorktreesCopy.failure(request)).font(.hub.footnote).foregroundStyle(Color.hub.statusAttentionText)
            }
            if working {
                Text(WorktreesCopy.string("worktrees.deleting")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            } else {
                Button(WorktreesCopy.string("worktrees.delete"), role: .destructive) { deleting = branch }
                    .disabled(!list.canAsk || list.manage == .off)
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func refresh() async {
        problem = nil
        do throws(APIError) { try await store.refresh(machine: machine.machine) } catch { problem = SessionsRemoteCopy.message(for: error) }
    }

    private func remove(_ worktree: ManagedWorktree, force: Bool) {
        problem = nil
        Task {
            do throws(APIError) {
                let ended = try await store.remove(machine: machine.machine, worktree: worktree.id, force: force)
                if let ended, ended.state == .refused, ended.code == "needs_force" {
                    forcing = (worktree, ended.lost ?? worktree.lost)
                }
            } catch {
                problem = SessionsRemoteCopy.message(for: error)
            }
        }
    }

    private func delete(_ branch: KeptBranch) {
        problem = nil
        Task {
            do throws(APIError) { _ = try await store.deleteBranch(machine: machine.machine, branch: branch.id) } catch {
                problem = SessionsRemoteCopy.message(for: error)
            }
        }
    }
}

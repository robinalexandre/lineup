import HubCore
import HubDesign
import SwiftUI

/// The headers of the sessions tree (DESIGN §6.7): a computer, a repository under it, a worktree
/// or branch under that. None of them is a row to select: they only say where the sessions
/// under them run.
struct SessionComputerHeader: View {
    let computer: SessionTree.Computer

    var body: some View {
        let count = SessionsCopy.string("sessions.tree.sessions \(computer.sessions.count)")
        HStack(spacing: Spacing.s) {
            Image(systemName: SessionsCopy.machineSymbol(computer.machine))
                .accessibilityHidden(true)
            Text(computer.machine)
            Text(count)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
        .textCase(nil)
        .hubSectionHeaderStyle()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(SessionsCopy.string("sessions.tree.computer.spoken \(computer.machine) \(count)")))
        .accessibilityAddTraits(.isHeader)
    }
}

struct SessionRepoHeader: View {
    let repo: SessionTree.Repo

    var body: some View {
        let name = repo.repo ?? SessionsCopy.string("sessions.tree.no_repo")
        HStack(spacing: Spacing.s) {
            Image(systemName: repo.repo == nil ? "questionmark.folder" : "folder")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(name)
                .font(repo.repo == nil ? .hub.rowTitle : .hub.ref(.subheadline).weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.top, Spacing.s)
        .sessionsTreeHeaderRow()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(SessionsCopy.string("sessions.tree.repo.spoken \(name)")))
        .accessibilityAddTraits(.isHeader)
    }
}

/// A worktree or branch: the most urgent state of its sessions as a small mark, the branch in
/// monospace, and "worktree <name>" when the checkout is one.
struct SessionBranchHeader: View {
    let branch: SessionTree.Branch

    var body: some View {
        let name = branch.branch ?? SessionsCopy.string("sessions.tree.no_branch")
        HStack(spacing: Spacing.s) {
            StatusGlyph(branch.status)
                .scaleEffect(0.7)
                .frame(width: SessionsMetrics.treeIndent - Spacing.s)
                .accessibilityHidden(true)
            Image(systemName: "arrow.triangle.branch")
                .font(.hub.meta)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(name)
                .font(branch.branch == nil ? .hub.rowContext : .hub.ref(.footnote))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let worktree = branch.worktree {
                Chip(SessionsCopy.string("sessions.tree.worktree \(worktree)"), symbol: SessionsCopy.worktreeSymbol, size: .small, monospaced: true)
                    .fixedSize()
            }
            Spacer(minLength: 0)
        }
        .sessionsTreeHeaderRow()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken(name)))
        .accessibilityAddTraits(.isHeader)
    }

    private func spoken(_ name: String) -> String {
        let line = SessionsCopy.string("sessions.tree.branch.spoken \(name) \(branch.status.label)")
        guard let worktree = branch.worktree else { return line }
        return "\(line), \(SessionsCopy.string("sessions.tree.worktree \(worktree)"))"
    }
}

private extension View {
    func sessionsTreeHeaderRow() -> some View {
        listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.screenMargin, bottom: Spacing.xs, trailing: Spacing.screenMargin))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .selectionDisabled()
    }
}

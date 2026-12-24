import HubCore
import HubDesign
import SwiftUI

extension SessionFolds {
    static let storageKey = "sessions.tree.folded"
}

/// The headers of the sessions tree (DESIGN §6.7): a computer, a repository under it, a worktree
/// or branch under that. None of them is a row to select: they say where the sessions under them
/// run, and a tap folds or opens the group. Folded, a header says how many sessions it hides and
/// their most urgent state.
struct SessionComputerHeader: View {
    let computer: SessionTree.Computer
    let isFolded: Bool
    let toggle: () -> Void

    var body: some View {
        let count = SessionsCopy.string("sessions.tree.sessions \(computer.sessions.count)")
        SessionFoldButton(isFolded: isFolded, toggle: toggle) {
            Image(systemName: SessionsCopy.machineSymbol(computer.machine))
            Text(computer.machine)
            Text(count)
                .monospacedDigit()
                .foregroundStyle(Color.hub.rowSecondary)
            if isFolded { SessionFoldedStatus(status: computer.status) }
        }
        .textCase(nil)
        .hubSectionHeaderStyle()
        .accessibilityLabel(
            Text(SessionsCopy.string("sessions.tree.computer.spoken \(computer.machine) \(count)") + (isFolded ? ", \(computer.status.label)" : "")))
        .accessibilityIdentifier("SessionsFold.computer.\(computer.machine)")
    }
}

struct SessionRepoHeader: View {
    let repo: SessionTree.Repo
    let isFolded: Bool
    let toggle: () -> Void

    var body: some View {
        let name = repo.repo ?? SessionsCopy.string("sessions.tree.no_repo")
        SessionFoldButton(isFolded: isFolded, toggle: toggle) {
            Image(systemName: repo.repo == nil ? "questionmark.folder" : "folder")
                .foregroundStyle(Color.hub.rowSecondary)
            Text(name)
                .font(repo.repo == nil ? .hub.rowTitle : .hub.ref(.subheadline).weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            if isFolded {
                SessionFoldedCount(count: repo.sessions.count)
                SessionFoldedStatus(status: repo.status)
            }
        }
        .sessionsTreeHeaderRow()
        .accessibilityLabel(Text(spoken(name)))
        .accessibilityIdentifier("SessionsFold.repo.\(repo.repo ?? "")")
    }

    private func spoken(_ name: String) -> String {
        let line = SessionsCopy.string("sessions.tree.repo.spoken \(name)")
        guard isFolded else { return line }
        return "\(line), \(SessionsCopy.string("sessions.tree.sessions \(repo.sessions.count)")), \(repo.status.label)"
    }
}

/// A worktree or branch: the most urgent state of its sessions as a small mark, the branch in
/// monospace, and "worktree <name>" when the checkout is one.
struct SessionBranchHeader: View {
    let branch: SessionTree.Branch
    let isFolded: Bool
    let toggle: () -> Void

    var body: some View {
        let name = branch.branch ?? SessionsCopy.string("sessions.tree.no_branch")
        SessionFoldButton(isFolded: isFolded, toggle: toggle) {
            StatusGlyph(branch.status)
                .scaleEffect(0.7)
                .frame(width: SessionsMetrics.treeIndent - Spacing.s)
            Image(systemName: "arrow.triangle.branch")
                .font(.hub.meta)
                .foregroundStyle(Color.hub.rowSecondary)
            Text(name)
                .font(branch.branch == nil ? .hub.rowContext : .hub.ref(.footnote))
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            if let worktree = branch.worktree {
                Chip(SessionsCopy.string("sessions.tree.worktree \(worktree)"), symbol: SessionsCopy.worktreeSymbol, size: .small, monospaced: true)
                    .fixedSize()
            }
            if isFolded { SessionFoldedCount(count: branch.all.count) }
        }
        .sessionsTreeHeaderRow()
        .accessibilityLabel(Text(spoken(name)))
        .accessibilityIdentifier("SessionsFold.branch.\(branch.branch ?? "")")
    }

    private func spoken(_ name: String) -> String {
        var parts = [SessionsCopy.string("sessions.tree.branch.spoken \(name) \(branch.status.label)")]
        if let worktree = branch.worktree { parts.append(SessionsCopy.string("sessions.tree.worktree \(worktree)")) }
        if isFolded { parts.append(SessionsCopy.string("sessions.tree.sessions \(branch.all.count)")) }
        return parts.joined(separator: ", ")
    }
}

/// Under a coordinator session: how many workers it started, folding them in place (hub-api.md
/// §8.24). Folded, it keeps their most urgent state.
struct SessionWorkersHeader: View {
    let session: SessionSummary
    let shown: Int
    let status: WorkStatus
    let isFolded: Bool
    let toggle: () -> Void

    var body: some View {
        let line = SessionWorkersCopy.line(running: session.workers?.running ?? 0, total: shown)
        SessionFoldButton(isFolded: isFolded, toggle: toggle) {
            Image(systemName: "arrow.turn.down.right")
                .font(.hub.meta)
                .foregroundStyle(.tertiary)
            Text(line)
                .font(.hub.rowContext)
                .monospacedDigit()
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(1)
            if isFolded { SessionFoldedStatus(status: status) }
        }
        .listRowInsets(SessionsMetrics.treeRowInsets)
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .selectionDisabled()
        .accessibilityLabel(Text(isFolded ? "\(line), \(status.label)" : line))
        .accessibilityIdentifier("SessionsFold.workers.\(session.id)")
    }
}

/// A header's line, its whole width a button, with the chevron that says whether it is open.
private struct SessionFoldButton<Content: View>: View {
    let isFolded: Bool
    let toggle: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Spacing.s) {
                content
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isFolded ? -90 : 0))
            }
            #if os(iOS)
            .frame(minHeight: SessionsMetrics.treeHeaderHeight)
            #endif
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(SessionQueueCopy.string(isFolded ? "tree.folded" : "tree.open"))
        .accessibilityAddTraits(.isHeader)
    }
}

private struct SessionFoldedCount: View {
    let count: Int

    var body: some View {
        Text(count, format: .number)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(Color.hub.rowSecondary)
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.secondary.opacity(0.18)))
    }
}

/// What a folded group must still show: a session that needs a hand, failed or works.
private struct SessionFoldedStatus: View {
    let status: WorkStatus

    var body: some View {
        if status < .done {
            StatusGlyph(status).scaleEffect(0.7)
        }
    }
}

private extension View {
    func sessionsTreeHeaderRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: Spacing.screenMargin, bottom: 0, trailing: Spacing.screenMargin))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .selectionDisabled()
    }
}

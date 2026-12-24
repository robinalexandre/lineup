import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Réglages › Sessions, one block per computer with a runner that reports a clean-up preview:
/// the worktrees its next pass removes and why the others stay. Read only: the switch and the
/// archive script are set on the computer with the runner's command line.
struct CleanupPreviewSection: View {
    let machine: RemoteMachine
    let preview: CleanupPreview

    var body: some View {
        Section {
            Text(SessionsRemoteCopy.markdown(CleanupCopy.status(of: preview)))
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let reported = preview.reportedAt {
                Text(CleanupCopy.reported(reported, now: HubClock.now))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            if preview.worktrees.isEmpty {
                Text(SessionsRemoteCopy.string("sessions.cleanup.empty"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .frame(minHeight: 44, alignment: .leading)
            }
            if !preview.toRemove.isEmpty {
                subheader(SessionsRemoteCopy.string("sessions.cleanup.remove.title"))
                ForEach(preview.toRemove) { worktree in
                    row(worktree, symbol: "trash")
                }
            }
            if !preview.kept.isEmpty {
                subheader(SessionsRemoteCopy.string("sessions.cleanup.kept.title"))
                ForEach(preview.kept) { worktree in
                    row(worktree, symbol: worktree.archive?.isFailure == true ? "exclamationmark.triangle" : "lock")
                }
            }
        } header: {
            Text(SessionsRemoteCopy.string("sessions.cleanup.header \(machine.machine)"))
        } footer: {
            Text(SessionsRemoteCopy.markdown(SessionsRemoteCopy.string("sessions.cleanup.footer")))
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
        }
        .accessibilityIdentifier("CleanupPreview.\(machine.machine)")
    }

    private func subheader(_ title: String) -> some View {
        Text(title)
            .font(.hub.footnote)
            .foregroundStyle(Color.hub.rowSecondary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ worktree: CleanupWorktree, symbol: String) -> some View {
        let context = CleanupCopy.context(of: worktree)
        let failed = worktree.archive?.isFailure == true
        return VStack(alignment: .leading, spacing: Spacing.xxs) {
            HStack(spacing: Spacing.s) {
                Image(systemName: symbol)
                    .foregroundStyle(failed ? Color.hub.statusAttentionText : Color.secondary)
                    .accessibilityHidden(true)
                Text(worktree.repo).font(.hub.rowTitle)
            }
            Text(worktree.branch)
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
            if let context {
                Text(context)
                    .font(.hub.footnote)
                    .foregroundStyle(failed ? Color.hub.statusAttentionText : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The words of the clean-up preview (`Sessions.xcstrings`, `sessions.cleanup.*`).
enum CleanupCopy {
    static func status(of preview: CleanupPreview) -> String {
        switch preview.removal {
        case .on?: SessionsCopy.string("sessions.cleanup.status.on")
        case .off?: SessionsCopy.string("sessions.cleanup.status.off")
        default: SessionsCopy.string("sessions.cleanup.status.unknown")
        }
    }

    static func reported(_ date: Date, now: Date, ages: RelativeAge = RelativeAge()) -> String {
        SessionsCopy.string("sessions.cleanup.reported \(ages.ago(date, now: now))")
    }

    static func reason(_ reason: CleanupKeptReason?) -> String {
        SessionsCopy.named("sessions.cleanup.kept.\((reason ?? .other).rawValue)")
    }

    /// The line under a worktree: why it stays, or that an archive script runs before it goes.
    static func context(of worktree: CleanupWorktree) -> String? {
        if worktree.willRemove {
            return worktree.archive == .pending ? SessionsCopy.string("sessions.cleanup.archive.pending") : nil
        }
        return reason(worktree.keptReason)
    }
}

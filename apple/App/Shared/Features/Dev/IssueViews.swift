import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Issues (DESIGN §6.4, GitHub only): grouped by repo, labels as capsules, "Ne plus suivre ce
/// dépôt" in the section header's menu.
struct IssueListView: View {
    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @State private var dismissRepo: String?
    @State private var unfolded: Set<Route> = []
    @AppStorage(GroupFolds.storageKey) private var collapsedGroups = ""

    private var actions: DevActions { DevActions(store: store, toasts: toasts, router: router, openURL: openURL) }

    var body: some View {
        DevListScreen(
            title: DevCopy.string("dev.title.issues"),
            hosts: { _ in [.github] },
            isEmpty: { $0.issues.isEmpty },
            empty: EmptyState(DevCopy.string("dev.empty.issues"), symbol: "smallcircle.filled.circle"),
            keyActions: keyActions,
            unfolded: $unfolded
        ) { activity in
            let actions = self.actions
            ForEach(RepoGroup.group(activity.issues, by: \.devRepoPath)) { group in
                let folded = GroupFolds.binding($collapsedGroups, key: GroupFolds.key("issues", repo: group.repo))
                Section {
                    if !folded.wrappedValue {
                        ForEach(group.items) { issue in
                            let route = Route.dev(.issue(id: issue.id))
                            DevRowLink(route: route) {
                                IssueRow(
                                    issue: issue, isPending: store.pending.contains(issue.id), underRepoHeader: true,
                                    unfolded: Binding { unfolded.contains(route) } set: { open in
                                        if open { unfolded.insert(route) } else { unfolded.remove(route) }
                                    },
                                    buttons: IssueActions.unfoldButtons(issue, actions))
                            }
                            .itemActions(leading: IssueActions.leading(issue, actions), trailing: IssueActions.trailing(issue, actions))
                        }
                    }
                } header: {
                    RepoGroupHeader(repo: group.repo, count: group.items.count, isCollapsed: folded) {
                        Menu {
                            Button(DevCopy.string("dev.action.stop_watching_repo"), systemImage: "eye.slash", role: .destructive) {
                                dismissRepo = group.repo
                            }
                        } label: {
                            Label(DevCopy.string("dev.issue.repo_menu \(group.repo)"), systemImage: "ellipsis.circle")
                                .labelStyle(.iconOnly)
                                .font(.subheadline)
                                .hubTouchTarget()
                        }
                        .menuStyle(.borderlessButton)
                        .tint(Color.hub.tint)
                        .foregroundStyle(Color.hub.tint)
                        .fixedSize()
                    }
                    .devHeaderInsets()
                }
            }
        }
        .confirmationDialog(
            dismissRepo.map { DevCopy.string("dev.confirm.dismiss_repo \($0)") } ?? "",
            isPresented: Binding { dismissRepo != nil } set: { if !$0 { dismissRepo = nil } }, titleVisibility: .visible,
            presenting: dismissRepo
        ) { repo in
            Button(DevCopy.string("dev.action.stop_watching"), role: .destructive) {
                var restore: (@MainActor () -> Void)?
                if let shown = router.detail, case .dev(.issue(let id)) = shown, store.issue(id)?.devRepoPath == repo {
                    restore = actions.leave(shown, pop: nil)
                }
                actions.undoable(DevCopy.string("dev.toast.issues_repo \(repo)"), symbol: "eye.slash", undone: restore) {
                    store.dismissIssues(repo: repo)
                }
            }
            Button(CommonCopy.cancel, role: .cancel) {}
        }
        .sensoryFeedback(.warning, trigger: dismissRepo) { _, new in new != nil }
    }

    private func keyActions(_ route: Route) -> [ItemAction] {
        guard case .dev(.issue(let id)) = route, let issue = store.issue(id) else { return [] }
        return IssueActions.keys(issue, actions)
    }
}

/// Issue detail: state chip, labels, change lines, "Ouvrir sur GitHub", "Ne plus suivre".
struct IssueDetailView: View {
    @Environment(\.paneContext) private var paneContext
    let id: String

    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var shownChanges: [Change]?
    /// The issue as it was when "Ne plus suivre" took it away, drawn while the detail leaves.
    @State private var leaving: TrackedIssue?

    private var actions: DevActions { DevActions(store: store, toasts: toasts, router: router, openURL: openURL) }

    var body: some View {
        Group {
            if let issue = store.issue(id) ?? leaving {
                content(issue)
            } else {
                DevMissingItem(route: .dev(.issue(id: id))) { [id] in $0.issue(id) != nil }
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func content(_ issue: TrackedIssue) -> some View {
        let changes = shownChanges ?? issue.changes
        return DetailColumn {
            DetailHeader(title: issue.title, subtitle: issue.ref) {
                Chip(
                    DevCopy.issueState(issue), symbol: issue.state == .open ? "smallcircle.filled.circle" : "checkmark.circle",
                    tone: issue.state == .open ? .status(.ready) : .neutral, size: .small)
                ForEach(issue.labels, id: \.self) { label in
                    Chip(label, symbol: "tag", tone: .neutral, size: .small)
                }
            }
            StateCard(status: issue.devStatus, sentence: sentence(issue)) {
                if !issue.author.isEmpty {
                    StateLine(symbol: "person", text: DevCopy.string("dev.issue.by \(issue.author)"))
                }
                if let updated = issue.updated {
                    StateLine(symbol: "clock", text: DevCopy.string("dev.issue.updated \(RelativeAge().ago(updated))"))
                }
            }
            if !changes.isEmpty {
                DetailSection(DevCopy.string("dev.detail.news"), count: changes.count) {
                    CardRows(items: changes.map { ChangeLine($0, issue: true) }) { ChangeRow(line: $0) }
                }
            }
            DevRelatedSection(items: issue.related, page: .issue)
            DetailSection(DevCopy.string("dev.detail.infos")) {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    InfoRow(label: DevCopy.string("dev.info.repo"), value: issue.devRepoPath, monospaced: true)
                    InfoRow(label: DevCopy.string("dev.info.comments"), value: "\(issue.comments)")
                    if let closed = issue.closed {
                        InfoRow(label: DevCopy.string("dev.info.closed"), value: RelativeAge().ago(closed))
                    }
                }
                .padding(Spacing.cardPadding)
            }
        }
        .navigationTitle(issue.ref)
        .devBarRoom(besideList: paneContext.isDetailPane)
        .toolbar {
            if capabilities.startsFromIssue, let source = StartSource(issue: issue) {
                ToolbarItem(placement: barPlacement) {
                    DevBarButton(SessionsRemoteCopy.string("sessions.remote.new.from"), systemImage: "play.circle") {
                        router.open(.sessions(.newSessionFrom(StartPrefill(source: source, repo: issue.repo))))
                    }
                }
            }
            ToolbarItem(placement: barPlacement) {
                DevBarButton(DevCopy.string("dev.action.open_github"), systemImage: "safari") { actions.open(issue.devURL) }
            }
            ToolbarItem(placement: barPlacement) {
                Menu {
                    if issue.unread > 0 {
                        Button(DevCopy.string("dev.action.read"), systemImage: "envelope.open") { markRead(issue) }
                    }
                    Button(DevCopy.string("dev.action.copy_link"), systemImage: "link") {
                        actions.copy(issue.url, toast: DevCopy.string("dev.toast.link_copied"))
                    }
                    Divider()
                    Button(DevCopy.string("dev.action.stop_watching"), systemImage: "eye.slash", role: .destructive) {
                        stopWatching(issue)
                    }
                } label: {
                    Label(CommonCopy.more, systemImage: "ellipsis")
                }
            }
        }
        .task(id: issue.id) {
            if shownChanges == nil { shownChanges = issue.changes }
            // Read once seen, quietly, as a PR's detail does.
            guard issue.unread > 0 else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, (store.issue(issue.id)?.unread ?? 0) > 0 else { return }
            actions.quietly(silent: true) { store.markRead(issue: issue.id) }
        }
        .menuBarActions(\.itemActions, itemActions(issue))
    }

    private func itemActions(_ issue: TrackedIssue) -> ItemActions {
        let actions = actions
        var result = ItemActions()
        if issue.unread > 0 {
            result.markDone = { markRead(issue) }
        }
        result.openInBrowser = { actions.open(issue.devURL) }
        result.copyLink = { actions.copy(issue.url, toast: DevCopy.string("dev.toast.link_copied")) }
        result.delete = { stopWatching(issue) }
        return result
    }

    private func stopWatching(_ issue: TrackedIssue) {
        leaving = issue
        IssueActions.stopWatchingNow(issue, actions) { dismiss() }
    }

    private func sentence(_ issue: TrackedIssue) -> String {
        let state = DevCopy.issueState(issue)
        let head = state.prefix(1).uppercased() + state.dropFirst()
        if issue.unread > 0 { return DevCopy.string("dev.issue.sentence.updated \(head)") }
        return head + "."
    }

    private func markRead(_ issue: TrackedIssue) {
        IssueActions.markReadNow(issue, actions)
    }

    private var barPlacement: ToolbarItemPlacement {
        #if os(iOS)
        DevBar.placement(besideList: paneContext.isDetailPane)
        #else
        .primaryAction
        #endif
    }
}

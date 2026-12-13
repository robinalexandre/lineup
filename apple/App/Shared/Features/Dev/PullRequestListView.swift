import HubCore
import HubDesign
import SwiftUI

/// Pull requests (DESIGN §6.2): À traiter, À relire, En attente des autres, Approuvées, De côté,
/// Fusionnées ou fermées récemment; rows grouped by repo in merge order, stacked PRs indented.
struct PullRequestListView: View {
    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @Environment(AppModel.self) private var model
    @State private var filter = PRFilter()
    @State private var unfolded: Set<Route> = []
    @AppStorage("dev.prs.collapsed") private var collapsedSections = "parked,recent"
    @AppStorage(GroupFolds.storageKey) private var collapsedGroups = ""

    private var actions: DevActions { DevActions(store: store, toasts: toasts, router: router, openURL: openURL) }

    var body: some View {
        DevListScreen(
            title: DevCopy.string("dev.title.prs"),
            hosts: { activity in activity.hosts(of: activity.prs.map(\.host) + activity.reviews.map(\.host)) },
            isEmpty: { activity in sections(activity).isEmpty },
            empty: emptyState,
            keyActions: keyActions,
            unfolded: $unfolded
        ) { activity in
            ForEach(sections(activity)) { section in
                sectionView(section, activity: activity)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                PRFilterMenu(filter: $filter, repos: repos)
            }
        }
        .task {
            // Mock mode only, for the unfolded row's screenshot (see `DevLaunchRoute`).
            if model.mode.isMock, let id = UserDefaults.standard.string(forKey: "HubDevUnfold") {
                unfolded.insert(.dev(.pullRequest(id: id)))
            }
        }
    }

    // MARK: Sections

    private func sections(_ activity: DevActivity) -> [PRListSection] {
        PRListSection.build(activity, filter: filter)
    }

    private var repos: [String] {
        guard let activity = store.activity else { return [] }
        var seen: [String] = []
        for repo in activity.prs.map(\.repo) + activity.reviews.map(\.repo) where !seen.contains(repo) { seen.append(repo) }
        return seen
    }

    private var emptyState: EmptyState {
        let nothingAtAll = (store.activity?.prs.isEmpty ?? true) && (store.activity?.reviews.isEmpty ?? true)
        if nothingAtAll {
            return EmptyState(
                DevCopy.string("dev.empty.prs"), detail: DevCopy.string("dev.empty.prs.detail"),
                symbol: "arrow.triangle.pull")
        }
        return EmptyState(
            DevCopy.string("dev.empty.filtered"), symbol: "line.3.horizontal.decrease",
            actionTitle: DevCopy.string("dev.filter.clear"), actionSymbol: "xmark.circle",
            action: { filter = PRFilter() })
    }

    private func isCollapsed(_ section: PRSection) -> Binding<Bool> {
        Binding {
            collapsedSections.split(separator: ",").contains(Substring(section.rawValue))
        } set: { collapsed in
            var names = Set(collapsedSections.split(separator: ",").map(String.init))
            if collapsed { names.insert(section.rawValue) } else { names.remove(section.rawValue) }
            collapsedSections = names.sorted().joined(separator: ",")
        }
    }

    @ViewBuilder
    private func sectionView(_ section: PRListSection, activity: DevActivity) -> some View {
        let collapsed = isCollapsed(section.kind)
        let note = section.kind == .ready ? DevCopy.string("dev.section.ready.count \(section.mergeable)") : nil
        if collapsed.wrappedValue || section.groups.isEmpty {
            Section {
                EmptyView()
            } header: {
                DevSectionHeader(title: section.kind.title, count: section.count, note: section.mergeable > 0 ? note : nil, isCollapsed: collapsed)
            }
        } else {
            ForEach(Array(section.groups.enumerated()), id: \.element.id) { index, group in
                let folded = GroupFolds.binding(
                    $collapsedGroups, key: GroupFolds.key("prs", section: section.kind.rawValue, repo: group.repo))
                let header = RepoGroupHeader(
                    repo: group.repo, count: group.items.count,
                    attention: GroupFolds.attention(group.items.map { $0.devStatus }), isCollapsed: folded)
                Section {
                    if !folded.wrappedValue {
                        ForEach(group.items) { item in
                            row(item, in: group, activity: activity)
                        }
                    }
                } header: {
                    if index == 0 {
                        DevSectionHeader(
                            title: section.kind.title, count: section.count, note: section.mergeable > 0 ? note : nil,
                            group: header, isCollapsed: collapsed)
                    } else {
                        header.devHeaderInsets()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: PRListItem, in group: RepoGroup<PRListItem>, activity: DevActivity) -> some View {
        let actions = self.actions
        switch item {
        case .pr(let pr):
            let stackedOn = group.items.contains { $0.number == pr.after }
            let route = Route.dev(.pullRequest(id: pr.id))
            DevRowLink(route: route) {
                PullRequestRow(
                    pr: pr, asLastSeen: activity.isAsLastSeen(pr.host), indent: stackedOn ? 1 : 0,
                    isPending: store.pending.contains(pr.id), underRepoHeader: true, unfolded: unfoldBinding(route),
                    buttons: PRActions.unfoldButtons(pr, actions))
            }
            .itemActions(leading: PRActions.leading(pr, actions), trailing: PRActions.trailing(pr, actions))
        case .review(let review):
            DevRowLink(route: .dev(.review(id: review.id))) {
                ReviewRow(review: review, asLastSeen: activity.isAsLastSeen(review.host), underRepoHeader: true)
            }
            .itemActions(leading: ReviewActions.leading(review, actions), trailing: ReviewActions.trailing(review, actions))
        case .recent(let recent):
            DevRowLink(route: .dev(.pullRequest(id: recent.id))) {
                RecentPRRow(pr: recent, underRepoHeader: true)
            }
            .itemActions(leading: RecentActions.keys(recent, actions))
        }
    }

    private func unfoldBinding(_ route: Route) -> Binding<Bool> {
        Binding { unfolded.contains(route) } set: { if $0 { unfolded.insert(route) } else { unfolded.remove(route) } }
    }

    private func keyActions(_ route: Route) -> [ItemAction] {
        switch route {
        case .dev(.pullRequest(let id)):
            if let pr = store.pullRequest(id) { return PRActions.keys(pr, actions) }
            if let recent = store.recent(id) { return RecentActions.keys(recent, actions) }
            return []
        case .dev(.review(let id)):
            return store.review(id).map { ReviewActions.keys($0, actions) } ?? []
        default:
            return []
        }
    }
}

// MARK: Model

struct PRFilter: Hashable {
    var host: DevHost?
    var repo: String?
    var unreadOnly = false

    var isActive: Bool { host != nil || repo != nil || unreadOnly }

    func keeps(host: DevHost, repo: String, unread: Bool) -> Bool {
        if let wanted = self.host, wanted != host { return false }
        if let wanted = self.repo, wanted != repo { return false }
        if unreadOnly && !unread { return false }
        return true
    }
}

enum PRListItem: Identifiable, Hashable {
    case pr(PullRequest)
    case review(ReviewRequest)
    case recent(RecentPR)

    /// What the row shows as its state, for the folded group's attention dot.
    var devStatus: ItemStatus {
        switch self {
        case .pr(let pr): pr.devStatus
        case .review: .attention
        case .recent: .quiet
        }
    }

    var id: String {
        switch self {
        case .pr(let pr): pr.id
        case .review(let review): "review-\(review.id)"
        case .recent(let recent): "recent-\(recent.id)"
        }
    }

    var repo: String {
        switch self {
        case .pr(let pr): pr.repo
        case .review(let review): review.repo
        case .recent(let recent): recent.repo
        }
    }

    var number: Int {
        switch self {
        case .pr(let pr): pr.number
        case .review(let review): review.number
        case .recent(let recent): recent.number
        }
    }
}

struct PRListSection: Identifiable {
    let kind: PRSection
    let groups: [RepoGroup<PRListItem>]
    var id: PRSection { kind }
    var count: Int { groups.reduce(0) { $0 + $1.items.count } }
    var mergeable: Int {
        groups.flatMap(\.items).filter { if case .pr(let pr) = $0 { pr.canMerge } else { false } }.count
    }

    static func build(_ activity: DevActivity, filter: PRFilter) -> [PRListSection] {
        var buckets: [PRSection: [PRListItem]] = [:]
        for pr in activity.prs where filter.keeps(host: pr.host, repo: pr.repo, unread: pr.isUnread) {
            buckets[pr.devSection, default: []].append(.pr(pr))
        }
        for review in activity.reviews where filter.keeps(host: review.host, repo: review.repo, unread: true) {
            buckets[.review, default: []].append(.review(review))
        }
        let shown = Set(activity.prs.map(\.id))
        for recent in activity.recent where !shown.contains(recent.id) && filter.keeps(host: recent.host, repo: recent.repo, unread: false) {
            buckets[.recent, default: []].append(.recent(recent))
        }
        return PRSection.allCases.compactMap { kind in
            guard let items = buckets[kind], !items.isEmpty else { return nil }
            return PRListSection(kind: kind, groups: RepoGroup.group(items, by: \.repo))
        }
    }
}

// MARK: Filter menu

struct PRFilterMenu: View {
    @Binding var filter: PRFilter
    let repos: [String]

    var body: some View {
        Menu {
            Picker(DevCopy.string("dev.filter.host"), selection: $filter.host) {
                Text(DevCopy.string("dev.filter.all_hosts")).tag(DevHost?.none)
                Text(DevCopy.github).tag(DevHost?.some(.github))
                Text(DevCopy.work).tag(DevHost?.some(.ado))
            }
            .pickerStyle(.menu)
            Picker(DevCopy.string("dev.filter.repo"), selection: $filter.repo) {
                Text(DevCopy.string("dev.filter.all_repos")).tag(String?.none)
                ForEach(repos, id: \.self) { repo in
                    Text(repo).monospaced().tag(String?.some(repo))
                }
            }
            .pickerStyle(.menu)
            Toggle(DevCopy.string("dev.filter.unread"), systemImage: "circle.fill", isOn: $filter.unreadOnly)
            if filter.isActive {
                Divider()
                Button(DevCopy.string("dev.filter.clear"), systemImage: "xmark.circle", role: .destructive) { filter = PRFilter() }
            }
        } label: {
            Label(
                DevCopy.string("dev.filter.title"),
                systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
        .accessibilityValue(filter.isActive ? DevCopy.string("dev.filter.active") : "")
    }
}

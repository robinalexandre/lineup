import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Revues demandées (DESIGN §6.4): grouped by repo.
struct ReviewListView: View {
    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @AppStorage(GroupFolds.storageKey) private var collapsedGroups = ""

    private var actions: DevActions { DevActions(store: store, toasts: toasts, router: router, openURL: openURL) }

    var body: some View {
        DevListScreen(
            title: DevCopy.string("dev.title.reviews"),
            hosts: { $0.hosts(of: $0.reviews.map(\.host)) },
            isEmpty: { $0.reviews.isEmpty },
            empty: EmptyState(DevCopy.string("dev.empty.reviews"), symbol: "eye"),
            keyActions: keyActions
        ) { activity in
            let actions = self.actions
            ForEach(RepoGroup.group(activity.reviews, by: \.repo)) { group in
                let folded = GroupFolds.binding($collapsedGroups, key: GroupFolds.key("reviews", repo: group.repo))
                Section {
                    if !folded.wrappedValue {
                        ForEach(group.items) { review in
                            DevRowLink(route: .dev(.review(id: review.id))) {
                                ReviewRow(review: review, asLastSeen: activity.isAsLastSeen(review.host), underRepoHeader: true)
                            }
                            .itemActions(leading: ReviewActions.leading(review, actions), trailing: ReviewActions.trailing(review, actions))
                        }
                    }
                } header: {
                    RepoGroupHeader(
                        repo: group.repo, count: group.items.count,
                        attention: group.items.isEmpty ? nil : .attention, isCollapsed: folded)
                        .devHeaderInsets()
                }
            }
        }
    }

    private func keyActions(_ route: Route) -> [ItemAction] {
        guard case .dev(.review(let id)) = route, let review = store.review(id) else { return [] }
        return ReviewActions.keys(review, actions)
    }
}

/// A reduced PR detail for a review request: what it is, "Approuver" on GitHub, "Suivre
/// cette PR", "Confier la revue à Claude…".
struct ReviewDetailView: View {
    @Environment(\.paneContext) private var paneContext
    let id: String

    @Environment(DevStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsApproval = false
    @State private var isWorking = false
    /// The review as it was when "Suivre cette PR" or "Approuver" took it from the list, drawn
    /// while the detail leaves or turns into the PR's.
    @State private var leaving: ReviewRequest?

    private var actions: DevActions { DevActions(store: store, toasts: toasts, router: router, openURL: openURL) }
    private var isOffline: Bool { store.state.error?.isConnectivity == true }
    private var route: Route { .dev(.review(id: id)) }

    var body: some View {
        Group {
            if leaving == nil, let pr = followedPR {
                // A followed PR has the full detail: CI, votes, description, the approval.
                PullRequestDetailView(id: pr.id)
            } else if let review = store.review(id) ?? leaving {
                content(review)
            } else {
                DevMissingItem(route: route) { [id] in $0.review(id) != nil }
            }
        }
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var followedPR: PullRequest? {
        guard let review = store.review(id) else { return nil }
        return store.activity?.prs.first { $0.host == review.host && $0.repo == review.repo && $0.number == review.number }
    }

    private func content(_ review: ReviewRequest) -> some View {
        let canApprove = review.hostActions && !review.host.isWork
        return DetailColumn {
            DetailHeader(title: review.title, subtitle: review.ref) {
                HostCapsule(host: review.host)
                Chip(DevCopy.string("dev.review.by \(review.author)"), symbol: "person.fill", tone: .neutral, size: .small)
            }
            StateCard(status: .attention, sentence: DevCopy.string("dev.review.sentence")) {
                if let updated = review.updated {
                    StateLine(symbol: "clock", text: DevCopy.string("dev.review.updated \(RelativeAge().ago(updated))"))
                }
                if review.host.isWork {
                    StateLine(symbol: "building.2", text: DevCopy.string("dev.work.host_only"))
                }
            }
            DetailSection(DevCopy.string("dev.review.next")) {
                VStack(alignment: .leading, spacing: 0) {
                    actionRow(DevCopy.string("dev.action.track"), detail: DevCopy.string("dev.review.track.detail"), symbol: "eye") {
                        leaving = review
                        ReviewActions.trackNow(review, actions) { dismiss() }
                    }
                    Divider().padding(.leading, Spacing.cardPadding + HubSize.statusGlyph + Spacing.m)
                    actionRow(DevCopy.string("dev.action.delegate_review"), detail: DevCopy.string("dev.review.delegate.detail"), symbol: "sparkles") {
                        router.open(.dev(.delegate(.init(kind: .review, id: review.id), mode: .review)))
                    }
                }
            }
        }
        .navigationTitle(review.ref)
        .devBarRoom(besideList: paneContext.isDetailPane)
        .toolbar {
            ToolbarItem(placement: barPlacement) {
                if canApprove {
                    DevBarButton(DevCopy.string("dev.action.approve"), systemImage: "checkmark.seal") { confirmsApproval = true }
                        .devProminent()
                        .disabled(isOffline || isWorking)
                } else {
                    DevBarButton(review.host.isWork ? DevCopy.string("dev.action.open_ado") : DevCopy.string("dev.action.open"), systemImage: "safari") {
                        actions.open(review.devURL)
                    }
                }
            }
            ToolbarItem(placement: barPlacement) {
                Menu {
                    Button(review.host.isWork ? DevCopy.string("dev.action.open_ado") : DevCopy.string("dev.action.open_browser"), systemImage: "safari") {
                        actions.open(review.devURL)
                    }
                    Button(DevCopy.string("dev.action.copy_link"), systemImage: "link") {
                        actions.copy(review.url, toast: DevCopy.string("dev.toast.link_copied"))
                    }
                } label: {
                    Label(CommonCopy.more, systemImage: "ellipsis")
                }
            }
        }
        .confirmationDialog(DevCopy.string("dev.confirm.approve \(review.ref)"), isPresented: $confirmsApproval, titleVisibility: .visible) {
            Button(DevCopy.string("dev.action.approve")) { approve(review) }
            Button(CommonCopy.cancel, role: .cancel) {}
        }
        .menuBarActions(\.itemActions, ItemActions(
            openInBrowser: { actions.open(review.devURL) },
            copyLink: { actions.copy(review.url, toast: DevCopy.string("dev.toast.link_copied")) }))
    }

    private func actionRow(_ title: String, detail: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: Spacing.m) {
                Image(systemName: symbol)
                    .foregroundStyle(Color.hub.tint)
                    .frame(width: HubSize.statusGlyph)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.hub.tint)
                    Text(detail).font(.footnote).foregroundStyle(Color.hub.rowSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.cardPadding)
            .padding(.vertical, Spacing.m)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func approve(_ review: ReviewRequest) {
        isWorking = true
        let actions = actions
        let route = route
        Task {
            defer { isWorking = false }
            leaving = review
            // A review becomes a watched PR first, so the approval lands on a record.
            let write = store.track(review: review.id)
            let outcome: DevWriteOutcome
            do throws(APIError) {
                outcome = try await write.commit()
            } catch {
                write.revert()
                leaving = nil
                actions.failed(error, retry: nil)
                return
            }
            guard outcome == .sent,
                let pr = store.activity?.prs.first(where: { $0.repo == review.repo && $0.number == review.number })
            else {
                // The follow waits in the outbox; an approval is never queued (§7.3).
                actions.failed(.offline, retry: nil)
                _ = actions.leave(route) { dismiss() }
                return
            }
            router.replaceDevDetail(route, with: .dev(.pullRequest(id: pr.id)))
            _ = await actions.host(DevCopy.string("dev.toast.approved \(review.ref)"), symbol: "checkmark.seal.fill") {
                () async throws(APIError) in try await store.approve(pr: pr.id)
            }
        }
    }

    private var barPlacement: ToolbarItemPlacement {
        #if os(iOS)
        DevBar.placement(besideList: paneContext.isDetailPane)
        #else
        .primaryAction
        #endif
    }
}

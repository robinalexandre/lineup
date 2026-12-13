import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// The frame of the four Dev lists (DESIGN §10): skeletons on a first load, the offline and
/// failure states, banners under the bar, pull to refresh, one freshness chip per source at the
/// foot. On the Mac the list's selection is the router's detail (the third column), and the
/// row keys of DESIGN §3.4 act on it: each list gives the actions of a route, Space unfolds.
struct DevListScreen<Rows: View>: View {
    let title: String
    /// The hosts whose freshness the list shows.
    let hosts: (DevActivity) -> [DevHost]
    let isEmpty: (DevActivity) -> Bool
    let empty: EmptyState
    var keyActions: @MainActor (Route) -> [ItemAction] = { _ in [] }
    var unfolded: Binding<Set<Route>>?
    @ViewBuilder let rows: (DevActivity) -> Rows

    @Environment(DevStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        content
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .task {
                if !store.state.isFresh { await store.refresh() }
            }
            .menuBarActions(\.sectionActions, SectionActions(refresh: { await refresh() }))
            .onChange(of: store.refused, initial: true) { _, refused in
                guard !refused.isEmpty else { return }
                for label in refused {
                    toasts.show(ToastItem(
                        DevCopy.string("dev.toast.refused \(label)"), symbol: "exclamationmark.triangle.fill",
                        symbolColor: .hub.statusAttention))
                }
                store.clearRefused()
            }
    }

    @ViewBuilder private var content: some View {
        switch store.state {
        case .empty:
            List {
                Section {
                    ForEach(0..<5, id: \.self) { SkeletonRow(seed: $0, density: rowDensity) }
                }
            }
            .listStyle(.plain)
            .disabled(true)
        case .failed(let error, nil):
            ScrollView {
                failure(error)
            }
            .refreshable { await refresh() }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        default:
            if let activity = store.activity {
                list(activity)
            }
        }
    }

    private func list(_ activity: DevActivity) -> some View {
        selectableList {
            banners(activity)
            if isEmpty(activity) {
                empty
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else {
                rows(activity)
            }
            Section {
                EmptyView()
            } footer: {
                FlowLayout(spacing: Spacing.m, lineSpacing: Spacing.xs) {
                    ForEach(hosts(activity), id: \.self) { host in
                        FreshnessChip(activity.freshness(for: host))
                    }
                }
                .padding(.top, Spacing.s)
                .padding(.bottom, Spacing.xxl)
            }
            .listSectionSeparator(.hidden)
        }
        .listStyle(.plain)
        .refreshable { await refresh() }
        .animation(HubMotion.rowClear, value: activity)
    }

    @ViewBuilder
    private func selectableList<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if os(macOS)
        List(selection: router.devSelection) { content() }
            .itemKeyboard(focused: router.detail, unfolded: unfolded) { keyActions($0) }
        #else
        // The rows carry their own vertical padding, and a header sits right above its rows.
        List { content() }
            .environment(\.defaultMinListRowHeight, 0)
            .environment(\.defaultMinListHeaderHeight, 0)
            .listSectionSpacing(0)
        #endif
    }

    @ViewBuilder
    private func banners(_ activity: DevActivity) -> some View {
        let now = HubClock.now
        let error = store.state.error
        let late = hosts(activity).map { activity.freshness(for: $0) }.filter { $0.bannerText(now: now) != nil }
        // At accessibility sizes two banners fill the screen before the first row: one says both.
        let stale: [SourceBanner] =
            typeSize.isAccessibilitySize && late.count > 1
            ? [TodayInbox.mergedStaleBanner(late) { Task { await refresh() } }]
            : late.compactMap { SourceBanner.stale($0, now: now) { Task { await refresh() } } }
        if error != nil || !stale.isEmpty {
            Section {
                VStack(spacing: Spacing.s) {
                    if let error {
                        if error.isConnectivity, let at = store.state.fetchedAt ?? activity.sources.github?.refreshedAt {
                            SourceBanner.offline(dataFrom: at)
                        } else {
                            SourceBanner.error(DevErrors.errorCase(error, dataFrom: activity.sources.github?.refreshedAt), now: now) {
                                Task { await store.refresh() }
                            }
                        }
                    }
                    ForEach(Array(stale.enumerated()), id: \.offset) { $0.element }
                }
                .listRowInsets(EdgeInsets(top: Spacing.s, leading: Spacing.screenMargin, bottom: Spacing.s, trailing: Spacing.screenMargin))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
    }

    @ViewBuilder
    private func failure(_ error: APIError) -> some View {
        if error.isConnectivity {
            EmptyState.offline { Task { await store.refresh() } }
        } else {
            let failure = DevErrors.errorCase(error, dataFrom: nil)
            EmptyState(
                ErrorCopy.message(for: failure), symbol: ErrorCopy.symbol(for: failure),
                actionTitle: ErrorCopy.isRetryable(failure) ? CommonCopy.retry : nil, actionSymbol: "arrow.clockwise",
                action: { Task { await store.refresh() } })
        }
    }

    private func refresh() async {
        let answer = await store.refreshNow()
        if answer?.skip(for: .ado) != nil, store.activity.map({ hosts($0).contains(.ado) }) == true {
            toasts.show(ToastItem(CommonCopy.refreshedWorkLater, symbol: "arrow.clockwise"))
        }
    }

    /// The rows' own density: the Mac's 36 pt comfortable row, the iPhone's 60 pt one.
    private var rowDensity: RowDensity { .regular }
}

/// A row that opens a Dev route: the Mac list's selection (its detail column), the detail pane
/// on an unfolded Duo split by `AdaptivePanes`, pushed otherwise.
struct DevRowLink<Label: View>: View {
    let route: Route
    @ViewBuilder let label: Label
    #if !os(macOS)
    @Environment(\.paneContext) private var paneContext
    #endif

    var body: some View {
        #if os(macOS)
        label.tag(route)
        #else
        Group {
            if paneContext.isSplit {
                PaneLink(value: route) { label }
            } else {
                NavigationLink(value: route) { label }
                    // The whole row pushes: the unfold chevron stays the one trailing affordance.
                    .navigationLinkIndicatorVisibility(.hidden)
            }
        }
            // No system vertical inset on top of the row's own padding (60 pt two-line row).
            .listRowInsets(EdgeInsets(top: 0, leading: Spacing.screenMargin, bottom: 0, trailing: Spacing.screenMargin))
            // One inset for every row, where the title column starts: an unread dot or an
            // indent must not move the separator.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + HubSize.statusGlyph + Spacing.m }
        #endif
    }
}

/// The header of a list section: uppercase title, count, and a chevron that folds it.
struct DevSectionHeader: View {
    let title: String
    let count: Int
    var note: String?
    var noteStatus: ItemStatus = .ready
    var subtitle: String?
    /// The first repo group's own fold, drawn under the title instead of `subtitle`.
    var group: RepoGroupHeader<EmptyView>?
    var isCollapsed: Binding<Bool>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button {
                withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) {
                    isCollapsed?.wrappedValue.toggle()
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        // `hubSectionHeaderStyle()` without its `.secondary`, which no outer
                        // style can override.
                        Text("\(title) (\(count))")
                            .font(.hub.sectionHeader)
                            .textCase(.uppercase)
                            .tracking(DevMetrics.headerTracking)
                            .foregroundStyle(DevHeaderColor.text)
                        if let note {
                            Text(note)
                                .font(.hub.sectionHeader)
                                .foregroundStyle(noteStatus.textColor)
                                .textCase(nil)
                        }
                    }
                    Spacer(minLength: Spacing.s)
                    if let isCollapsed {
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(DevHeaderColor.text)
                            .rotationEffect(.degrees(isCollapsed.wrappedValue ? -90 : 0))
                    }
                }
                .contentShape(.rect)
                .hubTouchTarget(width: false)
            }
            .buttonStyle(.plain)
            .disabled(isCollapsed == nil)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isCollapsed.map { $0.wrappedValue ? DevCopy.string("dev.section.collapsed") : DevCopy.string("dev.section.expanded") } ?? "")
            if let group {
                group
            } else if let subtitle {
                RepoSubheader(subtitle)
            }
        }
        .devHeaderInsets()
    }
}

extension View {
    /// A list header right above its first row on iPhone, the plain header's own padding off.
    @ViewBuilder
    func devHeaderInsets() -> some View {
        #if os(iOS)
        listRowInsets(EdgeInsets(top: Spacing.m, leading: Spacing.screenMargin, bottom: Spacing.xxs, trailing: Spacing.screenMargin))
        #else
        self
        #endif
    }
}

/// The words of a list header. They carry the structure of the four lists, so they take the
/// label colour, as the Mac draws them: the hierarchical `.secondary` falls under 2:1 inside
/// the iPhone's plain-list header, and even the plain secondary label stays at 3.4:1, under
/// the 4.5:1 of DESIGN §14. Case, size and weight keep them apart from the rows.
enum DevHeaderColor {
    static var text: Color { Color.primary }
}

/// The repo sub-header inside a section, monospaced caption.
struct RepoSubheader: View {
    let repo: String

    init(_ repo: String) {
        self.repo = repo
    }

    var body: some View {
        Text(repo)
            .font(.hub.ref(.caption, weight: .medium))
            .foregroundStyle(DevHeaderColor.text)
            .textCase(nil)
            .padding(.top, Spacing.xxs)
            .accessibilityLabel(DevCopy.string("dev.repo.label \(repo)"))
            .devHeaderInsets()
    }
}

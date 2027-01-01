import HubCore
import HubDesign
import HubStore
import SwiftUI

/// The Mac root (DESIGN §3.3): the sidebar, then the list, with the item it opened beside it.
/// The list fills the window until an item is open, so no column ever stands empty; Savoir
/// always fills it, holding its own Liste, Carte and fiche. The sidebar lists the same places
/// as the two hubs; its counts mean "needs you". The unified toolbar holds the scope, refresh,
/// search, the compose menu and the inspector toggle.
struct RootSplitView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var isRefreshing = false
    @AppStorage(SessionsListFocus.key) private var listHidden = false

    /// A session is open beside its list: the list may step aside to give it the whole width.
    private var focusesSession: Bool { TranscriptTarget(route: model.router.detail) != nil }
    private var hidesList: Bool { listHidden && focusesSession }

    var body: some View {
        @Bindable var router = model.router
        NavigationSplitView {
            ShellSidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: HubSize.sidebarWidth, max: 280)
        } detail: {
            // One column right of the sidebar, split by hand: the list keeps its identity, and
            // so its scroll position, when an item opens beside it.
            HStack(spacing: 0) {
                ListColumn()
                    .environment(\.shellColumn, .content)
                    .environment(\.paneContext, router.listColumnContext)
                    .inAppLinks(.list)
                    .frame(width: hidesList ? 0 : router.showsDetailColumn ? Self.listWidth : nil)
                    .frame(maxWidth: router.showsDetailColumn ? nil : .infinity)
                    .clipped()
                    .allowsHitTesting(!hidesList)
                    .accessibilityHidden(hidesList)
                if router.showsDetailColumn {
                    if !hidesList { Divider() }
                    ShellDetailColumn()
                }
            }
            .modifier(
                FaceOverScreens(
                    screen: router.sidebar?.rawValue ?? "app", title: router.sidebar?.title ?? "",
                    atChat: router.sidebar == .chat)
            )
            .modifier(ShellInspector(key: \.sheet))
        }
        .searchable(text: $router.searchQuery, placement: .toolbar, prompt: Text(ShellCopy.string("shell.toolbar.search")))
        .toolbar { toolbar }
        .overlay {
            if router.isPalettePresented {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.08)
                        .ignoresSafeArea()
                        .onTapGesture { router.isPalettePresented = false }
                    CommandPalettePanel(isPresented: $router.isPalettePresented)
                        .padding(.top, 96)
                }
                .transition(.opacity)
            }
        }
        .onChange(of: router.cover, initial: true) { _, cover in
            guard let cover else { return }
            if case .onboarding = cover { return }
            openWindow(id: CoverWindow.id)
        }
        .onChange(of: router.sidebar) {
            router.leave(hidden: model.capabilities.hiddenSpaces)
        }
        .onChange(of: model.capabilities.hiddenSpaces, initial: true) { _, hidden in
            router.leave(hidden: hidden)
        }
        .onChange(of: model.scope) { _, scope in
            Task { await model.overview.refresh(scope: scope) }
        }
        .frame(minWidth: 900, minHeight: 560)
    }

    /// The list beside an open item, as wide as the list column of Mail.
    static let listWidth: CGFloat = 360

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        @Bindable var model = model
        // Only where it changes the list; ⌘1, ⌘2 and ⌘3 work everywhere.
        if [.today, .knowledge].contains(model.router.sidebar) {
            ToolbarItem(placement: .principal) {
                ScopePicker(
                    selection: $model.scopeKind,
                    hiddenAttention: hiddenAttention)
                    .fixedSize()
            }
        } else {
            // The buttons after it stay at the end of the bar on every place.
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
                .sharedBackgroundVisibility(.hidden)
        }
        if focusesSession {
            ToolbarItem(placement: .navigation) {
                Button(SessionsListFocus.title(hidden: hidesList), systemImage: "list.bullet.rectangle") {
                    listHidden.toggle()
                }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .help(SessionsListFocus.title(hidden: hidesList))
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button(ShellCopy.string("shell.toolbar.refresh"), systemImage: "arrow.clockwise") {
                Task { await refresh() }
            }
            .symbolEffect(.rotate, isActive: isRefreshing)
            .disabled(isRefreshing)
            .help(ShellCopy.string("shell.toolbar.refresh"))
            // A list that makes its own items has its own button; File › New keeps every entry.
            if model.router.sidebar?.createsItems != true {
                ComposeMenu(space: nil)
                    .labelStyle(.titleAndIcon)
                    .help(ShellCopy.string("shell.compose"))
            }
            Button(ShellCopy.string("shell.toolbar.inspector"), systemImage: "sidebar.trailing") {
                toggleInspector()
            }
            .keyboardShortcut("0", modifiers: [.command, .option])
            .disabled(!isInspectorShown && inspectorRoute == nil)
            .help(ShellCopy.string("shell.toolbar.inspector"))
        }
    }

    private var isInspectorShown: Bool { model.router.sheet?.isInspector == true }

    /// What the inspector shows for the detail on screen: the transcript's outline. The fiche of
    /// Savoir opens itself from the map.
    private var inspectorRoute: Route? {
        if case .sessions(.transcript(let id, _)) = model.router.detail { return .sessions(.outline(id: id)) }
        return nil
    }

    private func toggleInspector() {
        if isInspectorShown {
            model.router.sheet = nil
        } else if let inspectorRoute {
            model.router.open(inspectorRoute)
        }
    }

    private var hiddenAttention: [SpaceKind: Int] {
        guard let counts = model.overview.state.value?.counts else { return [:] }
        return [.pro: counts.proAttention, .perso: counts.persoAttention]
    }

    private func refresh() async {
        isRefreshing = true
        defer { isRefreshing = false }
        await model.userRefresh(model.router.sidebar?.space)
    }
}

/// The list column: the sidebar item's list with what it opened pushed on it, Back leading to
/// the list before; or Recherche while the toolbar field holds a query. The stack takes the
/// sidebar item's identity, and Recherche one identity whatever the query, so typing never
/// rebuilds the search screen: it gets the query as a new route value.
private struct ListColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var router = model.router
        if router.searchQuery.isEmpty {
            NavigationStack(path: $router.contentPath) {
                RouteView(route: router.listRoot)
                    .unpairedBanner()
                    .navigationDestination(for: Route.self) { route in
                        RouteView(route: route).unpairedBanner()
                    }
            }
            .id(router.sidebar)
        } else {
            NavigationStack {
                RouteView(route: .search(.home(query: router.searchQuery)))
                    .unpairedBanner()
            }
        }
    }
}

/// The item the list opened, and what it pushed beyond it.
private struct ShellDetailColumn: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var router = model.router
        NavigationStack(path: $router.detailPath) {
            Group {
                if let detail = router.detail {
                    RouteView(route: detail)
                } else {
                    EmptyState.nothingSelected
                }
            }
            .routeDestinations()
        }
        .id(router.detail)
        .environment(\.shellColumn, .detail)
        .environment(\.paneContext, router.detailColumnContext)
        .inAppLinks(.detail)
    }
}

extension Router {
    /// The list column's rows open their item in the detail column; a list is pushed on the
    /// column. A `PaneList` gets the selection: choosing a row, with the mouse or the arrow
    /// keys, shows its item.
    var listColumnContext: PaneContext {
        PaneContext(
            isSplit: true, selected: detail.map(AnyHashable.init),
            opensInDetail: { value in (value.base as? Route).map { !$0.isList } ?? true },
            selection: Binding { self.detail.map(AnyHashable.init) } set: { value in
                if let route = value?.base as? Route { self.open(route) }
            }
        ) { value in
            guard let route = value.base as? Route else { return }
            self.open(route)
        }
    }

    /// The detail column's views open what they hold one step deeper, Back leading to them.
    var detailColumnContext: PaneContext {
        PaneContext(isSplit: false, selected: nil, isDetailPane: true) { value in
            if let route = value.base as? Route { self.push(route) }
        }
    }
}

/// Aujourd'hui, Discussion with the assistant's pages under it, Savoir and Lieux, then the PRO and
/// PERSO groups, then the timers and the sync line.
/// In Pro scope the PERSO group folds, and the reverse; the order never changes (DESIGN §2.2).
/// The assistant's pages and Santé are folded until the user opens them, which the device
/// remembers; going to a folded place by another way shows it for the time being.
struct ShellSidebar: View {
    @Environment(AppModel.self) private var model
    @State private var proExpanded = true
    @State private var persoExpanded = true
    @AppStorage("shell.sidebar.assistant.open") private var assistantKept = false
    @AppStorage("shell.sidebar.health.open") private var healthKept = false
    @State private var revealed: Set<Place> = []

    var body: some View {
        @Bindable var router = model.router
        List(selection: $router.sidebar) {
            let assistant = Place.assistantSidebar.filter(isShown)
            let pages = Array(assistant.dropFirst())
            // In a section, though it has no title: a group outside one left the list drawing the
            // selected place twice.
            Section {
                ForEach([.today] + assistant.prefix(1) + [Place.knowledge, .places].filter(isShown), id: \.self) { place in
                    if place == assistant.first, !pages.isEmpty {
                        let isOpen = expansion(of: .assistant, kept: $assistantKept)
                        DisclosureGroup(isExpanded: isOpen) {
                            ForEach(pages, id: \.self, content: row)
                        } label: {
                            row(place, hiding: isOpen.wrappedValue ? [] : pages)
                        }
                    } else {
                        row(place)
                    }
                }
            }
            let pro = model.capabilities.offers(Space.pro) ? Place.proSidebar.filter(isShown) : []
            if !pro.isEmpty {
                Section(ShellCopy.hub(.pro), isExpanded: $proExpanded) {
                    ForEach(pro, id: \.self, content: row)
                }
            }
            let perso = model.capabilities.offers(Space.perso) ? Place.persoSidebar.filter(isShown) : []
            let health = model.capabilities.offers(Space.perso) ? Place.healthPlaces.filter(isShown) : []
            if !perso.isEmpty || !health.isEmpty {
                Section(ShellCopy.hub(.perso), isExpanded: $persoExpanded) {
                    if !health.isEmpty {
                        let isOpen = expansion(of: .health, kept: $healthKept)
                        DisclosureGroup(isExpanded: isOpen) {
                            ForEach(health, id: \.self, content: row)
                        } label: {
                            Label {
                                Text(Place.health.title)
                            } icon: {
                                Image(systemName: Place.health.symbol).foregroundStyle(Place.health.tint)
                            }
                            .badge(isOpen.wrappedValue ? 0 : count(health))
                        }
                    }
                    ForEach(perso, id: \.self, content: row)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaBar(edge: .bottom, spacing: 0) { SidebarFoot() }
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .onChange(of: model.scope, initial: true) { _, scope in
            withAnimation(HubMotion.spring) {
                proExpanded = scope != .perso
                persoExpanded = scope != .pro
            }
        }
        .onChange(of: router.sidebar, initial: true) { _, place in
            guard let place else { return }
            if Place.healthPlaces.contains(place) { revealed.insert(.health) }
            if Place.assistantSidebar.filter(isShown).dropFirst().contains(place) { revealed.insert(.assistant) }
        }
        .task { await model.refreshHub(nil, ifOlderThan: AppModel.freshFor) }
    }

    /// Pro places always show (an empty list says why); Perso's leave when empty (DESIGN §7.1),
    /// and any place leaves when the hub does not serve it.
    private func isShown(_ place: Place) -> Bool {
        guard model.capabilities.offers(place) else { return false }
        return (place.space != .perso && place != .proBanking) || !model.summary(of: place).isHidden
    }

    private func expansion(of group: Place, kept: Binding<Bool>) -> Binding<Bool> {
        Binding {
            kept.wrappedValue || revealed.contains(group)
        } set: { open in
            revealed.remove(group)
            kept.wrappedValue = open
        }
    }

    private func count(_ places: [Place]) -> Int { places.reduce(0) { $0 + model.summary(of: $1).count } }

    private func row(_ place: Place) -> some View { row(place, hiding: []) }

    /// The chat carries the assistant's name, as the iPhone's tab does; its pages under it do not
    /// repeat it.
    private func title(of place: Place) -> String {
        let name = model.capabilities.assistantName
        switch place {
        case .chat: return name
        case .assistant: return model.capabilities.offers(Place.chat) ? ShellCopy.text("shell.place.assistant.pages \(name)") : name
        default: return place.title
        }
    }

    /// A folded group's row counts what its hidden places need too.
    private func row(_ place: Place, hiding hidden: [Place]) -> some View {
        let summary = model.summary(of: place)
        return Label {
            Text(title(of: place))
        } icon: {
            Image(systemName: place.symbol).foregroundStyle(place.tint)
        }
        .badge(summary.count + count(hidden))
        .help(place.fallback)
        .tag(place)
        .accessibilityValue(summary.spokenCount ?? "")
    }
}

/// "Minuteurs" while a timer runs, then the sync line: "À jour · 14:32", "Hors ligne · données
/// de 14:32" (DESIGN §3.3).
private struct SidebarFoot: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if model.timers.hasLive {
                Button {
                    model.router.open(.timers(.board))
                } label: {
                    HStack {
                        Label(Place.timers.title, systemImage: Place.timers.symbol)
                        Spacer()
                        if let soonest {
                            SoonestTimer(timer: soonest)
                                .font(.hub.meta)
                                .foregroundStyle(soonest.done ? Color.hub.timerAlarm : .secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                Divider()
            }
            HStack(spacing: Spacing.xs) {
                Image(systemName: status.symbol)
                    .foregroundStyle(status.color)
                    .accessibilityHidden(true)
                Text(status.text)
                    .lineLimit(1)
            }
            .font(.hub.meta)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A ringing timer first, then the one that ends soonest; paused ones last.
    private var soonest: KitchenTimer? {
        let now = HubClock.now
        return model.timers.board.timers.min { lhs, rhs in
            let left = (lhs.done ? 0 : 1, lhs.isPaused ? 1 : 0, lhs.remaining(at: now))
            let right = (rhs.done ? 0 : 1, rhs.isPaused ? 1 : 0, rhs.remaining(at: now))
            return left < right
        }
    }

    private var status: (text: String, symbol: String, color: Color) {
        let ages = RelativeAge()
        switch model.pairing {
        case .unpaired: return (ShellCopy.string("shell.sync.unpaired"), "lock.fill", .secondary)
        case .revoked: return (CommonCopy.string("banner.unpaired"), "lock.slash.fill", .hub.statusAttention)
        case .paired: break
        }
        switch model.overview.state {
        case .empty:
            return (CommonCopy.preparing, "arrow.triangle.2.circlepath", .secondary)
        case .cached(_, let at), .fresh(_, let at):
            return (ShellCopy.text("shell.sync.fresh \(ages.clock(at))"), "checkmark.circle", .hub.statusOk)
        case .failed(let error, let value):
            let at = value?.generatedAt ?? HubClock.now
            if error.isConnectivity {
                return (CommonCopy.string("banner.offline \(ages.clock(at))"), "wifi.slash", .secondary)
            }
            return (ShellCopy.text("shell.sync.failed \(ages.clock(at))"), "exclamationmark.triangle.fill", .hub.statusPending)
        }
    }
}

/// "04:12": the time left on a timer, counting down while it runs.
private struct SoonestTimer: View {
    let timer: KitchenTimer

    var body: some View {
        Group {
            if timer.done || timer.isPaused {
                Text(Duration.seconds(timer.remaining(at: HubClock.now).rounded(.up)), format: .time(pattern: .minuteSecond))
            } else {
                Text(timerInterval: HubClock.now...max(HubClock.now, timer.end), countsDown: true)
            }
        }
        .monospacedDigit()
    }
}

/// The runner, the cooking stepper and the photo viewer in their own window (DESIGN §3.2). A
/// sheet opened while this window is the key one attaches to it (`Router.coverSheet`).
struct CoverWindow: View {
    static let id = "cover"
    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        let router = model.router
        Group {
            if let route = router.cover, !route.isOnboarding {
                PresentedRoute(route: route, kind: .cover, model: model)
            } else {
                Color.clear.onAppear { dismissWindow(id: Self.id) }
            }
        }
        .frame(minWidth: 420, minHeight: 560)
        .onChange(of: appearsActive, initial: true) { _, active in
            router.isCoverWindowActive = active
        }
        .onDisappear {
            router.isCoverWindowActive = false
            if let cover = router.cover, !cover.isOnboarding { router.cover = nil }
        }
        .onChange(of: router.cover) { _, cover in
            if cover == nil { dismissWindow(id: Self.id) }
        }
    }
}

#Preview("Mac") {
    RootSplitView()
        .shellPresentations()
        .previewEnvironment()
        .frame(width: 1280, height: 800)
}

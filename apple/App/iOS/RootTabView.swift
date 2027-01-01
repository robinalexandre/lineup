import HubCore
import HubDesign
import SwiftUI

/// The iPhone root (DESIGN §3.1, §19): at most five tabs (`Router.Tab.shown`), so the system
/// never folds one under its own "Autre", each a list with its detail through `AdaptivePanes`,
/// so the open Duo held in landscape shows both and every other pose pushes. Only system
/// containers: folded, the system moves the tab bar and the bar items into its side strip by
/// itself.
struct RootTabView: View {
    @Environment(AppModel.self) private var model
    @Environment(WorkoutEngine.self) private var workout
    @Environment(TimerEngine.self) private var timers

    var body: some View {
        @Bindable var router = model.router
        let shown = Router.Tab.shown(by: model.capabilities)
        // The screen on top of the tab shown, for the face that floats over it.
        let stack = router.stacks[router.tab] ?? []
        let facing = stack.last.flatMap { Place.parent(of: $0) }
        let chatTab = router.tab == .assistant && model.capabilities.offers(Place.chat)
        let tabTitle = chatTab ? model.capabilities.assistantName : router.tab == .search ? "" : ShellCopy.tab(router.tab)
        TabView(selection: $router.tab) {
            Tab(ShellCopy.tab(.today), systemImage: "tray.full", value: Router.Tab.today) {
                TabPanes(tab: .today) {
                    TodayRootView(route: .inbox)
                        .toolbar {
                            ToolbarItem(placement: .primaryAction) { SettingsButton() }
                        }
                        .composeButton(space: model.scope.space)
                }
            }
            .badge(model.todayBadge)

            // With the chat, the assistant's tab opens on the conversation, its screens on its
            // card (DESIGN §7.13).
            if shown.contains(.assistant) {
                if model.capabilities.offers(Place.chat) {
                    Tab(model.capabilities.assistantName, systemImage: Place.chat.symbol, value: Router.Tab.assistant) {
                        TabPanes(tab: .assistant) { ChatRootView(route: .thread) }
                    }
                    .badge(model.chat.overview?.thread.pending ?? 0)
                } else {
                    Tab(model.capabilities.assistantName, systemImage: Place.assistant.symbol, value: Router.Tab.assistant) {
                        TabPanes(tab: .assistant) { SettingsRootView(route: .assistantHome) }
                    }
                }
            }

            if shown.contains(.pro) {
                Tab(ShellCopy.tab(.pro), systemImage: "chevron.left.forwardslash.chevron.right", value: Router.Tab.pro) {
                    TabPanes(tab: .pro) { HubScreen(space: .pro) }
                }
            }

            if shown.contains(.perso) {
                Tab(ShellCopy.tab(.perso), systemImage: "house", value: Router.Tab.perso) {
                    TabPanes(tab: .perso) { HubScreen(space: .perso) }
                }
            }

            Tab(value: Router.Tab.search, role: .search) {
                TabPanes(tab: .search) { SearchRootView(route: .home(query: nil)) }
            }
        }
        .modifier(PadSidebar())
        .modifier(
            FaceOverScreens(
                screen: facing?.rawValue ?? router.tab.rawValue,
                title: facing?.title ?? tabTitle,
                atChat: facing == .chat || (chatTab && stack.isEmpty)))
        .tabViewBottomAccessory(isEnabled: NowBar.isLive(workout: workout, timers: timers)) {
            NowBar()
        }
        .sensoryFeedback(.selection, trigger: tabChanges)
        .onChange(of: router.tab) {
            router.leave(hidden: model.capabilities.hiddenSpaces)
            let preferences = model.repository.stores.preferences
            Task {
                if await preferences.value.haptics { tabChanges += 1 }
            }
        }
        .onChange(of: model.capabilities.hiddenSpaces, initial: true) { _, hidden in
            router.leave(hidden: hidden)
        }
    }

    /// Counts the tab changes that the "Haptique" setting lets through (DESIGN §13.2).
    @State private var tabChanges = 0
}

/// The iPad, like the Mac, keeps its places in a sidebar and shows one area beside it (DESIGN
/// §3.3): the same tabs, as a system sidebar the person can still fold into a tab bar. Decided
/// by the device, not the size: the iPhone, the Duo included, keeps its tab bar in every pose.
private struct PadSidebar: ViewModifier {
    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content
                .tabViewStyle(.sidebarAdaptable)
                .defaultAdaptableTabBarPlacement(.sidebar)
        } else {
            content
        }
    }
}

/// One tab: its root and the path of what it opened, held by the router (DESIGN §19.5). The
/// list pane shows the deepest list (the hub, then the section's list with Back to the hub),
/// the detail pane the item (ARCHITECTURE §4.1).
private struct TabPanes<Root: View>: View {
    let tab: Router.Tab
    @ViewBuilder let root: Root
    @Environment(Router.self) private var router
    @AppStorage(SessionsListFocus.key) private var listHidden = false

    var body: some View {
        AdaptivePanes(path: router.stack(for: tab), isList: \.isList, companion: companion, hidesList: hidesList) {
            root
                .unpairedBanner()
        } destination: { route in
            PaneRouteView(route: route)
        }
        .proLock(space: tab.space == .pro ? .pro : nil)
    }

    /// An open session takes the whole width beside its list: always on the Duo, which has
    /// Back to the list, and on the iPad when the person hid the list.
    private func hidesList(_ route: Route) -> Bool {
        guard TranscriptTarget(route: route)?.isAgent == false else { return false }
        return ListFocus.hidesList(isSplit: true, itemFocuses: true, forced: Router.isPhone, preferred: listHidden)
    }

    /// Savoir in the list pane: the groups, or the fiche of the selected node, beside it
    /// (DESIGN §7.12.3), instead of an empty pane. A plain list has its pane from the start, so
    /// its rows keep a list's width.
    private func companion(_ list: Route?) -> AnyView? {
        if case .knowledge(.home) = list { return AnyView(KnowledgeCompanionPane()) }
        if let list, list.keepsListWidth {
            guard let place = Place.explained(by: list) else { return AnyView(EmptyState.nothingSelected) }
            return AnyView(EmptyState(place.fallback, detail: CommonCopy.nothingSelected, symbol: place.symbol, placement: .center))
        }
        // Beside a tab's first screen on the open Duo: what is new, or what this space waits for.
        // The iPad has its sidebar there already.
        guard list == nil, Router.isPhone else { return nil }
        switch tab {
        case .today: return AnyView(TodaySectionScreen(section: .news))
        case .pro: return AnyView(TodaySectionScreen(section: .attention, space: .pro))
        case .perso: return AnyView(TodaySectionScreen(section: .attention, space: .perso))
        default: return nil
        }
    }
}

extension Router {
    /// The phone family, the Duo included: it has no sidebar to fold, so an open session
    /// always takes the width.
    static var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// The tab's item of the detail pane (what its leading lists opened), when there is one.
    var detailItem: Route? { ListFocus.detailItem(in: stacks[tab] ?? [], isList: \.isList) }

    /// Back to the list: closes the detail pane's item.
    func closeDetailItem() {
        stacks[tab] = ListFocus.closingDetail(of: stacks[tab] ?? [], isList: \.isList)
    }
}

/// A route of a tab's path, told whether it sits in the detail pane.
private struct PaneRouteView: View {
    let route: Route
    @Environment(\.paneContext) private var pane

    var body: some View {
        RouteView(route: route)
            .environment(\.shellColumn, pane.isDetailPane ? .detail : .single)
            .inAppLinks(pane.isDetailPane ? .detail : .list)
            .unpairedBanner(isShown: !pane.isDetailPane)
    }
}

extension View {
    /// The compose menu of Aujourd'hui and the hubs (DESIGN §3.1), where the thumb is.
    func composeButton(space: Space?) -> some View { modifier(ComposeButton(space: space)) }
}

/// A round button above the tab bar, at the trailing edge of the list. The folded Duo's strip is
/// already under the thumb and the iPad has a pointer's bar: both keep it as a bar item.
private struct ComposeButton: ViewModifier {
    let space: Space?
    /// The open Duo on its side: the corner is no longer under the thumb, and the button would sit
    /// on the ends of the rows.
    @State private var width = MeasuredWidth(wideFrom: 700)
    @Environment(\.paneContext) private var pane

    func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            ToolbarEdgeReader { edge in
                place(content, inBar: edge != nil || width.isWide || pane.isSplit || !Router.isPhone)
            }
        } else {
            place(content, inBar: !Router.isPhone)
        }
    }

    /// Both placements are always applied with conditional contents, so folding never changes
    /// the identity of the screen under them (DESIGN §19.5).
    private func place(_ content: Content, inBar: Bool) -> some View {
        content
            .measuresWidth($width)
            .toolbar {
                if inBar {
                    ToolbarItem(placement: .primaryAction) { ComposeMenu(space: space) }
                }
            }
            .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
                if !inBar {
                    ComposeMenu(space: space)
                        .labelStyle(.iconOnly)
                        .font(.title2.weight(.semibold))
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        .tint(Color.hub.tint)
                        .padding(.trailing, Spacing.screenMargin)
                        .padding(.bottom, Spacing.s)
                        .accessibilityIdentifier("Compose")
                }
            }
    }
}

#Preview("Tabs") {
    RootTabView()
        .shellPresentations()
        .previewEnvironment()
}

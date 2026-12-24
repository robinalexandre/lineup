import HubCore
import HubDesign
import SwiftUI

/// "Tout voir": every row of one section of Aujourd'hui, in the same order and with the same
/// actions (DESIGN §5). On the Mac the inbox unfolds its sections in place; this screen still
/// serves a deep link there, with the same selection and keys as the inbox.
struct TodaySectionScreen: View {
    let section: TodaySection
    /// Only this space's rows, beside its hub.
    var space: Space?
    @Environment(AppModel.self) private var model
    @Environment(OverviewStore.self) private var overview
    @Environment(RemindersStore.self) private var reminders
    @Environment(Router.self) private var router
    @Environment(AppLock.self) private var lock
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var writes = 0
    @State private var confirmation: TodayConfirmation?
    @State private var selection: String?
    /// iPhone: what an action opens, pushed on this screen's stack like a tapped row.
    @State private var pushed: Route?

    var body: some View {
        Group {
            if let value = overview.state.value {
                let items = items(in: value)
                if items.isEmpty {
                    EmptyState(TodayCopy.string("today.section.empty"))
                } else {
                    list(items, value: value)
                        .listStyle(.plain)
                        .animation(HubMotion.adapted(HubMotion.rowClear, reduceMotion: reduceMotion), value: items.map(\.id))
                }
            } else if let error = overview.state.error {
                TodayErrorState(error: error) { Task { await overview.refresh(scope: model.scope) } }
            } else {
                List {
                    ForEach(0..<6, id: \.self) { SkeletonRow(seed: $0) }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if section == .news, let value = overview.state.value {
                ToolbarItem(placement: .primaryAction) {
                    TodayReadAllButton(items: items(in: value), actions: actions)
                }
            }
        }
        .refreshable { await overview.refresh(scope: model.scope) }
        .onChange(of: lock.isLocked) { _, locked in
            guard locked else { return }
            confirmation = nil
            selection = nil
        }
        .sensoryFeedback(.impact(weight: .light), trigger: writes)
        .confirmationDialog(
            TodayActions.confirmationTitle(confirmation),
            isPresented: Binding { confirmation != nil } set: { if !$0 { confirmation = nil } },
            titleVisibility: .visible, presenting: confirmation
        ) { confirmation in
            actions.confirmationButtons(confirmation)
        }
        .task {
            if overview.state.value == nil { await overview.refresh(scope: model.scope) }
            if reminders.state.value == nil { await reminders.refresh() }
        }
    }

    @ViewBuilder
    private func list(_ items: [AttentionItem], value: Overview) -> some View {
        #if os(macOS)
        List(selection: $selection) {
            ForEach(items) { item in
                label(item, value: value)
                    .tag(item.id)
                    .itemActions(leading: actions.leading(for: item), trailing: actions.trailing(for: item))
                    .proLockRedacted(space: item.space)
            }
        }
        .itemKeyboard(focused: selection) { id in
            items.first { $0.id == id }.map { actions.all(for: $0) } ?? []
        }
        .onChange(of: selection) { _, id in
            let item = id.flatMap { id in items.first { $0.id == id } }
            if let item { Task { await overview.markSeen(item) } }
            let route = item.flatMap(TodayMapping.route(for:))
            if router.detail != route { router.showDetail(route) }
        }
        .menuBarActions(\.itemActions, selection.flatMap { id in items.first { $0.id == id } }.map { actions.itemActions(for: $0) })
        #else
        List {
            ForEach(items) { item in
                Group {
                    if let route = TodayMapping.route(for: item) {
                        NavigationLink(value: route) { label(item, value: value) }
                            .simultaneousGesture(TapGesture().onEnded { Task { await overview.markSeen(item) } })
                    } else {
                        label(item, value: value)
                    }
                }
                .itemActions(leading: actions.leading(for: item), trailing: actions.trailing(for: item))
                .proLockRedacted(space: item.space)
                .listRowSeparator(item.id == items.first?.id ? .hidden : .automatic, edges: .top)
            }
        }
        .navigationDestination(item: $pushed) { RouteView(route: $0) }
        #endif
    }

    private func label(_ item: AttentionItem, value: Overview) -> some View {
        TodayItemRow(
            item: item, showsSpace: model.scope == .all,
            asLastSeen: TodayMapping.freshness(.ado, in: value.sources)?.level(now: HubClock.now) == .stale,
            readSynced: overview.readsSynced,
            handle: actions.handle(item).map { (actions.handledTitle, $0) })
    }

    private var actions: TodayActions {
        TodayActions(
            router: router, overview: overview, toasts: toasts, isProLocked: { lock.isLocked },
            open: { route in
                guard route.presentation == .push else {
                    router.open(route)
                    return
                }
                #if os(iOS)
                // This screen is the detail itself: replacing `router.detail` would drop it.
                pushed = route
                #else
                router.showDetail(route)
                #endif
            },
            repeats: { item in reminders.todayRepeats(item, in: overview.state.value) },
            reminderTime: { item in reminders.todayTime(item, in: overview.state.value) },
            confirm: { confirmation = $0 },
            willClear: { item in moveSelection(awayFrom: [item]) },
            willClearAll: { items in moveSelection(awayFrom: items) },
            onWrite: { writes += 1 })
    }

    private func moveSelection(awayFrom leaving: [AttentionItem]) {
        let gone = Set(leaving.map(\.id))
        guard let selected = selection, gone.contains(selected), let value = overview.state.value else { return }
        let ids = items(in: value).map(\.id)
        guard let index = ids.firstIndex(of: selected) else { return }
        selection = ids[(index + 1)...].first { !gone.contains($0) } ?? ids[..<index].last { !gone.contains($0) }
    }

    private func items(in value: Overview) -> [AttentionItem] {
        let scope: Scope = switch space {
        case .pro: .pro
        case .perso: .perso
        case nil: model.scope
        }
        return switch section {
        case .attention: value.attention.inScope(scope)
        case .running: value.running.inScope(scope)
        case .news: value.news.inScope(scope)
        case .sinceYesterday: value.sinceYesterday.inScope(scope)
        case .ready: value.ready.inScope(scope)
        }
    }

    private var title: String {
        switch section {
        case .attention: TodayCopy.string("today.section.attention")
        case .running: TodayCopy.string("today.section.running")
        case .news: TodayCopy.string("today.section.news")
        case .sinceYesterday: TodayCopy.string("today.section.since_yesterday")
        case .ready: TodayCopy.string("today.section.ready")
        }
    }
}

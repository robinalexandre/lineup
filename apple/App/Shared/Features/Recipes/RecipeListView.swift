import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Recettes or Guides (DESIGN §7.7): one row per guide of that kind, "5 étapes · 45 min", the
/// step reached when one is being followed and the soonest of its running timers.
struct RecipeListView: View {
    let kind: GuideKind
    @Environment(GuidesStore.self) private var store
    @Environment(TimerEngine.self) private var engine
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    /// The row whose "Supprimer" waits for its confirmation.
    @State private var deleting: GuideSummary?

    var body: some View {
        List {
            if let banner { Section { banner.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) } }
            if kind == .guide {
                Section {
                    Text(RecipesCopy.string("recipes.guide.intro"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .listRowInsets(EdgeInsets(top: 0, leading: Spacing.s, bottom: 0, trailing: Spacing.s))
                        .listRowBackground(Color.clear)
                }
            }
            if store.assistantRequestKind == kind, let request = store.assistantRequest {
                Section {
                    AssistantRequestBanner(
                        request: request, kind: kind, found: store.assistantGuides,
                        open: { router.open(.recipes(.overview(guideID: $0))) },
                        dismiss: { store.dismissAssistantRequest() })
                }
            }
            content
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .navigationTitle(RecipesCopy.listTitle(kind))
        .toolbar {
            if HubCapabilities.offering(.requests) {
                ToolbarItem(placement: .primaryAction) {
                    Button(RecipesCopy.askAssistant, systemImage: "sparkles", action: askAssistant)
                }
            }
        }
        .recipeDeleteConfirmation(kind, isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            if let deleting { actions(deleting).delete() }
        }
        .menuBarActions(\.sectionActions, SectionActions(newItem: HubCapabilities.offering(.requests) ? askAssistant : nil, refresh: { await store.refresh() }))
        .refreshable { await store.refresh() }
        .task { await store.refresh() }
    }

    private var guides: [GuideSummary]? {
        store.summaries(of: kind)
    }

    private func actions(_ guide: GuideSummary) -> RecipeActions {
        RecipeActions(id: guide.id, title: guide.title, kind: guide.kind, store: store, toasts: toasts, router: router)
    }

    private func askAssistant() { router.open(.recipes(.askAssistant(guideID: nil, kind: kind))) }

    @ViewBuilder
    private var content: some View {
        switch (guides, store.state) {
        case (nil, .empty):
            Section {
                ForEach(0..<4, id: \.self) { SkeletonRow(seed: $0) }
            }
        case (nil, .failed(let error, _)):
            Section {
                failure(error)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        case (let guides?, _) where guides.isEmpty:
            Section {
                EmptyState(
                    RecipesCopy.empty, symbol: symbol,
                    actionTitle: HubCapabilities.offering(.requests) ? RecipesCopy.askAssistant : nil,
                    action: askAssistant)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        case (let guides?, _):
            Section {
                ForEach(guides) { guide in
                    NavigationLink(value: Route.recipes(.overview(guideID: guide.id))) {
                        row(guide)
                    }
                    .contextMenu {
                        RecipeMenuItems(actions: actions(guide)) { deleting = guide }
                    }
                    #if os(iOS)
                    .swipeActions(edge: .trailing) {
                        // Not `.destructive`: the row stays until the confirmation says so.
                        Button(CommonCopy.delete, systemImage: "trash") { deleting = guide }
                            .tint(.red)
                    }
                    #endif
                }
            }
        default:
            EmptyView()
        }
    }

    private func row(_ guide: GuideSummary) -> some View {
        var context: [ItemRow<EmptyView>.Part] = []
        if let saved = engine.savedStep(for: guide.id) {
            context.append(.status(RecipesCopy.inProgress(saved + 1), .running))
        }
        if let steps = guide.steps { context.append(.text(RecipesCopy.steps(steps))) }
        if let minutes = guide.durationMinutes, minutes > 0 { context.append(.text(RecipesCopy.duration(minutes: minutes))) }
        let soonest = engine.timers(of: guide.id).filter { !$0.done && !$0.isPaused }.map(\.end).min()
        return ItemRow(
            guide.title,
            leading: .symbol(symbol, color),
            context: context,
            trailing: soonest.map { .countdown($0) } ?? .none,
            detail: guide.description.isEmpty ? nil : guide.description
        )
    }

    @ViewBuilder
    private func failure(_ error: APIError) -> some View {
        if error.isConnectivity {
            EmptyState.offline { Task { await store.refresh() } }
        } else {
            let failure = RecipesCopy.errorCase(error, lastSync: nil)
            EmptyState(
                ErrorCopy.message(for: failure),
                symbol: ErrorCopy.symbol(for: failure),
                actionTitle: ErrorCopy.isRetryable(failure) ? CommonCopy.retry : nil,
                actionSymbol: "arrow.clockwise",
                action: { Task { await store.refresh() } }
            )
        }
    }

    /// Offline or failing with something on screen: the list stays, a banner says why.
    private var banner: SourceBanner? {
        guard case .failed(let error, let last?) = store.state, !last.guides.isEmpty else { return nil }
        if error.isConnectivity {
            return SourceBanner(CommonCopy.offlineShort, symbol: "wifi.slash")
        }
        return SourceBanner.error(RecipesCopy.errorCase(error, lastSync: nil)) { Task { await store.refresh() } }
    }

    private var symbol: String { kind == .guide ? "list.bullet.clipboard" : "frying.pan" }
    private var color: Color { kind == .guide ? .hub.domainGuides : .hub.domainRecipes }
}

#Preview("Recettes") {
    NavigationStack { RecipeListView(kind: .recipe) }
        .previewEnvironment()
}

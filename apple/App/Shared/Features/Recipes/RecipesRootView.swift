import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Recettes and Guides: list, overview with checklist, cooking stepper (DESIGN §7.7).
struct RecipesRootView: View {
    let route: RecipesRoute
    @Environment(AppModel.self) private var model

    var body: some View {
        screen(for: KitchenDemo.value(model).flatMap(demoRoute) ?? route)
            .kitchenConnection()
            .task {
                guard let demo = KitchenDemo.value(model), case .list = route else { return }
                if ["overview", "stepper", "stepper-last", "checklist", "sheet-timers", "cover-stepper"].contains(demo) {
                    model.timers.seedDemo()
                }
                // The real presentations, through the router and the shell's sheet and cover.
                switch demo {
                case "sheet-timers": model.router.open(.timers(.board))
                case "cover-stepper": model.router.open(.recipes(.stepper(guideID: KitchenDemo.recipeID, step: 1)))
                default: break
                }
            }
    }

    @ViewBuilder
    private func screen(for route: RecipesRoute) -> some View {
        switch route {
        case .list(let kind):
            RecipeListView(kind: kind)
        case .overview(let id):
            RecipeOverviewView(guideID: id)
        case .stepper(let id, let step):
            CookingStepperView(guideID: id, startStep: step)
        case .checklist(let id):
            ChecklistRoute(guideID: id)
        case .edit(let id):
            GuideLookup(guideID: id) { RecipeEditorSheet(guide: $0) }
        case .addMeal(let id):
            GuideLookup(guideID: id) { RecipeMealSheet(guide: $0) }
        case .askAssistant(let id, let kind):
            AskAssistantSheet(guideID: id, kind: kind)
        }
    }

    /// `-HubDemo` names of the kitchen screens (`KitchenDemo`).
    private func demoRoute(_ name: String) -> RecipesRoute? {
        guard case .list = route else { return nil }
        return switch name {
        case "guides": .list(kind: .guide)
        case "overview": .overview(guideID: KitchenDemo.recipeID)
        case "guide-overview": .overview(guideID: KitchenDemo.guideID)
        case "stepper": .stepper(guideID: KitchenDemo.recipeID, step: 1)
        case "stepper-last": .stepper(guideID: KitchenDemo.recipeID, step: 4)
        case "checklist": .checklist(guideID: KitchenDemo.recipeID)
        default: nil
        }
    }
}

/// The checklist as a route of its own (a sheet over the stepper, opened by a link).
private struct ChecklistRoute: View {
    let guideID: String
    @Environment(GuidesStore.self) private var store

    var body: some View {
        Group {
            if let guide = store.guides[guideID]?.value?.guide {
                ChecklistSheet(guide: guide)
            } else {
                Color.clear
            }
        }
        .task(id: guideID) { await store.load(guide: guideID) }
    }
}

/// A sheet about one guide: loaded first when the overview did not; a guide that is gone says so.
private struct GuideLookup<Content: View>: View {
    let guideID: String
    @ViewBuilder let content: (Guide) -> Content
    @Environment(GuidesStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let guide = store.guide(guideID) {
                content(guide)
            } else if store.guides[guideID]?.error != nil {
                EmptyState(ErrorCopy.message(for: .notFound), symbol: "questionmark.folder", placement: .center)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button { dismiss() } label: { Label(CommonCopy.close, systemImage: "xmark") }
                        }
                    }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: guideID) {
            if store.guide(guideID) == nil { await store.load(guide: guideID) }
        }
    }
}

#Preview {
    NavigationStack { RecipesRootView(route: .list(kind: .recipe)) }
        .previewEnvironment()
}

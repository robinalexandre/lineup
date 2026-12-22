import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// What a recipe or a guide offers from its overview, its row and the Mac's menu bar:
/// "Ajouter comme repas" (recipes), "Modifier", "Demander à l’assistant" (recipes), "Supprimer".
@MainActor
struct RecipeActions {
    let id: String
    let title: String
    let kind: GuideKind
    let store: GuidesStore
    let toasts: ToastCenter
    let router: Router

    var canEdit: Bool { kind == .recipe || kind == .guide }
    /// Each only while the hub serves the meals, or the requests (hub-api.md §2.5).
    var canAddMeal: Bool { kind == .recipe && HubCapabilities.offering(.meals) }
    var canAskAssistant: Bool { kind == .recipe && HubCapabilities.offering(.requests) }

    func addMeal() { router.open(.recipes(.addMeal(guideID: id))) }
    func edit() { router.open(.recipes(.edit(guideID: id))) }
    func askAssistant() { router.open(.recipes(.askAssistant(guideID: id))) }

    /// After the confirmation: the guide goes at once, behind "Annuler"; the delete is sent once
    /// the toast is gone (the server then keeps it 30 days).
    func delete() {
        let store = store
        let toasts = toasts
        let id = id
        let title = title
        store.hide(id)
        toasts.show(ToastItem(
            RecipesCopy.deletedToast(kind), symbol: "trash", duration: 5,
            action: { store.unhide(id) },
            onExpire: {
                Task {
                    do throws(APIError) {
                        try await store.commitDelete(id, title: title)
                    } catch {
                        guard error != .notFound else { return }
                        toasts.show(MealsToasts.failure(error, retry: nil))
                    }
                }
            }))
    }

    /// The Mac's Édition › Supprimer: the confirmation first, as everywhere else.
    func itemActions(confirmDelete: @escaping @MainActor () -> Void) -> ItemActions {
        ItemActions(delete: confirmDelete)
    }
}

extension View {
    /// "Supprimer cette recette ?" with what becomes of it: 30 days in the trash, the assistant can put
    /// it back.
    func recipeDeleteConfirmation(_ kind: GuideKind, isPresented: Binding<Bool>, delete: @escaping () -> Void) -> some View {
        confirmationDialog(RecipesCopy.deleteTitle(kind), isPresented: isPresented, titleVisibility: .visible) {
            Button(CommonCopy.delete, role: .destructive, action: delete)
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(RecipesCopy.deleteMessage(kind))
        }
    }
}

/// The menu's items, the same in the overview's toolbar and a row's context menu.
struct RecipeMenuItems: View {
    let actions: RecipeActions
    let confirmDelete: () -> Void

    var body: some View {
        if actions.canAddMeal {
            Button(RecipesCopy.addMeal, systemImage: "fork.knife", action: actions.addMeal)
        }
        if actions.canEdit {
            Button(CommonCopy.edit, systemImage: "pencil", action: actions.edit)
        }
        if actions.canAskAssistant {
            Button(RecipesCopy.askAssistant, systemImage: "sparkles", action: actions.askAssistant)
        }
        Divider()
        Button(RecipesCopy.deleteAction(actions.kind), systemImage: "trash", role: .destructive, action: confirmDelete)
    }
}

/// The latest request to the assistant above the recipes: under way, then what came of it.
struct AssistantRequestBanner: View {
    let request: AssistantRequest
    let kind: GuideKind
    let found: [GuideSummary]
    let open: (String) -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            Group {
                if request.status.isFinished {
                    Image(systemName: request.status == .done ? "sparkles" : "exclamationmark.bubble")
                        .foregroundStyle(request.status == .done ? Color.hub.domainRecipes : Color.hub.statusAttention)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 24)
            .accessibilityHidden(true)
            Text(RecipesCopy.assistantStatus(request, kind: kind, found: found.count))
                .font(.hub.body)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let first = found.first {
                Button(RecipesCopy.see) { open(first.id) }
                    .buttonStyle(.borderless)
                    .font(.subheadline.weight(.semibold))
            }
            if request.status.isFinished {
                Button(action: dismiss) {
                    Label(CommonCopy.close, systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
        .animation(HubMotion.spring, value: request.status)
    }
}

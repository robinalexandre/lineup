import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Demander à l’assistant" (DESIGN §7.7): the ingredients as chips, how many recipes, the time and
/// the people, and the message they write, which stays editable. Once the person changes the
/// message it is theirs: the options no longer rewrite it until "Réécrire d'après les options".
/// The assistant answers in WhatsApp; the recipes she saves arrive in the list.
struct AskAssistantSheet: View {
    static let counts = 1...5
    static let times = [15, 30, 45, 60, 90]
    static let people = 1...8
    static let ingredientLimit = 12

    /// The recipe it was opened from: its ingredients start the list.
    let guideID: String?
    /// Recipes have their options; a guide only asks what the person wants to do.
    var kind = GuideKind.recipe
    @Environment(GuidesStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var ingredients: [String] = []
    @State private var newIngredient = ""
    @State private var subject = ""
    @State private var count = 3
    @State private var maxMinutes: Int?
    @State private var servings: Int?
    @State private var text = ""
    @State private var isOwnText = false
    @State private var isSending = false
    @State private var prepared = false
    /// One key for the sheet: a send whose answer was lost and is tapped again asks once.
    @State private var idempotencyKey = UUID().uuidString
    @FocusState private var addsIngredient: Bool

    private var generated: String {
        kind == .guide ? RecipesCopy.guidePrompt(subject) : RecipesCopy.prompt(ingredients: ingredients, count: count, maxMinutes: maxMinutes, servings: servings)
    }

    private var message: Binding<String> {
        Binding(
            get: { text },
            set: { value in
                text = String(value.prefix(AssistantRequestIn.limit))
                isOwnText = text != generated
            })
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            if kind == .guide {
                subjectSection
            } else {
                ingredientsSection
                optionsSection
            }
            messageSection
        }
        .formStyle(.grouped)
        .tint(Color.hub.tint)
        .navigationTitle(RecipesCopy.askAssistant)
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Label(CommonCopy.cancel, systemImage: "xmark") }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: send) { Label(RecipesCopy.string("recipes.ask.send"), systemImage: "paperplane.fill") }
                    .disabled(trimmed.isEmpty && !isSending)
                    .showsProgress(isSending)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .onAppear(perform: prepare)
        .task { await loadRecipe() }
        .onChange(of: generated) { _, new in
            if !isOwnText { text = new }
        }
        .interactiveDismissDisabled(isOwnText)
        .presentationDetents([.large])
        #if os(macOS)
            .frame(minWidth: 480, idealWidth: 560, minHeight: 560, idealHeight: 680)
        #endif
    }

    // MARK: Sections

    private var subjectSection: some View {
        Section {
            TextField(
                RecipesCopy.string("recipes.ask.subject"), text: $subject,
                prompt: Text(RecipesCopy.string("recipes.ask.subject.placeholder")), axis: .vertical)
                .lineLimit(1...4)
                .labelsHidden()
        } header: {
            Text(RecipesCopy.string("recipes.ask.subject"))
        } footer: {
            Text(RecipesCopy.string("recipes.guide.intro"))
        }
    }

    private var ingredientsSection: some View {
        Section {
            if !ingredients.isEmpty {
                FlowLayout(spacing: Spacing.s, lineSpacing: Spacing.s) {
                    ForEach(ingredients, id: \.self) { name in
                        Button {
                            withAnimation(HubMotion.spring) { ingredients.removeAll { $0 == name } }
                        } label: {
                            Label(name, systemImage: "xmark.circle.fill")
                                .labelStyle(TrailingIcon())
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, Spacing.m)
                                .frame(minHeight: HubSize.touchTarget - 8)
                                .background(Color.hub.domainRecipes.opacity(0.15), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(RecipesCopy.string("recipes.ask.ingredient.remove \(name)"))
                    }
                }
                .padding(.vertical, Spacing.xs)
            }
            HStack {
                TextField(
                    RecipesCopy.string("recipes.ask.ingredients"), text: $newIngredient,
                    prompt: Text(RecipesCopy.string("recipes.ask.ingredient.placeholder")))
                    .focused($addsIngredient)
                    .submitLabel(.done)
                    .onSubmit(addIngredient)
                    .labelsHidden()
                Button(RecipesCopy.string("recipes.ask.add"), action: addIngredient)
                    .disabled(newIngredient.trimmingCharacters(in: .whitespaces).isEmpty || ingredients.count >= Self.ingredientLimit)
            }
        } header: {
            Text(RecipesCopy.string("recipes.ask.ingredients"))
        }
    }

    private var optionsSection: some View {
        Section(RecipesCopy.string("recipes.ask.options")) {
            Stepper(value: $count, in: Self.counts) {
                LabeledContent(RecipesCopy.string("recipes.ask.count")) {
                    Text(count.formatted(.number.locale(.hub))).monospacedDigit()
                }
            }
            Picker(RecipesCopy.string("recipes.ask.max_time"), selection: $maxMinutes) {
                Text(RecipesCopy.string("recipes.ask.any")).tag(Int?.none)
                ForEach(Self.times, id: \.self) { minutes in
                    Text(RecipesCopy.duration(minutes: minutes)).tag(Int?.some(minutes))
                }
            }
            Picker(RecipesCopy.string("recipes.ask.servings"), selection: $servings) {
                Text(RecipesCopy.string("recipes.ask.any")).tag(Int?.none)
                ForEach(Array(Self.people), id: \.self) { people in
                    Text(people.formatted(.number.locale(.hub))).tag(Int?.some(people))
                }
            }
        }
    }

    private var messageSection: some View {
        Section {
            TextField(RecipesCopy.string("recipes.ask.message"), text: message, axis: .vertical)
                .lineLimit(3...10)
                .accessibilityLabel(RecipesCopy.string("recipes.ask.message"))
            if isOwnText {
                Button(RecipesCopy.string("recipes.ask.rewrite"), systemImage: "arrow.counterclockwise") {
                    text = generated
                    isOwnText = false
                }
            }
        } header: {
            Text(RecipesCopy.string("recipes.ask.message"))
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(RecipesCopy.string("recipes.ask.footnote"))
                HStack {
                    Spacer()
                    CharacterCounter(count: text.count, limit: AssistantRequestIn.limit)
                }
            }
        }
    }

    // MARK: Actions

    private func prepare() {
        guard !prepared else { return }
        prepared = true
        if let guideID, let guide = store.guide(guideID) { startFrom(guide) }
        text = generated
    }

    /// The recipe's first ingredients, until the person has picked their own.
    private func startFrom(_ guide: Guide) {
        guard ingredients.isEmpty, !isOwnText else { return }
        var seen = Set<String>()
        ingredients = guide.ingredients.map { $0.name.lowercased(with: .hub) }
            .filter { seen.insert($0).inserted }
            .prefix(5)
            .map { $0 }
    }

    /// Opened from a row whose recipe was never opened: it is read first.
    private func loadRecipe() async {
        guard let guideID, store.guide(guideID) == nil else { return }
        await store.load(guide: guideID)
        if let guide = store.guide(guideID) { startFrom(guide) }
    }

    /// "courgette, feta" adds two chips.
    private func addIngredient() {
        let names = newIngredient.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        withAnimation(HubMotion.spring) {
            for name in names where !ingredients.contains(name) && ingredients.count < Self.ingredientLimit {
                ingredients.append(name)
            }
        }
        newIngredient = ""
        addsIngredient = true
    }

    private func send() {
        let words = trimmed
        guard !words.isEmpty, !isSending else { return }
        isSending = true
        let store = store
        let toasts = toasts
        let key = idempotencyKey
        Task {
            defer { isSending = false }
            do throws(APIError) {
                switch try await store.ask(words, for: kind, idempotencyKey: key) {
                case .sent:
                    toasts.show(ToastItem(RecipesCopy.asked, symbol: "paperplane.fill", symbolColor: .hub.domainRecipes, actionTitle: nil, duration: 4))
                case .queued:
                    toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", actionTitle: nil, duration: 3))
                }
                dismiss()
            } catch {
                toasts.show(MealsToasts.failure(error) { send() })
            }
        }
    }
}

/// The title, then the icon: a chip's "×" comes after the name.
private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Spacing.xs) {
            configuration.title
            configuration.icon.foregroundStyle(.secondary)
        }
    }
}

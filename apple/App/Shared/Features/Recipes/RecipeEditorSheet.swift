import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Modifier la recette" (DESIGN §7.7): the title, servings, total time, description, then the
/// ingredients (quantity and name, a group) and the steps (text, a title, a timer), each line
/// added, removed and moved. A `412` keeps the draft and shows the version saved elsewhere
/// beside it; "Reprendre cette version" starts again from that one.
struct RecipeEditorSheet: View {
    /// The guide as the store holds it now: after a `412`, the version saved elsewhere.
    let guide: Guide
    @Environment(GuidesStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var error: APIError?
    @State private var isSaving = false
    @State private var showsValidation = false
    @State private var confirmsDiscard = false
    @State private var showsCurrent = true
    @State private var validationTrigger = 0
    #if os(iOS)
    @State private var editMode: EditMode = .inactive
    #endif

    private var draft: Binding<RecipeDraft> {
        Binding(
            get: { store.editDrafts[guide.id] ?? RecipeDraft(guide) },
            set: { store.editDrafts[guide.id] = $0 })
    }

    private var isDirty: Bool {
        guard let draft = store.editDrafts[guide.id] else { return false }
        return draft.edit != RecipeEdit(guide)
    }

    var body: some View {
        Form {
            if let banner { Section { banner.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) } }
            if isChangedElsewhere { currentVersion }
            generalSection
            ingredientsSection
            stepsSection
        }
        .formStyle(.grouped)
        #if os(iOS)
        .environment(\.editMode, $editMode)
        #endif
        .tint(Color.hub.tint)
        .navigationTitle(RecipesCopy.editTitle(guide.kind))
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: cancel) { Label(CommonCopy.cancel, systemImage: "xmark") }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: save) { Label(CommonCopy.save, systemImage: "checkmark") }
                    .showsProgress(isSaving, expecting: .quick)
                    .keyboardShortcut("s", modifiers: .command)
            }
        }
        .interactiveDismissDisabled(isDirty)
        .confirmationDialog(CommonCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button(CommonCopy.discardConfirm, role: .destructive) { close() }
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .sensoryFeedback(.error, trigger: validationTrigger)
        .onAppear { store.beginEditing(guide) }
        .onDisappear {
            // A draft left unchanged is no draft: the next "Modifier" starts from the recipe.
            if !isDirty, !isSaving { store.endEditing(guide.id) }
        }
        .presentationDetents([.large])
        #if os(macOS)
            .frame(minWidth: 520, idealWidth: 620, minHeight: 600, idealHeight: 780)
        #endif
    }

    // MARK: Sections

    private var generalSection: some View {
        Section {
            TextField(RecipesCopy.string("recipes.edit.title"), text: limited(draft.title, RecipeDraft.titleLimit), axis: .vertical)
                .font(.hub.cardTitle)
                .lineLimit(1...3)
            if showsValidation, draft.wrappedValue.problems.contains(.title) {
                FieldError(RecipesCopy.string("recipes.edit.error.title"))
            } else if let detail = fieldError("title") {
                FieldError(detail)
            }
            LabeledContent(RecipesCopy.string("recipes.edit.servings")) {
                TextField(
                    RecipesCopy.string("recipes.edit.servings"), text: limited(draft.servings, RecipeDraft.servingsLimit),
                    prompt: Text(RecipesCopy.string("recipes.edit.servings.placeholder")))
                    .multilineTextAlignment(.trailing)
                    .labelsHidden()
            }
            Stepper(value: draft.durationMinutes, in: RecipeDraft.durationRange, step: 5) {
                LabeledContent(RecipesCopy.string("recipes.edit.duration")) {
                    Text(
                        draft.wrappedValue.durationMinutes > 0
                            ? RecipesCopy.duration(minutes: draft.wrappedValue.durationMinutes)
                            : RecipesCopy.string("recipes.edit.duration.none"))
                        .monospacedDigit()
                }
            }
            TextField(
                RecipesCopy.string("recipes.edit.description"), text: limited(draft.description, RecipeDraft.descriptionLimit),
                axis: .vertical)
                .lineLimit(2...6)
        }
    }

    private var ingredientsSection: some View {
        Section {
            ForEach(draft.ingredients) { $line in
                IngredientEditorRow(
                    line: $line, number: number(of: line.id, in: draft.wrappedValue.ingredients),
                    showsError: showsValidation && draft.wrappedValue.problems.contains(.ingredient(line.id)),
                    move: { offset in RecipeDraft.move(line.id, by: offset, in: &draft.wrappedValue.ingredients) },
                    remove: { remove(ingredient: line.id) })
            }
            .onMove { draft.wrappedValue.ingredients.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { draft.wrappedValue.ingredients.remove(atOffsets: $0) }
            Button {
                withAnimation(HubMotion.spring) { draft.wrappedValue.addIngredient() }
            } label: {
                Label(RecipesCopy.string("recipes.edit.add_ingredient"), systemImage: "plus.circle.fill")
            }
            .disabled(draft.wrappedValue.ingredients.count >= RecipeDraft.maxLines)
        } header: {
            sectionHeader(RecipesCopy.checklistTitle(guide.kind))
        }
    }

    private var stepsSection: some View {
        Section {
            ForEach(draft.steps) { $line in
                StepEditorRow(
                    line: $line, number: number(of: line.id, in: draft.wrappedValue.steps),
                    showsError: showsValidation && draft.wrappedValue.problems.contains(.step(line.id)),
                    move: { offset in RecipeDraft.move(line.id, by: offset, in: &draft.wrappedValue.steps) },
                    remove: { remove(step: line.id) })
            }
            .onMove { draft.wrappedValue.steps.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { draft.wrappedValue.steps.remove(atOffsets: $0) }
            Button {
                withAnimation(HubMotion.spring) { draft.wrappedValue.addStep() }
            } label: {
                Label(RecipesCopy.string("recipes.edit.add_step"), systemImage: "plus.circle.fill")
            }
            .disabled(draft.wrappedValue.steps.count >= RecipeDraft.maxLines)
        } header: {
            sectionHeader(RecipesCopy.stepsTitle)
        } footer: {
            if showsValidation, draft.wrappedValue.problems.contains(.noStep) {
                FieldError(RecipesCopy.string("recipes.edit.error.steps"))
            }
        }
    }

    /// The section's name, with "Réordonner" on iPhone, where dragging a line needs edit mode.
    private func sectionHeader(_ title: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            #if os(iOS)
            Button(editMode.isEditing ? CommonCopy.done : RecipesCopy.string("recipes.edit.reorder")) {
                withAnimation { editMode = editMode.isEditing ? .inactive : .active }
            }
            .font(.footnote.weight(.semibold))
            .textCase(nil)
            #endif
        }
    }

    /// The recipe as it was saved elsewhere, beside the draft, after a `412`.
    private var currentVersion: some View {
        Section {
            DisclosureGroup(isExpanded: $showsCurrent) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(verbatim: guide.title).font(.hub.cardTitle)
                    if !guide.servings.isEmpty { Text(verbatim: guide.servings).foregroundStyle(.secondary) }
                    ForEach(Array(guide.ingredients.enumerated()), id: \.offset) { _, item in
                        Text(verbatim: [item.quantity, item.name].filter { !$0.isEmpty }.joined(separator: " "))
                            .font(.hub.footnote)
                    }
                    Text(RecipesCopy.steps(guide.steps.count)).font(.hub.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Spacing.xs)
                Button(RecipesCopy.string("recipes.edit.use_current")) {
                    store.restartEditing(from: guide)
                    error = nil
                }
            } label: {
                Text(RecipesCopy.string("recipes.edit.current_version")).font(.hub.cardTitle)
            }
        }
    }

    // MARK: State

    private var isChangedElsewhere: Bool {
        if case .changedElsewhere = error { return true }
        return false
    }

    private var banner: SourceBanner? {
        guard let error else { return nil }
        switch error {
        case .changedElsewhere:
            return SourceBanner(ErrorCopy.message(for: .changedElsewhere), symbol: "arrow.triangle.branch", tone: .caution)
        case .invalid(let field, let detail) where field != "title":
            return SourceBanner(detail, symbol: "exclamationmark.triangle", tone: .critical)
        default:
            return nil
        }
    }

    private func fieldError(_ name: String) -> String? {
        if case .invalid(let field, let detail) = error, field == name { return detail }
        return nil
    }

    private func number<Value>(of id: UUID, in lines: [RecipeDraft.Line<Value>]) -> Int {
        (lines.firstIndex { $0.id == id } ?? 0) + 1
    }

    // MARK: Actions

    private func remove(ingredient id: UUID) {
        withAnimation(HubMotion.spring) { draft.wrappedValue.ingredients.removeAll { $0.id == id } }
    }

    private func remove(step id: UUID) {
        withAnimation(HubMotion.spring) { draft.wrappedValue.steps.removeAll { $0.id == id } }
    }

    private func cancel() {
        if isDirty { confirmsDiscard = true } else { close() }
    }

    private func close() {
        store.endEditing(guide.id)
        dismiss()
    }

    private func save() {
        guard !isSaving else { return }
        let current = draft.wrappedValue
        guard current.isValid else {
            showsValidation = true
            validationTrigger += 1
            return
        }
        isSaving = true
        let id = guide.id
        let kind = guide.kind
        Task {
            defer { isSaving = false }
            do throws(APIError) {
                let outcome = try await store.save(id, current.edit)
                error = nil
                switch outcome {
                case .sent:
                    toasts.show(ToastItem(RecipesCopy.savedToast(kind), symbol: "checkmark", symbolColor: .hub.statusOk, actionTitle: nil, duration: 3))
                case .queued:
                    toasts.show(ToastItem(CommonCopy.pendingSend, symbol: "arrow.triangle.2.circlepath", actionTitle: nil, duration: 3))
                }
                dismiss()
            } catch {
                switch error {
                case .changedElsewhere, .invalid:
                    self.error = error
                    showsCurrent = true
                default:
                    toasts.show(MealsToasts.failure(error) { save() })
                }
            }
        }
    }
}

/// One ingredient: its quantity (with its unit, "200 g") beside its name, its group under them.
private struct IngredientEditorRow: View {
    @Binding var line: RecipeDraft.Line<Ingredient>
    let number: Int
    let showsError: Bool
    let move: (Int) -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.s) { quantity.frame(width: 110); name }
                VStack(alignment: .leading, spacing: Spacing.xs) { name; quantity }
            }
            TextField(RecipesCopy.string("recipes.edit.group"), text: limited($line.value.group, RecipeDraft.groupLimit))
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
            if showsError { FieldError(RecipesCopy.string("recipes.edit.error.ingredient")) }
        }
        .padding(.vertical, Spacing.xxs)
        .lineActions(move: move, remove: remove)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RecipesCopy.string("recipes.edit.ingredient \(number)"))
    }

    private var quantity: some View {
        TextField(RecipesCopy.string("recipes.edit.ingredient.quantity"), text: limited($line.value.quantity, RecipeDraft.quantityLimit))
            .monospacedDigit()
    }

    private var name: some View {
        TextField(RecipesCopy.string("recipes.edit.ingredient.name"), text: limited($line.value.name, RecipeDraft.nameLimit))
    }
}

/// One step: its text, an optional title, and a timer in minutes and seconds with its name.
private struct StepEditorRow: View {
    @Binding var line: RecipeDraft.Line<GuideStep>
    let number: Int
    let showsError: Bool
    let move: (Int) -> Void
    let remove: () -> Void

    private var hasTimer: Binding<Bool> {
        Binding(
            get: { line.value.timer > 0 },
            set: { line.value.timer = $0 ? max(line.value.timer, 300) : 0 })
    }

    private var minutes: Binding<Int> {
        Binding(
            get: { line.value.timer / 60 },
            set: { line.value.timer = max(5, $0 * 60 + line.value.timer % 60) })
    }

    private var seconds: Binding<Int> {
        Binding(
            get: { line.value.timer % 60 },
            set: { line.value.timer = max(5, (line.value.timer / 60) * 60 + $0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(RecipesCopy.stepNumber(number))
                .font(.hub.meta)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(RecipesCopy.string("recipes.edit.step.title"), text: limited($line.value.title, RecipeDraft.stepTitleLimit))
                .font(.hub.cardTitle)
            TextField(RecipesCopy.string("recipes.edit.step.text"), text: limited($line.value.text, RecipeDraft.stepTextLimit), axis: .vertical)
                .lineLimit(2...8)
            if showsError { FieldError(RecipesCopy.string("recipes.edit.error.step")) }
            Toggle(isOn: hasTimer.animation(HubMotion.spring)) {
                Label(RecipesCopy.string("recipes.edit.timer"), systemImage: "timer")
            }
            if line.value.timer > 0 {
                Stepper(value: minutes, in: 0...(24 * 60)) {
                    Text(RecipesCopy.string("recipes.edit.timer.minutes \(minutes.wrappedValue)")).monospacedDigit()
                }
                Stepper(value: seconds, in: 0...55, step: 5) {
                    Text(RecipesCopy.string("recipes.edit.timer.seconds \(seconds.wrappedValue)")).monospacedDigit()
                }
                TextField(RecipesCopy.string("recipes.edit.timer.label"), text: limited($line.value.timerLabel, RecipeDraft.timerLabelLimit))
            }
        }
        .padding(.vertical, Spacing.xxs)
        .lineActions(move: move, remove: remove)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(RecipesCopy.stepNumber(number))
    }
}

extension View {
    /// "Monter", "Descendre", "Retirer": in the context menu, as VoiceOver actions, and the
    /// swipe on iPhone.
    fileprivate func lineActions(move: @escaping (Int) -> Void, remove: @escaping () -> Void) -> some View {
        let up = RecipesCopy.string("recipes.edit.move_up")
        let down = RecipesCopy.string("recipes.edit.move_down")
        let removal = RecipesCopy.string("recipes.edit.remove")
        return self
            .contextMenu {
                Button(up, systemImage: "arrow.up") { withAnimation(HubMotion.spring) { move(-1) } }
                Button(down, systemImage: "arrow.down") { withAnimation(HubMotion.spring) { move(1) } }
                Divider()
                Button(removal, systemImage: "trash", role: .destructive, action: remove)
            }
            .accessibilityAction(named: Text(up)) { move(-1) }
            .accessibilityAction(named: Text(down)) { move(1) }
            .accessibilityAction(named: Text(removal), remove)
            #if os(iOS)
            .swipeActions(edge: .trailing) {
                Button(removal, systemImage: "trash", role: .destructive, action: remove)
            }
            #endif
    }
}

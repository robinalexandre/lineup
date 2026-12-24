import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Nouveau handoff" (DESIGN §6.6): a note to pick up on a computer. Unsigned and never run by
/// itself, unless a computer and "Maintenant" or "Plus tard" are chosen: the hub then signs it
/// and that computer runs it by itself.
struct NewHandoffSheet: View {
    @Environment(HandoffsStore.self) private var store
    @Environment(AppModel.self) private var model
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var form: NewHandoffForm
    @State private var showsErrors: Bool
    @State private var serverError: APIError?
    @State private var isSaving = false
    @State private var confirmsDiscard = false
    @State private var isClosing = false
    @State private var idempotencyKey = UUID().uuidString
    @FocusState private var focus: NewHandoffForm.Field?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// `form` and `showsErrors` start the sheet already filled in, for the snapshots.
    init(form: NewHandoffForm = NewHandoffForm(), showsErrors: Bool = false) {
        _form = State(initialValue: form)
        _showsErrors = State(initialValue: showsErrors)
    }

    var body: some View {
        Form {
            if let banner {
                Section { banner }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                field(.title) {
                    TextField(HandoffsCopy.string("handoffs.form.title"), text: limited($form.title, NewHandoffForm.titleLimit), axis: .vertical)
                        .font(.hub.cardTitle)
                }
            }
            Section {
                field(.repo) {
                    // At accessibility sizes the suggestions menu takes a line of its own, so the
                    // field keeps the whole row and its hint scales with the others.
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs)) : AnyLayout(HStackLayout())
                    layout {
                        TextField(HandoffsCopy.string("handoffs.form.repo"), text: limited($form.repo, 200), prompt: Text(Self.prompt("handoffs.form.repo")))
                            .font(.hub.ref(.body))
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            #endif
                        repoMenu
                    }
                }
                field(.branch) {
                    TextField(HandoffsCopy.string("handoffs.form.branch"), text: limited($form.branch, NewHandoffForm.titleLimit), prompt: Text(Self.prompt("handoffs.form.branch")))
                        .font(.hub.ref(.body))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                }
                Picker(selection: $form.space) {
                    Text(SpaceKind.pro.name).tag(Space.pro)
                    Text(SpaceKind.perso.name).tag(Space.perso)
                } label: {
                    Label(HandoffsCopy.string("handoffs.form.space"), systemImage: "square.split.2x1")
                }
                .pickerStyle(.segmented)
            }
            Section {
                longField(.goal, title: HandoffsCopy.string("handoffs.form.goal"), prompt: HandoffsCopy.string("handoffs.form.goal.prompt"), text: $form.goal)
            } header: {
                Text(HandoffsCopy.string("handoffs.form.goal"))
            }
            Section {
                longField(.whereItStands, title: HandoffsCopy.string("handoffs.form.where"), prompt: HandoffsCopy.string("handoffs.form.where.prompt"), text: $form.whereItStands)
            } header: {
                Text(HandoffsCopy.string("handoffs.form.where"))
            }
            Section {
                longField(.nextSteps, title: HandoffsCopy.string("handoffs.form.next"), prompt: HandoffsCopy.string("handoffs.form.next.prompt"), text: $form.nextSteps)
            } header: {
                Text(HandoffsCopy.string("handoffs.form.next"))
            }
            HandoffLaunchFields(choice: $form.launch)
        }
        .formStyle(.grouped)
        .tint(Color.hub.tint)
        .navigationTitle(HandoffsCopy.string("handoffs.new"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: cancel) {
                    Label(CommonCopy.cancel, systemImage: "xmark")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: save) {
                    Label(HandoffsCopy.string("handoffs.form.create"), systemImage: "checkmark")
                }
                .disabled(store.isReadOnly && !isSaving)
                .showsProgress(isSaving, expecting: .quick)
            }
        }
        // A swipe down (or Esc) on a dirty form asks, as the Annuler button does (DESIGN §3.2).
        .dismissalConfirmationDialog(CommonCopy.discardTitle, shouldPresent: form.isDirty && !isClosing) {
            Button(CommonCopy.discardConfirm, role: .destructive) { close() }
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .confirmationDialog(CommonCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button(CommonCopy.discardConfirm, role: .destructive) { close() }
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .sensoryFeedback(.error, trigger: showsErrors) { _, new in new && !form.isValid }
        .onAppear {
            if model.scope == .perso { form.space = .perso }
            if focus == nil { focus = .title }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 460, idealWidth: 520, minHeight: 560)
        #endif
    }

    private var repoMenu: some View {
        Menu {
            Button(HandoffsCopy.string("handoffs.form.repo.none")) { form.repo = "" }
            if !store.repos.isEmpty {
                Divider()
                ForEach(store.repos, id: \.self) { repo in
                    Button(repo) { form.repo = repo }
                }
            }
        } label: {
            Label(HandoffsCopy.string("handoffs.form.repo.suggestions"), systemImage: "chevron.up.chevron.down")
                .labelStyle(.iconOnly)
                .foregroundStyle(Color.hub.tint)
                .hubTouchTarget()
        }
        .menuIndicator(.hidden)
        .fixedSize()
    }

    @ViewBuilder
    private func field<Content: View>(_ field: NewHandoffForm.Field, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            content()
                .focused($focus, equals: field)
            if let error = error(for: field) {
                FieldError(error)
            }
        }
    }

    /// The section header names the field, so the field draws no label of its own: on the Mac
    /// a grouped form would put it in a leading column and push the text to the trailing side.
    private func longField(_ field: NewHandoffForm.Field, title: String, prompt: String, text: Binding<String>) -> some View {
        self.field(field) {
            VStack(alignment: .trailing, spacing: Spacing.xs) {
                TextField(title, text: limited(text, NewHandoffForm.sectionLimit), prompt: Text(prompt), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(3...12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                CharacterCounter(count: text.wrappedValue.count, limit: NewHandoffForm.sectionLimit)
            }
        }
    }

    /// The Mac draws the field's title beside it, so its hint does not repeat it; the iPhone
    /// shows only the hint, which then names the field.
    private static func prompt(_ field: String) -> String {
        #if os(macOS)
        HandoffsCopy.string(String.LocalizationValue(field + ".prompt.short"))
        #else
        HandoffsCopy.string(String.LocalizationValue(field + ".prompt"))
        #endif
    }

    private func error(for field: NewHandoffForm.Field) -> String? {
        if case .invalid(let name?, let detail) = serverError, name == field.apiName { return detail }
        guard showsErrors else { return nil }
        return form.error(for: field)
    }

    private var banner: SourceBanner? {
        guard let serverError else { return nil }
        if case .invalid(let name?, _) = serverError, NewHandoffForm.Field.allCases.contains(where: { $0.apiName == name }) {
            return nil
        }
        return SourceBanner.error(NoteErrors.errorCase(serverError, dataFrom: store.state.fetchedAt))
    }

    // MARK: Actions

    private func cancel() {
        if form.isDirty { confirmsDiscard = true } else { close() }
    }

    /// Leaves without the discard question: it was asked already, or the note is saved.
    private func close() {
        isClosing = true
        Task { @MainActor in
            await Task.yield()
            dismiss()
            router.sheet = nil
        }
    }

    private func save() {
        showsErrors = true
        serverError = nil
        guard let new = form.request, !isSaving else {
            focus = form.firstInvalid
            return
        }
        isSaving = true
        Task {
            defer { isSaving = false }
            do throws(APIError) {
                let handoff = try await store.create(new, idempotencyKey: idempotencyKey)
                let queued = store.pendingIDs.contains(handoff.id)
                toasts.show(ToastItem(
                    queued ? CommonCopy.pendingSend : HandoffsCopy.string("handoffs.toast.created"),
                    symbol: queued ? "arrow.triangle.2.circlepath" : "checkmark", symbolColor: queued ? nil : .hub.statusOk,
                    duration: 3))
                close()
            } catch {
                serverError = error
            }
        }
    }
}

/// The draft of "Nouveau handoff" and its rules: title, goal and next steps required, a repo
/// written `owner/name` or left empty.
struct NewHandoffForm: Equatable {
    static let titleLimit = 200
    static let sectionLimit = 6000

    enum Field: Hashable, CaseIterable {
        case title, repo, branch, goal, whereItStands, nextSteps

        var apiName: String {
            switch self {
            case .title: "title"
            case .repo: "repo"
            case .branch: "branch"
            case .goal: "goal"
            case .whereItStands: "where_it_stands"
            case .nextSteps: "next_steps"
            }
        }
    }

    var title = ""
    var repo = ""
    var branch = ""
    var goal = ""
    var whereItStands = ""
    var nextSteps = ""
    var space: Space = .pro
    /// The computer it is for, and whether it runs there by itself now or later.
    var launch = HandoffLaunchChoice()

    var isDirty: Bool {
        [title, repo, branch, goal, whereItStands, nextSteps].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func error(for field: Field) -> String? {
        switch field {
        case .title: clean(title).isEmpty ? HandoffsCopy.string("handoffs.form.error.title") : nil
        case .repo: repoIsValid ? nil : HandoffsCopy.string("handoffs.form.error.repo")
        case .goal: clean(goal).isEmpty ? HandoffsCopy.string("handoffs.form.error.goal") : nil
        case .nextSteps: clean(nextSteps).isEmpty ? HandoffsCopy.string("handoffs.form.error.next") : nil
        case .branch, .whereItStands: nil
        }
    }

    var firstInvalid: Field? { Field.allCases.first { error(for: $0) != nil } }
    var isValid: Bool { firstInvalid == nil && launch.isValid(now: HubClock.now) }

    /// `owner/name`, both parts made of letters, digits, `.`, `-` and `_`; empty means "Aucun".
    var repoIsValid: Bool {
        let value = clean(repo)
        if value.isEmpty { return true }
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        return parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }
    }

    var request: NewHandoff? {
        guard isValid else { return nil }
        let stands = clean(whereItStands)
        let chosen = launch.launch
        return NewHandoff(
            title: clean(title), repo: clean(repo).isEmpty ? nil : clean(repo),
            branch: clean(branch).isEmpty ? nil : clean(branch), goal: clean(goal),
            whereItStands: stands.isEmpty ? nil : stands, nextSteps: clean(nextSteps), for: chosen.for,
            space: space, scope: chosen.scope, run: chosen.run)
    }

    private func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

#Preview("Nouveau handoff") {
    NavigationStack { HandoffsRootView(route: .new) }
        .previewEnvironment()
}

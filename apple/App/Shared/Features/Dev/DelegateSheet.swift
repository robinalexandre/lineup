import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Confier à Claude" (DESIGN §6.3), for a PR, a run, a review, a reminder or a session: what
/// Claude will do (one task, which stands for the scope sent), then where it runs with the
/// launch beside the choice of Mac, PC or the assistant ("Lancer sur Mac", "Envoyer à l’assistant");
/// the server's proposed text, editable, and "Copier le prompt".
struct DelegateSheet: View {
    let about: HandoffDraftRequest.About
    let initialMode: HandoffDraftRequest.Mode

    @Environment(DevStore.self) private var store
    @Environment(HandoffsStore.self) private var handoffs
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @State private var task: DelegateTask
    @State private var computer = DelegateDestination.mac
    /// The hub signs the note, and the computer runs it at its next sync.
    @State private var wantsRun = true
    /// The computers with the handoff runner; `nil` while the hub does not say.
    @State private var runners: Set<String>?
    private var canRun: Bool { runners.map { $0.contains(computer.computer ?? "") } ?? true }
    private var runsByItself: Bool { wantsRun && canRun }
    /// The repo picked among the draft's likely ones (a reminder's folder may stand for several).
    @State private var pickedRepo: String?
    @State private var phase = Phase.loading
    @State private var form = DraftForm()
    @State private var edited = false
    @State private var isClosing = false
    @State private var isCreating = false
    @State private var confirmsDiscard = false
    @State private var fieldError: FieldError?
    /// The choices the edited text was written for, while "Remplacer le texte ?" is asked.
    @State private var keptChoices: Choices?
    @State private var restoringChoices = false

    /// A `422` on one field of the note.
    struct FieldError: Equatable {
        let field: Field
        let detail: String
    }

    enum Field: String {
        case title
        case goal
        case whereItStands = "where_it_stands"
        case nextSteps = "next_steps"
    }

    struct Choices: Equatable {
        var task: DelegateTask
        var computer: DelegateDestination
    }

    /// `mode`: what the work is about, from the entry point ("Diagnostiquer avec Claude" gives
    /// `diagnose`); it picks the tasks offered and the first one.
    init(about: HandoffDraftRequest.About, mode: HandoffDraftRequest.Mode) {
        self.about = about
        initialMode = mode
        _task = State(initialValue: DelegateSubject(kind: about.kind, focus: mode).defaultTask)
    }

    private var subject: DelegateSubject { DelegateSubject(kind: about.kind, focus: initialMode) }

    enum Phase: Equatable {
        case loading
        case ready(HandoffDraft)
        case failed(APIError)
    }

    struct DraftForm: Equatable {
        var title = ""
        var goal = ""
        var whereItStands = ""
        var nextSteps = ""
    }

    private var request: HandoffDraftRequest {
        subject.draftRequest(about, task: task, for: computer.computer)
    }

    private var choices: Choices {
        get { Choices(task: task, computer: computer) }
        nonmutating set {
            task = newValue.task
            computer = newValue.computer
        }
    }

    /// The space of what the note is about; the server picks one for a reminder or a session.
    private var space: Space? {
        switch about.kind {
        case .pr: store.pullRequest(about.id)?.space
        case .build: store.run(about.id)?.space
        case .review: store.review(about.id)?.space
        case .reminder, .session: nil
        }
    }

    var body: some View {
        Form {
            taskSection
            launchSection
            switch phase {
            case .loading:
                Section {
                    ForEach(0..<4, id: \.self) { SkeletonRow(seed: $0 + 2, density: .compact) }
                } header: {
                    Text(DevCopy.string("dev.delegate.preparing"))
                }
            case .failed(let error):
                Section {
                    EmptyState(
                        DevCopy.string("dev.delegate.failed"),
                        detail: ErrorCopy.message(for: DevErrors.errorCase(error, dataFrom: nil)),
                        symbol: "exclamationmark.triangle", actionTitle: CommonCopy.retry, actionSymbol: "arrow.clockwise"
                    ) { Task { await load(force: true) } }
                    .listRowInsets(EdgeInsets())
                }
            case .ready(let draft):
                text(draft)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(DevCopy.string("dev.delegate.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel, systemImage: "xmark") {
                    if edited { confirmsDiscard = true } else { dismiss() }
                }
                .devSheetButton()
            }
        }
        .interactiveDismissDisabled(edited && !isClosing)
        .confirmationDialog(CommonCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button(CommonCopy.discardConfirm, role: .destructive) { close() }
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .confirmationDialog(
            DevCopy.string("dev.delegate.replace.title"),
            isPresented: Binding { keptChoices != nil } set: { if !$0 { keepText() } },
            titleVisibility: .visible
        ) {
            Button(DevCopy.string("dev.delegate.replace.confirm"), role: .destructive) { replaceText() }
            Button(DevCopy.string("dev.delegate.replace.keep"), role: .cancel) { keepText() }
        } message: {
            Text(DevCopy.string("dev.delegate.replace.message"))
        }
        .onChange(of: choices) { old, _ in
            guard !restoringChoices else {
                restoringChoices = false
                return
            }
            if edited, keptChoices == nil { keptChoices = old }
        }
        .onAppear {
            if case .loading = phase, let cached = store.drafts[request] { show(cached) }
        }
        .task(id: request) {
            guard keptChoices == nil else { return }
            await load(force: false)
        }
        .task { runners = await handoffs.handoffRunners() }
        .sensoryFeedback(.selection, trigger: task)
        .sensoryFeedback(.selection, trigger: computer)
        .presentationDetents([.large])
        #if os(macOS)
        .frame(minWidth: DevMetrics.delegateSheetWidth, minHeight: DevMetrics.delegateSheetHeight)
        #endif
    }

    // MARK: Choices

    /// A new task or computer after the text was edited: the server's text for it
    /// replaces the edits only once confirmed.
    private func replaceText() {
        keptChoices = nil
        Task { await load(force: true) }
    }

    /// "Garder mon texte": the choices go back to what the text was written for.
    private func keepText() {
        guard let kept = keptChoices else { return }
        keptChoices = nil
        if kept != choices {
            restoringChoices = true
            choices = kept
        }
    }

    /// One choice for both the draft's mode and its scope: each option says what Claude will
    /// do, with a line on how far it goes.
    private var taskSection: some View {
        Section {
            Picker(DevCopy.string("dev.delegate.task"), selection: $task) {
                ForEach(subject.tasks, id: \.self) { task in
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(DelegateTaskCopy.title(task, in: subject))
                        Text(DelegateTaskCopy.detail(task, pushesToPullRequest: subject.pushesToPullRequest))
                            .font(.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .tag(task)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text(DevCopy.string("dev.delegate.task"))
        } footer: {
            Text(DevCopy.string("dev.delegate.sanitised"))
        }
    }

    /// Mac, PC or the assistant, with the launch right under the choice: "Lancer sur Mac" (or "Créer
    /// le handoff pour Mac" when it does not run by itself), or "Envoyer à l’assistant". The assistant stays
    /// in the choice when it cannot take the work, greyed, with the reason under it.
    private var launchSection: some View {
        Section {
            choice(DevCopy.string("dev.delegate.destination")) {
                Picker(DevCopy.string("dev.delegate.destination"), selection: $computer) {
                    ForEach(DelegateDestination.allCases, id: \.self) { destination in
                        Text(Self.title(of: destination))
                            .tag(destination)
                            .disabled(destination == .assistant && assistantBlocker != nil)
                    }
                }
            }
            if let assistantBlocker {
                Label(Self.reason(assistantBlocker), systemImage: "paperplane")
                    .font(.footnote)
                    .foregroundStyle(computer == .assistant ? Color.hub.statusAttentionText : .secondary)
            }
            if computer != .assistant, canRun {
                Toggle(DevCopy.string("dev.delegate.run"), isOn: $wantsRun)
            }
            Button {
                create()
            } label: {
                Label(launchTitle, systemImage: launchSymbol)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.hub.tint)
            .controlSize(.large)
            .disabled(!canLaunch)
        } header: {
            Text(DevCopy.string("dev.delegate.launch"))
        } footer: {
            if computer == .assistant {
                if assistantBlocker == nil { Text(DevCopy.string("dev.delegate.assistant.footnote")) }
            } else if runsByItself {
                Text(DevCopy.string("dev.delegate.run.footnote"))
            }
        }
    }

    static func title(of destination: DelegateDestination) -> String {
        switch destination {
        case .mac: DevCopy.string("dev.delegate.computer.mac")
        case .windows: DevCopy.string("dev.delegate.computer.pc")
        case .assistant: DevCopy.string("dev.delegate.destination.assistant")
        }
    }

    static func reason(_ blocker: AssistantBlocker) -> String {
        switch blocker {
        case .noGitHubRepo: DevCopy.string("dev.delegate.assistant.no_repo")
        case .production: DevCopy.string("dev.delegate.assistant.production")
        }
    }

    /// Why the assistant cannot take the work, as the hub would answer; nothing while the draft loads.
    private var assistantBlocker: AssistantBlocker? {
        if case .ready(let draft) = phase {
            return subject.assistantBlocker(task: task, repo: repo(of: draft), draftLoaded: true)
        }
        return subject.assistantBlocker(task: task, repo: nil, draftLoaded: false)
    }

    private var canLaunch: Bool {
        guard canCreate else { return false }
        return computer != .assistant || (assistantBlocker == nil && !handoffs.isReadOnly)
    }

    private var launchTitle: String {
        if computer == .assistant { return DevCopy.string("dev.delegate.launch.assistant") }
        let name = Self.title(of: computer)
        return runsByItself
            ? DevCopy.string("dev.delegate.launch.run \(name)")
            : DevCopy.string("dev.delegate.launch.create \(name)")
    }

    private var launchSymbol: String {
        if computer == .assistant { return "paperplane.fill" }
        return runsByItself ? "play.fill" : "arrow.left.arrow.right"
    }

    /// A segmented control beside its label, stacked under it when they do not fit (§19.4).
    private func choice<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        let control = control().pickerStyle(.segmented).labelsHidden()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.m) {
                Text(label)
                Spacer(minLength: Spacing.m)
                control.fixedSize()
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(label)
                control
            }
        }
    }

    // MARK: The text

    @ViewBuilder
    private func text(_ draft: HandoffDraft) -> some View {
        Section {
            TextField(DevCopy.string("dev.delegate.field.title"), text: binding(\.title), axis: .vertical)
                .font(.body.weight(.semibold))
                .labelsHidden()
                .multilineTextAlignment(.leading)
            if draft.repos.count > 1 {
                Picker(DevCopy.string("dev.delegate.where"), selection: Binding(
                    get: { repo(of: draft) ?? "" }, set: { pickedRepo = $0 }
                )) {
                    ForEach(draft.repos, id: \.self) { repo in
                        Text(verbatim: repo).font(.hub.ref(.subheadline)).tag(repo)
                    }
                }
            } else if draft.repo != nil || draft.branch != nil {
                LabeledContent(DevCopy.string("dev.delegate.where")) {
                    Text([draft.repo, draft.branch].compactMap { $0 }.joined(separator: " · "))
                        .font(.hub.ref(.subheadline))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        } header: {
            Text(DevCopy.string("dev.delegate.field.title"))
        } footer: {
            error(for: .title)
        }
        editor(DevCopy.string("dev.delegate.field.goal"), \.goal, field: .goal)
        editor(DevCopy.string("dev.delegate.field.where_it_stands"), \.whereItStands, field: .whereItStands)
        editor(DevCopy.string("dev.delegate.field.next_steps"), \.nextSteps, field: .nextSteps)
        Section {
            Button(DevCopy.string("dev.action.copy_prompt"), systemImage: "doc.on.doc") {
                DevActions(store: store, toasts: toasts, router: router, openURL: openURL)
                    .copy(prompt(draft), toast: DevCopy.string("dev.toast.prompt_copied"))
            }
        } footer: {
            Label(DevCopy.string("dev.delegate.footnote"), systemImage: "signature")
                .font(.footnote)
        }
    }

    private func editor(_ title: String, _ keyPath: WritableKeyPath<DraftForm, String>, field: Field) -> some View {
        Section {
            TextField(title, text: binding(keyPath), axis: .vertical)
                .lineLimit(3...12)
                .font(.subheadline)
                .labelsHidden()
                .multilineTextAlignment(.leading)
        } header: {
            Text(title)
        } footer: {
            error(for: field)
        }
    }

    @ViewBuilder
    private func error(for field: Field) -> some View {
        if let fieldError, fieldError.field == field {
            Text(fieldError.detail).foregroundStyle(Color.hub.statusAttentionText)
        }
    }

    private func binding(_ field: WritableKeyPath<DraftForm, String>) -> Binding<String> {
        Binding {
            form[keyPath: field]
        } set: { value in
            form[keyPath: field] = value
            edited = true
            fieldError = nil
        }
    }

    private var canCreate: Bool {
        guard case .ready = phase, !isCreating else { return false }
        return !form.title.trimmingCharacters(in: .whitespaces).isEmpty && !form.goal.isEmpty && !form.nextSteps.isEmpty
    }

    private func prompt(_ draft: HandoffDraft) -> String {
        guard edited else { return draft.prompt }
        return [form.goal, form.whereItStands, form.nextSteps]
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    // MARK: Server

    private func load(force: Bool) async {
        if case .ready = phase, edited, !force { return }
        if let cached = store.drafts[request], !force {
            show(cached)
        } else {
            phase = .loading
        }
        do throws(APIError) {
            show(try await store.draft(request))
        } catch {
            if case .ready = phase { return }
            if error == .cancelled { return }
            phase = .failed(error)
        }
    }

    private func show(_ draft: HandoffDraft) {
        form = DraftForm(title: draft.title, goal: draft.goal, whereItStands: draft.whereItStands, nextSteps: draft.nextSteps)
        edited = false
        phase = .ready(draft)
    }

    /// Lifts the guard against closing an edited sheet first: it also held the sheet open
    /// after a successful "Créer".
    private func close() {
        isClosing = true
        Task { @MainActor in dismiss() }
    }

    /// The repo the note works in: the one picked, else the draft's likeliest.
    private func repo(of draft: HandoffDraft) -> String? {
        pickedRepo.flatMap { draft.repos.contains($0) ? $0 : nil } ?? draft.repo
    }

    /// "Lancer sur Mac" / "Créer le handoff pour Mac", or "Envoyer à l’assistant": the note is
    /// written at once (never through the outbox, the job needs its id), then sent.
    private func create() {
        let sendingToAssistant = computer == .assistant
        guard case .ready(let draft) = phase else { return }
        isCreating = true
        let handoff = NewHandoff(
            title: form.title, repo: repo(of: draft), branch: draft.branch, goal: form.goal,
            whereItStands: form.whereItStands.isEmpty ? nil : form.whereItStands, nextSteps: form.nextSteps,
            for: computer.computer, space: space, scope: task.scope, pr: draft.pr,
            // A note sent to the assistant is hers to run, never a computer's too.
            run: runsByItself && !sendingToAssistant ? "now" : nil)
        Task {
            defer { isCreating = false }
            do throws(APIError) {
                if sendingToAssistant {
                    let created = try await handoffs.createNow(handoff)
                    close()
                    await HandoffAssistant.send(created.id, store: handoffs, toasts: toasts, created: true)
                    await handoffs.refresh()
                    return
                }
                let sent = try await store.createHandoff(handoff)
                toasts.show(ToastItem(
                    sent ? DevCopy.string("dev.toast.handoff_created") : CommonCopy.pendingSend,
                    symbol: sent ? "arrow.left.arrow.right" : "arrow.triangle.2.circlepath",
                    symbolColor: sent ? .hub.domainHandoffs : nil))
                close()
                if sent { await handoffs.refresh() }
            } catch {
                if case .invalid(let field, let detail) = error {
                    // A field this sheet does not show, or none: under the title.
                    fieldError = FieldError(field: field.flatMap(Field.init(rawValue:)) ?? .title, detail: detail)
                } else {
                    DevActions(store: store, toasts: toasts, router: router, openURL: openURL).failed(error, retry: nil)
                }
            }
        }
    }
}

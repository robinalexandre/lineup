import HubAPI
import HubCore
import HubDesign
import Observation
import SwiftUI

/// The form's state while the sheet is up: the draft, what the server said about it, and, when
/// someone changed the reminder elsewhere, the user's draft kept beside the latest version
/// (DESIGN §6.5, §10, §19.5).
@Observable @MainActor
final class ReminderFormModel {
    var draft: ReminderDraft
    let initial: ReminderDraft
    /// The reminder being edited, `nil` for a new one; replaced by the latest version on a `412`.
    private(set) var original: Reminder?
    /// After a `412` the form holds the latest version and this is what the user had typed.
    private(set) var theirs: ReminderDraft?
    var serverProblems: [ReminderDraft.Field: String] = [:]
    var generalError: String?
    var isSaving = false
    var showsProblems = false

    /// `prefill`: the title and details of a new reminder written from the assistant's words (a
    /// dream's proposal, an idea of the night), which the user reads and saves or not.
    init(reminder: Reminder?, space: Space, today: LocalDay, prefill: (title: String, details: String)? = nil) {
        var draft = reminder.map { ReminderDraft($0, today: today) } ?? ReminderDraft(today: today, space: space)
        if reminder == nil, let prefill {
            draft.title = String(prefill.title.prefix(ReminderDraft.titleLimit))
            draft.details = String(prefill.details.prefix(ReminderDraft.detailsLimit))
        }
        self.draft = draft
        initial = draft
        original = reminder
    }

    var isNew: Bool { original == nil }
    var isDirty: Bool { draft != initial || theirs != nil }

    /// The parts the user changed that the latest version does not have, for "Reprendre". A part
    /// they never touched is left out: taking it back would undo the change made elsewhere.
    var draftDifferences: [ReminderDraft.Part] {
        guard let theirs else { return [] }
        return ReminderDraft.Part.allCases.filter { !$0.matches(theirs, initial) && !$0.matches(theirs, draft) }
    }

    func problem(_ field: ReminderDraft.Field) -> String? {
        serverProblems[field] ?? (showsProblems ? draft.problems[field] : nil)
    }

    /// Sends the draft. Returns where it went, or `nil` when the sheet stays up.
    func save(in store: RemindersStore) async -> RemindersStore.Outcome? {
        showsProblems = true
        serverProblems = [:]
        generalError = nil
        guard !isSaving, draft.problems.isEmpty else { return nil }
        isSaving = true
        defer { isSaving = false }
        do throws(APIError) {
            if let original {
                return try await store.perform(.update(draft.form, rev: original.rev), on: original)
            }
            return try await store.create(draft.form)
        } catch {
            await handle(error, store: store)
            return nil
        }
    }

    /// "Reprendre": one value of the user's draft goes back into the form.
    func takeBack(_ part: ReminderDraft.Part) {
        guard let theirs else { return }
        part.copy(from: theirs, into: &draft)
    }

    private func handle(_ error: APIError, store: RemindersStore) async {
        switch error {
        case .changedElsewhere:
            generalError = ErrorCopy.message(for: .changedElsewhere)
            var current = error.currentItem(as: Reminder.self)
            if current == nil, let id = original?.id { current = try? await store.load(id: id) }
            guard let current else { return }
            // The form shows the latest version and saves on top of its `rev`; what the user
            // typed waits beside it, so nothing changed elsewhere is overwritten unseen.
            theirs = draft
            draft = ReminderDraft(current, today: ReminderText().today)
            original = current
        case .invalid(let field, let detail):
            if let field, let known = ReminderDraft.Field(rawValue: field == "every" ? "times" : field) {
                serverProblems[known] = RemindersErrors.fieldMessage(field) ?? detail
            } else {
                generalError = RemindersErrors.fieldMessage(field) ?? detail
            }
        default:
            generalError = RemindersErrors.message(error)
        }
    }
}

/// "Nouveau rappel" and "Modifier le rappel" (sheet, `Form`, DESIGN §6.5). "Annuler" leading,
/// "Enregistrer" trailing; a dirty draft asks before it is dropped (DESIGN §3.2).
struct ReminderFormView: View {
    @Environment(RemindersStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model: ReminderFormModel
    @State private var asksDiscard = false
    @FocusState private var focus: ReminderDraft.Field?
    private let text = ReminderText()

    init(reminder: Reminder?, space: Space) {
        _model = State(initialValue: ReminderFormModel(reminder: reminder, space: space, today: ReminderText().today))
    }

    /// A new reminder, its title and details already written (from a dream or an idea).
    init(prefilledTitle title: String, details: String = "", space: Space) {
        _model = State(
            initialValue: ReminderFormModel(reminder: nil, space: space, today: ReminderText().today, prefill: (title, details)))
    }

    /// Opens on the form after a `412`, for the screenshots of that state.
    init(model: ReminderFormModel) {
        _model = State(initialValue: model)
    }

    private var spring: Animation { HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion) }

    var body: some View {
        @Bindable var model = model
        Form {
            #if os(iOS)
            if let banner {
                Section {
                    banner
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            #endif
            if !model.draftDifferences.isEmpty {
                draftSection
            }
            titleSection
            whenSection
            repeatSection
            filingSection
            detailsSection
        }
        .formStyle(.grouped)
        #if os(macOS)
        // A grouped Mac `Form` boxes every row, a clear one too: the banner sits above it.
        .safeAreaInset(edge: .top, spacing: 0) {
            if let banner {
                banner.padding(.horizontal, Spacing.l).padding(.top, Spacing.m)
            }
        }
        #endif
        .modifier(SheetTitle(RemindersCopy.string(model.isNew ? "reminders.form.new.title" : "reminders.form.edit.title")))
        .toolbar { toolbar }
        .interactiveDismissDisabled(model.isDirty)
        .confirmationDialog(CommonCopy.discardTitle, isPresented: $asksDiscard, titleVisibility: .visible) {
            Button(CommonCopy.discardConfirm, role: .destructive) { dismiss() }
            Button(CommonCopy.discardKeep, role: .cancel) {}
        }
        .sensoryFeedback(.error, trigger: model.generalError) { _, new in new != nil }
        .onAppear { if model.isNew { focus = .title } }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 540, minHeight: 560, idealHeight: 680)
        #endif
    }

    private var banner: SourceBanner? {
        guard let error = model.generalError else { return nil }
        return SourceBanner(
            error, symbol: model.theirs == nil ? "exclamationmark.triangle.fill" : "arrow.triangle.branch", tone: .critical)
    }

    // MARK: Sections

    private var titleSection: some View {
        @Bindable var model = model
        return Section {
            TextField(
                RemindersCopy.string("reminders.form.title"), text: $model.draft.title,
                prompt: Text(RemindersCopy.string("reminders.form.title")), axis: .vertical)
                .labelsHidden()
                .font(.hub.body.weight(.medium))
                .focused($focus, equals: .title)
                .submitLabel(.next)
                .onSubmit { focus = .group }
                .onChange(of: model.draft.title) { _, value in
                    // The title is one line of front matter: Return moves on instead of breaking it.
                    var title = value
                    if title.contains(where: \.isNewline) {
                        title = title.filter { !$0.isNewline }
                        focus = .group
                    }
                    if title.count > ReminderDraft.titleLimit { title = String(title.prefix(ReminderDraft.titleLimit)) }
                    if title != value { model.draft.title = title }
                }
                .accessibilityLabel(RemindersCopy.string("reminders.form.title"))
            problemLine(.title)
        }
    }

    private var whenSection: some View {
        @Bindable var model = model
        return Section(RemindersCopy.string("reminders.form.when")) {
            DatePicker(selection: dayBinding(\.start), displayedComponents: .date) {
                Label(RemindersCopy.string("reminders.form.start"), systemImage: "calendar")
            }
            Toggle(isOn: $model.draft.hasTime.animation(spring)) {
                Label(RemindersCopy.string("reminders.form.time"), systemImage: "clock")
            }
            if model.draft.hasTime {
                // The toggle above names the row: the picker is its value, not a second "Heure".
                DatePicker(
                    RemindersCopy.string("reminders.form.time"), selection: timeBinding(\.time),
                    displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityLabel(RemindersCopy.string("reminders.form.time"))
            }
            problemLine(.on)
            Toggle(isOn: untilToggle) {
                Label(RemindersCopy.string("reminders.form.until"), systemImage: "flag.checkered")
            }
            if model.draft.hasUntil {
                DatePicker(
                    RemindersCopy.string("reminders.form.until"), selection: dayBinding(\.until),
                    in: model.draft.start.noon(in: .current)..., displayedComponents: .date)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityLabel(RemindersCopy.string("reminders.form.until"))
            }
            problemLine(.until)
        }
        .environment(\.locale, .hub)
    }

    private var repeatSection: some View {
        @Bindable var model = model
        return Section {
            Picker(selection: $model.draft.choice.animation(spring)) {
                Text(RemindersCopy.string("reminders.form.repeat.never")).tag(ReminderDraft.RepeatChoice.never)
                Text(RemindersCopy.string("reminders.form.repeat.day")).tag(ReminderDraft.RepeatChoice.daily)
                Text(RemindersCopy.string("reminders.form.repeat.weekday")).tag(ReminderDraft.RepeatChoice.weekdays)
                Text(RemindersCopy.string("reminders.form.repeat.weekly \(ReminderText.weekdayName(model.draft.start.weekdayFromMonday))"))
                    .tag(ReminderDraft.RepeatChoice.startWeekday)
                Text(RemindersCopy.string("reminders.form.repeat.month")).tag(ReminderDraft.RepeatChoice.monthly)
                Text(RemindersCopy.string("reminders.form.repeat.custom")).tag(ReminderDraft.RepeatChoice.custom)
                if let raw = model.draft.unknownEvery {
                    Text(verbatim: raw).tag(ReminderDraft.RepeatChoice.asIs)
                }
            } label: {
                Label(RemindersCopy.string("reminders.form.repeat"), systemImage: "repeat")
            }
            if model.draft.choice == .custom {
                customRepeat
            }
            if model.draft.repeats {
                timesEditor
            }
            problemLine(.times)
        } footer: {
            if model.draft.repeats, let summary = repeatSummary {
                Text(summary)
            }
        }
    }

    @ViewBuilder
    private var customRepeat: some View {
        @Bindable var model = model
        Picker(RemindersCopy.string("reminders.form.custom.mode"), selection: $model.draft.customMode.animation(spring)) {
            Text(RemindersCopy.string("reminders.form.custom.days")).tag(ReminderDraft.CustomMode.days)
            Text(RemindersCopy.string("reminders.form.custom.interval")).tag(ReminderDraft.CustomMode.interval)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        switch model.draft.customMode {
        case .days:
            ReminderWeekdayPicker(selection: $model.draft.customDays, fallback: model.draft.start.weekdayFromMonday)
        case .interval:
            Stepper(value: $model.draft.interval, in: 2...365) {
                Text(RemindersCopy.string("reminders.form.custom.every_days \(model.draft.interval)"))
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        }
    }

    @ViewBuilder
    private var timesEditor: some View {
        @Bindable var model = model
        ForEach(model.draft.times.indices, id: \.self) { index in
            HStack {
                DatePicker(
                    RemindersCopy.string("reminders.form.times.item \(index + 1)"),
                    selection: timeListBinding(index), displayedComponents: .hourAndMinute)
                    .environment(\.locale, .hub)
                Button(role: .destructive) {
                    withAnimation(spring) { _ = model.draft.times.remove(at: index) }
                } label: {
                    Label(RemindersCopy.string("reminders.form.times.remove"), systemImage: "minus.circle.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(Color.hub.statusAttention)
                        .hubTouchTarget()
                }
                .buttonStyle(.borderless)
            }
        }
        Button {
            withAnimation(spring) {
                let last = model.draft.times.last ?? (model.draft.hasTime ? model.draft.time : LocalTime(hour: 8, minute: 0))
                let next = LocalTime(hour: min(last.hour + (model.draft.times.isEmpty ? 0 : 4), 23), minute: last.minute)
                model.draft.times.append(model.draft.times.contains(next) ? LocalTime(hour: 23, minute: 59) : next)
            }
        } label: {
            Label(RemindersCopy.string("reminders.form.times.add"), systemImage: "plus.circle.fill")
        }
    }

    private var filingSection: some View {
        @Bindable var model = model
        return Section {
            #if os(iOS)
            // A segmented picker in an iPhone `Form` drops its label: it is drawn beside it here.
            LabeledContent {
                spacePicker.labelsHidden().fixedSize()
            } label: {
                Label(RemindersCopy.string("reminders.form.space"), systemImage: "square.split.2x1")
            }
            #else
            spacePicker
            #endif
            LabeledContent {
                // The placeholder is drawn over the field: a styled prompt lost the trailing alignment,
                // and a titled field drew its title under it.
                TextField(String(), text: $model.draft.group)
                    .labelsHidden()
                    .accessibilityLabel(RemindersCopy.string("reminders.form.group"))
                    .multilineTextAlignment(.trailing)
                    .overlay(alignment: .trailing) {
                        if model.draft.group.isEmpty {
                            placeholder("reminders.form.group.placeholder")
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .focused($focus, equals: .group)
                    .onChange(of: model.draft.group) { _, value in
                        if value.count > ReminderDraft.groupLimit { model.draft.group = String(value.prefix(ReminderDraft.groupLimit)) }
                    }
            } label: {
                Label(RemindersCopy.string("reminders.form.group"), systemImage: "tag")
            }
            problemLine(.group)
            if !groupSuggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.s) {
                        ForEach(groupSuggestions, id: \.self) { group in
                            Button {
                                model.draft.group = group
                            } label: {
                                Chip(group, symbol: "tag", tone: .tint)
                                    .hubTouchTarget(width: false)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(RemindersCopy.string("reminders.form.group.use \(group)"))
                        }
                    }
                }
            }
            if model.draft.folder != nil || model.draft.machine != nil {
                FlowLayout(spacing: Spacing.s) {
                    if let folder = model.draft.folder { Chip(folder, symbol: "folder", monospaced: true) }
                    if let machine = model.draft.machine { Chip(machine, symbol: "laptopcomputer", monospaced: true) }
                }
            }
        } header: {
            Text(RemindersCopy.string("reminders.detail.filing"))
        } footer: {
            if model.draft.folder != nil || model.draft.machine != nil {
                Text(RemindersCopy.string("reminders.form.computer.caption"))
            }
        }
    }

    /// A field's placeholder, drawn as one: a Mac `Form` drew "Aucun" and "Vide : le titre
    /// suffit." in the text colour, where they read as values.
    private func placeholder(_ key: String.LocalizationValue) -> Text {
        Text(RemindersCopy.string(key)).foregroundStyle(.tertiary)
    }

    private var spacePicker: some View {
        @Bindable var model = model
        return Picker(selection: $model.draft.space) {
            Text(SpaceKind.pro.name).tag(Space.pro)
            Text(SpaceKind.perso.name).tag(Space.perso)
        } label: {
            Label(RemindersCopy.string("reminders.form.space"), systemImage: "square.split.2x1")
        }
        .pickerStyle(.segmented)
    }

    private var detailsSection: some View {
        @Bindable var model = model
        return Section {
            TextField(
                RemindersCopy.string("reminders.detail.details"), text: $model.draft.details,
                prompt: placeholder("reminders.form.details.placeholder"), axis: .vertical)
                .labelsHidden()
                .lineLimit(3...12)
                .focused($focus, equals: .details)
                .onChange(of: model.draft.details) { _, value in
                    if value.count > ReminderDraft.detailsLimit { model.draft.details = String(value.prefix(ReminderDraft.detailsLimit)) }
                }
            problemLine(.details)
        } header: {
            Text(RemindersCopy.string("reminders.detail.details"))
        } footer: {
            if model.draft.details.count >= ReminderDraft.detailsLimit * 9 / 10 {
                Text(RemindersCopy.string("reminders.form.counter \(model.draft.details.count) \(ReminderDraft.detailsLimit)"))
                    .monospacedDigit()
            }
        }
    }

    /// After a `412`: the form below holds the latest version, and each value the user had typed
    /// differently is listed here with "Reprendre" (DESIGN §10: no overwrite button).
    @ViewBuilder
    private var draftSection: some View {
        if let theirs = model.theirs {
            Section {
                ForEach(model.draftDifferences, id: \.self) { part in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(part.title)
                                .font(.hub.footnote)
                                .foregroundStyle(Color.hub.rowSecondary)
                            Text(verbatim: part.value(in: theirs, text: text))
                                .font(.hub.body)
                                .lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            withAnimation(spring) { model.takeBack(part) }
                        } label: {
                            Text(RemindersCopy.string("reminders.form.draft.take"))
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(RemindersCopy.string("reminders.form.draft.take.a11y \(part.title)"))
                    }
                    .accessibilityElement(children: .contain)
                }
            } header: {
                Text(RemindersCopy.string("reminders.form.draft"))
            } footer: {
                Text(RemindersCopy.string("reminders.form.draft.footer"))
            }
        }
    }

    @ViewBuilder
    private func problemLine(_ field: ReminderDraft.Field) -> some View {
        if let problem = model.problem(field) {
            Label(problem, systemImage: "exclamationmark.circle.fill")
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.statusAttentionText)
                .transition(.opacity)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button {
                if model.isDirty { asksDiscard = true } else { dismiss() }
            } label: {
                Label(CommonCopy.cancel, systemImage: "xmark")
            }
            .modifier(SheetButtonLabel())
        }
        ToolbarItem(placement: .confirmationAction) {
            // The label stays while saving: the Duo's strip holds a label, not a custom view
            // (DESIGN §19.2 rule 2).
            Button {
                Task { await save() }
            } label: {
                Label(CommonCopy.save, systemImage: "checkmark")
            }
            .modifier(SheetButtonLabel())
            .showsProgress(model.isSaving, expecting: .quick)
            .keyboardShortcut(.defaultAction)
            #if os(macOS)
            // ⌘S as well, from an invisible twin: one button holds one shortcut, and a `.hidden()`
            // button does not reliably keep its shortcut.
            .background {
                Button(CommonCopy.save) { Task { await save() } }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(model.isSaving)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            #endif
        }
    }

    private func save() async {
        let isNew = model.isNew
        switch await model.save(in: store) {
        case .sent?:
            toasts.show(ToastItem(
                RemindersCopy.string(isNew ? "reminders.toast.created" : "reminders.toast.saved"),
                symbol: "checkmark"))
            dismiss()
        case .queued?:
            toasts.show(ReminderActions.pendingToast)
            dismiss()
        case nil:
            if let first = model.draft.problems.keys.first, first == .title { focus = .title }
        }
    }

    // MARK: Bindings and values

    private var untilToggle: Binding<Bool> {
        Binding(
            get: { model.draft.hasUntil },
            set: { value in
                withAnimation(spring) {
                    model.draft.hasUntil = value
                    if value, model.draft.until < model.draft.start { model.draft.until = model.draft.start }
                }
            })
    }

    private func dayBinding(_ keyPath: WritableKeyPath<ReminderDraft, LocalDay>) -> Binding<Date> {
        Binding(
            get: { model.draft[keyPath: keyPath].noon(in: .current) },
            set: { model.draft[keyPath: keyPath] = LocalDay($0, in: .current) })
    }

    private func timeBinding(_ keyPath: WritableKeyPath<ReminderDraft, LocalTime>) -> Binding<Date> {
        Binding(
            get: { model.draft.start.instant(at: model.draft[keyPath: keyPath], in: .current) },
            set: { model.draft[keyPath: keyPath] = LocalTime($0, in: .current) })
    }

    private func timeListBinding(_ index: Int) -> Binding<Date> {
        Binding(
            get: {
                let time = model.draft.times.indices.contains(index) ? model.draft.times[index] : .midnight
                return model.draft.start.instant(at: time, in: .current)
            },
            set: { date in
                guard model.draft.times.indices.contains(index) else { return }
                model.draft.times[index] = LocalTime(date, in: .current)
            })
    }

    private var groupSuggestions: [String] {
        let typed = model.draft.group.trimmingCharacters(in: .whitespaces).lowercased()
        return store.groups.filter { $0.lowercased() != typed && (typed.isEmpty || $0.lowercased().hasPrefix(typed)) }
    }

    private var repeatSummary: String? {
        guard let rule = text.repetition(model.draft.repetition) else { return nil }
        var parts = [rule.prefix(1).uppercased() + rule.dropFirst()]
        if !model.draft.times.isEmpty {
            parts.append(text.times(model.draft.times))
        } else if model.draft.hasTime {
            parts.append(text.time(model.draft.time))
        }
        if model.draft.hasUntil { parts.append(text.untilText(model.draft.until)) }
        return parts.joined(separator: " · ") + "."
    }
}

/// "Annuler" and "Enregistrer" by name on the Mac, where a sheet's buttons carry no icon.
struct SheetButtonLabel: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.labelStyle(.titleOnly)
        #else
        content
        #endif
    }
}

/// A sheet's title. On the Mac the toolbar's own title sits further in than a grouped form's rows,
/// so it is drawn above the form on the rows' leading edge instead.
struct SheetTitle: ViewModifier {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .navigationTitle(title)
            .toolbar(removing: .title)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    Text(title)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // The grouped form's section inset plus its row padding.
                        .padding(.horizontal, Spacing.xl + 10)
                        .padding(.vertical, Spacing.m)
                    Divider()
                }
                .background(.bar)
            }
        #else
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

extension ReminderDraft {
    /// What the form can take back, one value at a time, from the draft kept after a `412`.
    enum Part: CaseIterable, Hashable {
        case title, when, repetition, until, space, group, details

        var title: String {
            switch self {
            case .title: RemindersCopy.string("reminders.form.title")
            case .when: RemindersCopy.string("reminders.form.start")
            case .repetition: RemindersCopy.string("reminders.form.repeat")
            case .until: RemindersCopy.string("reminders.form.until")
            case .space: RemindersCopy.string("reminders.form.space")
            case .group: RemindersCopy.string("reminders.form.group")
            case .details: RemindersCopy.string("reminders.detail.details")
            }
        }

        func matches(_ a: ReminderDraft, _ b: ReminderDraft) -> Bool {
            switch self {
            case .title: a.trimmedTitle == b.trimmedTitle
            case .when: a.start == b.start && a.hasTime == b.hasTime && (!a.hasTime || a.time == b.time)
            case .repetition: a.repetition == b.repetition && (!a.repeats || Set(a.times) == Set(b.times))
            case .until: a.hasUntil == b.hasUntil && (!a.hasUntil || a.until == b.until)
            case .space: a.space == b.space
            case .group: a.group.trimmingCharacters(in: .whitespaces) == b.group.trimmingCharacters(in: .whitespaces)
            case .details: a.details.trimmingCharacters(in: .whitespacesAndNewlines) == b.details.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        func copy(from source: ReminderDraft, into target: inout ReminderDraft) {
            switch self {
            case .title: target.title = source.title
            case .when:
                target.start = source.start
                target.hasTime = source.hasTime
                target.time = source.time
            case .repetition:
                target.unknownEvery = source.unknownEvery
                target.apply(source.repetition)
                target.times = source.times
            case .until:
                target.hasUntil = source.hasUntil
                target.until = source.until
            case .space: target.space = source.space
            case .group: target.group = source.group
            case .details: target.details = source.details
            }
        }

        func value(in draft: ReminderDraft, text: ReminderText) -> String {
            switch self {
            case .title:
                return draft.trimmedTitle
            case .when:
                let day = text.longDay(draft.start)
                return draft.hasTime ? "\(day) · \(text.time(draft.time))" : day
            case .repetition:
                let rule = text.repetition(draft.repetition) ?? RemindersCopy.string("reminders.form.repeat.never")
                var parts = [rule.prefix(1).uppercased() + rule.dropFirst()]
                if draft.repeats, !draft.times.isEmpty { parts.append(text.times(draft.times)) }
                return parts.joined(separator: " · ")
            case .until:
                guard draft.hasUntil else { return RemindersCopy.string("reminders.form.draft.none") }
                return Formatters.dayAndMonth(draft.until, today: text.today)
            case .space:
                return draft.space == .pro ? SpaceKind.pro.name : SpaceKind.perso.name
            case .group:
                let group = draft.group.trimmingCharacters(in: .whitespaces)
                return group.isEmpty ? RemindersCopy.string("reminders.form.group.placeholder") : group
            case .details:
                let details = draft.details.trimmingCharacters(in: .whitespacesAndNewlines)
                return details.isEmpty ? RemindersCopy.string("reminders.form.draft.empty") : details
            }
        }
    }
}

/// L M M J V S D, several at once (DESIGN §6.5 "Personnalisé…"). An empty choice falls back to
/// the start day, so the rule always means something.
struct ReminderWeekdayPicker: View {
    @Binding var selection: Set<Int>
    let fallback: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var spring: Animation { HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion) }

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(0..<7, id: \.self) { day in
                let isOn = effective.contains(day)
                Button {
                    var next = effective
                    if isOn { next.remove(day) } else { next.insert(day) }
                    withAnimation(spring) { selection = next.isEmpty ? [fallback] : next }
                } label: {
                    Text(ReminderText.weekdayLetter(day))
                        .font(.hub.chip.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: HubSize.touchTarget)
                        .foregroundStyle(isOn ? AnyShapeStyle(Color.hub.onTint) : AnyShapeStyle(.primary))
                        .background(isOn ? AnyShapeStyle(Color.hub.tint) : AnyShapeStyle(.fill.tertiary), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ReminderText.weekdayName(day))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .padding(.vertical, Spacing.xs)
    }

    private var effective: Set<Int> { selection.isEmpty ? [fallback] : selection }
}

#Preview("Nouveau rappel") {
    NavigationStack { ReminderFormView(reminder: nil, space: .perso) }
        .previewEnvironment()
}

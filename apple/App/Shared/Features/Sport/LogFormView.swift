import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Add a session done without the runner, or edit a logged one (DESIGN §7.6). A sheet, or the
/// detail pane of `HistoryPanes` when it is given `onClose`. The Mac shows it as a sheet until
/// the shell has the detail column that takes it.
struct LogFormView: View {
    @Environment(GuidesStore.self) private var guides
    @Environment(LogsStore.self) private var logs
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    private let onClose: (() -> Void)?
    @State private var model: LogFormModel
    @State private var effortTarget: EffortTarget?
    @State private var asksToDiscard = false
    @FocusState private var focus: Field?

    enum Field: Hashable {
        case minutes
        case reps(Int, Int)
        case load(Int, Int)
        case notes
    }

    init(mode: LogFormModel.Mode, onClose: (() -> Void)? = nil) {
        _model = State(initialValue: LogFormModel(mode: mode))
        self.onClose = onClose
    }

    /// A form on a model prepared elsewhere: the Mac snapshots and their smoke steps.
    init(model: LogFormModel) {
        _model = State(initialValue: model)
        onClose = nil
    }

    private var isPane: Bool { onClose != nil }

    private func close() {
        if let onClose { onClose() } else { router.dismiss() }
    }

    var body: some View {
        content
            .navigationTitle(SportCopy.string(model.isNew ? "sport.form.title.new" : "sport.form.title.edit"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
            .tint(Color.hub.tint)
            .interactiveDismissDisabled(!isPane && model.isDirty)
            #if os(iOS)
            // In a pane there is no sheet: the guard would take the presentation around it.
            .modifier(SwipeToDismissGuard(isOn: !isPane) { asksToDiscard = true })
            #endif
            .confirmationDialog(CommonCopy.discardTitle, isPresented: $asksToDiscard, titleVisibility: .visible) {
                Button(CommonCopy.discardConfirm, role: .destructive) { close() }
                Button(CommonCopy.discardKeep, role: .cancel) {}
            }
            .sheet(item: $effortTarget) { target in
                LogEffortEditor(target: target, initial: model.effort(circuit: target.circuit, exercise: target.exercise, round: target.round)) { rpe, note in
                    model.setEffort(circuit: target.circuit, exercise: target.exercise, round: target.round, rpe: rpe, note: note)
                }
            }
            .sensoryFeedback(.error, trigger: model.fieldErrors.isEmpty) { _, isEmpty in !isEmpty }
            .task {
                await model.prepare(guides: guides, logs: logs)
                #if DEBUG
                SportScreenshots.formAppeared(model: model, effort: { effortTarget = $0 }, discard: { asksToDiscard = true })
                #endif
            }
            #if os(macOS)
            .frame(minWidth: SportMetrics.formSheetMin.width, idealWidth: SportMetrics.formSheetIdealWidth, minHeight: SportMetrics.formSheetMin.height)
            #endif
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            Form { SportSkeleton(rows: 5) }.formStyle(.grouped)
        case .missing:
            EmptyState(CommonCopy.string("error.not_found"), symbol: "questionmark.folder", placement: .center)
        case .waitingToBeSent:
            EmptyState(SportCopy.string("sport.log.waiting"), symbol: "arrow.triangle.2.circlepath", placement: .center)
        case .unavailable(let error):
            if let error, error.isConnectivity {
                EmptyState(SportCopy.string("sport.form.offline"), symbol: "wifi.slash", placement: .center)
            } else if let error {
                EmptyState(SportCopy.message(for: error), symbol: "exclamationmark.triangle", placement: .center)
            } else {
                EmptyState(SportCopy.string("sport.home.empty"), symbol: "figure.strengthtraining.traditional", placement: .center)
            }
        case .ready:
            form
        }
    }

    // MARK: The form

    private var form: some View {
        ScrollViewReader { proxy in
            Form {
                whatSection
                whenSection
                ForEach(Array(model.form.draft.circuits.enumerated()), id: \.offset) { c, circuit in
                    circuitSection(c, circuit)
                }
                feelingSection
                if !model.isNew, let log = model.editing {
                    Section {
                        Button(role: .destructive) {
                            close()
                            SportLogActions(logs: logs, guides: guides, toasts: toasts).delete(log)
                        } label: {
                            Label(SportCopy.string("sport.form.delete"), systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.fieldErrors) { _, _ in
                guard let anchor = model.firstErrorAnchor else { return }
                withAnimation(HubMotion.spring) { proxy.scrollTo(anchor, anchor: .center) }
            }
        }
    }

    /// A 422's sentence under the field it names.
    @ViewBuilder private func fieldError(_ anchor: LogFormModel.Anchor) -> some View {
        if let error = model.error(at: anchor) {
            Label(error, systemImage: "exclamationmark.circle.fill")
                .labelStyle(SportCompactLabelStyle())
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.statusAttentionText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var whatSection: some View {
        Section {
            if model.isNew {
                if let workouts = guides.workouts, workouts.count > 1 {
                    chips(
                        title: SportCopy.string("sport.form.programme"),
                        items: workouts.map { (id: $0.id, title: $0.title) },
                        selected: model.guideID
                    ) { id in
                        Task { await model.choose(programme: id, guides: guides, logs: logs) }
                    }
                }
                if model.sessions.count > 1 {
                    chips(
                        title: SportCopy.string("sport.form.session"),
                        items: model.sessions.enumerated().map { (id: String($0.offset), title: $0.element.name) },
                        selected: String(model.sessionIndex)
                    ) { index in
                        withAnimation(HubMotion.spring) { model.choose(session: Int(index) ?? 0) }
                    }
                }
            }
            // The chips already name what is chosen; the title only stands alone.
            if !model.isNew || model.sessions.count <= 1 {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(model.guideTitle)
                        .font(.hub.kicker)
                        .foregroundStyle(.secondary)
                    Text(model.form.draft.session)
                        .font(.system(.title3, design: .rounded, weight: .bold))
                }
                .padding(.vertical, Spacing.xxs)
                .accessibilityElement(children: .combine)
            }
            if model.error(at: .what) != nil {
                fieldError(.what).id(LogFormModel.Anchor.what)
            }
        } header: {
            Label(SportCopy.source(model.isNew ? .later : model.source), systemImage: model.isNew ? "clock.arrow.circlepath" : sourceSymbol)
                .labelStyle(SportCompactLabelStyle())
        }
    }

    private var sourceSymbol: String {
        switch model.source {
        case .chat: "sparkles"
        case .later: "clock.arrow.circlepath"
        case .timer, .unknown: "timer"
        }
    }

    private func chips(title: String, items: [(id: String, title: String)], selected: String?, choose: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(title).font(.hub.footnote).foregroundStyle(.secondary)
            FlowLayout(spacing: Spacing.s, lineSpacing: Spacing.xs) {
                ForEach(items, id: \.id) { item in
                    FilterChip(item.title, isOn: Binding(get: { selected == item.id }, set: { if $0 { choose(item.id) } }))
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    private var whenSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                DatePicker(SportCopy.string("sport.form.date"), selection: dayBinding, in: ...HubClock.now, displayedComponents: .date)
                fieldError(.day)
            }
            .id(LogFormModel.Anchor.day)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                DatePicker(SportCopy.string("sport.form.time"), selection: timeBinding, in: timeRange, displayedComponents: .hourAndMinute)
                fieldError(.time)
            }
            .id(LogFormModel.Anchor.time)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                LabeledContent(SportCopy.string("sport.form.duration")) {
                    HStack(spacing: Spacing.s) {
                        TextField(SportCopy.string("sport.form.duration.placeholder"), value: minutesBinding, format: .number)
                            .multilineTextAlignment(.trailing)
                            .font(.body.monospacedDigit())
                            .frame(maxWidth: SportMetrics.minutesField)
                            .labelsHidden()
                            .accessibilityLabel(SportCopy.string("sport.form.duration.label"))
                            .focused($focus, equals: .minutes)
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                        Text(SportCopy.string("sport.form.duration.unit"))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Stepper(SportCopy.string("sport.form.duration.label"), value: stepperBinding, in: LogFormLimits.minutes, step: 5)
                            .labelsHidden()
                    }
                }
                fieldError(.duration)
            }
            .id(LogFormModel.Anchor.duration)
        }
    }

    private func circuitSection(_ c: Int, _ circuit: LoggedCircuit) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(SportCopy.string("sport.form.rounds"))
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
                RoundPicker(planned: circuit.roundsPlanned, done: circuit.roundsDone) { model.tapRound($0, circuit: c) }
                fieldError(.circuit(c))
            }
            .padding(.vertical, Spacing.xxs)
            .id(LogFormModel.Anchor.circuit(c))
            ForEach(Array(circuit.exercises.enumerated()), id: \.offset) { e, exercise in
                exerciseRow(c, e, exercise, roundsDone: circuit.roundsDone)
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(circuit.name.isEmpty ? SportCopy.string("sport.circuit.untitled") : circuit.name)
                Spacer()
                Text(SportCopy.roundsFraction(circuit))
                    .font(.hub.number(.footnote, weight: .semibold))
                    .foregroundStyle(circuit.isShort ? AnyShapeStyle(Color.hub.statusPendingText) : AnyShapeStyle(.secondary))
                    .contentTransition(.numericText())
                    .animation(.snappy, value: circuit.roundsDone)
            }
        }
    }

    private func exerciseRow(_ c: Int, _ e: Int, _ exercise: LoggedExercise, roundsDone: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Toggle(isOn: binding(c, e, \.done, fallback: false)) {
                Text(exercise.name)
                    .font(.hub.rowTitle.weight(.semibold))
                    .strikethrough(!exercise.done, color: .secondary)
                    .foregroundStyle(exercise.done ? .primary : .secondary)
            }
            .tint(Color.hub.tint)
            .accessibilityLabel(SportCopy.string("sport.form.done \(exercise.name)"))
            if exercise.done {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.s) { fields(c, e) }
                    VStack(spacing: Spacing.s) { fields(c, e) }
                }
                if roundsDone > 0 {
                    FlowLayout(spacing: Spacing.s, lineSpacing: Spacing.xs) {
                        ForEach(1...roundsDone, id: \.self) { round in
                            let effort = exercise.efforts.effort(round: round)
                            Button {
                                effortTarget = EffortTarget(circuit: c, exercise: e, round: round, name: exercise.name)
                            } label: {
                                // Until EffortPill draws "T1 7" itself (DESIGN §7.5), the round leads it.
                                HStack(spacing: Spacing.xxs) {
                                    Text(SportCopy.string("sport.effort.round.short \(round)"))
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    EffortPill(round: round, rpe: effort?.rpe, hasNote: !(effort?.note.isEmpty ?? true))
                                }
                                .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(SportEffortWords.pill(effort ?? Effort(round: round)))
                            .accessibilityHint(SportCopy.string("sport.effort.hint"))
                        }
                    }
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
        .animation(HubMotion.spring, value: exercise.done)
    }

    @ViewBuilder private func fields(_ c: Int, _ e: Int) -> some View {
        labeledField(SportCopy.string("sport.form.reps"), text: binding(c, e, \.reps, fallback: ""), limit: LogFormLimits.reps, focus: .reps(c, e))
        labeledField(SportCopy.string("sport.form.load"), text: binding(c, e, \.load, fallback: ""), limit: LogFormLimits.load, focus: .load(c, e))
    }

    private func labeledField(_ title: String, text: Binding<String>, limit: Int, focus field: Field) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("", text: Binding(get: { text.wrappedValue }, set: { text.wrappedValue = String($0.prefix(limit)) }))
                .textFieldStyle(.roundedBorder)
                .focused($focus, equals: field)
                .labelsHidden()
                .accessibilityLabel(title)
        }
    }

    private var feelingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(SportCopy.string("sport.form.feeling"))
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
                FeelingPicker(selection: $model.form.feeling)
                    .sensoryFeedback(.selection, trigger: model.form.feeling)
                fieldError(.feeling)
            }
            .padding(.vertical, Spacing.xxs)
            .id(LogFormModel.Anchor.feeling)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                TextField(SportCopy.string("sport.form.notes"), text: notesBinding, axis: .vertical)
                    .lineLimit(3...10)
                    .focused($focus, equals: .notes)
                HStack {
                    fieldError(.notes)
                    Spacer()
                    if model.form.notes.count > LogFormLimits.notes - 200 {
                        Text("\(model.form.notes.count)/\(LogFormLimits.notes)")
                            .font(.hub.meta)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .id(LogFormModel.Anchor.notes)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button {
                if model.isDirty { asksToDiscard = true } else { close() }
            } label: {
                Label(CommonCopy.cancel, systemImage: "xmark")
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button {
                Task { await save() }
            } label: {
                Label(CommonCopy.save, systemImage: "checkmark")
            }
            .disabled(model.phase != .ready && !model.isSaving)
            .showsProgress(model.isSaving, expecting: .quick)
            .keyboardShortcut("s", modifiers: .command)
        }
    }

    // MARK: Bindings

    /// Rows are identified by their place, so a row of the previous plan can still read once
    /// after a smaller session replaced it: the getter falls back instead of trapping.
    private func binding<Value>(_ c: Int, _ e: Int, _ key: WritableKeyPath<LoggedExercise, Value>, fallback: Value) -> Binding<Value> {
        Binding {
            guard model.form.draft.circuits.indices.contains(c), model.form.draft.circuits[c].exercises.indices.contains(e) else { return fallback }
            return model.form.draft.circuits[c].exercises[e][keyPath: key]
        } set: { value in
            guard model.form.draft.circuits.indices.contains(c), model.form.draft.circuits[c].exercises.indices.contains(e) else { return }
            model.form.draft.circuits[c].exercises[e][keyPath: key] = value
        }
    }

    private var isToday: Bool { model.form.day == HubClock.today(in: .current) }

    /// Today, no later than now; another day, any time.
    private var timeRange: ClosedRange<Date> {
        let start = model.form.day.instant(at: LocalTime(hour: 0, minute: 0), in: .current)
        let end = isToday ? HubClock.now : model.form.day.instant(at: LocalTime(hour: 23, minute: 59), in: .current)
        return start...max(start, end)
    }

    private var dayBinding: Binding<Date> {
        Binding {
            model.form.day.noon(in: .current)
        } set: { date in
            model.form.day = min(LocalDay(date, in: .current), HubClock.today(in: .current))
            clampTime()
        }
    }

    private var timeBinding: Binding<Date> {
        Binding {
            model.form.day.instant(at: model.form.time ?? LocalTime(HubClock.now), in: .current)
        } set: { date in
            model.form.time = LocalTime(date, in: .current)
            clampTime()
        }
    }

    private func clampTime() {
        guard isToday, let time = model.form.time else { return }
        let now = LocalTime(HubClock.now)
        if model.form.day.instant(at: time, in: .current) > HubClock.now { model.form.time = now }
    }

    private var minutesBinding: Binding<Int?> {
        Binding {
            model.form.minutes
        } set: { value in
            model.form.minutes = value.map { min(max($0, LogFormLimits.minutes.lowerBound), LogFormLimits.minutes.upperBound) }
        }
    }

    private var stepperBinding: Binding<Int> {
        Binding {
            model.form.minutes ?? 30
        } set: { value in
            model.form.minutes = min(max(value, LogFormLimits.minutes.lowerBound), LogFormLimits.minutes.upperBound)
        }
    }

    private var notesBinding: Binding<String> {
        Binding {
            model.form.notes
        } set: { value in
            model.form.notes = String(value.prefix(LogFormLimits.notes))
        }
    }

    #if os(iOS)
    private struct SwipeToDismissGuard: ViewModifier {
        let isOn: Bool
        let attempt: @MainActor () -> Void

        func body(content: Content) -> some View {
            if isOn { content.onSwipeToDismissAttempt(attempt) } else { content }
        }
    }
    #endif

    // MARK: Saving

    private func save() async {
        focus = nil
        guard let outcome = await model.save(logs: logs) else { return }
        let actions = SportLogActions(logs: logs, guides: guides, toasts: toasts)
        switch outcome {
        case .failed(let error):
            if case .invalid(let field, _) = error, field != nil { return }
            actions.announce(outcome, isNew: model.isNew)
        case .saved(let log), .queued(let log):
            close()
            actions.announce(outcome, isNew: model.isNew)
            showInHistory(log.day)
            if let id = model.guideID { await guides.load(guide: id) }
        }
    }

    /// "It then shows the day in Historique" (DESIGN §7.6): the Historique on top moves to the
    /// day, otherwise one is pushed. The router has no "replace the top route" yet, so the one on
    /// top is asked through the log store instead of rewriting the path.
    private func showInHistory(_ day: LocalDay) {
        if isPane {
            logs.reveal(day)
        } else if case .sport(.history) = (router.layout == .tabs ? router.stack.last : router.contentPath.last) {
            logs.reveal(day)
        } else {
            router.open(.sport(.history(day: day, week: false)))
        }
    }
}

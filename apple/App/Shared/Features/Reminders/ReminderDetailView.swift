import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// A reminder (DESIGN §6.5): its state, when it comes back, its details and where it is filed,
/// with "Marquer comme fait" (or "Fait pour aujourd'hui") and "Reporter" up front and every
/// other action below and in the "Plus" menu.
struct ReminderDetailView: View {
    let id: String
    /// Set by a host that shows the detail from its own selection (`RemindersPanes`): closing
    /// clears that selection, which a pane's `dismiss` cannot do.
    let onClose: (@MainActor () -> Void)?

    @Environment(RemindersStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var prompts = ReminderPrompts()
    @State private var loadError: APIError?
    @State private var isLoading = false
    /// The id whose reminder was on screen: once it is gone (deleted here or elsewhere, a one-off
    /// done) the detail closes instead of loading it again. Kept by id, so a column that swaps
    /// its id loads the new one.
    @State private var shownID: String?

    init(id: String, onClose: (@MainActor () -> Void)? = nil) {
        self.id = id
        self.onClose = onClose
    }

    private var hasShown: Bool { shownID == id }

    var body: some View {
        // The closing logic sits on this `Group`, which stays while its content changes: the
        // `Form` of `detail(_:)` leaves in the same update as a deleted reminder.
        Group {
            if let reminder = store.reminder(id: id) {
                detail(reminder)
            } else if let loadError {
                EmptyState(
                    RemindersErrors.message(loadError, lastSync: store.checkedAt),
                    symbol: ErrorCopy.symbol(for: RemindersErrors.errorCase(loadError)),
                    placement: .center,
                    actionTitle: CommonCopy.retry,
                    actionSymbol: "arrow.clockwise"
                ) { Task { await load() } }
            } else if isLoading || !hasShown {
                loading
            } else {
                Color.hubGroupedBackground
            }
        }
        .navigationTitle(RemindersCopy.string("reminders.detail.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: id) {
            if shownID != id { loadError = nil }
            await load()
        }
        .reminderPrompts(prompts, actions: actions)
        .onChange(of: PresenceKey(id: id, isPresent: store.reminder(id: id) != nil), initial: true) { _, key in
            if key.isPresent {
                shownID = id
            } else if hasShown {
                close()
            }
        }
        .onChange(of: store.reminder(id: id)?.state) { old, new in
            // A one-off just marked done leaves the screen, as it leaves the list.
            if let old, old != .past, new == .past, store.reminder(id: id)?.repeats == false { close() }
        }
    }

    private var actions: ReminderActions {
        ReminderActions(store: store, toasts: toasts, router: router, prompts: prompts, reduceMotion: reduceMotion)
    }

    private struct PresenceKey: Equatable {
        let id: String
        let isPresent: Bool
    }

    private func load() async {
        guard store.reminder(id: id) == nil, !hasShown else { return }
        loadError = nil
        isLoading = true
        defer { isLoading = false }
        if store.state.value == nil { await store.refresh() }
        guard store.reminder(id: id) == nil else { return }
        do throws(APIError) {
            _ = try await store.load(id: id)
        } catch {
            guard error == .notFound else {
                loadError = error
                return
            }
            // "Introuvable : …", then the list, refreshed (DESIGN §10).
            toasts.show(ToastItem(RemindersErrors.message(error), symbol: ErrorCopy.symbol(for: .notFound)))
            await store.refresh()
            close()
        }
    }

    private var loading: some View {
        List {
            ForEach(0..<4, id: \.self) { SkeletonRow(seed: $0 + 2) }
        }
        .allowsHitTesting(false)
    }

    // MARK: Content

    private func detail(_ reminder: Reminder) -> some View {
        let text = ReminderText()
        let offer = actions.offer(for: reminder)
        return Form {
            #if os(iOS)
            if let banner = ReminderBanners.error(for: store) {
                // Says why the buttons are gone while the config repo is read-only (DESIGN §10).
                Section {
                    banner
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            #endif
            Section {
                ReminderDetailHeader(reminder: reminder, text: text)
                if offer.complete || offer.snooze || offer.restore {
                    primaryButtons(reminder, offer: offer)
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: Spacing.s, leading: 0, bottom: Spacing.s, trailing: 0))

            if !reminder.editable {
                Section {
                    Label(RemindersCopy.string("reminders.detail.read_only"), systemImage: "lock")
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            }

            whenSection(reminder, text: text)

            if !reminder.details.isEmpty {
                Section(RemindersCopy.string("reminders.detail.details")) {
                    Text(reminder.details)
                        .font(.hub.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            filingSection(reminder)

            actionSection(reminder, offer: offer)
        }
        .formStyle(.grouped)
        #if os(macOS)
        // A grouped Mac `Form` boxes every row, a clear one too: the banner sits above it.
        .safeAreaInset(edge: .top, spacing: 0) {
            if let banner = ReminderBanners.error(for: store) {
                banner.padding(.horizontal, Spacing.l).padding(.top, Spacing.m)
            }
        }
        #endif
        .frame(maxWidth: HubSize.readingWidth)
        .frame(maxWidth: .infinity)
        .background(Color.hubGroupedBackground)
        .toolbar { toolbar(reminder, offer: offer) }
        .menuBarActions(\.itemActions, actions.itemActions(for: reminder))
    }

    private func close() {
        if let onClose {
            onClose()
            return
        }
        #if os(macOS)
        router.showDetail(nil)
        #else
        dismiss()
        #endif
    }

    @ViewBuilder
    private func primaryButtons(_ reminder: Reminder, offer: ReminderActions.Offer) -> some View {
        // Side by side, or stacked full width at accessibility sizes: a button never truncates
        // or breaks a word (DESIGN §12.2).
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.s) { primaryButtonContent(reminder, offer: offer, stretch: true) }
            } else {
                HStack(spacing: Spacing.s) { primaryButtonContent(reminder, offer: offer, stretch: false) }
            }
        }
        .labelStyle(.titleAndIcon)
        .padding(.top, Spacing.xs)
    }

    @ViewBuilder
    private func primaryButtonContent(_ reminder: Reminder, offer: ReminderActions.Offer, stretch: Bool) -> some View {
        if offer.complete {
            Button { actions.complete(reminder) } label: {
                Label(actions.completeTitle(reminder), systemImage: "checkmark.circle.fill")
                    .frame(maxWidth: stretch ? .infinity : nil, minHeight: buttonHeight)
            }
            .buttonStyle(ReminderProminentButtonStyle())
        }
        if offer.restore {
            Button { actions.restore(reminder) } label: {
                Label(RemindersCopy.string("reminders.action.restore"), systemImage: "arrow.uturn.backward.circle.fill")
                    .frame(maxWidth: stretch ? .infinity : nil, minHeight: buttonHeight)
            }
            .buttonStyle(ReminderProminentButtonStyle())
        }
        if offer.snooze {
            Menu {
                actions.snoozeMenuItems(reminder)
            } label: {
                Label(RemindersCopy.string("reminders.action.snooze"), systemImage: "clock.arrow.circlepath")
                    .frame(maxWidth: stretch ? .infinity : nil, minHeight: buttonHeight)
            }
            .buttonStyle(.bordered)
        }
    }

    private var buttonHeight: CGFloat {
        #if os(iOS)
        HubSize.touchTarget - 14
        #else
        0
        #endif
    }

    // MARK: Sections

    private func whenSection(_ reminder: Reminder, text: ReminderText) -> some View {
        let repetition = ReminderRepeat(every: reminder.every)
        return Section(RemindersCopy.string("reminders.detail.when")) {
            if let on = reminder.onMoment {
                fact("reminders.detail.start", symbol: "calendar", value: text.longDay(on.day))
                if let time = on.time {
                    fact("reminders.detail.time", symbol: "clock", value: text.time(time))
                }
            }
            fact(
                "reminders.detail.repeat", symbol: "repeat",
                value: text.repetition(repetition).map(Self.capitalised) ?? RemindersCopy.string("reminders.form.repeat.never"))
            if repetition.repeats, !reminder.localTimes.isEmpty {
                fact("reminders.detail.times", symbol: "clock.badge", value: text.times(reminder.localTimes))
            }
            if let until = reminder.untilDay {
                fact("reminders.detail.until", symbol: "flag.checkered", value: Formatters.dayAndMonth(until, today: text.today))
            }
            if let next = reminder.nextMoment, reminder.state != .past {
                fact("reminders.detail.next", symbol: "arrow.forward.circle", value: text.moment(next), emphasised: true)
            }
            if let done = reminder.doneDay {
                fact("reminders.detail.last_done", symbol: "checkmark.circle", value: text.day(done))
            }
            if let closed = reminder.closedMoment {
                fact("reminders.detail.closed", symbol: "checkmark.seal", value: text.moment(closed))
            }
        }
    }

    @ViewBuilder
    private func filingSection(_ reminder: Reminder) -> some View {
        Section {
            LabeledContent {
                Text(reminder.space == .pro ? SpaceKind.pro.name : SpaceKind.perso.name)
            } label: {
                Label(RemindersCopy.string("reminders.detail.space"), systemImage: "square.split.2x1")
            }
            if let group = reminder.group {
                fact("reminders.detail.group", symbol: "tag", value: group)
            }
            if let place = reminder.where {
                fact("reminders.detail.folder", symbol: "folder", value: place, monospaced: true)
            }
            if let machine = reminder.machine {
                fact("reminders.detail.machine", symbol: "laptopcomputer", value: machine, monospaced: true)
            }
        } header: {
            Text(RemindersCopy.string("reminders.detail.filing"))
        } footer: {
            if reminder.where != nil || reminder.machine != nil {
                Text(RemindersCopy.string("reminders.form.computer.caption"))
            }
        }
    }

    @ViewBuilder
    private func actionSection(_ reminder: Reminder, offer: ReminderActions.Offer) -> some View {
        if offer.edit || offer.delegate || offer.sendToAssistant || offer.move {
            Section {
                if offer.edit {
                    Button { actions.edit(reminder) } label: {
                        Label(RemindersCopy.string("reminders.action.edit"), systemImage: "pencil")
                    }
                }
                if offer.delegate {
                    Button { actions.delegate(reminder) } label: {
                        Label(RemindersCopy.string("reminders.action.delegate"), systemImage: "sparkles")
                    }
                }
                if offer.sendToAssistant {
                    Button { actions.sendToAssistant(reminder) } label: {
                        Label(AssistantCopy.string("assistant.action"), systemImage: "paperplane")
                    }
                }
                if offer.move {
                    Button { actions.move(reminder) } label: {
                        Label(actions.moveTitle(reminder), systemImage: "arrow.left.arrow.right")
                    }
                }
            }
        }
        if offer.stop || offer.delete {
            Section {
                if offer.stop {
                    Button(role: .destructive) { prompts.stopping = reminder } label: {
                        DestructiveLabel(RemindersCopy.string("reminders.action.stop.long"), symbol: "stop.circle")
                    }
                }
                if offer.delete {
                    Button(role: .destructive) { actions.delete(reminder) } label: {
                        DestructiveLabel(RemindersCopy.string("reminders.action.delete.long"), symbol: "trash")
                    }
                }
            }
        }
    }

    private func fact(
        _ key: String, symbol: String, value: String, monospaced: Bool = false, emphasised: Bool = false
    ) -> some View {
        LabeledContent {
            Text(value)
                .monospaced(monospaced)
                .foregroundStyle(emphasised ? AnyShapeStyle(Color.hub.tint) : AnyShapeStyle(.secondary))
                .fontWeight(emphasised ? .semibold : nil)
                .multilineTextAlignment(.trailing)
        } label: {
            Label(RemindersCopy.string(String.LocalizationValue(key)), systemImage: symbol)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private func toolbar(_ reminder: Reminder, offer: ReminderActions.Offer) -> some ToolbarContent {
        if offer.complete {
            ToolbarItem(placement: .primaryAction) {
                Button { actions.complete(reminder) } label: {
                    Label(actions.completeTitle(reminder, short: true), systemImage: "checkmark.circle")
                }
            }
        } else if offer.restore {
            ToolbarItem(placement: .primaryAction) {
                Button { actions.restore(reminder) } label: {
                    Label(RemindersCopy.string("reminders.action.restore"), systemImage: "arrow.uturn.backward.circle")
                }
            }
        }
        if !offer.isEmpty {
            #if os(iOS)
            // The system folds secondary actions into its own "…" menu: a "Plus" menu there
            // would be one more tap through a menu of one item.
            ToolbarItemGroup(placement: .secondaryAction) {
                actions.menuItems(reminder)
            }
            #else
            ToolbarItem(placement: .secondaryAction) {
                Menu {
                    actions.menuItems(reminder)
                } label: {
                    Label(CommonCopy.more, systemImage: "ellipsis")
                }
            }
            #endif
        }
    }

    private static func capitalised(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// The top of the detail: the state, the space and the title.
struct ReminderDetailHeader: View {
    let reminder: Reminder
    let text: ReminderText

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                Image(systemName: "bell.fill")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.hub.domainReminders)
                    .accessibilityHidden(true)
                Chip(stateWord, symbol: stateStatus.symbol, tone: .status(stateStatus))
            }
            Text(reminder.title)
                .font(.hub.stateSentence)
                .foregroundStyle(reminder.state == .past ? .secondary : .primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let summary {
                Text(summary)
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var stateWord: String {
        switch reminder.state {
        case .due: RemindersCopy.string("reminders.detail.state.due")
        case .expired: RemindersCopy.string("reminders.detail.state.expired")
        case .past: RemindersCopy.string("reminders.detail.state.past")
        case .later, .unknown: RemindersCopy.string("reminders.detail.state.later")
        }
    }

    private var stateStatus: ItemStatus {
        switch reminder.state {
        case .due: .attention
        case .past: .ready
        case .expired, .later, .unknown: .quiet
        }
    }

    /// "aujourd'hui · 9 h 00 · jusqu'au 5 déc.", the same line as the row.
    private var summary: AttributedString? {
        let parts = text.context(for: reminder)
        guard !parts.isEmpty else { return nil }
        var result = AttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 { result += AttributedString("\u{00A0}· ") }
            var piece = AttributedString(part)
            if index == 0, reminder.state == .due { piece.foregroundColor = Color.hub.statusAttentionText }
            result += piece
        }
        return result
    }
}

/// The detail's primary action: a tint capsule. The system's prominent style lost its fill inside
/// a grouped `Form` on the Mac, so the capsule is drawn here with the same tokens on both.
struct ReminderProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.hub.onTint)
            .padding(.vertical, Spacing.s - 1)
            .padding(.horizontal, Spacing.l - 2)
            .background(Color.hub.tint.opacity(isEnabled ? 1 : 0.4), in: .capsule)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(.capsule)
            .animation(HubMotion.adapted(.easeOut(duration: 0.15), reduceMotion: reduceMotion), value: configuration.isPressed)
    }
}

/// A grouped `Form` on the Mac draws a destructive button in the tint, whatever its role or a
/// style set on the button: the title and the symbol take the attention colour themselves there,
/// as the role gives it on iPhone.
private struct DestructiveLabel: View {
    let title: String
    let symbol: String

    init(_ title: String, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        #if os(macOS)
        Label {
            Text(title).foregroundStyle(Color.hub.statusAttention)
        } icon: {
            Image(systemName: symbol).foregroundStyle(Color.hub.statusAttention)
        }
        #else
        Label(title, systemImage: symbol)
        #endif
    }
}

#Preview("Rappel") {
    NavigationStack { ReminderDetailView(id: "2026-11-03-arroser-les-plantes") }
        .previewEnvironment()
}

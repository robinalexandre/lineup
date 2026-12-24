import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Rappels (DESIGN §6.5): Maintenant, À venir, Expirés and Terminés (collapsed), each grouped
/// by `group`, the tail of `where`, "<machine> seulement" or "Général". The same screen in Pro
/// and Perso, filtered by space; `space == nil` is the Mac's Tout, where rows carry their marker.
struct ReminderListView: View {
    let space: Space?
    /// Set inside `AdaptivePanes` (the unfolded Duo): rows are `PaneLink`s, which select through
    /// the panes' context into this binding. The Mac always selects into `Router.detail`.
    var selection: Binding<String?>?
    /// Mock mode only: how the screenshots start (`-HubRemindersDemo`).
    var demo: RemindersDemo.Start?

    @Environment(RemindersStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var prompts = ReminderPrompts()
    @State private var showsPast = false

    init(space: Space?, selection: Binding<String?>? = nil, demo: RemindersDemo.Start? = nil) {
        self.space = space
        self.selection = selection
        self.demo = demo
        _showsPast = State(initialValue: demo == .past)
    }

    var body: some View {
        content
            .navigationTitle(RemindersCopy.title)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { newReminder() } label: { Label(RemindersCopy.new, systemImage: "plus") }
                        .keyboardShortcut("n", modifiers: .command)
                        .disabled(store.isReadOnly)
                }
            }
            .task {
                await store.refresh()
                demo?.prompt(prompts, store: store)
            }
            .reminderPrompts(prompts, actions: actions)
            .menuBarActions(\.sectionActions, SectionActions(newItem: { newReminder() }, refresh: { await store.refresh() }))
            .onChange(of: store.failedSends, initial: true) { _, labels in
                // A write the outbox replayed and the hub refused: its row is back as it was.
                guard !labels.isEmpty else { return }
                toasts.show(ToastItem(
                    ([CommonCopy.sendFailed] + labels).joined(separator: " · "), symbol: "exclamationmark.triangle.fill",
                    symbolColor: .hub.statusAttention))
                store.acknowledgeFailures()
            }
    }

    private var actions: ReminderActions {
        ReminderActions(store: store, toasts: toasts, router: router, prompts: prompts, reduceMotion: reduceMotion)
    }

    private func newReminder() {
        router.open(.reminders(.new(space: space)))
    }

    // MARK: States

    @ViewBuilder
    private var content: some View {
        switch store.state {
        case .empty:
            loadingList
        case .failed(let error, nil):
            // In a list like the empty state, so the background and the insets agree.
            List {
                Section {
                    Group {
                        if error.isConnectivity {
                            EmptyState.offline { Task { await store.refresh() } }
                        } else {
                            EmptyState(
                                RemindersErrors.message(error, lastSync: store.checkedAt),
                                symbol: ErrorCopy.symbol(for: RemindersErrors.errorCase(error)),
                                actionTitle: CommonCopy.retry, actionSymbol: "arrow.clockwise"
                            ) { Task { await store.refresh() } }
                        }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
            .listStyle(Self.listStyle)
            .refreshable { await store.refresh() }
        default:
            list
        }
    }

    private var loadingList: some View {
        List {
            Section {
                ForEach(0..<5, id: \.self) { SkeletonRow(seed: $0) }
            } header: {
                Text(RemindersCopy.string("reminders.section.now")).redacted(reason: .placeholder)
            }
        }
        .listStyle(Self.listStyle)
        .allowsHitTesting(false)
    }

    // MARK: The list

    private var list: some View {
        ScrollViewReader { proxy in
            Group {
                #if os(macOS)
                List(selection: macSelection) { listContent }
                #else
                List { listContent }
                #endif
            }
            .task {
                guard demo == .past else { return }
                try? await Task.sleep(for: .milliseconds(500))
                proxy.scrollTo(Self.pastSection, anchor: .top)
            }
        }
        .listStyle(Self.listStyle)
        .refreshable { await store.refresh() }
        .animation(HubMotion.adapted(HubMotion.rowClear, reduceMotion: reduceMotion), value: store.reminders)
        #if os(macOS)
        // E and S here; ⌘⌫ comes from A17's Élément menu through `itemActions.delete`.
        .itemKeyboard(focused: selectedID) { id in keyActions(for: id) }
        .menuBarActions(\.itemActions, selectedReminder.map { actions.itemActions(for: $0) })
        #endif
    }

    @ViewBuilder
    private var listContent: some View {
        let sections = ReminderSections(store.reminders.filter { space == nil || $0.space == space })
        let text = ReminderText()
        Group {
            if let banner {
                Section {
                    banner
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            if sections.open.isEmpty {
                Section {
                    EmptyState(
                        RemindersCopy.string("reminders.empty"),
                        actionTitle: store.isReadOnly ? nil : RemindersCopy.new,
                        actionSymbol: "plus"
                    ) { newReminder() }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
            ForEach(sections.open) { section in
                ForEach(Array(section.groups.enumerated()), id: \.element.id) { index, group in
                    Section {
                        rows(group.reminders, text: text, header: section.groups.count > 1 ? group.key : nil)
                    } header: {
                        header(section, group: group, isFirst: index == 0, showsGroups: section.groups.count > 1)
                    } footer: {
                        if section.kind == .expired, index == section.groups.count - 1 {
                            Text(RemindersCopy.string("reminders.section.expired.footer"))
                        }
                    }
                }
            }
            if !sections.past.isEmpty {
                Section {
                    if showsPast { rows(sections.past, text: text, header: nil) }
                } header: {
                    pastHeader(count: sections.past.count)
                }
                .id(Self.pastSection)
            }
            if let freshness {
                Section {} footer: {
                    FreshnessChip(freshness)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// `header` is the group id shown above these rows, whose badge the rows then leave out.
    @ViewBuilder
    private func rows(_ reminders: [Reminder], text: ReminderText, header: String?) -> some View {
        ForEach(reminders) { reminder in
            let row = ReminderRow(
                reminder: reminder, text: text, showsSpace: Self.marksSpace && space == nil, isQueued: store.queued.contains(reminder.id),
                isReadOnly: store.isReadOnly, groupHeader: header
            ) { toggle(reminder) }
            #if os(macOS)
            row
                .tag(reminder.id)
                .reminderRowActions(reminder, actions: actions)
            #else
            if selection != nil {
                // Selects into the pane when split, pushes with a chevron when single.
                PaneLink(value: reminder.id) { row }
                    .reminderRowActions(reminder, actions: actions)
            } else {
                NavigationLink(value: Route.reminders(.detail(id: reminder.id))) { row }
                    .reminderRowActions(reminder, actions: actions)
            }
            #endif
        }
    }

    private func toggle(_ reminder: Reminder) {
        guard !store.isReadOnly else { return }
        if reminder.state == .past {
            actions.restore(reminder)
        } else if actions.offer(for: reminder).complete {
            actions.complete(reminder)
        }
    }

    // MARK: Headers

    private func header(_ section: ReminderSections.Section, group: ReminderSections.Group, isFirst: Bool, showsGroups: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if isFirst {
                HStack(alignment: .firstTextBaseline) {
                    Text(section.kind.title)
                    Spacer()
                    Text(section.count, format: .number)
                        .monospacedDigit()
                        .accessibilityLabel(RemindersCopy.string("reminders.a11y.count \(section.count)"))
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            if showsGroups {
                Label(group.name, systemImage: group.symbol)
                    .font(.hub.footnote.weight(.semibold))
                    .textCase(nil)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .padding(.top, isFirst ? Spacing.xs : 0)
            }
        }
    }

    private func pastHeader(count: Int) -> some View {
        Button {
            withAnimation(HubMotion.adapted(HubMotion.spring, reduceMotion: reduceMotion)) { showsPast.toggle() }
        } label: {
            HStack(alignment: .firstTextBaseline) {
                Text(RemindersCopy.string("reminders.section.past"))
                Spacer()
                Text(count, format: .number).monospacedDigit()
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .rotationEffect(.degrees(showsPast ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .hubTouchTarget(width: false)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(RemindersCopy.string("reminders.section.past"))
        .accessibilityValue(RemindersCopy.string("reminders.a11y.count \(count)"))
        .accessibilityHint(RemindersCopy.string(showsPast ? "reminders.a11y.collapse" : "reminders.a11y.expand"))
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Banners and freshness

    private var banner: SourceBanner? {
        if let error = ReminderBanners.error(for: store) { return error }
        guard let freshness else { return nil }
        return SourceBanner.stale(freshness, now: HubClock.now) { Task { await store.refresh() } }
    }

    private var freshness: Freshness? {
        guard let notes = store.notesSource else { return nil }
        return Freshness(source: .notes, refreshedAt: notes.refreshedAt, refreshedBy: notes.refreshedBy, errors: notes.errors)
    }

    private static let pastSection = "reminders.past"

    /// Only the Mac's Tout mixes both spaces; the iPhone opens Rappels from the Pro or Perso hub.
    private static var marksSpace: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    private static var listStyle: some ListStyle {
        #if os(iOS)
        .insetGrouped
        #else
        .inset
        #endif
    }

    // MARK: Mac selection

    /// On the Mac the list selects into the detail column (`Router.detail`); on iPhone rows push.
    private var macSelection: Binding<String?> {
        Binding(
            get: { selectedID },
            set: { id in router.showDetail(id.map { .reminders(.detail(id: $0)) }) }
        )
    }

    private var selectedID: String? {
        if case .reminders(.detail(let id)) = router.detail { return id }
        return nil
    }

    private var selectedReminder: Reminder? {
        selectedID.flatMap { store.reminder(id: $0) }
    }

    private func keyActions(for id: String) -> [ItemAction] {
        guard let reminder = store.reminder(id: id) else { return [] }
        let offer = actions.offer(for: reminder)
        var result: [ItemAction] = []
        if offer.complete {
            result.append(ItemAction(actions.completeTitle(reminder), symbol: "checkmark", role: .primary, key: "e") {
                actions.complete(reminder)
            })
        }
        if offer.snooze {
            result.append(ItemAction(RemindersCopy.string("reminders.action.snooze"), symbol: "clock.arrow.circlepath", key: "s") {
                prompts.choosingDate = reminder
            })
        }
        return result
    }
}

/// The one-line banner of a list shown with no fresh answer: "Hors ligne · données de 14:32",
/// or the error with its "Réessayer". The detail shows the same, so read-only says why.
@MainActor
enum ReminderBanners {
    static func error(for store: RemindersStore) -> SourceBanner? {
        guard let error = store.state.error, store.state.value != nil else { return nil }
        if error.isConnectivity { return SourceBanner.offline(dataFrom: store.checkedAt ?? HubClock.now) }
        return SourceBanner.error(RemindersErrors.errorCase(error, lastSync: store.checkedAt), now: HubClock.now) {
            Task { await store.refresh() }
        }
    }
}

/// The list's sections and groups, computed from the reminders as shown.
struct ReminderSections {
    enum Kind: Int, CaseIterable {
        case now, later, expired

        var title: String {
            switch self {
            case .now: RemindersCopy.string("reminders.section.now")
            case .later: RemindersCopy.string("reminders.section.later")
            case .expired: RemindersCopy.string("reminders.section.expired")
            }
        }
    }

    struct Group: Identifiable {
        /// Unique across sections, so a "Général" in two sections never shares a header.
        var id: String { "\(section)-\(key)" }
        var section = 0
        /// `group:maison`, `folder:shop-api`, `machine:mac` or `general`, the same in every section.
        let key: String
        let name: String
        let symbol: String
        var reminders: [Reminder]
    }

    struct Section: Identifiable {
        let kind: Kind
        var groups: [Group]
        var id: Int { kind.rawValue }
        var count: Int { groups.reduce(0) { $0 + $1.reminders.count } }
    }

    let open: [Section]
    let past: [Reminder]

    init(_ reminders: [Reminder]) {
        var buckets: [Kind: [Reminder]] = [:]
        var past: [Reminder] = []
        for reminder in reminders {
            switch reminder.state {
            case .due: buckets[.now, default: []].append(reminder)
            case .expired: buckets[.expired, default: []].append(reminder)
            case .past: past.append(reminder)
            case .later, .unknown: buckets[.later, default: []].append(reminder)
            }
        }
        open = Kind.allCases.compactMap { kind in
            guard let list = buckets[kind], !list.isEmpty else { return nil }
            let groups = Self.grouped(list.sorted(by: Self.order)).map { group in
                var group = group
                group.section = kind.rawValue
                return group
            }
            return Section(kind: kind, groups: groups)
        }
        self.past = past.sorted { ($0.closed ?? "") > ($1.closed ?? "") }
    }

    /// Soonest first: `next` for a repeating reminder, else `on`.
    static func order(_ a: Reminder, _ b: Reminder) -> Bool {
        let left = a.next ?? a.on
        let right = b.next ?? b.on
        return left == right ? a.title < b.title : left < right
    }

    /// "Général" first, then the groups in the order of their first reminder.
    static func grouped(_ reminders: [Reminder]) -> [Group] {
        var groups: [Group] = []
        for reminder in reminders {
            let key = groupKey(reminder)
            if let index = groups.firstIndex(where: { $0.key == key.id }) {
                groups[index].reminders.append(reminder)
            } else {
                groups.append(Group(key: key.id, name: key.name, symbol: key.symbol, reminders: [reminder]))
            }
        }
        return groups.filter { $0.key == "general" } + groups.filter { $0.key != "general" }
    }

    static func groupKey(_ reminder: Reminder) -> (id: String, name: String, symbol: String) {
        if let group = reminder.group, !group.isEmpty { return ("group:\(group.lowercased())", group, "tag") }
        if let folder = reminder.folderName { return ("folder:\(folder)", folder, "folder") }
        if let machine = reminder.machine {
            return ("machine:\(machine)", RemindersCopy.string("reminders.group.machine_only \(machine)"), "laptopcomputer")
        }
        return ("general", RemindersCopy.string("reminders.group.general"), "tray")
    }
}

#Preview("Rappels") {
    NavigationStack { ReminderListView(space: .perso) }
        .previewEnvironment()
}

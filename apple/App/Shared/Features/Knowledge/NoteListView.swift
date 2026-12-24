import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Liste (DESIGN §7.12.8): the 2D view and the accessible equal of the map. Sections are groups
/// (or folders, types), rows are `NoteRow`s; the same filters and selection as the map. While a
/// search runs it shows the results instead.
struct NoteListView: View {
    let graph: KnowledgeGraph
    /// The Mac list column: selection by keyboard, a footer with the count and the freshness.
    var isColumn = false

    @Environment(KnowledgeStore.self) private var store
    @State private var unfolded: String?
    /// The row the list itself just selected, which needs no scrolling to.
    @State private var selectedHere: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        Group {
            if store.isSearching {
                KnowledgeSearchResults(graph: graph)
            } else {
                list
            }
        }
    }

    private var indices: [Int] { graph.matching(store.filter) }

    @ViewBuilder
    private var list: some View {
        let sections = graph.sections(indices, sort: store.sort)
        if sections.isEmpty {
            NoMatchView()
        } else {
            ScrollViewReader { reader in
                List(selection: isColumn ? selectionBinding : nil) {
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.nodes, id: \.self) { index in
                                row(index)
                                    .id(graph.nodes[index].id)
                            }
                        } header: {
                            header(section)
                        }
                    }
                    if isColumn {
                        footer
                            .listRowSeparator(.hidden)
                            .selectionDisabled()
                    }
                }
                .onAppear { reveal(store.selection, with: reader, animated: false) }
                .onChange(of: store.selection) { _, id in
                    guard id != selectedHere else { return }
                    reveal(id, with: reader, animated: true)
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #else
            .listStyle(.sidebar)
            .focused($isFocused)
            .defaultFocus($isFocused, isColumn)
            .onKeyPress(characters: CharacterSet(charactersIn: "jk")) { press in
                step(down: press.characters == "j")
                return .handled
            }
            .onKeyPress(.space) {
                guard let selection = store.selection else { return .ignored }
                unfolded = unfolded == selection ? nil : selection
                return .handled
            }
            #endif
            .refreshable { await store.requestRefresh() }
        }
    }

    private var selectionBinding: Binding<String?> {
        Binding { store.selection } set: { id in
            selectedHere = id
            store.select(id)
        }
    }

    /// Brings a fiche chosen elsewhere (the map, a link, a search) into view.
    private func reveal(_ id: String?, with reader: ScrollViewProxy, animated: Bool) {
        guard let id, graph.index(of: id) != nil else { return }
        // Near the top on iPhone, where the fiche sheet does not cover it.
        #if os(iOS)
        let anchor = UnitPoint(x: 0.5, y: 0.2)
        #else
        let anchor = UnitPoint.center
        #endif
        if animated {
            withAnimation(.easeInOut(duration: 0.25)) { reader.scrollTo(id, anchor: anchor) }
        } else {
            reader.scrollTo(id, anchor: anchor)
        }
    }

    private func step(down: Bool) {
        let order = graph.sections(indices, sort: store.sort).flatMap(\.nodes).map { graph.nodes[$0].id }
        guard !order.isEmpty else { return }
        let current = store.selection.flatMap { order.firstIndex(of: $0) }
        let next = current.map { min(max($0 + (down ? 1 : -1), 0), order.count - 1) } ?? 0
        store.select(order[next])
    }

    @ViewBuilder
    private func row(_ index: Int) -> some View {
        let node = graph.nodes[index]
        let links = graph.linkCount(index)
        let similar = graph.similar[index].count
        let words: [String] = [
            KnowledgeCopy.shortFolder(node), KnowledgeCopy.links(links), KnowledgeCopy.mediaWord(node),
        ].compactMap { $0 }
        let content = NoteRow(
            title: node.title, type: node.type,
            context: words.map { .text($0) },
            created: KnowledgeDates.date(node.created),
            space: store.filter.scope == .all ? SpaceKind(kbSpace: node.space) : nil,
            isExpired: node.expired,
            density: .regular,
            accessibilityLabel: KnowledgeCopy.rowAccessibility(node, links: links, similar: similar),
            unfolded: Binding { unfolded == node.id } set: { unfolded = $0 ? node.id : nil },
            preview: unfolded == node.id ? previewText(node.id) : nil
        )
        if isColumn {
            content.tag(node.id)
                .contextMenu { NoteActions(id: node.id) }
        } else {
            Button {
                selectedHere = node.id
                store.select(node.id)
                store.sheetRequest = .medium
            } label: {
                content
            }
            .buttonStyle(.plain)
            .listRowBackground(store.selection == node.id ? Color.hub.tint.opacity(0.14) : nil)
            .contextMenu { NoteActions(id: node.id) }
            .accessibilityAddTraits(store.selection == node.id ? .isSelected : [])
        }
    }

    private func previewText(_ id: String) -> String? {
        guard let body = store.notes[id]?.value?.note.body else { return nil }
        return String(body.prefix(400))
    }

    private func header(_ section: KBListSection) -> some View {
        HStack(spacing: Spacing.s) {
            switch section.key {
            case .group(let cluster):
                Text(cluster.label)
            case .ungrouped:
                Text(KnowledgeCopy.key("knowledge.section.ungrouped"))
            case .folder(let folder):
                Text(KnowledgeCopy.folderWord(folder))
            case .category(let category):
                Label(KnowledgeCopy.categoryWord(category), systemImage: KnowledgeSymbols.category(category))
                    .labelStyle(.titleAndIcon)
            case .all:
                Text(KnowledgeCopy.key("knowledge.section.all"))
            }
            Text(section.nodes.count, format: .number)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .hubSectionHeaderStyle()
        .textCase(nil)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        HStack {
            Text(KnowledgeCopy.notes(indices.count))
                .font(.hub.meta)
                .foregroundStyle(.secondary)
            Spacer()
            if let freshness = store.freshness {
                FreshnessChip(freshness)
            }
        }
    }
}

/// "Aucune fiche ne correspond." over the ghost map or in Liste, with "Réinitialiser les filtres".
struct NoMatchView: View {
    @Environment(KnowledgeStore.self) private var store

    var body: some View {
        EmptyState(
            KnowledgeCopy.key("knowledge.state.no_match"), symbol: KnowledgeSymbols.filters,
            actionTitle: KnowledgeCopy.key("knowledge.state.reset_filters"), actionSymbol: "arrow.counterclockwise"
        ) {
            store.resetFilters()
        }
    }
}

/// "Groupes · Par sujet" (`KnowledgeGroupsPanel`): the trailing pane's resting state with two
/// panes, the Mac inspector with nothing selected, and the first section of the filters.
/// Tapping a group flies to it.
struct KnowledgeGroupsList: View {
    let graph: KnowledgeGraph
    var onPick: (() -> Void)?

    @Environment(KnowledgeStore.self) private var store

    var body: some View {
        if graph.groups.isEmpty {
            Text(KnowledgeCopy.key("knowledge.groups.empty"))
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
        }
        ForEach(graph.groups) { group in
            let visible = group.members.filter { store.filter.matches(graph.nodes[$0]) }.count
            Button {
                store.flyToGroup(group.id)
                onPick?()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                    Image(systemName: KnowledgeSymbols.section)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(group.cluster.label)
                            .font(.hub.rowTitle)
                            .foregroundStyle(.primary)
                        let topics = Array(group.topTopics.prefix(3))
                        if !topics.isEmpty {
                            Text(topics.map { "#\($0)" }.joined(separator: "  "))
                                .font(.hub.rowContext)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: Spacing.s)
                    Text(visible, format: .number)
                        .font(.hub.number(.subheadline))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, Spacing.xs)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(KnowledgeCopy.groupAccessibility(group.cluster.label, count: visible))
            .accessibilityHint(KnowledgeCopy.key("knowledge.groups.hint"))
        }
    }
}

extension KnowledgeStore {
    /// The kb source's freshness for `FreshnessChip`.
    var freshness: Freshness? {
        guard let response = state.value else { return nil }
        let source = response.sources?.kb
        return Freshness(source: .kb, refreshedAt: source?.refreshedAt ?? dataDate, refreshedBy: source?.refreshedBy, errors: source?.errors ?? [])
    }
}

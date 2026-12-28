import HubCore
import HubDesign
import SwiftUI

/// The filters of Savoir (DESIGN §7.12.10): a sheet on iPhone, a popover on the Mac. Changes
/// apply live; "Groupes" comes first on iPhone, where it doubles as a way to fly to a group.
struct KnowledgeFilters: View {
    let graph: KnowledgeGraph
    var showsGroups = true
    var onPickGroup: (() -> Void)?

    @Environment(KnowledgeStore.self) private var store
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var store = store
        Form {
            if showsGroups, !graph.groups.isEmpty {
                KnowledgeGroupsPanel(graph: graph, onPick: onPickGroup)
            }
            Section {
                Picker(KnowledgeCopy.key("knowledge.filter.space"), selection: scopeBinding) {
                    ForEach(ScopeKind.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } header: {
                header("knowledge.filter.space")
            }
            Section {
                chips(KBCategory.allCases.map { category in
                    let count = typeCounts[category] ?? 0
                    return ChipModel(
                        id: category.rawValue, title: "\(KnowledgeCopy.categoryWord(category)) \(count)",
                        symbol: KnowledgeSymbols.category(category),
                        isOn: Binding { store.filter.categories.contains(category) } set: { _ in store.toggleCategory(category) })
                })
            } header: {
                header("knowledge.filter.type")
            }
            Section {
                ForEach(graph.folderCounts(), id: \.folder) { item in
                    let isOn = store.filter.folders.contains(item.folder)
                    Button {
                        store.toggleFolder(item.folder)
                    } label: {
                        HStack(spacing: Spacing.m) {
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isOn ? AnyShapeStyle(Color.hub.tint) : AnyShapeStyle(.tertiary))
                                .font(.body)
                                .accessibilityHidden(true)
                            Text(KnowledgeCopy.folderWord(item.folder))
                                .foregroundStyle(.primary)
                                .padding(.leading, item.folder.project.isEmpty ? 0 : Spacing.s)
                            Spacer(minLength: Spacing.s)
                            Text(item.count, format: .number)
                                .font(.hub.number(.subheadline))
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            } header: {
                header("knowledge.filter.folder")
            }
            let topics = graph.topTopics(limit: 20)
            if !topics.isEmpty {
                Section {
                    chips(topics.map { item in
                        ChipModel(
                            id: item.topic, title: item.topic, symbol: nil,
                            isOn: Binding { store.filter.topics.contains(item.topic) } set: { _ in store.toggleTopic(item.topic) })
                    })
                } header: {
                    header("knowledge.filter.topics")
                }
            }
            Section {
                Picker(KnowledgeCopy.key("knowledge.links_mode"), selection: $store.linkMode) {
                    ForEach(KBLinkMode.allCases, id: \.self) { Text(KnowledgeCopy.linkModeWord($0)).tag($0) }
                }
                Picker(KnowledgeCopy.key("knowledge.color"), selection: $store.colorMode) {
                    ForEach(KBColorMode.allCases, id: \.self) { Text(KnowledgeCopy.colorModeWord($0)).tag($0) }
                }
                if store.filter.withMedia || graph.nodes.contains(where: \.hasMedia) {
                    Toggle(KnowledgeCopy.key("knowledge.filter.media"), isOn: $store.filter.withMedia)
                        .tint(Color.hub.tint)
                }
                Toggle(KnowledgeCopy.key("knowledge.filter.expired"), isOn: $store.filter.showExpired)
                    .tint(Color.hub.tint)
            }
            #if os(iOS)
            // The Mac and the two panes show it under "Groupes", beside the map.
            if showsGroups {
                KnowledgeNoteMerges()
                KnowledgeSessionNotes()
            }
            #endif
            Section {
                Button(KnowledgeCopy.key("knowledge.filter.reset"), systemImage: "arrow.counterclockwise") {
                    store.resetFilters()
                }
                .disabled(store.filter.activeCount == 0)
                .tint(Color.hub.tint)
            } footer: {
                if let freshness = store.freshness {
                    FreshnessChip(freshness)
                        .padding(.top, Spacing.s)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var typeCounts: [KBCategory: Int] {
        graph.categoryCounts(scope: store.filter.scope, showExpired: store.filter.showExpired)
    }

    /// The space follows the toolbar `ScopePicker` on the Mac, the segmented control on iPhone.
    private var scopeBinding: Binding<ScopeKind> {
        #if os(macOS)
        Binding { ScopeKind(kbScope: app.scope) } set: { app.scope = $0.kbScope }
        #else
        Binding { ScopeKind(kbScope: store.filter.scope) } set: { store.filter.scope = $0.kbScope }
        #endif
    }

    private struct ChipModel: Identifiable {
        var id: String
        var title: String
        var symbol: String?
        var isOn: Binding<Bool>
    }

    private func chips(_ models: [ChipModel]) -> some View {
        FlowLayout(spacing: Spacing.s, lineSpacing: Spacing.s) {
            ForEach(models) { model in
                FilterChip(model.title, symbol: model.symbol, isOn: model.isOn)
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private func header(_ key: String) -> some View {
        Text(KnowledgeCopy.key(key))
            .hubSectionHeaderStyle()
    }
}

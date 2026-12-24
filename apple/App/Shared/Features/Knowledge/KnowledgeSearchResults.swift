import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// The results of "Rechercher dans Savoir" (DESIGN §7.12.9): local hits at once, then "Dans le
/// texte" from the server 250 ms after the last key, with snippets. Shown over the map on
/// iPhone, in the list column on the Mac.
struct KnowledgeSearchResults: View {
    let graph: KnowledgeGraph
    /// iPhone: "Voir sur la carte" dismisses the list and frames every hit.
    var showOnMap: (() -> Void)?

    @Environment(KnowledgeStore.self) private var store

    var body: some View {
        let local = store.localHits
        let text = store.textHits
        List {
            Section {
                if local.isEmpty && text.isEmpty && !store.isSearchingServer {
                    noResult
                }
                ForEach(local, id: \.self) { index in
                    hitRow(graph.nodes[index], snippet: nil)
                }
            } header: {
                HStack(spacing: Spacing.s) {
                    Text(KnowledgeCopy.key("knowledge.search.titles"))
                    Text(local.count, format: .number)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                    Spacer()
                    if let showOnMap, !(local.isEmpty && text.isEmpty) {
                        Button(KnowledgeCopy.key("knowledge.search.show_on_map"), systemImage: KnowledgeSymbols.map, action: showOnMap)
                            .labelStyle(.titleAndIcon)
                            .font(.hub.footnote.weight(.semibold))
                            .textCase(nil)
                            .tint(Color.hub.tint)
                    }
                }
                .hubSectionHeaderStyle()
                .textCase(nil)
            }
            if store.isSearchingServer || store.serverSearch.error != nil || !text.isEmpty {
                Section {
                    serverSection(text)
                } header: {
                    Text(KnowledgeCopy.key("knowledge.search.in_text"))
                        .hubSectionHeaderStyle()
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.sidebar)
        #endif
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder
    private func serverSection(_ hits: [KBSearchHit]) -> some View {
        if store.isSearchingServer && hits.isEmpty {
            ForEach(0..<3, id: \.self) { SkeletonRow(seed: $0) }
        } else if let error = store.serverSearch.error, error.isConnectivity {
            Text(KnowledgeCopy.key("knowledge.search.offline"))
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
        } else if store.serverSearch.error != nil {
            Text(KnowledgeCopy.key("knowledge.search.failed"))
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
        } else {
            ForEach(hits) { hit in
                if let node = graph.node(hit.id) {
                    hitRow(node, snippet: hit.snippet)
                }
            }
        }
    }

    private var noResult: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(KnowledgeCopy.noResult(store.searchText.trimmingCharacters(in: .whitespaces)))
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
            if !store.filter.showExpired {
                Button(KnowledgeCopy.key("knowledge.search.include_expired")) {
                    store.filter.showExpired = true
                }
                .font(.subheadline.weight(.semibold))
                .tint(Color.hub.tint)
                .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, Spacing.s)
    }

    private func hitRow(_ node: KBNode, snippet: String?) -> some View {
        let index = graph.index(of: node.id) ?? 0
        let words: [String] = [
            KnowledgeCopy.shortFolder(node), KnowledgeCopy.typeWord(node.type), KnowledgeCopy.mediaWord(node),
        ].compactMap { $0 }
        return Button {
            store.select(node.id)
        } label: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                NoteRow(
                    title: node.title, type: node.type,
                    context: words.map { .text($0) },
                    created: KnowledgeDates.date(node.created),
                    space: store.filter.scope == .all ? SpaceKind(kbSpace: node.space) : nil, isExpired: node.expired,
                    accessibilityLabel: KnowledgeCopy.rowAccessibility(node, links: graph.linkCount(index), similar: graph.similar[index].count))
                if let snippet {
                    Text(Self.highlight(snippet))
                        .font(.hub.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .padding(.leading, HubSize.statusGlyph + Spacing.m)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// `«Deploys» go out` with the marked words in the primary colour and semibold.
    static func highlight(_ snippet: String) -> AttributedString {
        var result = AttributedString()
        var marked = false
        var buffer = ""
        func flush() {
            guard !buffer.isEmpty else { return }
            var piece = AttributedString(buffer)
            if marked {
                piece.foregroundColor = .primary
                piece.inlinePresentationIntent = .stronglyEmphasized
            }
            result += piece
            buffer = ""
        }
        for character in snippet {
            switch character {
            case "«": flush(); marked = true
            case "»": flush(); marked = false
            default: buffer.append(character)
            }
        }
        flush()
        return result
    }
}

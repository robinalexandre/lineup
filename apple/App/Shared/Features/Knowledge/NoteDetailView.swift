import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// One fiche (DESIGN §7.12.7) as a `NoteCard`: the header and facts come from the graph at
/// once, the body and the neighbours from `GET /kb/notes/{id}` (or the cache).
struct NoteDetailView: View {
    let id: String
    var isPeek = false
    /// The sheet's "Voir sur la carte" when the fiche is opened on its own (`hub://note/<id>`).
    var showOnMap: (() -> Void)?

    @Environment(KnowledgeStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(AppLock.self) private var appLock

    var body: some View {
        Group {
            if let graph = store.graph, let node = graph.node(id) {
                card(node: node, graph: graph)
            } else if store.graph == nil {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    SkeletonRow(seed: 1)
                    NoteBodyPlaceholder()
                }
            } else {
                EmptyState(KnowledgeCopy.key("knowledge.state.gone"), symbol: "questionmark.folder")
            }
        }
        .task(id: id) {
            guard !isLocked(store.graph?.node(id)) else { return }
            await store.load(note: id)
        }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "hub", url.host() == "note" else { return .systemAction }
            let target = url.pathComponents.dropFirst().first ?? ""
            store.select(target)
            return .handled
        })
    }

    private func isLocked(_ node: KBNode?) -> Bool {
        node?.space == .pro && appLock.isEnabled && appLock.isLocked
    }

    private func card(node: KBNode, graph: KnowledgeGraph) -> some View {
        let detail = store.notes[id]?.value
        let index = graph.index(of: id) ?? 0
        let neighbours = graph.neighbours(of: index)
        let linkCount = detail.map { Set(($0.links.out + $0.links.in).map(\.id)).count } ?? neighbours.filter(\.isLink).count
        let similarCount = detail?.similar.count ?? min(neighbours.filter { !$0.isLink }.count, 5)
        return NoteCard(
            header: .init(
                type: node.type, typeWord: KnowledgeCopy.typeWord(node.type), space: SpaceKind(kbSpace: node.space),
                spaceWord: KnowledgeCopy.spaceWord(node.space)),
            title: node.title,
            identifier: node.id,
            facts: facts(node: node, detail: detail),
            summary: "\(KnowledgeCopy.links(linkCount)) · \(KnowledgeCopy.similar(similarCount))",
            isPeek: isPeek,
            sections: isLocked(node) ? [] : sections(node: node, graph: graph, detail: detail, neighbours: neighbours),
            navigation: .init(
                backTitle: KnowledgeCopy.key("knowledge.fiche.back"), forwardTitle: KnowledgeCopy.key("knowledge.fiche.forward"),
                canGoBack: store.trail.canGoBack, canGoForward: store.trail.canGoForward,
                back: { store.goBack() }, forward: { store.goForward() }),
            menuTitle: KnowledgeCopy.key("knowledge.fiche.menu"),
            open: { store.select($0) }
        ) {
            bodyView(node: node, graph: graph)
        } banner: {
            if node.trust == .thirdParty && !isLocked(node) {
                SourceBanner.externalContent
            }
        } menu: {
            NoteActions(id: node.id, showOnMap: showOnMap)
        }
    }

    // MARK: Facts

    private func facts(node: KBNode, detail: KBNoteDetail?) -> [NoteCardModel.Fact] {
        var facts: [NoteCardModel.Fact] = []
        let folder = KBFolderKey(node)
        let hint = KnowledgeCopy.key("knowledge.fiche.filter_hint")
        facts.append(.chip(id: "folder", title: KnowledgeCopy.shortFolder(node), symbol: "folder", accessibilityHint: hint) {
            store.filter.folders = [folder]
            store.overview()
        })
        for topic in node.topics {
            facts.append(.chip(id: "topic-\(topic)", title: topic, symbol: "number", accessibilityHint: hint) {
                store.filter.topics = [topic]
                store.overview()
            })
        }
        if let created = KnowledgeCopy.longDate(node.created) {
            facts.append(.text(id: "created", title: KnowledgeCopy.string("knowledge.fiche.created \(created)"), symbol: nil, warning: false))
        }
        if let until = KnowledgeCopy.shortDate(node.validUntil) {
            if node.expired {
                facts.append(.text(
                    id: "validity", title: KnowledgeCopy.string("knowledge.fiche.expired_since \(until)"),
                    symbol: "exclamationmark.triangle", warning: true))
            } else {
                facts.append(.text(id: "validity", title: KnowledgeCopy.string("knowledge.fiche.valid_until \(until)"), symbol: nil, warning: false))
            }
        }
        var origin = KnowledgeCopy.key("knowledge.fiche.trust.\(node.trust == .unknown ? "user" : node.trust.rawValue)")
        if let source = KnowledgeCopy.source(detail?.note.source) { origin += " · \(source)" }
        facts.append(.text(id: "origin", title: origin, symbol: nil, warning: false))
        return facts
    }

    // MARK: Body

    @ViewBuilder
    private func bodyView(node: KBNode, graph: KnowledgeGraph) -> some View {
        if isLocked(node) {
            EmptyState(
                KnowledgeCopy.key("knowledge.fiche.locked"), symbol: "lock.fill",
                actionTitle: KnowledgeCopy.key("knowledge.fiche.unlock"), actionSymbol: "faceid"
            ) {
                Task { if await appLock.unlock() { await store.load(note: id) } }
            }
        } else {
            switch store.notes[id] {
            case .some(let state) where state.value != nil:
                let detail = state.value!
                VStack(alignment: .leading, spacing: Spacing.s) {
                    if let media = detail.note.media, !media.isEmpty {
                        NoteMediaView(note: id, media: media)
                    }
                    MarkdownText(
                        detail.note.body, links: node.trust == .thirdParty ? .disabled : .enabled,
                        wikiLinks: { name in graph.index(of: name) != nil ? URL(string: "hub://note/\(name)") : nil })
                    if detail.note.truncated {
                        Text(KnowledgeCopy.key("knowledge.fiche.truncated"))
                            .font(.hub.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .transition(.opacity)
            case .some(.failed(let error, _)) where error.isConnectivity:
                unavailable(KnowledgeCopy.key("knowledge.fiche.not_opened"), symbol: "wifi.slash")
            case .some(.failed(let error, _)) where error != .notFound:
                unavailable(KnowledgeCopy.key("knowledge.fiche.unavailable"), symbol: "icloud.slash")
            default:
                NoteBodyPlaceholder()
            }
        }
    }

    private func unavailable(_ message: String, symbol: String) -> some View {
        EmptyState(message, symbol: symbol, actionTitle: CommonCopy.retry, actionSymbol: "arrow.clockwise") {
            Task { await store.load(note: id) }
        }
        .padding(.horizontal, -Spacing.screenMargin)
    }

    // MARK: Liens, Proches, Même sujet

    private typealias Card = NoteCardModel

    private func sections(node: KBNode, graph: KnowledgeGraph, detail: KBNoteDetail?, neighbours: [KBNeighbour]) -> [Card.Section] {
        var sections: [Card.Section] = []
        let links: [(NoteRef, KBNeighbour.Relation)]
        let missing: Int
        let similar: [(NoteRef, Double)]
        if let detail {
            let outs = Set(detail.links.out.map(\.id)), ins = Set(detail.links.in.map(\.id))
            var seen = Set<String>()
            links = (detail.links.out + detail.links.in).filter { seen.insert($0.id).inserted }.map { ref in
                (ref, outs.contains(ref.id) && ins.contains(ref.id) ? .both : (outs.contains(ref.id) ? .cites : .citedBy))
            }
            missing = detail.links.missing.count
            similar = detail.similar.map { ($0.note, $0.score) }
        } else {
            links = neighbours.filter(\.isLink).map { (Self.ref(graph.nodes[$0.index]), $0.relation) }
            missing = 0
            similar = neighbours.compactMap { n in n.score.map { (Self.ref(graph.nodes[n.index]), $0) } }.prefix(5).map { $0 }
        }
        let showSpace = store.filter.scope == .all
        func row(_ ref: NoteRef, context: String, trailing: String? = nil, relationWord: String) -> Card.Row {
            let full = graph.node(ref.id)
            let spoken = [ref.title, relationWord, KnowledgeCopy.typeWord(ref.type).lowercased(with: .hub), KnowledgeCopy.spaceWord(ref.space)]
                + (ref.expired ? [KnowledgeCopy.key("knowledge.row.expired")] : [])
            return Card.Row(
                id: ref.id, title: full?.title ?? ref.title, type: ref.type, context: context, trailing: trailing,
                space: showSpace ? SpaceKind(kbSpace: ref.space) : nil, isExpired: ref.expired,
                accessibilityLabel: spoken.joined(separator: ", ") + (trailing.map { ", \($0)" } ?? ""))
        }
        sections.append(Card.Section(
            id: "links", title: KnowledgeCopy.string("knowledge.fiche.links \(links.count)"),
            content: .rows(links.map { ref, relation in
                let word = KnowledgeCopy.relation(relation)
                return row(ref, context: word, relationWord: word)
            }),
            footnote: missing > 0 ? KnowledgeCopy.string("knowledge.fiche.missing \(missing)") : nil))
        if !similar.isEmpty {
            sections.append(Card.Section(
                id: "similar", title: KnowledgeCopy.string("knowledge.fiche.similar \(similar.count)"),
                content: .rows(similar.map { ref, score in
                    let word = KnowledgeCopy.closeness(score)
                    return row(ref, context: word, trailing: KnowledgeCopy.score(score), relationWord: word)
                })))
        }
        if let detail, !detail.sameTopic.isEmpty {
            let groups = detail.sameTopic.filter { !$0.notes.isEmpty }.map { group in
                Card.Section.TopicGroup(topic: group.topic, rows: group.notes.map { row($0, context: KnowledgeCopy.typeWord($0.type), relationWord: group.topic) })
            }
            if !groups.isEmpty {
                sections.append(Card.Section(id: "same-topic", title: KnowledgeCopy.key("knowledge.fiche.same_topic"), content: .topics(groups)))
            }
        }
        return sections
    }

    private static func ref(_ node: KBNode) -> NoteRef {
        NoteRef(node)
    }
}

/// The `⋯` menu of a fiche, and the long-press / right-click menu of a node (DESIGN §7.12.6,
/// §7.12.7). Read-only in V1.
struct NoteActions: View {
    let id: String
    var showOnMap: (() -> Void)?
    var includesOpen = false

    @Environment(KnowledgeStore.self) private var store
    @Environment(ToastCenter.self) private var toasts

    var body: some View {
        if includesOpen {
            Button { store.select(id); store.sheetRequest = .large } label: {
                Label(KnowledgeCopy.key("knowledge.action.open"), systemImage: "doc.text")
            }
        }
        Button {
            if let showOnMap { showOnMap() } else { store.select(id) }
        } label: {
            Label(KnowledgeCopy.key(includesOpen ? "knowledge.action.center_here" : "knowledge.action.center"), systemImage: "scope")
        }
        Button { store.showNeighbours(of: id) } label: {
            Label(KnowledgeCopy.key("knowledge.action.neighbours"), systemImage: "point.3.filled.connected.trianglepath.dotted")
        }
        Divider()
        Button { copy(id, toast: "knowledge.copied.name") } label: {
            Label(KnowledgeCopy.key("knowledge.action.copy_name"), systemImage: "textformat")
        }
        Button { copy("hub://note/\(id)", toast: "knowledge.copied.link") } label: {
            Label(KnowledgeCopy.key("knowledge.action.copy_link"), systemImage: "link")
        }
        Button { copy("kb show \(id)", toast: "knowledge.copied.command") } label: {
            Label(KnowledgeCopy.key("knowledge.action.copy_command"), systemImage: "terminal")
        }
    }

    private func copy(_ text: String, toast: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        toasts.show(ToastItem(KnowledgeCopy.key(toast), symbol: "doc.on.doc", duration: 2))
    }
}

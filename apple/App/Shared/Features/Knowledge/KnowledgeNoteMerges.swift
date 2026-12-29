import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Fiches regroupées" (hub-api.md §14.9): what the night brought together, and the way back.
/// A section of a `List` or a `Form`; nothing while there is none.
struct KnowledgeNoteMerges: View {
    @Environment(KnowledgeStore.self) private var store

    var body: some View {
        if !store.merges.isEmpty {
            Section {
                ForEach(store.merges) { KnowledgeMergeRow(merge: $0) }
            } header: {
                Text(KnowledgeCopy.key("knowledge.merges.title"))
                    .hubSectionHeaderStyle()
            } footer: {
                Text(KnowledgeCopy.key("knowledge.merges.help"))
                    .font(.hub.meta)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct KnowledgeMergeRow: View {
    let merge: KBNoteMerge

    @Environment(KnowledgeStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @State private var isWorking = false

    var body: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: merge.title).font(.hub.rowTitle)
                Text(KnowledgeCopy.string("knowledge.merges.from \(merge.notes.formatted(.list(type: .and).locale(.hub)))"))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(KnowledgeCopy.key("knowledge.merges.undo")) { undo() }
                .buttonStyle(.borderless)
                .showsProgress(isWorking)
                .accessibilityLabel(KnowledgeCopy.string("knowledge.merges.undo.named \(merge.title)"))
                .accessibilityIdentifier("KnowledgeMerge.undo.\(merge.id)")
        }
    }

    private func undo() {
        guard !isWorking else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            do throws(APIError) {
                try await store.undo(merge)
                show("knowledge.merges.undone", "checkmark.circle")
            } catch {
                if case .server(409, "changed"?, _) = error {
                    show("knowledge.merges.changed", "exclamationmark.circle")
                } else {
                    show("knowledge.merges.failed", "exclamationmark.circle")
                }
            }
        }
    }

    private func show(_ key: String, _ symbol: String) {
        toasts.show(ToastItem(KnowledgeCopy.key(key), symbol: symbol, actionTitle: nil))
    }
}

import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// A repo's quick commands (hub-api.md §8.4 "Quick commands"): add, rename, reorder and delete,
/// saved together as the repo's whole list. A quick command is plain text that only fills the
/// `!` box: running one still shows the exact command and asks for the confirmation.
struct QuickCommandsSheet: View {
    let repo: String
    let limits: QuickCommandLimits

    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(\.dismiss) private var dismiss
    @State private var items: [QuickCommand]
    @State private var saving = false
    @State private var problem: String?

    init(repo: String, commands: [QuickCommand], limits: QuickCommandLimits) {
        self.repo = repo
        self.limits = limits
        _items = State(initialValue: commands)
    }

    private var canSave: Bool { !saving && items.allSatisfy { $0.isValid(limits: limits) } }

    var body: some View {
        #if os(iOS)
            NavigationStack {
                content
                    .navigationTitle(SessionsRemoteCopy.string("sessions.remote.shell.quick.title \(repo)"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(CommonCopy.cancel) { dismiss() }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            EditButton()
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            saveButton
                        }
                    }
            }
        #else
            VStack(spacing: 0) {
                Text(SessionsRemoteCopy.string("sessions.remote.shell.quick.title \(repo)"))
                    .font(.hub.cardTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .top], Spacing.l)
                    .accessibilityAddTraits(.isHeader)
                content
                Divider()
                HStack(spacing: Spacing.m) {
                    Spacer()
                    Button(CommonCopy.cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    saveButton
                }
                .padding(Spacing.l)
            }
            .frame(minWidth: 460, idealWidth: 540, minHeight: 360, idealHeight: 480)
        #endif
    }

    private var saveButton: some View {
        Button(CommonCopy.save, action: save)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canSave && !saving)
            .showsProgress(saving, expecting: .quick)
            .accessibilityIdentifier("QuickCommandsSave")
    }

    private var content: some View {
        List {
            Section {
                if items.isEmpty {
                    Text(SessionsRemoteCopy.string("sessions.remote.shell.quick.sheet.empty"))
                        .font(.hub.body)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                ForEach($items) { $item in
                    QuickCommandRow(
                        item: $item, limits: limits,
                        canMoveUp: items.first?.id != item.id, canMoveDown: items.last?.id != item.id,
                        move: { move(item.id, by: $0) }, delete: { remove(item.id) })
                }
                .onMove { items.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { items.remove(atOffsets: $0) }
                Button(action: add) {
                    Label(SessionsRemoteCopy.string("sessions.remote.shell.quick.add"), systemImage: "plus.circle")
                }
                .disabled(items.count >= limits.perRepo || saving)
                .accessibilityIdentifier("QuickCommandsAdd")
            } header: {
                Text(SessionsRemoteCopy.string("sessions.remote.shell.quick.count \(items.count) \(limits.perRepo)"))
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(SessionsRemoteCopy.string("sessions.remote.shell.quick.limits \(limits.perRepo) \(limits.label) \(limits.command)"))
                    Text(SessionsRemoteCopy.string("sessions.remote.shell.quick.footer"))
                    if let problem {
                        Text(problem)
                            .foregroundStyle(Color.hub.statusAttentionText)
                            .accessibilityIdentifier("QuickCommandsProblem")
                    }
                }
                .font(.hub.footnote)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func add() {
        items.append(QuickCommand(command: ""))
    }

    private func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }

    private func move(_ id: String, by offset: Int) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard items.indices.contains(target) else { return }
        items.swapAt(index, target)
    }

    /// The whole list replaces the repo's; an empty one forgets the repo.
    private func save() {
        guard canSave else { return }
        let payload = items.map {
            QuickCommand(serverID: $0.serverID, label: $0.trimmedLabel, command: $0.command.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            do throws(APIError) {
                try await remote.saveQuickCommands(repo: repo, payload)
                dismiss()
            } catch {
                guard error != .cancelled else { return }
                problem = SessionsRemoteCopy.message(for: error)
            }
        }
    }
}

/// One command: its optional name, its text in a monospaced field, what is wrong with it, and
/// the actions that move or delete it (a menu, so VoiceOver and keyboards need no drag).
private struct QuickCommandRow: View {
    @Binding var item: QuickCommand
    let limits: QuickCommandLimits
    let canMoveUp: Bool
    let canMoveDown: Bool
    let move: (Int) -> Void
    let delete: () -> Void

    private var label: Binding<String> {
        Binding(get: { item.label ?? "" }, set: { item.label = $0 })
    }

    private var problem: String? {
        if item.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return SessionsRemoteCopy.string("sessions.remote.shell.quick.blank")
        }
        if item.command.count > limits.command {
            return SessionsRemoteCopy.string("sessions.remote.shell.too_long \(limits.command)")
        }
        if (item.trimmedLabel?.count ?? 0) > limits.label {
            return SessionsRemoteCopy.string("sessions.remote.shell.quick.name_too_long \(limits.label)")
        }
        return nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                TextField(SessionsRemoteCopy.string("sessions.remote.shell.quick.name"), text: label)
                    .font(.hub.body)
                    .textFieldStyle(.roundedBorder)
                TextField(SessionsRemoteCopy.string("sessions.remote.shell.quick.command"), text: $item.command, axis: .vertical)
                    .font(.hub.ref(.body))
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.asciiCapable)
                    #endif
                if let problem {
                    Text(problem)
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.statusAttentionText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Menu {
                Button { move(-1) } label: {
                    Label(SessionsRemoteCopy.string("sessions.remote.shell.quick.up"), systemImage: "arrow.up")
                }
                .disabled(!canMoveUp)
                Button { move(1) } label: {
                    Label(SessionsRemoteCopy.string("sessions.remote.shell.quick.down"), systemImage: "arrow.down")
                }
                .disabled(!canMoveDown)
                Button(role: .destructive, action: delete) {
                    Label(CommonCopy.delete, systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                    .contentShape(.rect)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel(SessionsRemoteCopy.string("sessions.remote.shell.quick.actions"))
        }
    }
}

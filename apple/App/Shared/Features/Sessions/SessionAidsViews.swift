import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of the message box's menus (`SessionAids.xcstrings`): `@` files, `/` and `$` commands
/// and skills, and the saved prompts (hub-api.md §8.26).
enum SessionAidsCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "SessionAids", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String {
        string(String.LocalizationValue(key))
    }

    /// Why the files menu has nothing to show, by the code the hub gave.
    static func filesNotice(_ error: APIError) -> String {
        switch error.code {
        case "files_off": string("menu.files.off")
        case "runner_offline", "runner_timeout": string("menu.files.offline")
        case "runner_too_old": string("menu.files.too_old")
        default: string("menu.files.failed")
        }
    }

    static func commandsNotice(_ error: APIError) -> String {
        switch error.code {
        case "runner_offline", "runner_timeout": string("menu.commands.offline")
        case "runner_too_old", "agent_unsupported": string("menu.commands.too_old")
        case "not_allowed", "no_folder": string("menu.commands.not_allowed")
        default: string("menu.commands.failed")
        }
    }

    static func scope(_ scope: SlashScope) -> String? {
        scope == .unknown ? nil : named("menu.scope.\(scope.rawValue)")
    }

    /// A built-in command has no description from the hub: the app words it.
    static func description(of item: SlashItem) -> String? {
        if let text = item.description { return text }
        guard item.scope == .builtin else { return nil }
        let known: Set<String> = ["compact", "init", "review", "security-review"]
        return known.contains(item.name) ? named("menu.builtin.\(item.name)") : nil
    }

    /// What a refused save means, in plain words.
    static func message(for error: APIError) -> String {
        switch error.code {
        case "secret": string("saved.error.secret")
        case "too_many": string("saved.error.too_many")
        case "invalid": string("saved.error.invalid")
        default: SessionsRemoteCopy.message(for: error)
        }
    }
}

/// One line of an open menu: what is written, where it comes from, and its description as plain text.
struct ComposerSuggestion: Identifiable, Hashable {
    let id: String
    let primary: String
    let secondary: String?
    let tag: String?
}

/// The list under `@` or `/` above the message box: rows to tap, the one the keys are on marked, and
/// a line that says why there is nothing to list. A description is someone else's text: shown as it
/// is, on one line, never as markup and never sent by itself.
struct ComposerSuggestionsView: View {
    let title: String
    let rows: [ComposerSuggestion]
    let active: Int
    let notice: String?
    let pick: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !rows.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                rowView(row, index: index)
                            }
                        }
                    }
                    .onChange(of: active) { _, index in
                        if rows.indices.contains(index) { proxy.scrollTo(rows[index].id) }
                    }
                }
                .frame(maxHeight: 224)
            }
            if let notice {
                Text(notice)
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Spacing.s)
                    .accessibilityIdentifier("SessionMenuNotice")
            }
        }
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("SessionMenu")
    }

    private func rowView(_ row: ComposerSuggestion, index: Int) -> some View {
        let spoken: String = [row.primary, row.tag].compactMap { $0 }.joined(separator: ", ")
        let highlight: Color = index == active ? Color.hub.tint.opacity(0.14) : Color.clear
        let traits: AccessibilityTraits = index == active ? .isSelected : []
        return Button {
            pick(index)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(verbatim: row.primary)
                        .font(.hub.ref(.body).monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let tag = row.tag {
                        Text(verbatim: tag)
                            .font(.hub.ref(.caption))
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                }
                if let secondary = row.secondary {
                    Text(verbatim: secondary)
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: HubSize.touchTarget, alignment: .leading)
            .padding(.horizontal, Spacing.s)
            .background(highlight)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .id(row.id)
        .accessibilityLabel(Text(verbatim: spoken))
        .accessibilityValue(Text(verbatim: row.secondary ?? ""))
        .accessibilityHint(SessionAidsCopy.string("menu.hint"))
        .accessibilityAddTraits(traits)
        .accessibilityIdentifier("SessionMenuRow")
    }
}

/// The prompts saved for this session's repository and for all, beside the history: a tap writes one
/// into the box, never sends it.
struct SavedPromptsMenu: View {
    let repo: String?
    let draft: String
    let insert: (String) -> Void

    @Environment(SessionAidsStore.self) private var aids
    @State private var editing: SavedPromptsEdit?

    private struct SavedPromptsEdit: Identifiable {
        let id = UUID()
        let seed: String?
    }

    var body: some View {
        let lists = ComposerMenus.prompts(in: aids.saved, repo: repo)
        Menu {
            if lists.repo.isEmpty, lists.all.isEmpty {
                Text(SessionAidsCopy.string("saved.empty"))
            }
            if let repo, !lists.repo.isEmpty {
                Section(SessionAidsCopy.string("saved.for_repo \(repo)")) {
                    ForEach(lists.repo) { prompt in
                        Button(Self.preview(prompt.title)) { insert(prompt.text) }
                    }
                }
            }
            if !lists.all.isEmpty {
                Section(SessionAidsCopy.string("saved.for_all")) {
                    ForEach(lists.all) { prompt in
                        Button(Self.preview(prompt.title)) { insert(prompt.text) }
                    }
                }
            }
            Divider()
            Button(SessionAidsCopy.string("saved.edit"), systemImage: "pencil") { editing = SavedPromptsEdit(seed: nil) }
            if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(SessionAidsCopy.string("saved.save_current"), systemImage: "plus.circle") {
                    editing = SavedPromptsEdit(seed: draft.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        } label: {
            Label(SessionAidsCopy.string("saved.button"), systemImage: "text.badge.star")
                .labelStyle(.iconOnly)
                .foregroundStyle(Color.hub.rowSecondary)
                .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
        }
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .fixedSize()
        .help(SessionAidsCopy.string("saved.help"))
        .accessibilityIdentifier("SessionSavedPrompts")
        .task { await aids.loadSaved() }
        .sheet(item: $editing) { edit in
            if let page = aids.saved {
                SavedPromptsSheet(repo: repo, page: page, seed: edit.seed)
            }
        }
    }

    /// The first line of a prompt, short enough for a menu.
    static func preview(_ text: String) -> String {
        text.count > 80 ? String(text.prefix(80)) + "…" : text
    }
}

/// The saved prompts: add, rename, edit, reorder and delete, one list at a time (this session's
/// repository, or all), saved together. A saved prompt is plain text that only fills the box.
struct SavedPromptsSheet: View {
    let repo: String?
    let page: SavedPromptsPage

    @Environment(SessionAidsStore.self) private var aids
    @Environment(\.dismiss) private var dismiss

    private enum Where: Hashable { case repo, all }

    @State private var place: Where
    @State private var repoItems: [SavedPrompt]
    @State private var allItems: [SavedPrompt]
    @State private var saving = false
    @State private var problem: String?
    private let started: (repo: [SavedPrompt], all: [SavedPrompt])

    init(repo: String?, page: SavedPromptsPage, seed: String?) {
        self.repo = repo
        self.page = page
        let own = repo.map { page.prompts(for: $0) } ?? []
        var repoItems = own
        var allItems = page.all
        if let seed {
            if repo != nil { repoItems.append(SavedPrompt(text: seed)) } else { allItems.append(SavedPrompt(text: seed)) }
        }
        started = (own, page.all)
        _place = State(initialValue: repo == nil ? .all : .repo)
        _repoItems = State(initialValue: repoItems)
        _allItems = State(initialValue: allItems)
    }

    private var limits: SavedPromptLimits { page.limits }

    private var items: Binding<[SavedPrompt]> {
        place == .repo ? $repoItems : $allItems
    }

    private var canSave: Bool {
        !saving && (repoItems + allItems).allSatisfy { $0.isValid(limits: limits) }
    }

    var body: some View {
        #if os(iOS)
            NavigationStack {
                content
                    .navigationTitle(SessionAidsCopy.string("saved.title"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button(CommonCopy.cancel) { dismiss() } }
                        ToolbarItem(placement: .primaryAction) { EditButton() }
                        ToolbarItem(placement: .confirmationAction) { saveButton }
                    }
            }
        #else
            VStack(spacing: 0) {
                Text(SessionAidsCopy.string("saved.title"))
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
            .frame(minWidth: 480, idealWidth: 560, minHeight: 420, idealHeight: 520)
        #endif
    }

    private var saveButton: some View {
        Button(CommonCopy.save, action: save)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canSave && !saving)
            .showsProgress(saving, expecting: .quick)
            .accessibilityIdentifier("SavedPromptsSave")
    }

    private var content: some View {
        List {
            Section {
                if let repo {
                    Picker(SessionAidsCopy.string("saved.scope"), selection: $place) {
                        Text(SessionAidsCopy.string("saved.scope.repo \(repo)")).tag(Where.repo)
                        Text(SessionAidsCopy.string("saved.scope.all")).tag(Where.all)
                    }
                    .pickerStyle(.segmented)
                } else {
                    Text(SessionAidsCopy.string("saved.no_repo"))
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            }
            Section {
                if items.wrappedValue.isEmpty {
                    Text(SessionAidsCopy.string("saved.sheet.empty"))
                        .font(.hub.body)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                ForEach(items) { $item in
                    SavedPromptRow(
                        item: $item, limits: limits,
                        canMoveUp: items.wrappedValue.first?.id != item.id, canMoveDown: items.wrappedValue.last?.id != item.id,
                        move: { move(item.id, by: $0) }, delete: { remove(item.id) })
                }
                .onMove { items.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { items.wrappedValue.remove(atOffsets: $0) }
                Button {
                    items.wrappedValue.append(SavedPrompt(text: ""))
                } label: {
                    Label(SessionAidsCopy.string("saved.add"), systemImage: "plus.circle")
                }
                .disabled(items.wrappedValue.count >= limits.perScope || saving)
                .accessibilityIdentifier("SavedPromptsAdd")
            } header: {
                Text(SessionAidsCopy.string("saved.count \(items.wrappedValue.count) \(limits.perScope)"))
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(SessionAidsCopy.string("saved.footer"))
                    if let problem {
                        Text(problem)
                            .foregroundStyle(Color.hub.statusAttentionText)
                            .accessibilityIdentifier("SavedPromptsProblem")
                    }
                }
                .font(.hub.footnote)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func remove(_ id: String) {
        items.wrappedValue.removeAll { $0.id == id }
    }

    private func move(_ id: String, by offset: Int) {
        guard let index = items.wrappedValue.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard items.wrappedValue.indices.contains(target) else { return }
        items.wrappedValue.swapAt(index, target)
    }

    /// Each list that changed replaces the hub's; one that did not is not sent.
    private func save() {
        guard canSave else { return }
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            do throws(APIError) {
                if let repo, repoItems != started.repo { try await aids.save(repo: repo, repoItems) }
                if allItems != started.all { try await aids.save(repo: nil, allItems) }
                dismiss()
            } catch {
                guard error != .cancelled else { return }
                problem = SessionAidsCopy.message(for: error)
                await aids.loadSaved()
            }
        }
    }
}

private struct SavedPromptRow: View {
    @Binding var item: SavedPrompt
    let limits: SavedPromptLimits
    let canMoveUp: Bool
    let canMoveDown: Bool
    let move: (Int) -> Void
    let delete: () -> Void

    private var problem: String? {
        let body = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty { return SessionAidsCopy.string("saved.blank") }
        if body.count > limits.text { return SessionAidsCopy.string("saved.too_long \(limits.text)") }
        if (item.trimmedLabel?.count ?? 0) > limits.label { return SessionAidsCopy.string("saved.name_too_long \(limits.label)") }
        return nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                TextField(SessionAidsCopy.string("saved.name"), text: $item.label)
                    .font(.hub.body)
                    .textFieldStyle(.roundedBorder)
                TextField(SessionAidsCopy.string("saved.text"), text: $item.text, axis: .vertical)
                    .font(.hub.body)
                    .lineLimit(2...8)
                    .textFieldStyle(.roundedBorder)
                if let problem {
                    Text(problem)
                        .font(.hub.footnote)
                        .foregroundStyle(Color.hub.statusAttentionText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Menu {
                Button { move(-1) } label: { Label(SessionAidsCopy.string("saved.up"), systemImage: "arrow.up") }
                    .disabled(!canMoveUp)
                Button { move(1) } label: { Label(SessionAidsCopy.string("saved.down"), systemImage: "arrow.down") }
                    .disabled(!canMoveDown)
                Button(role: .destructive, action: delete) { Label(CommonCopy.delete, systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                    .contentShape(.rect)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel(SessionAidsCopy.string("saved.actions"))
        }
    }
}

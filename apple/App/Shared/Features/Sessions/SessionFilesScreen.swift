import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// "Fichiers" (DESIGN §6.7): a session's folder on its computer as a tree, with a search by name
/// (hub-api.md §8.21, `sessions_files`). A file opens read-only in a sheet; "Ajouter un fichier…"
/// adds one to the worktree, from a trusted device, after a confirmation naming the path. Read
/// live by the computer's runner: nothing is kept on this device once the screen is closed.
struct SessionFilesScreen: View {
    let sessionID: String

    @Environment(SessionFilesStore.self) private var store
    @Environment(SessionsStore.self) private var sessions
    @Environment(SessionMentionsStore.self) private var mentions
    @Environment(ToastCenter.self) private var toasts
    @State private var search = ""
    @State private var expanded: Set<String> = []
    @State private var viewing: OpenedFile?
    @State private var adding = false

    struct OpenedFile: Identifiable, Hashable {
        let path: String
        var id: String { path }
    }

    private var loaded: Loadable<SessionFileTree> { store.tree(sessionID) }
    private var session: SessionSummary? { sessions.summary(sessionID) }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DetailColumn {
            DetailHeader(
                title: SessionsCopy.string("sessions.files.title"), titleLanguage: nil,
                subtitle: session.map(SessionsCopy.title(of:)), subtitleMonospaced: false
            ) {
                if let tree = loaded.value {
                    if let branch = tree.branch ?? session?.branch {
                        Chip(branch, symbol: "arrow.triangle.branch", tone: .neutral, size: .small, monospaced: true)
                    }
                    Chip(DevCopy.string("dev.files.count \(tree.files.count)"), symbol: "doc.on.doc", tone: .neutral, size: .small)
                }
            }
            searchField
            content
        }
        .navigationTitle(SessionsCopy.string("sessions.files.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(SessionsCopy.string("sessions.files.add"), systemImage: "plus") { adding = true }
                    .disabled(loaded.value == nil)
            }
            ToolbarItem(placement: .secondaryAction) {
                Button(SessionsCopy.string("sessions.files.refresh"), systemImage: "arrow.clockwise") {
                    Task { await store.load(session: sessionID) }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
        .refreshable { await store.load(session: sessionID) }
        .task(id: sessionID) { await store.load(session: sessionID) }
        .task(id: query) {
            // A folder listed in part is searched on the hub, once typing paused.
            guard loaded.value?.truncated == true, !query.isEmpty else {
                store.clearSearch(session: sessionID)
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await store.search(session: sessionID, text: query)
        }
        .onDisappear { store.forget(session: sessionID) }
        .sheet(item: $viewing) { file in
            NavigationStack { SessionFileViewer(sessionID: sessionID, path: file.path) }
        }
        .sheet(isPresented: $adding) {
            NavigationStack { SessionFileAddSheet(sessionID: sessionID, files: loaded.value?.files ?? []) }
        }
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.hub.rowSecondary).accessibilityHidden(true)
            TextField(SessionsCopy.string("sessions.files.search.placeholder"), text: $search)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .accessibilityLabel(SessionsCopy.string("sessions.files.search.label"))
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.hub.rowSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(SessionsCopy.string("sessions.files.search.clear"))
            }
        }
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
        .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }

    // MARK: States

    @ViewBuilder
    private var content: some View {
        switch loaded {
        case .empty:
            loading
        case .failed(let error, nil):
            failure(error)
        case .cached(let tree, _), .fresh(let tree, _), .failed(_, let tree?):
            if loaded.error?.isConnectivity == true {
                Label(DevCopy.string("dev.files.offline_cached"), systemImage: "wifi.slash")
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            if tree.isEmpty {
                EmptyState(SessionsCopy.string("sessions.files.empty"), symbol: "folder")
            } else if query.isEmpty {
                treeCard(tree)
            } else {
                matches(in: tree)
            }
            if tree.truncated {
                Label(SessionsCopy.string("sessions.files.truncated"), systemImage: "ellipsis.circle")
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.xs)
            }
        }
    }

    private var loading: some View {
        DetailSection(SessionsCopy.string("sessions.files.title")) {
            VStack(spacing: 0) {
                ForEach(0..<6, id: \.self) { SkeletonRow(seed: $0, density: .compact) }
            }
            .padding(.horizontal, Spacing.cardPadding)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SessionsCopy.string("sessions.files.loading"))
        }
    }

    @ViewBuilder
    private func failure(_ error: APIError) -> some View {
        if error == .notFound {
            EmptyState(SessionsCopy.string("sessions.files.unavailable"), symbol: "info.circle")
        } else {
            EmptyState(
                SessionFilesCopy.message(error), symbol: "exclamationmark.triangle",
                actionTitle: CommonCopy.retry, actionSymbol: "arrow.clockwise"
            ) { Task { await store.load(session: sessionID) } }
        }
    }

    // MARK: The tree

    private func treeCard(_ tree: SessionFileTree) -> some View {
        let rows = SessionFileNode.rows(SessionFileNode.tree(tree.files), expanded: expanded)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                treeRow(row)
                if row.id != rows.last?.id { Divider().padding(.leading, Spacing.cardPadding) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
        .accessibilityLabel(SessionsCopy.string("sessions.files.tree.label"))
    }

    private func treeRow(_ row: SessionFileNode.Row) -> some View {
        let node = row.node
        return Button {
            if node.isFolder {
                withAnimation(HubMotion.spring) {
                    if expanded.contains(node.path) { expanded.remove(node.path) } else { expanded.insert(node.path) }
                }
            } else {
                viewing = OpenedFile(path: node.path)
            }
        } label: {
            HStack(spacing: Spacing.s) {
                if node.isFolder {
                    Image(systemName: expanded.contains(node.path) ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.hub.rowSecondary)
                        .frame(width: 14)
                    Image(systemName: "folder").foregroundStyle(Color.hub.tint)
                } else {
                    Color.clear.frame(width: 14, height: 1)
                    Image(systemName: Self.symbol(for: node.path)).foregroundStyle(Color.hub.rowSecondary)
                }
                Text(verbatim: node.name)
                    .font(.hub.ref(.subheadline))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: Spacing.s)
                if !node.isFolder {
                    Text(Self.size(node.size)).font(.hub.meta).foregroundStyle(Color.hub.rowSecondary)
                }
            }
            .padding(.leading, Spacing.cardPadding + CGFloat(row.depth) * Spacing.l)
            .padding(.trailing, Spacing.cardPadding)
            .padding(.vertical, Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !node.isFolder { fileMenu(node.path) }
        }
        .accessibilityLabel(accessibilityName(node))
        .accessibilityAddTraits(.isButton)
    }

    private func accessibilityName(_ node: SessionFileNode) -> String {
        guard node.isFolder else { return node.path }
        if expanded.contains(node.path) { return SessionsCopy.string("sessions.files.collapse \(node.name)") }
        return SessionsCopy.string("sessions.files.expand \(node.name)")
    }

    // MARK: Search results

    /// The paths that hold the search, whatever the case: those of the list, or, for a folder
    /// listed in part, what the hub's own search found.
    private func results(in tree: SessionFileTree) -> [SessionFileEntry] {
        if tree.truncated, let remote = store.searchResult(sessionID).value { return remote.files }
        let needle = query.lowercased()
        return tree.files.filter { $0.path.lowercased().contains(needle) }
    }

    @ViewBuilder
    private func matches(in tree: SessionFileTree) -> some View {
        let found = results(in: tree)
        if found.isEmpty {
            if tree.truncated, store.searchResult(sessionID).value == nil, store.searchResult(sessionID).error == nil {
                HStack(spacing: Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text(SessionsCopy.string("sessions.files.searching")).font(.footnote).foregroundStyle(Color.hub.rowSecondary)
                }
            } else {
                EmptyState(SessionsCopy.string("sessions.files.no_match \(query)"), symbol: "magnifyingglass")
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(found.prefix(300)) { file in
                    Button {
                        viewing = OpenedFile(path: file.path)
                    } label: {
                        HStack(spacing: Spacing.s) {
                            Image(systemName: Self.symbol(for: file.path)).foregroundStyle(Color.hub.rowSecondary)
                            Text(verbatim: file.path)
                                .font(.hub.ref(.subheadline))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: Spacing.s)
                            Text(Self.size(file.size)).font(.hub.meta).foregroundStyle(Color.hub.rowSecondary)
                        }
                        .padding(.horizontal, Spacing.cardPadding)
                        .padding(.vertical, Spacing.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { fileMenu(file.path) }
                    if file.id != found.prefix(300).last?.id { Divider().padding(.leading, Spacing.cardPadding) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
            if found.count > 300 {
                Text(SessionsCopy.string("sessions.files.more_matches"))
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .padding(.horizontal, Spacing.xs)
            }
        }
    }

    @ViewBuilder
    private func fileMenu(_ path: String) -> some View {
        Button(SessionsCopy.string("sessions.files.mention"), systemImage: "at") {
            mentions.mention(path, in: sessionID)
            toasts.show(ToastItem(SessionsCopy.string("sessions.files.mentioned \(path)"), symbol: "at", duration: 3))
        }
        Button(SessionsCopy.string("sessions.files.copy_path"), systemImage: "doc.on.doc") {
            SessionsClipboard.copy(path)
            toasts.show(ToastItem(SessionsCopy.string("sessions.files.path_copied"), symbol: "doc.on.doc", duration: 2))
        }
    }

    // MARK: Shared

    static func size(_ bytes: Int) -> String {
        bytes.formatted(.byteCount(style: .file).locale(.hub))
    }

    static func symbol(for path: String) -> String {
        switch SessionFileKind.fileExtension(of: path) {
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "svg": "photo"
        case "pdf": "doc.richtext"
        case "md", "markdown", "mdx", "txt": "doc.text"
        default: "doc"
        }
    }
}

/// The words of a refusal of the files or the git routes, by the code the hub (or the runner)
/// gave: what to do on the computer, never the hub's own words.
enum SessionFilesCopy {
    static func message(_ error: APIError) -> String {
        switch error.code {
        case "files_off", "runner_offline", "runner_too_old", "runner_timeout", "not_allowed", "not_git", "secret_file", "exists",
            "upload_off":
            return SessionsCopy.named("sessions.files.error.\(error.code)")
        case "no_passkey", "passkey_required":
            return DevCopy.string("dev.session.refusal.passkey")
        case "untrusted_pairing", "forbidden":
            return DevCopy.string("dev.session.refusal.untrusted")
        case "not_found":
            return SessionsCopy.named("sessions.files.error.not_found")
        case "too_large":
            return SessionsCopy.named("sessions.files.error.too_large")
        default:
            return ErrorCopy.message(for: SessionsCopy.errorCase(error))
        }
    }
}

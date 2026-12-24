import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of GitHub Projects (`GithubProjects.xcstrings`). What GitHub holds (a title, a name) is
/// shown as it comes, never as a localized key.
enum GithubProjectsCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "GithubProjects", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String { string(String.LocalizationValue(key)) }

    /// What a failure says: the missing scope in words, the other refusals in their own sentence.
    static func message(for error: APIError) -> String {
        switch error {
        case .server(_, "scope_missing"?, _): return string("githubProjects.error.scope")
        case .server(_, "token_refused"?, _): return string("githubProjects.error.token")
        case .upstream, .hostRefused: return string("githubProjects.error.upstream")
        case .notFound: return string("githubProjects.error.not_found")
        case .disabled: return string("githubProjects.actions_off")
        default: return ErrorCopy.message(for: error.settingsErrorCase())
        }
    }

    /// `acme/api#7`, or the kind of a card with no repository (a draft).
    static func reference(_ card: ProjectCard) -> String {
        card.reference ?? named("githubProjects.kind.\(card.kind)")
    }

    /// A column's name: its option's, or "Sans statut" for the cards with none.
    static func columnName(_ column: ProjectColumn) -> String {
        column.option == nil ? string("githubProjects.no_status") : column.name
    }
}

/// Réglages › Fonctionnalités › Projets GitHub (hub-api.md §38): the projects the hub's GitHub token
/// reaches, each opening as a board by its Status field or as a table. A token without the `project`
/// scope is told in words, not as a failure.
struct GithubProjectsScreen: View {
    @Environment(GithubProjectsStore.self) private var store

    var body: some View {
        Form {
            if store.isAbsent {
                Section {
                    SettingsNotice(symbol: "info.circle", tone: .secondary, text: GithubProjectsCopy.string("githubProjects.off"))
                }
            } else if let error = store.listError, !store.isLoaded {
                Section {
                    if GithubProjectsStore.isScopeMissing(error) {
                        SettingsNotice(
                            symbol: "exclamationmark.triangle.fill", tone: Color.hub.statusAttention,
                            text: GithubProjectsCopy.message(for: error))
                    } else {
                        SettingsErrorRow(error: error) { Task { await store.refresh() } }
                    }
                }
            } else if !store.isLoaded {
                Section { ProgressView().frame(maxWidth: .infinity) }
            } else {
                Section {
                    Text(GithubProjectsCopy.string("githubProjects.subtitle")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                }
                Section {
                    if store.projects.isEmpty {
                        Text(GithubProjectsCopy.string("githubProjects.empty")).foregroundStyle(Color.hub.rowSecondary)
                    }
                    ForEach(store.projects) { project in
                        NavigationLink {
                            GithubProjectScreen(project: project)
                        } label: {
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(project.title).font(.hub.rowTitle)
                                Text(detail(project)).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                            }
                        }
                        .accessibilityIdentifier("GithubProject.\(project.id)")
                    }
                } footer: {
                    if store.more { SettingsFooter(GithubProjectsCopy.string("githubProjects.more")) }
                }
            }
        }
        .settingsForm()
        .navigationTitle(GithubProjectsCopy.string("githubProjects.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await store.refresh() }
        .refreshable { await store.refresh() }
    }

    private func detail(_ project: GithubProject) -> String {
        var parts = [project.owner, "#\(project.number)"]
        if project.closed { parts.append(GithubProjectsCopy.string("githubProjects.closed")) }
        if let summary = project.summary, !summary.isEmpty { parts.append(summary) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// One project: a board of columns by its Status field with a "Déplacer vers…" menu on each card,
/// or a table of every field. A long column shows 50 cards and the rest on request; a card that
/// changed on GitHub since it was shown is refreshed and not moved.
struct GithubProjectScreen: View {
    private enum Mode: Hashable { case board, table }
    private static let columnShown = 50
    private static let rowsShown = 200

    let project: GithubProject
    @Environment(GithubProjectsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @State private var mode: Mode = .board
    @State private var shown: [String: Int] = [:]
    @State private var rows = GithubProjectScreen.rowsShown
    @State private var moving: String?

    private var view: GithubProjectView? { store.view?.project.id == project.id ? store.view : nil }

    var body: some View {
        Group {
            if let view {
                content(view)
            } else if let error = store.viewError {
                Form {
                    Section {
                        if GithubProjectsStore.isScopeMissing(error) {
                            SettingsNotice(
                                symbol: "exclamationmark.triangle.fill", tone: Color.hub.statusAttention,
                                text: GithubProjectsCopy.message(for: error))
                        } else {
                            SettingsErrorRow(error: error) { Task { await store.open(project.id) } }
                        }
                    }
                }
                .settingsForm()
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(project.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: project.id) { await store.open(project.id) }
        .onDisappear { store.close() }
    }

    @ViewBuilder
    private func content(_ view: GithubProjectView) -> some View {
        let showing: Mode = view.board == nil ? .table : mode
        VStack(alignment: .leading, spacing: Spacing.s) {
            header(view, showing: showing)
            if view.board == nil {
                note(GithubProjectsCopy.string("githubProjects.no_board"))
            } else if !view.write {
                note(GithubProjectsCopy.string("githubProjects.actions_off"))
            }
            if view.truncated { note(GithubProjectsCopy.string("githubProjects.truncated \(view.items.count)")) }
            if showing == .board { board(view) } else { table(view) }
        }
        .refreshable { await store.open(project.id) }
    }

    private func header(_ view: GithubProjectView, showing: Mode) -> some View {
        HStack(spacing: Spacing.m) {
            if view.board != nil {
                Picker(GithubProjectsCopy.string("githubProjects.view"), selection: $mode) {
                    Text(GithubProjectsCopy.string("githubProjects.board")).tag(Mode.board)
                    Text(GithubProjectsCopy.string("githubProjects.table")).tag(Mode.table)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)
                .accessibilityIdentifier("GithubProject.mode")
            }
            if view.groupings.count > 1 {
                Menu(GithubProjectsCopy.string("githubProjects.group_by")) {
                    ForEach(view.groupings) { field in
                        Button(field.name) { Task { await store.group(by: field.id) } }
                    }
                }
            }
            Spacer()
            Text(GithubProjectsCopy.string("githubProjects.cards \(view.items.count)")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
        }
        .padding(.horizontal)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary).padding(.horizontal)
    }

    // MARK: Board

    private func board(_ view: GithubProjectView) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Spacing.m) {
                ForEach(view.columns) { column in
                    columnView(column, view: view)
                }
            }
            .padding(.horizontal)
        }
        .accessibilityIdentifier("GithubProject.board")
    }

    private func columnView(_ column: ProjectColumn, view: GithubProjectView) -> some View {
        let limit = shown[column.id] ?? Self.columnShown
        return VStack(alignment: .leading, spacing: Spacing.s) {
            Text("\(GithubProjectsCopy.columnName(column)) · \(column.cards.count)").font(.hub.rowTitle)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.s) {
                    ForEach(column.cards.prefix(limit)) { card in
                        cardView(card, view: view)
                    }
                    if column.cards.count > limit {
                        Button(GithubProjectsCopy.string("githubProjects.show_more \(column.cards.count - limit)")) {
                            shown[column.id] = limit + Self.columnShown
                        }
                    }
                }
            }
        }
        .frame(width: 280)
        .padding(Spacing.s)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(GithubProjectsCopy.columnName(column))
    }

    private func cardView(_ card: ProjectCard, view: GithubProjectView) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            if let page = card.page {
                Link(destination: page) { Text(card.title).font(.hub.rowTitle).multilineTextAlignment(.leading) }
                    .accessibilityLabel(GithubProjectsCopy.string("githubProjects.open \(card.title)"))
            } else {
                Text(card.title).font(.hub.rowTitle)
            }
            Text(GithubProjectsCopy.reference(card)).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            if view.write, let board = view.board {
                Menu(GithubProjectsCopy.string("githubProjects.move.hint")) {
                    ForEach(board.options.filter { $0.id != card.status }) { option in
                        Button(option.name) { move(card, to: option) }
                    }
                    if card.status != nil {
                        Button(GithubProjectsCopy.string("githubProjects.no_status")) { move(card, to: nil) }
                    }
                }
                .disabled(moving == card.id)
                .accessibilityLabel(GithubProjectsCopy.string("githubProjects.move \(card.title)"))
                .accessibilityIdentifier("GithubCard.move.\(card.id)")
                .frame(minHeight: 44, alignment: .leading)
            }
        }
        .padding(Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }

    private func move(_ card: ProjectCard, to option: ProjectOption?) {
        moving = card.id
        Task {
            defer { moving = nil }
            do throws(APIError) {
                switch try await store.move(card, to: option?.id) {
                case .moved:
                    toasts.show(
                        ToastItem(
                            GithubProjectsCopy.string("githubProjects.moved \(option?.name ?? GithubProjectsCopy.string("githubProjects.no_status"))"),
                            symbol: "checkmark.circle"))
                case .changed:
                    toasts.show(ToastItem(GithubProjectsCopy.string("githubProjects.changed"), symbol: "arrow.triangle.2.circlepath"))
                }
            } catch {
                toasts.show(ToastItem(GithubProjectsCopy.message(for: error), symbol: "exclamationmark.triangle"))
            }
        }
    }

    // MARK: Table

    private func table(_ view: GithubProjectView) -> some View {
        List {
            ForEach(view.items.prefix(rows)) { card in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    if let page = card.page {
                        Link(destination: page) { Text(card.title).font(.hub.rowTitle).multilineTextAlignment(.leading) }
                            .accessibilityLabel(GithubProjectsCopy.string("githubProjects.open \(card.title)"))
                    } else {
                        Text(card.title).font(.hub.rowTitle)
                    }
                    Text(GithubProjectsCopy.reference(card)).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                    if view.board != nil {
                        Text(view.statusName(of: card) ?? GithubProjectsCopy.string("githubProjects.no_status"))
                            .font(.hub.footnote)
                    }
                    ForEach(view.tableFields) { field in
                        if let value = card.values[field.id], !value.isEmpty {
                            Text("\(field.name) · \(value)").font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if view.items.count > rows {
                Button(GithubProjectsCopy.string("githubProjects.show_more \(view.items.count - rows)")) {
                    rows += Self.rowsShown
                }
            }
        }
        .accessibilityIdentifier("GithubProject.table")
    }
}

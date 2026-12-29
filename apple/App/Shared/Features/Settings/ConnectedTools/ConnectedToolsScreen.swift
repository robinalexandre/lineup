import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of Connected tools (`ConnectedTools.xcstrings`). A tool's name and the text it asks to
/// send are third-party words, always shown as plain text, never as Markdown or a localized key.
enum ConnectedToolsCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "ConnectedTools", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String { string(String.LocalizationValue(key)) }

    /// What a right says; one a later hub adds shows its own name.
    static func scope(_ name: String) -> String {
        switch name {
        case "agenda", "reminders", "sessions", "pull_requests", "notes_read", "sessions_send", "notes_save": named("connectedTools.scope.\(name)")
        default: name
        }
    }

    static func outcome(_ outcome: String) -> String {
        switch outcome {
        case "ok", "asked", "saved", "refused", "failed": named("connectedTools.outcome.\(outcome)")
        default: outcome
        }
    }

    static func message(for error: APIError) -> String {
        switch error.code {
        case "untrusted_pairing", "no_passkey", "passkey_required", "forbidden": string("connectedTools.error.untrusted")
        case "too_many": string("connectedTools.error.too_many")
        case "answered", "expired": string("connectedTools.error.over")
        case "canceled", "not_available": string("connectedTools.error.gone")
        case "merged": string("connectedTools.notes.merged")
        default: ErrorCopy.message(for: error.settingsErrorCase())
        }
    }

    static func destination(of request: ToolRequest) -> String {
        guard let title = request.session.title else { return string("connectedTools.request.to.unknown") }
        guard let machine = request.session.machine else { return string("connectedTools.request.to.session \(title)") }
        return string("connectedTools.request.to \(title) \(machine)")
    }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).year().locale(.hub)) }

    static func time(_ date: Date) -> String { date.formatted(.dateTime.hour().minute().locale(.hub)) }
}

/// Réglages › Fonctionnalités › Outils connectés (hub-api.md §39, `hub://tools`): what a tool asks
/// to send, opened to read its exact text before any answer; the tools connected with their rights
/// and history; and a new one. Sheets only, since the screen opens in Réglages, from Aujourd'hui and
/// from a notification alike.
struct ConnectedToolsScreen: View {
    @Environment(ConnectedToolsStore.self) private var store
    @Environment(OverviewStore.self) private var overview
    @Environment(\.scenePhase) private var scenePhase
    @State private var reading: ToolRequest?
    @State private var isAdding = false
    @State private var isSigningIn = false

    /// The requests Aujourd'hui knows of: one more or one less, and the list is read again.
    private var announced: [String] {
        overview.state.value?.attention.filter { $0.kind == .tool }.map(\.itemID) ?? []
    }

    var body: some View {
        Form {
            if store.isAbsent {
                Section {
                    SettingsNotice(symbol: "info.circle", tone: .secondary, text: ConnectedToolsCopy.string("connectedTools.off"))
                }
            } else if let page = store.page {
                Section {
                    Text(ConnectedToolsCopy.string("connectedTools.subtitle")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                }
                waiting
                tools(page)
                notes
            } else if let error = store.pageError {
                Section { SettingsErrorRow(error: error) { Task { await store.refresh() } } }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .settingsForm()
        .navigationTitle(ConnectedToolsCopy.string("connectedTools.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await store.refresh() }
        .refreshable { await store.refresh() }
        .onChange(of: announced) { Task { await store.loadRequests() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.refresh() } }
        }
        .sheet(item: $reading) { ToolRequestSheet(request: $0) }
        .sheet(isPresented: $isAdding) {
            if let page = store.page { AddConnectedToolSheet(scopes: page.scopes, days: page.days) }
        }
        .sheet(isPresented: $isSigningIn, onDismiss: { Task { await store.refresh() } }) {
            if let page = store.page { ToolSignInSheet(scopes: page.scopes, days: page.days) }
        }
    }

    @ViewBuilder private var waiting: some View {
        let requests = store.waiting(at: HubClock.now)
        if !requests.isEmpty {
            Section {
                ForEach(requests) { request in
                    Button {
                        reading = request
                    } label: {
                        Label {
                            RowText(
                                ConnectedToolsCopy.string("connectedTools.request.asks \(request.name)"),
                                detail: ConnectedToolsCopy.destination(of: request))
                        } icon: {
                            Image(systemName: "envelope.badge").foregroundStyle(Color.hub.statusAttention)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(ConnectedToolsCopy.string("connectedTools.request.read"))
                    .accessibilityIdentifier("ToolRequest.\(request.id)")
                }
            } header: {
                Text(ConnectedToolsCopy.string("connectedTools.requests.title"))
            }
        } else if let error = store.requestsError {
            Section { SettingsErrorRow(error: error) { Task { await store.loadRequests() } } }
        }
    }

    @ViewBuilder private func tools(_ page: ConnectedToolsPage) -> some View {
        Section {
            if page.tokens.isEmpty {
                Text(ConnectedToolsCopy.string("connectedTools.tools.empty")).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(page.tokens) { ConnectedToolRow(tool: $0) }
            Button(ConnectedToolsCopy.string("connectedTools.add.title"), systemImage: "plus") { isAdding = true }
                .accessibilityIdentifier("ConnectedTools.add")
            if store.takesSignIns {
                Button(ConnectedToolsCopy.string("connectedTools.signIn.open"), systemImage: "number") { isSigningIn = true }
                    .accessibilityIdentifier("ConnectedTools.signIn")
            }
        } header: {
            Text(ConnectedToolsCopy.string("connectedTools.tools.title"))
        } footer: {
            if store.takesSignIns { SettingsFooter(ConnectedToolsCopy.string("connectedTools.signIn.footer")) }
        }
    }

    @ViewBuilder private var notes: some View {
        if !store.notes.isEmpty {
            Section {
                ForEach(store.notes) { ToolNoteRow(note: $0) }
            } header: {
                Text(ConnectedToolsCopy.string("connectedTools.notes.title"))
            } footer: {
                SettingsFooter(ConnectedToolsCopy.string("connectedTools.notes.footer"))
            }
        }
    }
}

/// A tool: its rights, until when, its last use, its history on request, and Déconnecter.
private struct ConnectedToolRow: View {
    let tool: ConnectedTool
    @Environment(ConnectedToolsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @State private var isOpen = false
    @State private var calls: [ConnectedToolCall]?
    @State private var callsError: APIError?
    @State private var confirming = false
    @State private var isWorking = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(tool.name).font(.hub.rowTitle)
            Text(tool.scopes.map(ConnectedToolsCopy.scope).joined(separator: " · "))
                .font(.hub.footnote)
                .fixedSize(horizontal: false, vertical: true)
            Text(standing).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        if let problem {
            SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem)
        }
        DisclosureGroup(ConnectedToolsCopy.string("connectedTools.history"), isExpanded: $isOpen) {
            history
        }
        .task(id: isOpen) { if isOpen { await loadCalls() } }
        Button(ConnectedToolsCopy.string("connectedTools.disconnect"), role: .destructive) { confirming = true }
            .showsProgress(isWorking)
            .accessibilityIdentifier("ConnectedTool.disconnect.\(tool.id)")
            .confirmationDialog(
                ConnectedToolsCopy.string("connectedTools.disconnect.confirm \(tool.name)"), isPresented: $confirming, titleVisibility: .visible
            ) {
                Button(ConnectedToolsCopy.string("connectedTools.disconnect"), role: .destructive) { disconnect() }
                Button(CommonCopy.cancel, role: .cancel) {}
            } message: {
                Text(ConnectedToolsCopy.string("connectedTools.disconnect.message"))
            }
    }

    private var standing: String {
        let state: String? =
            switch tool.state {
            case .expired: ConnectedToolsCopy.string("connectedTools.state.expired")
            case .deviceUnpaired: ConnectedToolsCopy.string("connectedTools.state.device_unpaired")
            case .live, .unknown: tool.expiresAt.map { ConnectedToolsCopy.string("connectedTools.expires \(ConnectedToolsCopy.day($0))") }
            }
        let used =
            tool.lastUsedAt.map { ConnectedToolsCopy.string("connectedTools.used \(RelativeAge().ago($0, now: HubClock.now))") }
            ?? ConnectedToolsCopy.string("connectedTools.unused")
        return [state, used].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var history: some View {
        if let calls {
            if calls.isEmpty {
                Text(ConnectedToolsCopy.string("connectedTools.history.empty")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(Array(calls.enumerated()), id: \.offset) { _, call in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: call.tool).font(.hub.ref(.footnote))
                    Text(verbatim: detail(call)).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        } else if let callsError {
            SettingsErrorRow(error: callsError) { Task { await loadCalls() } }
        } else {
            ProgressView()
        }
    }

    private func detail(_ call: ConnectedToolCall) -> String {
        let when = call.at.map { "\(ConnectedToolsCopy.day($0)) \(ConnectedToolsCopy.time($0))" }
        return [ConnectedToolsCopy.outcome(call.outcome), when].compactMap { $0 }.joined(separator: " · ")
    }

    private func loadCalls() async {
        callsError = nil
        do throws(APIError) {
            calls = try await store.calls(of: tool)
        } catch {
            if error != .cancelled { callsError = error }
        }
    }

    private func disconnect() {
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do throws(APIError) {
                try await store.disconnect(tool)
                toasts.show(ToastItem(ConnectedToolsCopy.string("connectedTools.disconnected"), symbol: "checkmark.circle", actionTitle: nil))
            } catch {
                problem = ConnectedToolsCopy.message(for: error)
            }
        }
    }
}

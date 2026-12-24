import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Ajouter un compte: Linear (an API key) or Jira Cloud (the site, the Atlassian e-mail and an API
/// token). The token lives in its secure field until it is sent, then the field is emptied; the hub
/// checks it with the tracker first and never sends it back.
struct AddTrackerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(TrackersStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var kind = ""
    @State private var site = ""
    @State private var email = ""
    @State private var token = ""
    @State private var working = false
    @State private var problem: String?
    /// A retry of the same form passes the same key, so an account is never added twice.
    @State private var key = UUID().uuidString.lowercased()

    private var provider: TrackerProvider? { store.providers.first { $0.kind == kind } ?? store.providers.first }

    var body: some View {
        NavigationStack {
            Form {
                if store.providers.count > 1 {
                    Section {
                        Picker(TrackersCopy.string("trackers.add.provider"), selection: $kind) {
                            ForEach(store.providers) { entry in
                                Text(entry.label).tag(entry.kind)
                            }
                        }
                    }
                }
                if provider?.needsSite == true {
                    Section {
                        TextField(TrackersCopy.string("trackers.add.site"), text: $site, prompt: Text(TrackersCopy.string("trackers.add.site.placeholder")))
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            #endif
                    }
                }
                if provider?.needsEmail == true {
                    Section {
                        TextField(TrackersCopy.string("trackers.add.email"), text: $email)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.emailAddress)
                            #endif
                    }
                }
                Section {
                    SecureField(TrackersCopy.tokenTitle(provider), text: $token)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    if let page = provider?.tokenPage {
                        Button(TrackersCopy.string("trackers.add.token.create"), systemImage: "arrow.up.right.square") { openURL(page) }
                    }
                } footer: {
                    SettingsFooter(TrackersCopy.string("trackers.add.token.note"))
                }
                if let problem {
                    Section {
                        SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(TrackersCopy.string("trackers.add.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working {
                        ProgressView()
                    } else {
                        Button(TrackersCopy.string("trackers.add.submit")) { Task { await add() } }
                    }
                }
            }
            .onChange(of: token) { key = UUID().uuidString.lowercased() }
            .task { if kind.isEmpty { kind = store.providers.first?.kind ?? "" } }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 360, idealHeight: 420)
        #endif
    }

    private func add() async {
        guard let provider else { return }
        let typed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let typedSite = site.trimmingCharacters(in: .whitespacesAndNewlines)
        let typedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty || (provider.needsSite && typedSite.isEmpty) || (provider.needsEmail && typedEmail.isEmpty) {
            problem = TrackersCopy.string("trackers.add.missing")
            return
        }
        problem = nil
        working = true
        defer { working = false }
        let account = NewTrackerAccount(
            provider: provider.kind, token: typed, site: provider.needsSite ? typedSite : nil,
            email: provider.needsEmail ? typedEmail : nil)
        do throws(APIError) {
            try await store.add(account, key: key)
            // The token leaves the field the moment it was sent.
            token = ""
            dismiss()
        } catch {
            token = ""
            problem = TrackersCopy.message(for: error)
        }
    }
}

/// "Choisir les équipes" / "Choisir les projets": what the account reaches, each with a switch for
/// following it; Enregistrer replaces what is followed.
struct ScopePickerSheet: View {
    let account: TrackerAccount
    @Environment(AppModel.self) private var model
    @Environment(TrackersStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var scopes: [TrackerScope]?
    @State private var picked: Set<String> = []
    @State private var failure: APIError?
    @State private var problem: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                if let scopes {
                    if scopes.isEmpty {
                        Section { Text(TrackersCopy.string("trackers.scopes.none")).foregroundStyle(Color.hub.rowSecondary) }
                    } else {
                        Section {
                            ForEach(scopes) { scope in
                                Toggle(
                                    scope.title,
                                    isOn: Binding(
                                        get: { picked.contains(scope.id) },
                                        set: { on in
                                            if on { picked.insert(scope.id) } else { picked.remove(scope.id) }
                                        }))
                            }
                        }
                    }
                } else if let failure {
                    Section {
                        SettingsErrorRow(error: failure) { Task { await load() } }
                    }
                } else {
                    Section { ProgressView().frame(maxWidth: .infinity) }
                }
                if let problem {
                    Section {
                        SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(TrackersCopy.choose(store.provider(of: account)?.scopeWord ?? "team"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button(TrackersCopy.string("trackers.scopes.save")) { Task { await save() } }
                            .disabled(scopes == nil)
                    }
                }
            }
            .task { await load() }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 360, idealHeight: 440)
        #endif
    }

    private func load() async {
        failure = nil
        do throws(APIError) {
            let found = try await store.scopes(of: account)
            scopes = found
            picked = Set(found.filter(\.followed).map(\.id))
        } catch {
            guard error != .cancelled else { return }
            if case .server(409, _, _) = error {
                problem = TrackersCopy.message(for: error)
                scopes = []
            } else {
                failure = error
            }
        }
    }

    private func save() async {
        saving = true
        problem = nil
        defer { saving = false }
        do throws(APIError) {
            try await store.follow(account, scopes: (scopes ?? []).map(\.id).filter(picked.contains))
            model.toasts.show(ToastItem(TrackersCopy.string("trackers.scopes.saved"), symbol: "checkmark.circle.fill", actionTitle: nil))
            dismiss()
        } catch {
            problem = TrackersCopy.message(for: error)
        }
    }
}

/// "Statut": what the issue may move to (a Linear team's states, a Jira issue's transitions), one
/// tap to move it. Only offered for an account whose actions are allowed.
struct TrackerStatusSheet: View {
    let issue: TrackerIssue
    @Environment(AppModel.self) private var model
    @Environment(TrackersStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var states: [TrackerState]?
    @State private var failure: APIError?
    @State private var problem: String?
    @State private var moving: String?

    var body: some View {
        NavigationStack {
            Form {
                if let states {
                    if states.isEmpty {
                        Section { Text(TrackersCopy.string("trackers.states.empty")).foregroundStyle(Color.hub.rowSecondary) }
                    } else {
                        Section {
                            ForEach(states) { state in
                                Button {
                                    Task { await move(to: state) }
                                } label: {
                                    HStack {
                                        Text(state.name).foregroundStyle(.primary)
                                        Spacer()
                                        if moving == state.id {
                                            ProgressView().controlSize(.small)
                                        } else if state.name == issue.status {
                                            Image(systemName: "checkmark").foregroundStyle(Color.hub.tint).accessibilityHidden(true)
                                        }
                                    }
                                    .contentShape(.rect)
                                }
                                .disabled(moving != nil)
                                .accessibilityAddTraits(state.name == issue.status ? .isSelected : [])
                            }
                        } header: {
                            Text(verbatim: "\(issue.key) · \(issue.title)")
                        }
                    }
                } else if let failure {
                    Section {
                        SettingsErrorRow(error: failure) { Task { await load() } }
                    }
                } else {
                    Section { ProgressView().frame(maxWidth: .infinity) }
                }
                if let problem {
                    Section {
                        SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(TrackersCopy.string("trackers.issues.status"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel) { dismiss() }
                }
            }
            .task { await load() }
        }
        #if os(macOS)
        .frame(minWidth: 380, idealWidth: 420, minHeight: 300, idealHeight: 380)
        #endif
    }

    private func load() async {
        failure = nil
        do throws(APIError) {
            states = try await store.states(of: issue)
        } catch {
            guard error != .cancelled else { return }
            failure = error
        }
    }

    private func move(to state: TrackerState) async {
        moving = state.id
        problem = nil
        defer { moving = nil }
        do throws(APIError) {
            let moved = try await store.setStatus(of: issue, to: state)
            model.toasts.show(
                ToastItem(
                    TrackersCopy.string("trackers.issues.moved \(moved?.status ?? state.name)"), symbol: "checkmark.circle.fill",
                    actionTitle: nil))
            dismiss()
        } catch {
            problem = TrackersCopy.message(for: error)
        }
    }
}

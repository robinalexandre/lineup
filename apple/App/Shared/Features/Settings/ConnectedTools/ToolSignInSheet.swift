import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Connecter par code (hub-api.md §39.3): the address to give the tool, the code its browser page
/// shows, then who asks and what it may do, nothing ticked to start with. Opening the sheet lets
/// tools ask for a while; leaving it before an answer closes that again.
struct ToolSignInSheet: View {
    let scopes: [ConnectedToolScope]
    let days: ConnectedToolDays

    @Environment(ConnectedToolsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var opened: ToolSignIn?
    @State private var code = ""
    @State private var asking: ToolSignInAsk?
    @State private var name = ""
    @State private var allowed: Set<String> = []
    @State private var expiry: Int
    @State private var isWorking = false
    @State private var copied = false
    @State private var problem: String?

    init(scopes: [ConnectedToolScope], days: ConnectedToolDays) {
        self.scopes = scopes
        self.days = days
        _expiry = State(initialValue: days.initial)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                if let asking {
                    answer(asking)
                } else if let opened {
                    steps(opened)
                } else if problem == nil {
                    Section { ProgressView().frame(maxWidth: .infinity) }
                }
                if let problem {
                    Section {
                        SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(ConnectedToolsCopy.string("connectedTools.signIn.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel) { cancel() }.disabled(isWorking)
                }
                ToolbarItem(placement: .confirmationAction) { confirm }
            }
        }
        .interactiveDismissDisabled()
        .task { await open() }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 520, minHeight: 480, idealHeight: 560)
        #endif
    }

    @ViewBuilder private var confirm: some View {
        if isWorking {
            ProgressView()
        } else if asking != nil {
            Button(ConnectedToolsCopy.string("connectedTools.signIn.allow")) { Task { await allow() } }
                .accessibilityIdentifier("ToolSignIn.allow")
        } else if opened != nil {
            Button(ConnectedToolsCopy.string("connectedTools.signIn.next")) { Task { await look() } }
                .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("ToolSignIn.next")
        }
    }

    @ViewBuilder private func steps(_ opened: ToolSignIn) -> some View {
        Section {
            Text(verbatim: opened.endpoint).font(.hub.footnote.monospaced()).textSelection(.enabled)
            Button(
                ConnectedToolsCopy.string(copied ? "connectedTools.secret.copied" : "connectedTools.secret.copy"),
                systemImage: copied ? "checkmark" : "doc.on.doc"
            ) {
                SettingsAppInfo.copyToPasteboard(opened.endpoint)
                copied = true
            }
            .accessibilityIdentifier("ToolSignIn.copy")
        } header: {
            Text(ConnectedToolsCopy.string("connectedTools.signIn.address"))
        } footer: {
            SettingsFooter(ConnectedToolsCopy.string("connectedTools.signIn.address.footer"))
        }
        Section {
            TextField(ConnectedToolsCopy.string("connectedTools.signIn.code"), text: $code, prompt: Text(verbatim: "XXXX XXXX"))
                .font(.hub.body.monospaced())
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                #endif
                .onChange(of: code) { _, typed in
                    if typed.count > ToolSignInCode.limit { code = String(typed.prefix(ToolSignInCode.limit)) }
                }
                .onSubmit { Task { await look() } }
                .accessibilityIdentifier("ToolSignIn.code")
        } header: {
            Text(ConnectedToolsCopy.string("connectedTools.signIn.code"))
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                SettingsFooter(ConnectedToolsCopy.string("connectedTools.signIn.code.footer"))
                if let until = opened.openUntil {
                    SettingsFooter(ConnectedToolsCopy.string("connectedTools.signIn.until \(ConnectedToolsCopy.time(until))"))
                }
            }
        }
    }

    @ViewBuilder private func answer(_ asking: ToolSignInAsk) -> some View {
        let client = asking.client.isEmpty ? ConnectedToolsCopy.string("connectedTools.signIn.unnamed") : asking.client
        Section {
            RowText(
                ConnectedToolsCopy.string("connectedTools.signIn.asks \(client)"),
                detail: asking.local
                    ? ConnectedToolsCopy.string("connectedTools.signIn.local")
                    : ConnectedToolsCopy.string("connectedTools.signIn.back \(asking.redirectHost)"))
            Button(ConnectedToolsCopy.string("connectedTools.request.deny"), role: .destructive) { Task { await deny() } }
                .disabled(isWorking)
                .accessibilityIdentifier("ToolSignIn.deny")
        }
        ConnectedToolRights(scopes: scopes, days: days, name: $name, allowed: $allowed, expiry: $expiry)
    }

    private func open() async {
        guard opened == nil else { return }
        await work { () throws(APIError) in opened = try await store.openSignIn() }
    }

    private func look() async {
        guard !isWorking, asking == nil else { return }
        await work { () throws(APIError) in
            let found = try await store.signIn(showing: code)
            name = String((found.client.isEmpty ? found.redirectHost : found.client).prefix(NewConnectedTool.nameLimit))
            asking = found
        }
    }

    private func allow() async {
        guard !trimmed.isEmpty, !allowed.isEmpty else {
            problem = ConnectedToolsCopy.string("connectedTools.add.missing")
            return
        }
        let tool = NewConnectedTool(name: trimmed, scopes: scopes.map(\.name).filter(allowed.contains), expiresInDays: expiry)
        await end(.allow(code, as: tool), said: "connectedTools.signIn.allowed", symbol: "checkmark.circle")
    }

    private func deny() async {
        await end(.deny(code), said: "connectedTools.signIn.denied", symbol: "hand.raised")
    }

    private func end(_ answer: ToolSignInAnswer, said: String, symbol: String) async {
        await work { () throws(APIError) in
            try await store.answerSignIn(answer)
            toasts.show(ToastItem(ConnectedToolsCopy.named(said), symbol: symbol, actionTitle: nil))
            dismiss()
        }
    }

    private func work(_ run: () async throws(APIError) -> Void) async {
        problem = nil
        isWorking = true
        defer { isWorking = false }
        do throws(APIError) {
            try await run()
        } catch {
            guard error != .cancelled else { return }
            if case .invalid(field: "code", _) = error {
                // Mistyped, or over since: back to the field.
                asking = nil
                problem = ConnectedToolsCopy.string("connectedTools.signIn.wrong_code")
            } else {
                problem = ConnectedToolsCopy.message(for: error)
            }
        }
    }

    private func cancel() {
        if opened != nil { Task { await store.closeSignIn() } }
        dismiss()
    }
}

/// What a tool is given, by a token or a sign-in alike: a name, what it may do and for how long.
struct ConnectedToolRights: View {
    let scopes: [ConnectedToolScope]
    let days: ConnectedToolDays
    @Binding var name: String
    @Binding var allowed: Set<String>
    @Binding var expiry: Int

    var body: some View {
        Section {
            TextField(
                ConnectedToolsCopy.string("connectedTools.add.name"), text: $name,
                prompt: Text(ConnectedToolsCopy.string("connectedTools.add.name.placeholder"))
            )
            .autocorrectionDisabled()
            .onChange(of: name) { _, typed in
                if typed.count > NewConnectedTool.nameLimit { name = String(typed.prefix(NewConnectedTool.nameLimit)) }
            }
            .accessibilityIdentifier("ConnectedTools.name")
        }
        Section {
            ForEach(scopes.filter { !$0.writes }) { row($0) }
        } header: {
            Text(ConnectedToolsCopy.string("connectedTools.add.reads"))
        } footer: {
            SettingsFooter(ConnectedToolsCopy.string("connectedTools.add.privacy"))
        }
        Section {
            ForEach(scopes.filter(\.writes)) { row($0) }
        } header: {
            Text(ConnectedToolsCopy.string("connectedTools.add.writes"))
        } footer: {
            SettingsFooter(ConnectedToolsCopy.string("connectedTools.add.writes.footer"))
        }
        Section {
            Picker(ConnectedToolsCopy.string("connectedTools.add.expiry"), selection: $expiry) {
                ForEach(days.choices, id: \.self) { count in
                    Text(ConnectedToolsCopy.string("connectedTools.add.days \(count)")).tag(count)
                }
            }
        }
    }

    @ViewBuilder private func row(_ scope: ConnectedToolScope) -> some View {
        if scope.available {
            Toggle(
                ConnectedToolsCopy.scope(scope.name),
                isOn: Binding {
                    allowed.contains(scope.name)
                } set: { on in
                    if on { allowed.insert(scope.name) } else { allowed.remove(scope.name) }
                }
            )
            .accessibilityIdentifier("ConnectedTools.scope.\(scope.name)")
        } else {
            RowText(ConnectedToolsCopy.scope(scope.name), detail: ConnectedToolsCopy.string("connectedTools.add.unavailable"))
                .foregroundStyle(Color.hub.rowSecondary)
        }
    }
}

/// A note a tool saved: its title, the tool and the day, and Supprimer.
struct ToolNoteRow: View {
    let note: ToolNote

    @Environment(ConnectedToolsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @State private var confirming = false
    @State private var isWorking = false
    @State private var problem: String?

    var body: some View {
        HStack(spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: note.title).font(.hub.rowTitle)
                Text(verbatim: [note.tool, note.at.map(ConnectedToolsCopy.day)].compactMap { $0 }.joined(separator: " · "))
                    .font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(role: .destructive) {
                confirming = true
            } label: {
                Image(systemName: "trash").frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .showsProgress(isWorking)
            .accessibilityLabel(ConnectedToolsCopy.string("connectedTools.notes.delete.named \(note.title)"))
            .accessibilityIdentifier("ToolNote.delete.\(note.id)")
            .confirmationDialog(
                ConnectedToolsCopy.string("connectedTools.notes.delete.confirm \(note.title)"), isPresented: $confirming,
                titleVisibility: .visible
            ) {
                Button(ConnectedToolsCopy.string("connectedTools.notes.delete"), role: .destructive) { delete() }
                Button(CommonCopy.cancel, role: .cancel) {}
            } message: {
                Text(ConnectedToolsCopy.string("connectedTools.notes.delete.message"))
            }
        }
        if let problem {
            SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem)
        }
    }

    private func delete() {
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do throws(APIError) {
                try await store.delete(note)
                toasts.show(ToastItem(ConnectedToolsCopy.string("connectedTools.notes.deleted"), symbol: "checkmark.circle", actionTitle: nil))
            } catch {
                problem = ConnectedToolsCopy.message(for: error)
            }
        }
    }
}

import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// What a tool asks to send (hub-api.md §39): who asks, where it goes and the exact text, as plain
/// text. "Envoyer" opens once the end of the text was on screen, however long it is, and the answer
/// carries the digest of this very text: the hub sends nothing else.
struct ToolRequestSheet: View {
    /// What is on screen: a value, never read again from the store, so its digest is the one shown.
    let request: ToolRequest

    @Environment(ConnectedToolsStore.self) private var store
    @Environment(OverviewStore.self) private var overview
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @State private var wasReadWhole = false
    @State private var sending: ToolRequestAnswer.Decision?
    @State private var problem: String?
    /// The hub has no use for an answer any more: answered elsewhere, expired or canceled.
    @State private var isOver = false

    /// Past the end of the text, more than `ScrollEnd` calls reached: its last line is then above.
    private static let pastTheEnd: CGFloat = 64

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    Text(ConnectedToolsCopy.string("connectedTools.request.asks \(request.name)")).font(.hub.rowTitle)
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(ConnectedToolsCopy.destination(of: request))
                        if let until = request.expiresAt {
                            Text(ConnectedToolsCopy.string("connectedTools.request.until \(ConnectedToolsCopy.time(until))"))
                        }
                        Text(ConnectedToolsCopy.string("connectedTools.request.note"))
                    }
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    Text(verbatim: request.text)
                        .font(.hub.body)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(Spacing.m)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.fill.quaternary, in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
                        .accessibilityIdentifier("ToolRequest.text")
                }
                .padding(Spacing.l)
                .padding(.bottom, Self.pastTheEnd)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentSize.height > 0 && geometry.containerSize.height > 0 && ScrollEnd(geometry).isReached
            } action: { _, atEnd in
                if atEnd { wasReadWhole = true }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { answers }
            .navigationTitle(ConnectedToolsCopy.string("connectedTools.request.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.close) { dismiss() }.disabled(sending != nil)
                }
            }
        }
        .interactiveDismissDisabled(sending != nil)
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 560, minHeight: 420, idealHeight: 520)
        #endif
    }

    private var answers: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if let problem {
                SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem)
            } else if request.canBeAllowed, !wasReadWhole {
                Text(ConnectedToolsCopy.string("connectedTools.request.read_first")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            if !isOver {
                HStack(spacing: Spacing.m) {
                    Button(role: .destructive) {
                        answer(.deny)
                    } label: {
                        Text(ConnectedToolsCopy.string("connectedTools.request.deny")).frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.bordered)
                    .disabled(sending == .allow)
                    .showsProgress(sending == .deny)
                    .accessibilityIdentifier("ToolRequest.deny")
                    if request.canBeAllowed {
                        Button {
                            answer(.allow)
                        } label: {
                            Group {
                                if sending == .allow {
                                    ProgressView()
                                } else {
                                    Text(ConnectedToolsCopy.string("connectedTools.request.allow"))
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!wasReadWhole || sending != nil)
                        .accessibilityIdentifier("ToolRequest.allow")
                    }
                }
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }

    private func answer(_ decision: ToolRequestAnswer.Decision) {
        guard sending == nil, decision == .deny || (wasReadWhole && request.canBeAllowed) else { return }
        sending = decision
        problem = nil
        Task {
            defer { sending = nil }
            do throws(APIError) {
                let after = try await store.answer(request, decision)
                toasts.show(Self.toast(after))
                dismiss()
                await overview.refresh()
            } catch {
                problem = ConnectedToolsCopy.message(for: error)
                if ["answered", "expired", "canceled", "not_found"].contains(error.code) {
                    isOver = true
                    await overview.refresh()
                }
            }
        }
    }

    private static func toast(_ after: ToolRequest) -> ToastItem {
        switch after.state {
        case .sent: ToastItem(ConnectedToolsCopy.string("connectedTools.request.sent"), symbol: "checkmark.circle", actionTitle: nil)
        case .denied: ToastItem(ConnectedToolsCopy.string("connectedTools.request.denied"), symbol: "hand.raised", actionTitle: nil)
        default:
            ToastItem(
                ConnectedToolsCopy.string("connectedTools.request.failed \(after.detail ?? "")"), symbol: "exclamationmark.triangle",
                actionTitle: nil)
        }
    }
}

/// Connecter un outil: a name, what it may do (nothing ticked to start with) and for how long. Its
/// token then shows once, in this sheet alone, until the user says they copied it; nothing stores it.
struct AddConnectedToolSheet: View {
    let scopes: [ConnectedToolScope]
    let days: ConnectedToolDays

    @Environment(ConnectedToolsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var allowed: Set<String> = []
    @State private var expiry: Int
    @State private var isWorking = false
    @State private var problem: String?
    @State private var created: CreatedConnectedTool?
    @State private var copied: String?
    @State private var agent = MachineAgent.claude

    init(scopes: [ConnectedToolScope], days: ConnectedToolDays) {
        self.scopes = scopes
        self.days = days
        _expiry = State(initialValue: days.choices.contains(days.standard) ? days.standard : days.choices.first ?? 1)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                if let created { secret(created) } else { form }
            }
            .formStyle(.grouped)
            .navigationTitle(ConnectedToolsCopy.string("connectedTools.add.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if created == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(CommonCopy.cancel) { dismiss() }.disabled(isWorking)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if isWorking {
                            ProgressView()
                        } else {
                            Button(ConnectedToolsCopy.string("connectedTools.add.submit")) { Task { await create() } }
                                .accessibilityIdentifier("ConnectedTools.create")
                        }
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(ConnectedToolsCopy.string("connectedTools.secret.done")) { dismiss() }
                            .accessibilityIdentifier("ConnectedTools.secret.done")
                    }
                }
            }
        }
        .interactiveDismissDisabled(isWorking || created != nil)
        .onDisappear { created = nil }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 520, minHeight: 480, idealHeight: 560)
        #endif
    }

    @ViewBuilder private var form: some View {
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
        if let problem {
            Section {
                SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem)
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

    @ViewBuilder private func secret(_ created: CreatedConnectedTool) -> some View {
        Section {
            SettingsNotice(
                symbol: "key.fill", tone: .hub.statusPending, text: ConnectedToolsCopy.string("connectedTools.secret.once"))
        } header: {
            Text(ConnectedToolsCopy.string("connectedTools.secret.title \(created.token.name)"))
        }
        copyRow("token", created.secret)
        if let endpoint = store.page?.endpoint {
            copyRow("endpoint", endpoint)
            Section {
                Picker(ConnectedToolsCopy.string("connectedTools.secret.agent"), selection: $agent) {
                    ForEach(CreatedConnectedTool.agents, id: \.self) { Text(verbatim: MachineAgent.name(of: $0)).tag($0) }
                }
                .accessibilityIdentifier("ConnectedTools.agent")
            } footer: {
                Text(ConnectedToolsCopy.string("connectedTools.secret.other"))
            }
            if let variable = created.variable(agent: agent) {
                copyRow("variable", variable, footnote: ConnectedToolsCopy.string("connectedTools.secret.variable.help"))
            }
            copyRow(
                "command", created.command(endpoint: endpoint, agent: agent),
                titled: ConnectedToolsCopy.string("connectedTools.secret.command \(MachineAgent.name(of: agent))"))
        }
    }

    private func copyRow(_ kind: String, _ text: String, titled: String? = nil, footnote: String? = nil) -> some View {
        let title = titled ?? ConnectedToolsCopy.named("connectedTools.secret.\(kind)")
        return Section {
            Text(verbatim: text)
                .font(.hub.footnote.monospaced())
                .textSelection(.enabled)
                .privacySensitive()
            Button(
                ConnectedToolsCopy.string(copied == kind ? "connectedTools.secret.copied" : "connectedTools.secret.copy"),
                systemImage: copied == kind ? "checkmark" : "doc.on.doc"
            ) {
                SettingsAppInfo.copyToPasteboard(text)
                copied = kind
            }
            .accessibilityLabel(ConnectedToolsCopy.string("connectedTools.secret.copy.named \(title)"))
            .accessibilityValue(copied == kind ? ConnectedToolsCopy.string("connectedTools.secret.copied") : "")
            .accessibilityIdentifier("ConnectedTools.copy.\(kind)")
        } header: {
            Text(title)
        } footer: {
            if let footnote { Text(footnote) }
        }
    }

    private func create() async {
        guard !trimmed.isEmpty, !allowed.isEmpty else {
            problem = ConnectedToolsCopy.string("connectedTools.add.missing")
            return
        }
        problem = nil
        isWorking = true
        defer { isWorking = false }
        do throws(APIError) {
            created = try await store.create(
                NewConnectedTool(name: trimmed, scopes: scopes.map(\.name).filter(allowed.contains), expiresInDays: expiry))
        } catch {
            problem = error.isRefusal ? ConnectedToolsCopy.message(for: error) : ConnectedToolsCopy.string("connectedTools.add.lost")
        }
    }
}

#if DEBUG
    #Preview("Connected tools") {
        NavigationStack { SettingsRootView(route: .tools) }.previewEnvironment()
    }
#endif

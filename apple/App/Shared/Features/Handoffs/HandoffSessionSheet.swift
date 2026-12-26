import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Démarrer une session" on an open note (API §6.2): the computer, the agent it has, the folder
/// and what the session may do, read only unless the user picks more. For a computer without the
/// handoff runner, or an agent that cannot pick the note up by itself.
struct HandoffSessionSheet: View {
    let id: String

    @Environment(HandoffsStore.self) private var store
    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(ToastCenter.self) private var toasts
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @State private var pickedMachine = ""
    @State private var pickedAgent = ""
    @State private var pickedFolder = ""
    @State private var scope = HandoffScope.read
    /// The agent the user accepted to let act without asking: picking another asks again.
    @State private var acceptedAgent = ""
    @State private var problem: String?
    @State private var isStarting = false
    /// One key per sheet, kept across a retry, so the hub starts one session.
    @State private var key = UUID().uuidString.lowercased()

    private static let scopes: [HandoffScope] = [.read, .edit, .push]

    private var handoff: Handoff? { store.handoff(id) }
    private var machines: [RemoteMachine] { (remote.overview?.ready ?? []).filter { !$0.repos.isEmpty } }
    private var machine: RemoteMachine? {
        machines.first { $0.machine == pickedMachine } ?? machines.first { $0.machine == handoff?.for } ?? machines.first
    }
    private var agents: [String] { machine?.startAgents(offered: true).map(\.id) ?? [] }
    private var agent: String { agents.contains(pickedAgent) ? pickedAgent : (agents.first ?? "") }
    private var folders: [String] { machine?.repos.map(\.id) ?? [] }
    private var folder: String {
        if folders.contains(pickedFolder) { return pickedFolder }
        let name = handoff?.repoName?.lowercased()
        return folders.first { $0.lowercased() == name } ?? machine?.defaultRepo?.id ?? folders.first ?? ""
    }

    private var actsUnasked: Bool { MachineAgent.actsUnasked(agent) }
    private var lacksReadOnly: Bool {
        scope == .read && machine?.startAgents(offered: true).first { $0.id == agent }?.canReadOnly == false
    }
    private var needsYes: Bool { scope != .read && actsUnasked }

    private var canStart: Bool {
        !isStarting && !store.isReadOnly && machine != nil && !agent.isEmpty && !folder.isEmpty && handoff?.canStartSession == true
            && !lacksReadOnly && (!needsYes || acceptedAgent == agent)
    }

    var body: some View {
        Form {
            if let problem {
                Section { SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusAttention, text: problem) }
            }
            if let handoff {
                Section { Text(handoff.title).font(.hub.cardTitle) }
            }
            if let machine {
                Section {
                    Picker(HandoffsCopy.string("handoffs.launch.computer"), selection: Binding(get: { machine.machine }, set: { pickedMachine = $0 })) {
                        ForEach(machines) { item in
                            Text(HandoffLaunchFields.title(of: item.machine)).tag(item.machine)
                        }
                    }
                    Picker(HandoffsCopy.string("handoffs.session.agent"), selection: Binding(get: { agent }, set: { pickedAgent = $0 })) {
                        ForEach(agents, id: \.self) { Text(verbatim: MachineAgent.name(of: $0)).tag($0) }
                    }
                    Picker(HandoffsCopy.string("handoffs.session.folder"), selection: Binding(get: { folder }, set: { pickedFolder = $0 })) {
                        ForEach(folders, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                    Picker(HandoffsCopy.string("handoffs.launch.scope"), selection: $scope) {
                        ForEach(Self.scopes, id: \.self) { Text(HandoffLaunchFields.title(of: $0)).tag($0) }
                    }
                    if needsYes {
                        Toggle(
                            HandoffsCopy.string("handoffs.session.accept_unasked"),
                            isOn: Binding(get: { acceptedAgent == agent }, set: { acceptedAgent = $0 ? agent : "" }))
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        if actsUnasked {
                            Text(HandoffsCopy.string("handoffs.session.acts_unasked \(MachineAgent.name(of: agent))"))
                        }
                        if lacksReadOnly { Text(HandoffsCopy.string("handoffs.session.not_read_only")) }
                        Text(HandoffsCopy.string("handoffs.session.footnote"))
                    }
                }
            } else if remote.overview == nil, remote.overviewError == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            } else {
                Section { Text(HandoffsCopy.string("handoffs.session.none")).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .tint(Color.hub.tint)
        .navigationTitle(HandoffsCopy.string("handoffs.session.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(action: close) { Label(CommonCopy.cancel, systemImage: "xmark") }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: start) {
                    Label(HandoffsCopy.string("handoffs.session.start"), systemImage: "play.fill")
                }
                .disabled(!canStart && !isStarting)
                .showsProgress(isStarting, expecting: .quick)
                .accessibilityIdentifier("StartHandoffSession")
            }
        }
        .task { await remote.refreshOverview() }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #else
        .frame(minWidth: 420, idealWidth: 480, minHeight: 360)
        #endif
    }

    private func close() {
        dismiss()
        router.sheet = nil
    }

    private func start() {
        guard canStart, let machine else { return }
        isStarting = true
        problem = nil
        let choice = HandoffSessionStart(for: machine.machine, agent: agent, folder: folder, scope: scope, confirmUnasked: needsYes ? true : nil)
        Task {
            defer { isStarting = false }
            do throws(APIError) {
                let answer = try await store.startSession(id, choice, key: key)
                toasts.show(ToastItem(
                    answer.started
                        ? HandoffsCopy.string("handoffs.toast.session_started \(HandoffLaunchFields.title(of: choice.for))")
                        : HandoffsCopy.string("handoffs.toast.session_already"),
                    symbol: "play.circle", symbolColor: .hub.statusOk, duration: 3))
                close()
                router.open(.sessions(.transcript(id: answer.sessionID, message: nil)))
            } catch {
                problem = Self.message(error)
            }
        }
    }

    private static func message(_ error: APIError) -> String {
        switch error {
        case .runsByItself, .changedElsewhere: NoteErrors.message(error, dataFrom: nil)
        default: SessionsRemoteCopy.message(for: error)
        }
    }
}

import HubAPI
import HubCore
import HubDesign
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// What "Ajouter un ordinateur" sets up: a new computer, one already listed ("Configurer à
/// nouveau" on its page), or, in the Mac app, this Mac.
struct ComputerSetupRequest: Hashable, Sendable {
    /// Fixed when opened from a computer's page.
    var machine: String?
    /// "Configurer ce Mac": the command is copied and Terminal opened on this Mac.
    var thisMac = false

    static let newComputer = ComputerSetupRequest()
    static let thisMac = ComputerSetupRequest(thisMac: true)
}

/// "Ajouter un ordinateur" (hub-api.md §8.11, `computers_setup`): the computer's name and whether
/// Lineup drives its sessions, then the one command the hub wrote, valid 10 minutes and once, to
/// paste in a terminal there; then the computer's arrival, read every few seconds.
///
/// The Mac app is sandboxed (App Store): it cannot run the installer itself. For this Mac it does
/// the closest thing: copies the command and opens Terminal, and says so.
struct AddComputerView: View {
    let request: ComputerSetupRequest

    private struct Minted: Hashable {
        var setup: ComputerSetupCode
        var at: Date
    }

    private enum Phase: Hashable {
        case form
        case ready(Minted)
        case connected(drive: Bool)
    }

    @Environment(AppModel.self) private var model
    @Environment(DevicesStore.self) private var devices
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var drives = true
    @State private var folder = ""
    @State private var phase: Phase = .form
    @State private var creating = false
    @State private var failure: String?
    @State private var copied = false
    /// "Configurer ce Mac": whether Terminal opened (nil before trying).
    @State private var terminalOpened: Bool?
    @FocusState private var nameFocused: Bool

    init(request: ComputerSetupRequest) {
        self.request = request
        _name = State(initialValue: request.machine ?? "")
    }

    var body: some View {
        Form {
            switch phase {
            case .form:
                form
            case .ready(let minted):
                ready(minted)
            case .connected(let drive):
                connected(drive: drive)
            }
        }
        .settingsForm()
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear(perform: prefill)
        .task(id: waitingFor) { await watchForComputer() }
    }

    // MARK: Step 1, the form

    @ViewBuilder private var form: some View {
        Section {
            if request.machine == nil {
                TextField(
                    SettingsCopy.string("settings.computer.add.name"), text: $name,
                    prompt: Text(SettingsCopy.string("settings.computer.add.name.placeholder"))
                )
                .labelsHidden()
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.asciiCapable)
                #endif
                .focused($nameFocused)
                .onSubmit(create)
                .onChange(of: name) { _, typed in
                    let lower = typed.lowercased()
                    if lower != typed { name = lower }
                }
                if !name.isEmpty, !ComputerSetup.isValidMachine(name) {
                    Text(SettingsCopy.string("settings.computer.add.name.invalid"))
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.statusAttentionText)
                }
            } else {
                Text(verbatim: name)
                    .font(.hub.rowTitle)
            }
        } header: {
            Text(SettingsCopy.string("settings.computer.add.name"))
        } footer: {
            if request.machine == nil {
                SettingsFooter(SettingsCopy.string("settings.computer.add.name.footer"))
            }
        }

        Section {
            Toggle(SettingsCopy.string("settings.computer.add.drive"), isOn: $drives.animation())
            if drives {
                LabeledContent(SettingsCopy.string("settings.computer.add.folder")) {
                    TextField(SettingsCopy.string("settings.computer.add.folder"), text: $folder, prompt: Text(verbatim: "~/dev"))
                        .labelsHidden()
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .multilineTextAlignment(.trailing)
                        .font(.body.monospaced())
                        .onSubmit(create)
                }
            }
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.computer.add.drive.footer"))
        }

        Section {
            Button(action: create) {
                HStack(spacing: Spacing.s) {
                    Label(SettingsCopy.string(createKey), systemImage: request.thisMac ? "terminal" : "command")
                    Spacer(minLength: 0)
                    ProgressView()
                        .controlSize(.small)
                        .opacity(creating ? 1 : 0)
                        .accessibilityHidden(!creating)
                }
            }
            .disabled(!canCreate || creating)
            if let failure {
                SettingsNotice(symbol: "exclamationmark.triangle.fill", tone: .hub.statusAttention, text: failure)
            }
        } footer: {
            if request.thisMac {
                SettingsFooter(SettingsCopy.string("settings.computer.add.mac.why"))
            }
        }
    }

    // MARK: Step 2, the command and the wait

    @ViewBuilder
    private func ready(_ minted: Minted) -> some View {
        #if os(macOS)
        if request.thisMac {
            thisMacNotice(minted.setup.command)
        }
        #endif
        Section {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                commandRow(minted.setup, now: HubClock.now)
            }
        } header: {
            Text(SettingsCopy.string("settings.computer.add.line"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.computer.add.prerequisites"))
        }

        Section {
            partRow(SettingsCopy.string("settings.devices.computer.part.sends"), done: arrivedParts(minted).sends)
            if minted.setup.drive {
                partRow(SettingsCopy.string("settings.devices.computer.part.drives"), done: arrivedParts(minted).drives)
            }
        } header: {
            Text(SettingsCopy.string("settings.computer.add.waiting"))
        }
    }

    #if os(macOS)
    /// What happened on this Mac, said plainly: the command copied, Terminal opened (or not),
    /// and why the app does not install by itself.
    private func thisMacNotice(_ command: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Label(
                    SettingsCopy.string(terminalOpened == false ? "settings.computer.add.mac.no_terminal" : "settings.computer.add.mac.done"),
                    systemImage: terminalOpened == false ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .foregroundStyle(terminalOpened == false ? Color.hub.statusAttentionText : Color.primary)
                Text(SettingsCopy.string("settings.computer.add.mac.why"))
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
                HStack(spacing: Spacing.m) {
                    Button {
                        Task { terminalOpened = await Self.openTerminal() }
                    } label: {
                        Label(SettingsCopy.string("settings.computer.add.mac.open"), systemImage: "terminal")
                    }
                    .buttonStyle(.borderedProminent)
                    copyButton(command)
                }
            }
            .padding(.vertical, Spacing.xs)
        }
    }

    /// Terminal opened as the person would from the Dock: allowed to a sandboxed app.
    @MainActor static func openTerminal() async -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return false }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return true
        } catch {
            return false
        }
    }
    #endif

    @ViewBuilder
    private func commandRow(_ setup: ComputerSetupCode, now: Date) -> some View {
        let remaining = setup.expiresAt.timeIntervalSince(now)
        let expired = remaining <= 0
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(verbatim: setup.command)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Spacing.m)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: Radius.card / 2, style: .continuous))
                .opacity(expired ? 0.4 : 1)
                .accessibilityLabel(SettingsCopy.string("settings.computer.add.line"))
                .accessibilityValue(setup.command)
            Label(expiry(remaining), systemImage: expired ? "exclamationmark.circle.fill" : "timer")
                .font(.hub.rowContext.monospacedDigit())
                .foregroundStyle(expired || remaining < 60 ? Color.hub.statusPendingText : .secondary)
                .contentTransition(.numericText(countsDown: true))
            if expired {
                Button(action: create) {
                    Label(SettingsCopy.string("settings.computer.add.new"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .disabled(creating)
            } else {
                HStack(spacing: Spacing.m) {
                    copyButton(setup.command)
                    #if os(iOS)
                    ShareLink(item: setup.command) {
                        Label(SettingsCopy.string("settings.computer.add.share"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    #endif
                }
            }
        }
        .padding(.vertical, Spacing.xs)
    }

    private func copyButton(_ command: String) -> some View {
        Button {
            copy(command)
        } label: {
            Label(copied ? CommonCopy.copied : CommonCopy.copy, systemImage: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.bordered)
    }

    private func partRow(_ title: String, done: Bool) -> some View {
        HStack(spacing: Spacing.m) {
            SettingsGlyphColumn {
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.hub.statusOk)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .accessibilityHidden(true)
            Text(title)
            Spacer(minLength: Spacing.s)
            Text(SettingsCopy.string(done ? "settings.computer.add.part.done" : "settings.computer.add.part.waiting"))
                .font(.hub.rowContext)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func connected(drive: Bool) -> some View {
        Section {
            VStack(spacing: Spacing.l) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.hub.statusOk)
                    .accessibilityHidden(true)
                VStack(spacing: Spacing.xs) {
                    Text(SettingsCopy.string("settings.computer.add.connected \(name)"))
                        .font(.hub.cardTitle)
                    Text(SettingsCopy.string(drive ? "settings.computer.add.connected.drive" : "settings.computer.add.connected.detail"))
                        .font(.hub.rowContext)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                Button {
                    dismiss()
                } label: {
                    Text(CommonCopy.done).frame(maxWidth: 320)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.l)
        }
    }

    // MARK: What is asked

    private var title: String {
        if request.thisMac { return SettingsCopy.string("settings.devices.computer.this_mac") }
        guard let fixed = request.machine else { return SettingsCopy.string("settings.computer.add.title") }
        return SettingsCopy.string("settings.computer.add.title.on \(fixed)")
    }

    private var createKey: String.LocalizationValue {
        #if os(macOS)
        if request.thisMac { return "settings.computer.add.create.mac" }
        #endif
        return "settings.computer.add.create"
    }

    private var trimmedFolder: String? {
        let folder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        return drives && !folder.isEmpty ? folder : nil
    }

    private var canCreate: Bool { ComputerSetup.isValidMachine(name) }

    private func expiry(_ remaining: TimeInterval) -> String {
        guard remaining > 0 else { return SettingsCopy.string("settings.computer.add.expired") }
        let seconds = Int(remaining.rounded(.up))
        return SettingsCopy.string("settings.computer.add.expires \(String(format: "%d:%02d", seconds / 60, seconds % 60))")
    }

    /// The name to start from: the one given; for this Mac, the name it already has in Lineup,
    /// else one made from the Mac's own name.
    private func prefill() {
        guard name.isEmpty else { return }
        #if os(macOS)
        if request.thisMac {
            name = devices.me?.machine.flatMap { ComputerSetup.isValidMachine($0) ? $0 : nil }
                ?? Host.current().localizedName.flatMap(ComputerSetup.machineName(from:)) ?? "mac"
            return
        }
        #endif
        nameFocused = true
    }

    private func copy(_ command: String) {
        SettingsAppInfo.copyToPasteboard(command)
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { copied = false }
        }
    }

    // MARK: The code and the arrival

    /// The command being shown, while it can still be used.
    private var waitingFor: Minted? {
        if case .ready(let minted) = phase { return minted }
        return nil
    }

    private func entry() -> ComputerEntry? {
        devices.computers(model.sessions.computers).first { $0.machine == name }
    }

    private func arrivedParts(_ minted: Minted) -> (sends: Bool, drives: Bool) {
        let entry = entry()
        return (entry?.sends(since: minted.at) ?? false, entry?.driven(since: minted.at) ?? false)
    }

    private func create() {
        guard canCreate, !creating else { return }
        creating = true
        failure = nil
        let machine = name
        let drive = drives
        let folder = trimmedFolder
        let thisDevice = request.thisMac
        Task {
            defer { creating = false }
            do throws(APIError) {
                let setup = try await devices.setUpComputer(machine: machine, drive: drive, folder: folder, thisDevice: thisDevice)
                withAnimation { phase = .ready(Minted(setup: setup, at: HubClock.now)) }
                #if os(macOS)
                if request.thisMac {
                    copy(setup.command)
                    terminalOpened = await Self.openTerminal()
                }
                #endif
            } catch {
                withAnimation {
                    failure = Self.refusal(error)
                    phase = .form
                }
            }
        }
    }

    /// Reads the devices while the command is valid (and a minute after, for a computer that ran
    /// it at the last second), and moves on once each part asked for answered.
    private func watchForComputer() async {
        guard let minted = waitingFor else { return }
        while !Task.isCancelled, minted.setup.expiresAt.addingTimeInterval(60) > HubClock.now {
            try? await Task.sleep(for: PairDeviceView.pollInterval)
            guard !Task.isCancelled else { return }
            await devices.refresh()
            if entry()?.arrived(since: minted.at, drive: minted.setup.drive) == true {
                await model.sessions.refreshComputers()
                withAnimation { phase = .connected(drive: minted.setup.drive) }
                return
            }
        }
    }

    /// A refusal in words: driving needs a trusted app; a hub needs an https address.
    private static func refusal(_ error: APIError) -> String {
        switch error.code {
        case "untrusted_pairing", "no_passkey", "passkey_required":
            SettingsCopy.string("settings.computer.add.untrusted")
        case "needs_https":
            SettingsCopy.string("settings.computer.add.needs_https")
        default:
            ErrorCopy.message(for: error.settingsErrorCase())
        }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .addComputer(.newComputer)) }
        .previewEnvironment()
}

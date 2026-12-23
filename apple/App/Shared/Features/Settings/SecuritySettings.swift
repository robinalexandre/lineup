import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Sécurité: the Pro lock, Face ID or Touch ID for the cards that need a proof, this device's name and, on Mac, which computer it is.
struct SecuritySettings: View {
    @Environment(AppModel.self) private var model
    @Environment(AppLock.self) private var lock
    @Environment(DevicesStore.self) private var devices
    @State private var lockRefused = false
    @State private var name = ""
    @State private var saveError: APIError?
    @State private var proof: ProofSwitch?
    @FocusState private var editingName: Bool

    var body: some View {
        Form {
            Section {
                Toggle(isOn: lockBinding) {
                    Label {
                        Text(SettingsCopy.lockToggle(lock.biometry))
                    } icon: {
                        Image(systemName: SettingsCopy.biometrySymbol(lock.biometry)).foregroundStyle(Color.hub.statusOk)
                    }
                }
                .disabled(lock.isAuthenticating || (lock.biometry == .unavailable && !lock.isEnabled))
                if lockRefused {
                    SettingsNotice(
                        symbol: "xmark.shield.fill", tone: .hub.statusPending, text: SettingsCopy.string("settings.security.lock.refused"))
                }
                if lock.isEnabled {
                    Button {
                        lock.lock()
                    } label: {
                        Label(SettingsCopy.string("settings.security.lock.now"), systemImage: "lock.rotation")
                    }
                    .disabled(lock.isLocked)
                }
            } header: {
                Text(SettingsCopy.string("settings.security.lock.header"))
            } footer: {
                SettingsFooter(lock.biometry == .unavailable ? Self.unavailable : SettingsCopy.string("settings.security.lock.footer"))
            }

            if model.capabilities.takesProofCards, let proof { ProofSettingsSection(proof: proof) }

            Section {
                SettingsLoadState(state: devices.state, rows: 1) { Task { await devices.refresh() } }
                if let me = devices.me {
                    #if os(iOS)
                    LabeledContent(SettingsCopy.string("settings.security.name")) {
                        nameField(me).multilineTextAlignment(.trailing)
                    }
                    #else
                    nameField(me)
                    Picker(SettingsCopy.string("settings.security.machine"), selection: machineBinding(me)) {
                        ForEach(["mac", "windows"], id: \.self) { value in
                            Text(SettingsCopy.machine(value)).tag(String?.some(value))
                        }
                        Text(SettingsCopy.machine(nil)).tag(String?.none)
                    }
                    #endif
                }
                if let saveError {
                    SettingsErrorRow(error: saveError) { self.saveError = nil }
                }
            } header: {
                Text(SettingsCopy.string("settings.security.device"))
            } footer: {
                #if os(macOS)
                SettingsFooter(SettingsCopy.string("settings.security.machine.footer"))
                #else
                SettingsFooter(SettingsCopy.string("settings.security.name.footer"))
                #endif
            }
        }
        .modifier(ProofSettingsLifecycle(proof: proof))
        .onChange(of: model.capabilities.takesProofCards, initial: true) { _, takes in
            proof = takes ? ProofSwitch(proof: model.proof) : nil
        }
        .task {
            if SettingsDemo.has(.refused, model: model), !lock.isLocked { lockRefused = true }
            await devices.refresh()
        }
    }

    private static var unavailable: String {
        #if os(macOS)
        SettingsCopy.string("settings.security.lock.unavailable.mac")
        #else
        SettingsCopy.string("settings.security.lock.unavailable")
        #endif
    }

    private func nameField(_ me: Device) -> some View {
        TextField(SettingsCopy.string("settings.security.name"), text: $name, prompt: Text(me.name))
            .focused($editingName)
            .submitLabel(.done)
            .onSubmit(saveName)
            .onChange(of: editingName) { _, editing in if !editing { saveName() } }
            .onAppear { if name.isEmpty { name = me.name } }
    }

    private var lockBinding: Binding<Bool> {
        Binding {
            lock.isEnabled
        } set: { enabled in
            lockRefused = false
            Task {
                let done = await lock.setEnabled(enabled)
                withAnimation { lockRefused = !done }
            }
        }
    }

    private func machineBinding(_ me: Device) -> Binding<String?> {
        Binding {
            me.machine
        } set: { machine in
            saveError = nil
            Task {
                do throws(APIError) { try await devices.setMachine(machine) } catch { withAnimation { saveError = error } }
            }
        }
    }

    private func saveName() {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let me = devices.me else { return }
        guard !value.isEmpty else {
            name = me.name
            return
        }
        guard value != me.name else { return }
        saveError = nil
        Task {
            do throws(APIError) {
                try await devices.rename(to: String(value.prefix(60)))
            } catch {
                name = me.name
                withAnimation { saveError = error }
            }
        }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .section(.security)) }
        .previewEnvironment()
}

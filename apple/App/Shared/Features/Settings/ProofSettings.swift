import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Sécurité › "Approuver avec Face ID" (hub-api.md §2.12): off until the user turns it on for this
/// device with a right code. Without a Secure Enclave, biometrics or a trusted pairing, a line says
/// that codes are asked, with no switch.
struct ProofSettingsSection: View {
    @Bindable var proof: ProofSwitch

    private var name: String { proof.biometry?.name ?? "Face ID" }
    /// It can be turned on here, or it is on and can be turned off.
    private var offersSwitch: Bool { proof.isOn || (proof.biometry != nil && proof.status?.available == true) }

    var body: some View {
        Section {
            if proof.status == nil {
                if let error = proof.loadError {
                    SettingsErrorRow(error: error) { Task { await proof.refresh() } }
                } else {
                    SkeletonRow(seed: 0, density: .compact).shimmering()
                }
            } else if offersSwitch {
                Toggle(isOn: binding) {
                    Label {
                        Text(ProofCopy.string("proof.settings.toggle \(name)"))
                    } icon: {
                        Image(systemName: proof.biometry?.symbol ?? "faceid").foregroundStyle(Color.hub.statusOk)
                    }
                }
                .disabled(proof.isBusy)
                .accessibilityIdentifier("ProofSwitch")
                if proof.phase == .checking {
                    HStack(spacing: Spacing.s) {
                        ProgressView().controlSize(.small)
                        Text(ProofCopy.string("proof.checking")).font(.hub.rowContext).foregroundStyle(Color.hub.rowSecondary)
                    }
                }
                if let question = proof.question { code(question) }
                if let notice { SettingsNotice(symbol: "exclamationmark.shield.fill", tone: .hub.statusPending, text: notice) }
            } else {
                Text(ProofCopy.string("proof.settings.codes_only"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .accessibilityIdentifier("ProofCodesOnly")
            }
        } header: {
            Text(ProofCopy.string("proof.settings.header"))
        } footer: {
            if offersSwitch { SettingsFooter(ProofCopy.string("proof.settings.footer \(name)")) }
        }
    }

    @ViewBuilder private func code(_ question: ProofQuestion) -> some View {
        ProofCodeField(question: question, code: $proof.code, action: ProofCopy.string("proof.settings.toggle \(name)")) { submit() }
            .padding(.vertical, Spacing.xxs)
        HStack(spacing: Spacing.m) {
            Button(ProofCopy.string("proof.settings.turn_on"), action: submit)
                .buttonStyle(.borderedProminent)
                .disabled(!proof.canSubmit)
                .accessibilityIdentifier("ProofTurnOn")
            Button(CommonCopy.cancel, role: .cancel) { withAnimation { proof.leave() } }
                .buttonStyle(.bordered)
        }
    }

    private var notice: String? {
        if let notice = proof.notice {
            return notice == .keyLost ? ProofCopy.string("proof.settings.lost \(name)") : ProofCopy.notice(notice, biometry: proof.biometry)
        }
        return proof.isLost && proof.phase == .idle ? ProofCopy.string("proof.settings.lost \(name)") : nil
    }

    private var binding: Binding<Bool> {
        Binding {
            proof.isOn || proof.question != nil || proof.phase == .checking
        } set: { on in
            Task {
                if on {
                    await proof.turnOn()
                } else if proof.isOn {
                    await proof.turnOff()
                } else {
                    proof.leave()
                }
            }
        }
    }

    private func submit() {
        Task { await proof.submit(reason: ProofCopy.string("proof.settings.reason")) }
    }
}

/// Reads the switch and empties its code, from the form around the section: on a `Section`, these
/// modifiers go to each of its rows, and one row leaving would drop the question being asked.
struct ProofSettingsLifecycle: ViewModifier {
    let proof: ProofSwitch?
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: proof.map(ObjectIdentifier.init)) { await proof?.refresh() }
            .task(id: proof?.question) { await waitForTheQuestion() }
            .onDisappear { proof?.leave() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { proof?.leave() }
            }
    }

    private func waitForTheQuestion() async {
        guard let proof, let question = proof.question, let end = question.expiresAt else { return }
        while !Task.isCancelled, end > HubClock.now {
            try? await Task.sleep(for: .seconds(min(end.timeIntervalSince(HubClock.now), 5)))
        }
        if !Task.isCancelled { proof.questionExpired(question) }
    }
}

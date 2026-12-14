import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of a computer in Réglages › Appareils (`Settings.xcstrings`, `settings.devices.computer.*`).
enum ComputerCopy {
    static func state(of computer: ComputerStatus) -> String? {
        guard let state = computer.state else {
            return computer.running ? SettingsCopy.string("settings.devices.computer.state.running") : nil
        }
        switch state {
        case "running": return SettingsCopy.string("settings.devices.computer.state.running")
        case "asleep": return SettingsCopy.string("settings.devices.computer.state.asleep")
        case "online": return SettingsCopy.string("settings.devices.computer.state.online")
        default: return SettingsCopy.string("settings.devices.computer.state.offline")
        }
    }

    static func system(_ os: String) -> String {
        switch os {
        case "macos": "macOS"
        case "linux": "Linux"
        case "windows": "Windows"
        default: SettingsCopy.string("settings.devices.computer.system.other")
        }
    }

    static func woke(_ outcome: String) -> String {
        switch outcome {
        case "awake": SettingsCopy.string("settings.devices.computer.woke.awake")
        case "silent": SettingsCopy.string("settings.devices.computer.woke.silent")
        default: SettingsCopy.string("settings.devices.computer.woke.sent")
        }
    }

    static func slept(_ request: SleepRequest?) -> String {
        switch request?.state {
        case "sleeping": SettingsCopy.string("settings.devices.computer.slept.sleeping")
        case "refused": SettingsCopy.string("settings.devices.computer.slept.refused")
        case "failed": SettingsCopy.string("settings.devices.computer.slept.failed")
        case "expired": SettingsCopy.string("settings.devices.computer.slept.expired")
        default: SettingsCopy.string("settings.devices.computer.slept.queued")
        }
    }

    /// A refusal in words: the hub's code when the app knows it, else the common sentence.
    static func refusal(_ error: APIError) -> String {
        switch error.code {
        case "sleep_off": SettingsCopy.string("settings.devices.computer.refusal.sleep_off")
        case "sleep_unsupported": SettingsCopy.string("settings.devices.computer.refusal.sleep_unsupported")
        case "runner_offline": SettingsCopy.string("settings.devices.computer.refusal.runner_offline")
        case "no_runner": SettingsCopy.string("settings.devices.computer.refusal.no_runner")
        case "session_running": SettingsCopy.string("settings.devices.computer.refusal.session_running")
        case "untrusted_pairing", "no_passkey", "passkey_required":
            SettingsCopy.string("settings.devices.computer.refusal.untrusted")
        case "no_wake": SettingsCopy.string("settings.devices.computer.refusal.no_wake")
        case "wake_failed": SettingsCopy.string("settings.devices.computer.refusal.wake_failed")
        case "wake_refused": SettingsCopy.string("settings.devices.computer.refusal.wake_refused")
        default: ErrorCopy.message(for: error.settingsErrorCase())
        }
    }
}

/// Réglages › Appareils: the computers the Sessions screen shows, each opening its page.
struct ComputersDevicesSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.sessions
        if store.showsComputers, !store.computers.isEmpty {
            Section {
                ForEach(store.computers) { computer in
                    NavigationLink(value: SettingsRoute.computer(computer.machine)) {
                        ComputerDeviceRow(computer: computer)
                    }
                }
            } header: {
                Text(SettingsCopy.string("settings.devices.computers"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.devices.computers.footer"))
            }
        }
    }
}

private struct ComputerDeviceRow: View {
    let computer: ComputerStatus
    private let ages = RelativeAge()

    var body: some View {
        HStack(spacing: Spacing.m) {
            SettingsGlyphColumn {
                Image(systemName: SessionsCopy.machineSymbol(computer.machine))
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(computer.machine)
                    .font(.hub.rowTitle)
                Text(context)
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var context: String {
        var parts = [ComputerCopy.state(of: computer), ComputerCopy.system(computer.os)].compactMap { $0 }
        if let seen = computer.lastSeenAt ?? computer.observedAt {
            parts.append(SettingsCopy.string("settings.devices.computer.seen \(ages.ago(seen, now: HubClock.now))"))
        }
        return parts.joined(separator: " · ")
    }
}

/// One computer (hub-api.md §8.9): its state, gauges, system and versions; Wake when WAKE_DEVICES
/// sets it up, Sleep when the computer allowed it, asked first and warned when a session runs there.
struct ComputerSettings: View {
    let machine: String
    @Environment(AppModel.self) private var model
    @State private var waking = false
    @State private var sleeping = false
    @State private var asking = false
    @State private var said: (text: String, problem: Bool)?
    private let ages = RelativeAge()

    var body: some View {
        let store = model.sessions
        Form {
            if let computer = store.computers.first(where: { $0.machine == machine }) {
                details(computer)
                if store.offersComputerPower(), computer.wake || computer.sleep == "on" {
                    power(computer)
                }
            } else if let error = store.computersError {
                Section {
                    SettingsErrorRow(error: error) { Task { await store.refreshComputers() } }
                }
            } else {
                Section {
                    Text(SettingsCopy.string("settings.devices.computer.not_found"))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .settingsForm()
        .navigationTitle(machine)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await store.refreshComputers() }
    }

    @ViewBuilder
    private func details(_ computer: ComputerStatus) -> some View {
        Section(SettingsCopy.string("settings.devices.computer.details")) {
            if let state = ComputerCopy.state(of: computer) {
                LabeledContent(state) {
                    if let seen = computer.lastSeenAt ?? computer.observedAt {
                        Text(SettingsCopy.string("settings.devices.computer.seen \(ages.ago(seen, now: HubClock.now))"))
                    }
                }
            }
            LabeledContent(SettingsCopy.string("settings.devices.computer.system"), value: ComputerCopy.system(computer.os))
            ForEach(ComputersCopy.figures(computer)) { figure in
                ComputerFigureLine(figure: figure)
            }
            let versions = ComputersCopy.versions(of: computer)
            if !versions.isEmpty {
                LabeledContent(SettingsCopy.string("settings.devices.computer.versions"), value: versions.joined(separator: " · "))
            }
        }
    }

    @ViewBuilder
    private func power(_ computer: ComputerStatus) -> some View {
        let running = computer.state == "running" || computer.running
        Section {
            if computer.wake {
                Button {
                    wake()
                } label: {
                    HStack {
                        Label(SettingsCopy.string("settings.devices.computer.wake"), systemImage: "power")
                        if waking {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(waking)
            }
            if computer.sleep == "on" {
                Button {
                    asking = true
                } label: {
                    HStack {
                        Label(SettingsCopy.string("settings.devices.computer.sleep"), systemImage: "moon.zzz")
                        if sleeping {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(sleeping || computer.runnerOnline == false)
                if computer.runnerOnline == false {
                    Text(SettingsCopy.string("settings.devices.computer.sleep.offline"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let said {
                if said.problem {
                    SettingsNotice(symbol: "exclamationmark.triangle.fill", tone: .hub.statusAttention, text: said.text)
                } else {
                    Text(said.text)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
        } header: {
            Text(SettingsCopy.string("settings.devices.computer.power"))
        } footer: {
            SettingsFooter(footer(computer))
        }
        .confirmationDialog(
            SettingsCopy.string("settings.devices.computer.sleep.ask \(computer.machine)"), isPresented: $asking,
            titleVisibility: .visible
        ) {
            Button(SettingsCopy.string("settings.devices.computer.sleep"), role: .destructive) { sleep(confirmed: running) }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(SettingsCopy.string(running ? "settings.devices.computer.sleep.running" : "settings.devices.computer.sleep.ask.message"))
        }
    }

    private func footer(_ computer: ComputerStatus) -> String {
        var parts: [String] = []
        if computer.wake { parts.append(SettingsCopy.string("settings.devices.computer.wake.footer")) }
        if computer.sleep == "on" { parts.append(SettingsCopy.string("settings.devices.computer.sleep.footer")) }
        return parts.joined(separator: " ")
    }

    private func wake() {
        waking = true
        said = nil
        Task {
            defer { waking = false }
            do throws(APIError) {
                let result = try await model.sessions.wake(machine)
                said = (ComputerCopy.woke(result.outcome), result.outcome == "silent")
            } catch {
                said = (ComputerCopy.refusal(error), true)
            }
        }
    }

    private func sleep(confirmed: Bool) {
        sleeping = true
        said = nil
        Task {
            defer { sleeping = false }
            do throws(APIError) {
                let request = try await model.sessions.sleep(machine, confirmed: confirmed)
                let problem = request.map { $0.state != "sleeping" && $0.state != "queued" } ?? false
                let text = request?.state == "refused" ? (request?.detail ?? ComputerCopy.slept(request)) : ComputerCopy.slept(request)
                said = (text, problem)
            } catch {
                said = (ComputerCopy.refusal(error), true)
            }
        }
    }
}

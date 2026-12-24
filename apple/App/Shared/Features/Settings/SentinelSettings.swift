import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Sentinelle: the home's fixed rules with their switches and what each lacks to run, the
/// latest alerts, and the devices the Livebox saw, to mark known or unknown, rename or forget.
/// Device names are written by their owners and alerts may quote them: plain text only.
struct SentinelSettings: View {
    @Environment(AppModel.self) private var model
    @State private var overview: SentinelOverview?
    @State private var devices: [NetworkDevice] = []
    @State private var loaded = false
    @State private var error: APIError?
    @State private var renaming: NetworkDevice?
    @State private var label = ""
    @State private var forgetting: NetworkDevice?

    var body: some View {
        Form {
            if let error {
                Section {
                    AssistantErrorRow(error: error, off: SettingsCopy.string("settings.sentinel.off")) {
                        self.error = nil
                        Task { await load() }
                    }
                }
            }
            if !loaded && error == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if let overview {
                rulesSection(overview)
                alertsSection(overview.alerts)
                devicesSection
            }
        }
        .settingsForm()
        .navigationTitle(SettingsCopy.string("settings.sentinel.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .refreshable { await load() }
        .alert(SettingsCopy.string("settings.sentinel.rename"), isPresented: isRenaming, presenting: renaming) { device in
            TextField(SettingsCopy.string("settings.sentinel.rename.field"), text: $label)
            Button(CommonCopy.save) {
                Task { await rename(device, String(label.prefix(NetworkDeviceUpdate.labelLimit))) }
            }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { device in
            Text(SettingsCopy.string("settings.sentinel.rename.message \(device.name)"))
        }
        .confirmationDialog(
            SettingsCopy.string("settings.sentinel.forget.title \(forgetting?.shownName ?? "")"), isPresented: isForgetting,
            titleVisibility: .visible, presenting: forgetting
        ) { device in
            Button(SettingsCopy.string("settings.sentinel.forget"), role: .destructive) { Task { await forget(device) } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { _ in
            Text(SettingsCopy.string("settings.sentinel.forget.message"))
        }
    }

    private func rulesSection(_ overview: SentinelOverview) -> some View {
        Section {
            ForEach(overview.rules) { rule in
                Toggle(isOn: Binding(get: { rule.enabled }, set: { on in Task { await setRule(rule.id, on) } })) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(rule.title)
                            .font(.hub.rowTitle)
                        if let missing = rule.missing, !rule.available {
                            Text(Self.missing(missing))
                                .font(.footnote)
                                .foregroundStyle(Color.hub.statusPendingText)
                        } else if rule.lastError != nil {
                            Text(SettingsCopy.string("settings.sentinel.rule.failed"))
                                .font(.footnote)
                                .foregroundStyle(Color.hub.statusPendingText)
                        } else if let check = rule.lastCheck {
                            Text(SettingsCopy.string("settings.sentinel.rule.checked \(RelativeAge().ago(check, now: HubClock.now))"))
                                .font(.footnote)
                                .foregroundStyle(Color.hub.rowSecondary)
                        }
                    }
                }
                .tint(Color.hub.tint)
            }
        } header: {
            Text(SettingsCopy.string("settings.sentinel.rules"))
        } footer: {
            SettingsFooter(Self.away(overview.away))
        }
    }

    private func alertsSection(_ alerts: [SentinelAlert]) -> some View {
        Section {
            if alerts.isEmpty {
                Text(SettingsCopy.string("settings.sentinel.alerts.empty"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(alerts) { alert in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(alert.text)
                        .font(.hub.rowContext)
                    Text(alert.at.formatted(date: .abbreviated, time: .shortened))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            }
        } header: {
            Text(SettingsCopy.string("settings.sentinel.alerts"))
        }
    }

    private var devicesSection: some View {
        Section {
            if devices.isEmpty {
                Text(SettingsCopy.string("settings.sentinel.devices.empty"))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(devices) { deviceRow($0) }
        } header: {
            Text(SettingsCopy.string("settings.sentinel.devices"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.sentinel.devices.footer"))
        }
    }

    private func deviceRow(_ device: NetworkDevice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                    Text(device.shownName)
                        .font(.hub.rowTitle)
                    Text(Self.status(device.status))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Self.tone(device.status))
                }
                if device.label != nil {
                    Text(device.name)
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                Text(Self.where(device))
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                if device.status != .known {
                    Button(SettingsCopy.string("settings.sentinel.mark.known"), systemImage: "checkmark.circle") {
                        Task { await mark(device, .known) }
                    }
                }
                if device.status != .flagged {
                    Button(SettingsCopy.string("settings.sentinel.mark.flagged"), systemImage: "exclamationmark.triangle") {
                        Task { await mark(device, .flagged) }
                    }
                }
                Button(SettingsCopy.string("settings.sentinel.rename"), systemImage: "pencil") {
                    label = device.label ?? ""
                    renaming = device
                }
                Button(SettingsCopy.string("settings.sentinel.forget"), systemImage: "trash", role: .destructive) { forgetting = device }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .accessibilityLabel(SettingsCopy.string("settings.assistant.actions \(device.shownName)"))
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .accessibilityElement(children: .contain)
    }

    static func missing(_ missing: SentinelMissing) -> String {
        switch missing {
        case .livebox: SettingsCopy.string("settings.sentinel.missing.livebox")
        case .netatmo: SettingsCopy.string("settings.sentinel.missing.netatmo")
        case .presence: SettingsCopy.string("settings.sentinel.missing.presence")
        case .nukiOrNetatmo: SettingsCopy.string("settings.sentinel.missing.nuki_or_netatmo")
        case .unknown: SettingsCopy.string("settings.sentinel.missing.unknown")
        }
    }

    static func status(_ status: NetworkDeviceStatus) -> String {
        switch status {
        case .known: SettingsCopy.string("settings.sentinel.status.known")
        case .new: SettingsCopy.string("settings.sentinel.status.new")
        case .flagged, .unknown: SettingsCopy.string("settings.sentinel.status.flagged")
        }
    }

    private static func tone(_ status: NetworkDeviceStatus) -> Color {
        switch status {
        case .known: .secondary
        case .new: Color.hub.statusPendingText
        case .flagged, .unknown: Color.hub.statusAttention
        }
    }

    private static func away(_ away: Bool?) -> String {
        switch away {
        case true?: SettingsCopy.string("settings.sentinel.away")
        case false?: SettingsCopy.string("settings.sentinel.home")
        case nil: SettingsCopy.string("settings.sentinel.away.unknown")
        }
    }

    /// "Wi-Fi · 192.168.1.42 · vu il y a 5 min".
    private static func `where`(_ device: NetworkDevice) -> String {
        let connection: String? =
            switch device.connection {
            case .wifi?: SettingsCopy.string("settings.sentinel.connection.wifi")
            case .guestWifi?: SettingsCopy.string("settings.sentinel.connection.guest_wifi")
            case .ethernet?: SettingsCopy.string("settings.sentinel.connection.ethernet")
            default: nil
            }
        let seen = device.lastSeen.map { SettingsCopy.string("settings.sentinel.seen \(RelativeAge().ago($0, now: HubClock.now))") }
        return [connection, device.ip, seen].compactMap { $0 }.joined(separator: " · ")
    }

    private var isRenaming: Binding<Bool> {
        Binding { renaming != nil } set: { if !$0 { renaming = nil } }
    }

    private var isForgetting: Binding<Bool> {
        Binding { forgetting != nil } set: { if !$0 { forgetting = nil } }
    }

    // MARK: Hub

    private var client: any HubClientProtocol { model.repository.client }

    private func load() async {
        do throws(APIError) {
            overview = try await client.send(Routes.Sentinel.overview())
            devices = try await client.send(Routes.Sentinel.devices()).devices
            error = nil
        } catch {
            self.error = error
        }
        loaded = true
    }

    /// The switch answers at once; the hub's answer replaces the rule, a refusal puts it back
    /// and the toast says why (DESIGN §4.5).
    private func setRule(_ id: String, _ on: Bool) async {
        guard let before = overview?.rules.first(where: { $0.id == id }) else { return }
        func put(_ rule: SentinelRule) {
            if let index = overview?.rules.firstIndex(where: { $0.id == id }) { overview?.rules[index] = rule }
        }
        var wanted = before
        wanted.enabled = on
        await model.repository.mutate(
            before.title, Routes.Sentinel.setRule(id, enabled: on), queues: false,
            apply: { put(wanted) }, rollback: { put(before) }, settle: { put($0.rule) })
    }

    /// "Je le connais" and "Signaler" show at once, like the rule switches.
    private func mark(_ device: NetworkDevice, _ status: NetworkDeviceStatus) async {
        func put(_ next: NetworkDevice) {
            if let index = devices.firstIndex(where: { $0.mac == device.mac }) { devices[index] = next }
        }
        var wanted = device
        wanted.status = status
        await model.repository.mutate(
            device.label ?? device.name, Routes.Sentinel.updateDevice(device.mac, NetworkDeviceUpdate(status: status)),
            queues: false, apply: { put(wanted) }, rollback: { put(device) }, settle: { put($0.device) })
    }

    /// The new name shows at once; a refusal puts the old one back with its toast.
    private func rename(_ device: NetworkDevice, _ label: String) async {
        func put(_ next: NetworkDevice) {
            if let index = devices.firstIndex(where: { $0.mac == device.mac }) { devices[index] = next }
        }
        var wanted = device
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        wanted.label = trimmed.isEmpty ? nil : trimmed
        await model.repository.mutate(
            device.label ?? device.name, Routes.Sentinel.updateDevice(device.mac, NetworkDeviceUpdate(label: label)),
            queues: false, apply: { put(wanted) }, rollback: { put(device) }, settle: { put($0.device) })
    }

    private func forget(_ device: NetworkDevice) async {
        do throws(APIError) {
            _ = try await client.send(Routes.Sentinel.forgetDevice(device.mac))
            withAnimation { devices.removeAll { $0.mac == device.mac } }
        } catch {
            withAnimation { self.error = error }
        }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .sentinel) }
        .previewEnvironment()
}

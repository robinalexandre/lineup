import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Appareils, in one list: every phone, app and computer once, this device first then by last seen,
/// each with its icon, what it does (app, runs sessions, uploads sessions, kept awake), its state and
/// when it was last seen. A computer and the app that runs on it are one row. A phone or an app is
/// revoked from its row; a computer opens its page. "Ajouter un téléphone ou une app" and "Ajouter
/// un ordinateur" sit under the list.
struct DevicesSettings: View {
    @Environment(DevicesStore.self) private var devices
    @Environment(AppModel.self) private var model
    @State private var revoking: Device?
    @State private var revokeError: APIError?
    @State private var pairing = false

    var body: some View {
        Form {
            devicesSection
            #if os(iOS)
                LocationSharingSection()
            #endif
            placesSection
            if let revokeError {
                Section {
                    SettingsErrorRow(error: revokeError) { self.revokeError = nil }
                }
            }
        }
        .task {
            async let list: Void = devices.refresh()
            async let computers: Void = model.sessions.refreshComputers()
            _ = await (list, computers)
        }
        .confirmationDialog(
            revokeTitle, isPresented: isConfirming, titleVisibility: .visible, presenting: revoking
        ) { device in
            let paired = devices.apps.filter { $0.pairedBy == device.id && !$0.isMe }
            if !paired.isEmpty {
                // A stolen token can mint a code and pair another device: offer to take those too.
                Button(SettingsCopy.string("settings.devices.revoke.cascade \(paired.count)"), role: .destructive) {
                    revoke(device, cascade: true)
                }
            }
            Button(SettingsCopy.string("settings.devices.revoke"), role: .destructive) { revoke(device, cascade: false) }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { device in
            Text(Self.revokeMessage(device))
        }
        #if os(macOS)
        .sheet(isPresented: $pairing) {
            NavigationStack { PairDeviceView() }
                .frame(minWidth: 440, minHeight: 560)
        }
        #endif
    }

    /// Lieux surveillés: the places and their tasks, on the Mac too.
    private var placesSection: some View {
        Section {
            NavigationLink(value: SettingsRoute.places) {
                Label(SettingsCopy.string("settings.places.title"), systemImage: "mappin.and.ellipse")
            }
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.places.link.footer"))
        }
    }

    private var devicesSection: some View {
        let store = model.sessions
        let rows = devices.rows(store.showsComputers ? store.computers : [])
        let canAdd = store.offersComputerSetup()
        return Section {
            SettingsLoadState(state: devices.state, rows: 3) { Task { await devices.refresh() } }
            ForEach(rows) { row in
                if row.computer != nil {
                    NavigationLink(value: SettingsRoute.computer(row.name)) {
                        SettingsDeviceRow(row: row, pairedBy: nil, revoke: nil)
                    }
                } else if let app = row.app {
                    SettingsDeviceRow(row: row, pairedBy: pairer(of: app), revoke: revokeAction(app))
                }
            }
            pairRow
            if canAdd {
                NavigationLink(value: SettingsRoute.addComputer(.newComputer)) {
                    Label(SettingsCopy.string("settings.devices.computer.add"), systemImage: "plus.circle")
                        .foregroundStyle(Color.hub.tint)
                }
                #if os(macOS)
                NavigationLink(value: SettingsRoute.addComputer(.thisMac)) {
                    Label(SettingsCopy.string("settings.devices.computer.this_mac"), systemImage: "laptopcomputer.and.arrow.down")
                        .foregroundStyle(Color.hub.tint)
                }
                #endif
            }
        } footer: {
            let footers = [SettingsCopy.string("settings.devices.apps.footer")]
                + (canAdd ? [SettingsCopy.string("settings.devices.computers.footer")] : [])
            SettingsFooter(footers.joined(separator: "\n\n"))
        }
    }

    private var revokeTitle: String {
        let name = revoking?.name ?? ""
        return SettingsCopy.string("settings.devices.revoke.title \(name)")
    }

    private var isConfirming: Binding<Bool> {
        Binding { revoking != nil } set: { if !$0 { revoking = nil } }
    }

    private static func revokeMessage(_ device: Device) -> String {
        if device.kind == .uploader { return SettingsCopy.string("settings.devices.revoke.message.uploader") }
        return SettingsCopy.string("settings.devices.revoke.message")
    }

    /// This device is unpaired from À propos, never revoked from the list.
    private func revokeAction(_ device: Device) -> (@MainActor () -> Void)? {
        guard !device.isMe else { return nil }
        return { revoking = device }
    }

    @ViewBuilder private var pairRow: some View {
        let label = Label(SettingsCopy.string("settings.devices.pair.add"), systemImage: "qrcode")
        #if os(macOS)
        Button { pairing = true } label: { label.foregroundStyle(Color.hub.tint) }
            .buttonStyle(.plain)
        #else
        NavigationLink(value: SettingsRoute.pairDevice) { label.foregroundStyle(Color.hub.tint) }
        #endif
    }

    private func revoke(_ device: Device, cascade: Bool) {
        revokeError = nil
        Task {
            do throws(APIError) { try await devices.revoke(device, cascade: cascade) } catch { withAnimation { revokeError = error } }
        }
    }

    /// The name of the listed device that paired this one; nil when the assistant did.
    private func pairer(of device: Device) -> String? {
        guard let id = device.pairedBy, id != "agent" else { return nil }
        return devices.apps.first { $0.id == id }?.name
    }
}

/// One row of the device list: its icon, its name ("Cet appareil"), what it does as chips (app, runs
/// sessions, uploads sessions, kept awake), its state and when it was last seen.
struct SettingsDeviceRow: View {
    let row: DeviceRow
    var pairedBy: String?
    let revoke: (@MainActor () -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Spacing.m) {
            SettingsGlyphColumn {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(row.isMe ? Color.hub.tint : .secondary)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                let nameLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs)) : AnyLayout(HStackLayout(spacing: Spacing.s))
                nameLayout {
                    Text(row.name)
                        .font(.hub.rowTitle)
                    if row.isMe {
                        Chip(SettingsCopy.string("settings.devices.this"), tone: .tint, size: .small)
                    }
                }
                if !row.capabilities.isEmpty {
                    FlowLayout(spacing: Spacing.xs, lineSpacing: Spacing.xs) {
                        ForEach(row.capabilities, id: \.self) { capability in
                            Chip(DeviceCopy.capability(capability), size: .small)
                        }
                    }
                }
                Text(context)
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Spacing.s)
            if row.app?.push.registered == true {
                Image(systemName: "bell.fill")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel(SettingsCopy.string("settings.devices.push"))
            }
            if let revoke {
                #if os(macOS)
                Button(SettingsCopy.string("settings.devices.revoke.button"), role: .destructive, action: revoke)
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.hub.statusAttentionText)
                #else
                Menu {
                    revokeButton(revoke)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .frame(minWidth: HubSize.touchTarget, minHeight: HubSize.touchTarget)
                        .contentShape(.rect)
                }
                .accessibilityLabel(CommonCopy.more)
                .foregroundStyle(Color.hub.tint)
                #endif
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
        .contextMenu {
            if let revoke { revokeButton(revoke) }
        }
        .swipeActions(edge: .trailing) {
            if let revoke { revokeButton(revoke) }
        }
        .accessibilityActions {
            if let revoke {
                Button(SettingsCopy.string("settings.devices.revoke.button"), action: revoke)
            }
        }
    }

    private func revokeButton(_ revoke: @escaping @MainActor () -> Void) -> some View {
        Button(SettingsCopy.string("settings.devices.revoke.button"), systemImage: "xmark.circle", role: .destructive, action: revoke)
    }

    private var symbol: String {
        switch row.kind {
        case .phone: "iphone"
        case .laptop: "laptopcomputer"
        case .desktop: "pc"
        }
    }

    /// A computer: its state and system, then when it was seen. A phone or an app: when it was seen
    /// (now, for this device), its system and version, and who paired it.
    private var context: String {
        var parts: [String] = []
        if let computer = row.computer {
            if let status = computer.status {
                parts += [ComputerCopy.state(of: status), ComputerCopy.system(status.os)].compactMap { $0 }
            } else if let platform = computer.platform {
                parts.append(SettingsCopy.platform(platform))
            }
            parts.append(seen(row.lastSeen))
            return parts.joined(separator: " · ")
        }
        guard let device = row.app else { return "" }
        parts.append(device.isMe ? SettingsCopy.string("settings.devices.seen.now") : seen(device.lastSeenAt))
        parts.append(SettingsCopy.platform(device.platform))
        if let version = device.appVersion { parts.append(version) }
        if let pairedBy { parts.append(SettingsCopy.string("settings.devices.paired_by \(pairedBy)")) }
        return parts.joined(separator: " · ")
    }

    private func seen(_ date: Date?) -> String {
        guard let date else { return SettingsCopy.string("settings.devices.seen.never") }
        return SettingsCopy.string("settings.devices.seen \(RelativeAge().ago(date, now: HubClock.now))")
    }
}

enum DeviceCopy {
    static func capability(_ capability: DeviceRow.Capability) -> String {
        switch capability {
        case .app: SettingsCopy.string("settings.devices.cap.app")
        case .runs: SettingsCopy.string("settings.devices.computer.driven")
        case .uploads: SettingsCopy.string("settings.devices.computer.sends")
        case .awake: SettingsCopy.string("settings.devices.cap.awake")
        }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .section(.devices)) }
        .previewEnvironment()
}

#if os(iOS)
/// Position: this iPhone tells the hub where it is, through iOS's significant changes, visits
/// and the hub's zones, and with « Suivi régulier » every 100 m or so; the hub alone gets it
/// (with LOCATION_PLACE_NAMES, it asks a map service to name a spot outside the zones), and
/// off deletes what it kept. In Réglages › Appareils and atop the Lieux tab.
struct LocationSharingSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.settings.device.shareLocation }, set: { model.location.setSharing($0) })) {
                Label(SettingsCopy.string("settings.devices.location"), systemImage: "location.fill")
            }
            if model.settings.device.shareLocation {
                if model.location.authorization == .denied || model.location.authorization == .whenInUse {
                    SettingsNotice(
                        symbol: "location.slash.fill", tone: .hub.statusAttention,
                        text: SettingsCopy.string("settings.devices.location.always"),
                        action: (SettingsCopy.string("settings.notifications.open_system"), {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }))
                }
                Toggle(
                    isOn: Binding(
                        get: { model.settings.device.regularTracking }, set: { model.location.setRegularTracking($0) })
                ) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Label(SettingsCopy.string("settings.devices.location.regular"), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        Text(SettingsCopy.string("settings.devices.location.regular.detail"))
                            .font(.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                }
                LabeledContent(SettingsCopy.string("settings.devices.location.zones"), value: "\(model.location.zoneCount)")
                if let sent = model.location.lastSentAt {
                    LabeledContent(
                        SettingsCopy.string("settings.devices.location.sent"),
                        value: sent.formatted(date: Calendar.current.isDateInToday(sent) ? .omitted : .abbreviated, time: .shortened))
                }
                if model.location.pendingCount > 0 {
                    LabeledContent(SettingsCopy.string("settings.devices.location.pending"), value: "\(model.location.pendingCount)")
                }
                if let failure = model.location.lastFailure {
                    let error = failure.settingsErrorCase()
                    SettingsNotice(
                        symbol: ErrorCopy.symbol(for: error), tone: .hub.statusAttention,
                        text: SettingsCopy.string("settings.devices.location.failed \(ErrorCopy.message(for: error))"),
                        action: (CommonCopy.retry, { Task { await model.location.flush() } }))
                }
                if let problem = model.location.lastSystemError {
                    SettingsNotice(
                        symbol: "location.slash.fill", tone: .hub.statusAttention,
                        text: SettingsCopy.string("settings.devices.location.system \(problem)"))
                }
            }
        } header: {
            Text(SettingsCopy.string("settings.devices.location.header"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.devices.location.footer"))
        }
    }
}
#endif

import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Appareils: the paired apps with when each was last seen and "Révoquer", "Appairer un
/// appareil", and the computers' session upload tokens listed apart.
struct DevicesSettings: View {
    @Environment(DevicesStore.self) private var devices
    @Environment(AppModel.self) private var model
    @State private var revoking: Device?
    @State private var revokeError: APIError?
    @State private var pairing = false

    var body: some View {
        Form {
            appsSection
            #if os(iOS)
                LocationSharingSection()
            #endif
            placesSection
            ComputersDevicesSection()
            if !devices.uploaders.isEmpty {
                uploadersSection
            }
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

    private var appsSection: some View {
        Section {
            SettingsLoadState(state: devices.state, rows: 3) { Task { await devices.refresh() } }
            ForEach(devices.apps) { device in
                SettingsDeviceRow(device: device, pairedBy: pairer(of: device), revoke: revokeAction(device))
            }
            pairRow
        } header: {
            Text(SettingsCopy.string("settings.devices.apps"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.devices.apps.footer"))
        }
    }

    private var uploadersSection: some View {
        let machines = devices.uploaders.compactMap(\.machine).joined(separator: ", ")
        return Section {
            ForEach(devices.uploaders) { device in
                SettingsDeviceRow(device: device, revoke: revokeAction(device))
            }
        } header: {
            Text(SettingsCopy.string("settings.devices.uploaders \(machines)"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.devices.uploaders.footer"))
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
        let label = Label(SettingsCopy.string("settings.devices.pair"), systemImage: "qrcode")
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
        return (devices.apps + devices.uploaders).first { $0.id == id }?.name
    }
}

/// One paired device: its kind, its name, "Cet appareil", when it was last seen.
struct SettingsDeviceRow: View {
    let device: Device
    var pairedBy: String?
    let revoke: (@MainActor () -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: Spacing.m) {
            SettingsGlyphColumn {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(device.isMe ? Color.hub.tint : .secondary)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                let nameLayout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xs)) : AnyLayout(HStackLayout(spacing: Spacing.s))
                nameLayout {
                    Text(device.name)
                        .font(.hub.rowTitle)
                    if device.isMe {
                        Chip(SettingsCopy.string("settings.devices.this"), tone: .tint, size: .small)
                    }
                }
                Text(context)
                    .font(.hub.rowContext)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Spacing.s)
            if device.push.registered {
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
        switch (device.kind, device.platform) {
        case (.uploader, _): "arrow.up.doc.fill"
        case (_, .ios): "iphone"
        case (_, .macos): "laptopcomputer"
        case (_, .windows), (_, .linux): "pc"
        default: "questionmark.square.dashed"
        }
    }

    private var context: String {
        var parts: [String] = []
        if device.isMe {
            parts.append(SettingsCopy.string("settings.devices.seen.now"))
        } else if let seen = device.lastSeenAt {
            parts.append(SettingsCopy.string("settings.devices.seen \(RelativeAge().ago(seen, now: HubClock.now))"))
        } else {
            parts.append(SettingsCopy.string("settings.devices.seen.never"))
        }
        parts.append(SettingsCopy.platform(device.platform))
        if device.kind != .uploader, let version = device.appVersion { parts.append(version) }
        if let pairedBy { parts.append(SettingsCopy.string("settings.devices.paired_by \(pairedBy)")) }
        return parts.joined(separator: " · ")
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
                            .foregroundStyle(.secondary)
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

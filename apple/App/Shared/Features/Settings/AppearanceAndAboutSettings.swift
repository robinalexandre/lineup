import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Apparence: Système, Clair or Sombre as three small previews, and on Mac the list density.
struct AppearanceSettings: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        Form {
            Section {
                HStack(spacing: Spacing.l) {
                    ForEach(Preferences.Appearance.allCases, id: \.self) { value in
                        SettingsAppearanceTile(
                            appearance: value, isSelected: settings.preferences.appearance == value
                        ) {
                            settings.updatePreferences { $0.appearance = value }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.s)
            } header: {
                Text(SettingsCopy.string("settings.appearance.mode"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.appearance.footer"))
            }

            #if os(macOS)
            Section {
                Picker(SettingsCopy.string("settings.appearance.density"), selection: settings.device(\.listDensity)) {
                    ForEach(DeviceSettings.ListDensity.allCases, id: \.self) { value in
                        Text(SettingsCopy.density(value)).tag(value)
                    }
                }
                .pickerStyle(.segmented)
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.appearance.density.footer"))
            }
            #endif
        }
    }
}

/// One choice of Apparence: a tiny screen drawn in that appearance, its name, a check.
struct SettingsAppearanceTile: View {
    let appearance: Preferences.Appearance
    let isSelected: Bool
    let select: @MainActor () -> Void
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 64

    var body: some View {
        Button(action: select) {
            VStack(spacing: Spacing.s) {
                preview
                    .frame(width: width, height: width * 1.45)
                    .clipShape(.rect(cornerRadius: Radius.control, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                            .strokeBorder(isSelected ? Color.hub.tint : Color.secondary.opacity(0.3), lineWidth: isSelected ? 2.5 : 1)
                    }
                Text(SettingsCopy.appearance(appearance))
                    .font(.hub.rowContext)
                    .foregroundStyle(.primary)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.hub.tint : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SettingsCopy.appearance(appearance))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var preview: some View {
        switch appearance {
        case .light: SettingsMiniScreen().environment(\.colorScheme, .light)
        case .dark: SettingsMiniScreen().environment(\.colorScheme, .dark)
        case .system:
            HStack(spacing: 0) {
                SettingsMiniScreen().environment(\.colorScheme, .light)
                SettingsMiniScreen().environment(\.colorScheme, .dark)
            }
        }
    }
}

/// A screen in miniature: a title bar and three rows, in the system's grouped colours.
private struct SettingsMiniScreen: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Capsule().fill(Color.hub.tint).frame(width: 18, height: 4)
            ForEach(0..<3, id: \.self) { index in
                HStack(spacing: 3) {
                    Circle().fill(index == 0 ? Color.hub.statusAttention : Color.secondary.opacity(0.5)).frame(width: 5, height: 5)
                    Capsule().fill(Color.primary.opacity(0.35)).frame(height: 3)
                }
                .padding(4)
                .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: 3))
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.hubGroupedBackground)
    }
}

extension Preferences.Appearance {
    /// What the shell passes to `preferredColorScheme`; `nil` follows the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// À propos: version, server, the diagnostic, and unpairing.
struct AboutSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsStore.self) private var settings
    @Environment(DevicesStore.self) private var devices
    @Environment(AppLock.self) private var lock
    @Environment(Router.self) private var router
    @Environment(\.closeSettings) private var closeSettings
    @State private var copied = false
    @State private var confirmUnpair = false
    @State private var unpairFailed = false

    var body: some View {
        Form {
            Section {
                VStack(spacing: Spacing.s) {
                    LineupMark(style: .tile)
                        .frame(width: 72, height: 72)
                        .accessibilityHidden(true)
                    Text(SettingsCopy.string("settings.about.name"))
                        .font(.hub.sectionTitle)
                    Text(SettingsCopy.string("settings.about.tagline"))
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Spacing.s)
                .accessibilityElement(children: .combine)
            }

            Section {
                SettingsValueRow(title: SettingsCopy.string("settings.about.version"), value: SettingsAppInfo.version)
                SettingsValueRow(title: SettingsCopy.string("settings.about.system"), value: SettingsAppInfo.system)
                SettingsValueRow(title: SettingsCopy.string("settings.about.server"), value: SettingsAppInfo.serverLine(model))
                Button(action: copyDiagnostic) {
                    Label(
                        copied ? CommonCopy.copied : SettingsCopy.string("settings.about.diagnostic"),
                        systemImage: copied ? "checkmark" : "doc.on.clipboard"
                    )
                    .contentTransition(.symbolEffect(.replace))
                }
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.about.diagnostic.footer"))
            }

            if let privacy = SettingsAppInfo.sitePage("privacy"), let support = SettingsAppInfo.sitePage("support") {
                Section {
                    Link(destination: privacy) {
                        Label(AboutCopy.string("about.privacy"), systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("settings.about.privacy")
                    Link(destination: support) {
                        Label(AboutCopy.string("about.support"), systemImage: "questionmark.circle")
                    }
                    .accessibilityIdentifier("settings.about.support")
                } footer: {
                    SettingsFooter(AboutCopy.string("about.data.footer"))
                }
            }

            if model.mode.isDemo {
                LeaveDemoSection()
            } else if model.pairing != .unpaired {
                Section {
                    Button(role: .destructive) {
                        confirmUnpair = true
                    } label: {
                        Label(SettingsCopy.string("settings.about.unpair"), systemImage: "link.badge.minus")
                            .foregroundStyle(Color.hub.statusAttentionText)
                    }
                    if unpairFailed {
                        SettingsNotice(
                            symbol: "exclamationmark.triangle.fill", tone: .hub.statusPending,
                            text: SettingsCopy.string("settings.about.unpair.failed"))
                    }
                } footer: {
                    SettingsFooter(SettingsCopy.string("settings.about.unpair.footer"))
                }
            }
        }
        .task { await settings.refreshLocal() }
        .confirmationDialog(SettingsCopy.string("settings.about.unpair.title"), isPresented: $confirmUnpair, titleVisibility: .visible) {
            Button(SettingsCopy.string("settings.about.unpair.confirm"), role: .destructive) { unpair() }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(SettingsCopy.string("settings.about.unpair.message"))
        }
    }

    private func copyDiagnostic() {
        SettingsAppInfo.copyToPasteboard(
            SettingsAppInfo.diagnostic(model: model, settings: settings, devices: devices, lock: lock))
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { copied = false }
        }
    }

    private func unpair() {
        unpairFailed = false
        Task {
            do {
                await model.forgetPairedData()
                try await devices.unpairThisDevice()
                await settings.refreshLocal()
                model.pairing = .unpaired
                router.dismiss()
                closeSettings?()
                router.open(.onboarding(.welcome))
            } catch {
                withAnimation { unpairFailed = true }
            }
        }
    }
}

/// The way out of the demo a person chose on the first screen (`DemoMode`): back to that
/// screen, to pair a real hub. Réglages on iPhone shows it under the identity, À propos on both.
struct LeaveDemoSection: View {
    @Environment(AppModel.self) private var model
    @Environment(Router.self) private var router
    @Environment(\.closeSettings) private var closeSettings

    var body: some View {
        Section {
            Button {
                router.dismiss()
                closeSettings?()
                model.leaveDemo()
            } label: {
                Label(SettingsCopy.string("settings.demo.leave"), systemImage: "rectangle.portrait.and.arrow.right")
            }
            .accessibilityIdentifier("settings.demo.leave")
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.demo.leave.footer"))
        }
    }
}

#Preview("Apparence") {
    NavigationStack { SettingsRootView(route: .section(.appearance)) }
        .previewEnvironment()
}

#Preview("À propos") {
    NavigationStack { SettingsRootView(route: .section(.about)) }
        .previewEnvironment()
}

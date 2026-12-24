import HubCore
import HubDesign
import SwiftUI

/// Journal alimentaire: the day's targets, read-only here: Mon profil sets them.
struct MealsSettings: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                target(
                    SettingsCopy.string("settings.meals.protein"), symbol: "fish.fill",
                    value: settings.meals?.proteinTarget.map { SettingsCopy.string("settings.meals.protein.value \(Self.number($0.low)) \(Self.number($0.high))") })
                target(
                    SettingsCopy.string("settings.meals.energy"), symbol: "flame.fill",
                    value: settings.meals?.kcalTarget.map { SettingsCopy.string("settings.meals.energy.value \(Self.number($0.low)) \(Self.number($0.high))") })
                if capabilities.servesHealthProfile {
                    Button { model.router.reveal(.health(.profile)) } label: {
                        Label(Place.healthProfile.title, systemImage: Place.healthProfile.symbol)
                    }
                }
            } header: {
                Text(SettingsCopy.string("settings.meals.targets"))
            } footer: {
                SettingsFooter(SettingsCopy.string(capabilities.servesHealthProfile ? "settings.meals.footer.profile" : "settings.meals.footer"))
            }
        }
        .task { if settings.overview.value == nil { await settings.refreshOverview() } }
    }

    private func target(_ title: String, symbol: String, value: String?) -> some View {
        LabeledContent {
            Text(value ?? SettingsCopy.string("settings.meals.unset"))
                .font(.hub.body.monospacedDigit())
                .foregroundStyle(Color.hub.rowSecondary)
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(Color.hub.domainMeals)
            }
        }
    }

    static func number(_ value: Double) -> String {
        Int(value.rounded()).formatted(.number.locale(.hub))
    }
}

/// Sessions: whether the list shows the automated runs, and when each computer last sent its
/// transcripts.
struct SessionsSettings: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        Form {
            Section {
                Toggle(isOn: settings.device(\.showAutomations)) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(SettingsCopy.string("settings.sessions.automations"))
                        Text(SettingsCopy.string("settings.sessions.automations.detail"))
                            .font(.hub.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                }
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.sessions.automations.footer"))
            }

            Section {
                SettingsLoadState(state: settings.overview, rows: 2) { Task { await settings.refreshOverview() } }
                if let machines = settings.sources?.sessions?.machines {
                    if machines.isEmpty {
                        Text(SettingsCopy.string("settings.sessions.uploads.empty"))
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                    ForEach(machines) { machine in
                        SettingsUploadRow(machine: machine)
                    }
                } else if settings.overview.value != nil {
                    Text(SettingsCopy.string("settings.sessions.uploads.empty"))
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            } header: {
                Text(SettingsCopy.string("settings.sessions.uploads"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.sessions.uploads.footer"))
            }

            SessionsRemoteSettingsSection()
            SessionWorkersSettingsSection()
        }
        .task { await settings.refreshOverview() }
    }
}

/// "mac · envoyé il y a 5 min", with a dot that turns amber after a day without upload.
struct SettingsUploadRow: View {
    let machine: SessionUploads.Machine
    static let quietAfter: TimeInterval = 24 * 3600

    var body: some View {
        let now = HubClock.now
        HStack(spacing: Spacing.m) {
            SettingsGlyphColumn {
                Image(systemName: machine.machine == "windows" ? "pc" : "laptopcomputer")
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            .accessibilityHidden(true)
            Text(SettingsCopy.machine(machine.machine))
                .font(.hub.rowTitle)
            Spacer(minLength: Spacing.s)
            Circle()
                .fill(tone(now: now))
                .frame(width: HubSize.dot, height: HubSize.dot)
                .accessibilityHidden(true)
            Text(text(now: now))
                .font(.hub.rowContext)
                .foregroundStyle(Color.hub.rowSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func text(now: Date) -> String {
        guard let at = machine.lastUploadAt else { return SettingsCopy.string("settings.sessions.uploads.never") }
        return SettingsCopy.string("settings.sessions.uploads.sent \(RelativeAge().ago(at, now: now))")
    }

    private func tone(now: Date) -> Color {
        guard let at = machine.lastUploadAt else { return .secondary }
        return now.timeIntervalSince(at) > Self.quietAfter ? .hub.statusPending : .hub.statusOk
    }
}

#Preview("Repas") {
    NavigationStack { SettingsRootView(route: .section(.meals)) }
        .previewEnvironment()
}

#Preview("Sessions") {
    NavigationStack { SettingsRootView(route: .section(.sessions)) }
        .previewEnvironment()
}

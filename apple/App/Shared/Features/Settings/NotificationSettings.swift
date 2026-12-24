import HubCore
import HubDesign
import SwiftUI
import UserNotifications

/// Notifications: one switch per kind of DESIGN §11.1, the Azure DevOps titles, the badge. The
/// switches are this device's: they travel with its push registration, which is asked again
/// after each change (`SettingsStore.pushSync`).
struct NotificationSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(SettingsStore.self) private var settings
    @Environment(DevicesStore.self) private var devices
    @Environment(AppLock.self) private var lock
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var authorization: UNAuthorizationStatus?

    private static let proAll: [PushCategory] = [
        .prAttention, .prComment, .prReady, .prFinal, .reviewRequested, .runFailed, .deployWaiting, .issueUpdated,
        .handoffNew, .handoffNeedsYou, .handoffDone,
    ]
    private static let everydayAll: [PushCategory] = [.chatReply, .chatProposal, .reminderDue, .mealEstimated]
    @Environment(HubCapabilities.self) private var capabilities

    /// The hub keeps this device's rules for the pushes of sessions (hub-api.md §11.3): its own
    /// section then holds the switch for what needs the user, in place of the one category.
    private var hasSessionRules: Bool {
        capabilities.offers(HubFeature.sessionsAlerts) && model.overview.sessionAlerts != nil
    }

    /// The deployments' switch only while the hub lists them; a session's prompts only while
    /// the hub lets the app talk to sessions (and has no rules of its own for them).
    private var pro: [PushCategory] {
        Self.proAll.filter { $0 != .deployWaiting || capabilities.reviewsDeployments }
            + (capabilities.offers(HubFeature.sessionsRemote) && !hasSessionRules ? [.sessionPrompt] : [])
    }

    /// The chat's switches only while the hub serves the chat, the connected tools' only while it
    /// has them.
    private var everyday: [PushCategory] {
        Self.everydayAll.filter { capabilities.offers(HubFeature.chat) || ($0 != .chatReply && $0 != .chatProposal) }
            + (capabilities.offers(HubFeature.mcpServer) ? [.toolRequest] : [])
    }

    var body: some View {
        Form {
            if let notice {
                Section { notice }
            }

            Section {
                ForEach(pro, id: \.self) { category in
                    toggle(category)
                }
            } header: {
                Label(CommonCopy.string("scope.pro"), systemImage: "briefcase.fill")
            }

            if let rules = model.overview.sessionAlerts?.rules, hasSessionRules {
                sessionRulesSection(rules)
            }

            Section {
                ForEach(everyday, id: \.self) { category in
                    toggle(category)
                }
            } header: {
                Text(SettingsCopy.string("settings.notifications.everyday"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.notifications.everyday.footer"))
            }

            if model.overview.readsSynced {
                needsYouSections
            }

            Section {
                Toggle(isOn: workBinding) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(SettingsCopy.string("settings.notifications.work"))
                        Text(SettingsCopy.string("settings.notifications.work.detail"))
                            .font(.hub.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                }
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.notifications.work.footer"))
            }

            Section {
                Picker(SettingsCopy.string("settings.notifications.badge"), selection: settings.preference(\.badge)) {
                    ForEach(BadgeCount.allCases, id: \.self) { value in
                        Text(SettingsCopy.badge(value)).tag(value)
                    }
                }
                .settingsChoiceStyle()
            } header: {
                SettingsMacHidden(SettingsCopy.string("settings.notifications.badge"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.notifications.badge.footer"))
            }
        }
        .task {
            settings.connect(model.notifications)
            await readAuthorization()
        }
        .task { await model.overview.loadNeedsYouSettings() }
        .task {
            if capabilities.offers(HubFeature.sessionsAlerts) { await model.overview.loadSessionAlerts() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await readAuthorization() } }
        }
    }

    // MARK: Sessions (hub-api.md §11.3): this device's rules

    /// A switch per kind (needs you, done, failed or stopped), "only when I'm away from the
    /// computer" and "not for the session I'm looking at", kept by the hub for this device. The
    /// needs-you switch is also the category's, so a device that had turned prompts off stays off.
    private func sessionRulesSection(_ rules: SessionAlertRules) -> some View {
        let prompts = settings.category(.sessionPrompt)
        return Section {
            sessionSwitch("settings.notifications.sessions.needs_you", isOn: Binding {
                rules.needsYou && prompts.wrappedValue
            } set: { on in
                prompts.wrappedValue = on
                Task { await setRules(SessionAlertsUpdate(needsYou: on), "settings.notifications.sessions.needs_you") }
            })
            sessionSwitch("settings.notifications.sessions.done", isOn: ruleBinding(\.done, rules) { SessionAlertsUpdate(done: $0) })
            sessionSwitch("settings.notifications.sessions.failed", isOn: ruleBinding(\.failed, rules) { SessionAlertsUpdate(failed: $0) })
            sessionSwitch("settings.notifications.sessions.only_away", isOn: ruleBinding(\.onlyAway, rules) { SessionAlertsUpdate(onlyAway: $0) })
            sessionSwitch(
                "settings.notifications.sessions.skip_viewed", isOn: ruleBinding(\.skipViewed, rules) { SessionAlertsUpdate(skipViewed: $0) })
        } header: {
            Text(SettingsCopy.string("settings.notifications.sessions.header"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.notifications.sessions.footer"))
        }
    }

    private func sessionSwitch(_ key: String.LocalizationValue, isOn: Binding<Bool>) -> some View {
        Toggle(SettingsCopy.string(key), isOn: isOn)
    }

    private func ruleBinding(
        _ keyPath: KeyPath<SessionAlertRules, Bool>, _ rules: SessionAlertRules, _ update: @escaping (Bool) -> SessionAlertsUpdate
    ) -> Binding<Bool> {
        Binding {
            rules[keyPath: keyPath]
        } set: { on in
            Task { await setRules(update(on), "settings.notifications.sessions.header") }
        }
    }

    private func setRules(_ update: SessionAlertsUpdate, _ label: String.LocalizationValue) async {
        await model.overview.setSessionAlerts(update, label: SettingsCopy.string(label))
    }

    // MARK: "Needs you" (hub-api.md §5.1): what every device shares

    /// The repositories and computers muted from a row of Aujourd'hui, each with "Réactiver",
    /// then one sound per kind of notification, both kept on the hub for every device.
    @ViewBuilder
    private var needsYouSections: some View {
        let shared = model.overview.needsYouSettings
        Section {
            let muted = (shared?.mutedRepos ?? []).map { MutedSource(name: $0, isRepo: true) }
                + (shared?.mutedMachines ?? []).map { MutedSource(name: $0, isRepo: false) }
            if muted.isEmpty {
                Text(SettingsCopy.string("settings.notifications.muted.none"))
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(muted) { entry in
                HStack {
                    Label {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(entry.name)
                            Text(SettingsCopy.string(entry.isRepo ? "settings.notifications.muted.repo" : "settings.notifications.muted.machine"))
                                .font(.hub.footnote)
                                .foregroundStyle(Color.hub.rowSecondary)
                        }
                    } icon: {
                        Image(systemName: entry.isRepo ? "folder" : "desktopcomputer")
                    }
                    Spacer()
                    Button(SettingsCopy.string("settings.notifications.unmute")) {
                        Task {
                            if entry.isRepo {
                                await model.overview.setMuted(repo: entry.name, false)
                            } else {
                                await model.overview.setMuted(machine: entry.name, false)
                            }
                        }
                    }
                    .accessibilityLabel(SettingsCopy.string("settings.notifications.unmute \(entry.name)"))
                }
            }
        } header: {
            Text(SettingsCopy.string("settings.notifications.needs_you"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.notifications.needs_you.footer"))
        }

        if let shared {
            Section {
                ForEach(pro + everyday, id: \.self) { category in
                    Picker(SettingsCopy.category(category), selection: soundBinding(category, in: shared)) {
                        Text(SettingsCopy.string("settings.notifications.sound.default")).tag(NotificationSound.default)
                        Text(SettingsCopy.string("settings.notifications.sound.none")).tag(NotificationSound.none)
                    }
                }
            } header: {
                Text(SettingsCopy.string("settings.notifications.sounds"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.notifications.sounds.footer"))
            }
        }
    }

    private func soundBinding(_ category: PushCategory, in shared: NeedsYouSettings) -> Binding<NotificationSound> {
        Binding {
            shared.sound(for: category)
        } set: { sound in
            Task { await model.overview.setSound(sound, for: category) }
        }
    }

    private func toggle(_ category: PushCategory) -> some View {
        Toggle(isOn: settings.category(category)) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(SettingsCopy.category(category))
                Text(SettingsCopy.detail(category))
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
        }
    }

    /// Showing Azure DevOps titles moves Azure DevOps out of the locked space: asked for the owner first.
    private var workBinding: Binding<Bool> {
        let binding = settings.preference(\.hideWorkTitles)
        return Binding {
            binding.wrappedValue
        } set: { value in
            Task {
                guard await lock.unlock() else { return }
                binding.wrappedValue = value
            }
        }
    }

    private var notice: SettingsNotice? {
        switch authorization {
        case .denied?:
            return SettingsNotice(
                symbol: "bell.slash.fill", tone: .hub.statusAttention, text: SettingsCopy.string("settings.notifications.denied"),
                action: (SettingsCopy.string("settings.notifications.open_system"), { if let url = SettingsLinks.notifications { openURL(url) } }))
        case .notDetermined?:
            return SettingsNotice(
                symbol: "bell.badge", tone: .hub.tint, text: SettingsCopy.string("settings.notifications.not_asked"),
                action: (SettingsCopy.string("settings.notifications.allow"), { Task { await askAuthorization() } }))
        case nil:
            return nil
        default:
            let registered = SettingsDemo.has(.unregistered, model: model) ? false : devices.me?.push.registered
            guard registered == false else { return nil }
            return SettingsNotice(
                symbol: "antenna.radiowaves.left.and.right.slash", tone: .hub.statusPending,
                text: SettingsCopy.string("settings.notifications.not_registered"),
                action: (SettingsCopy.string("settings.notifications.register"), { model.notifications.registerForRemoteNotifications() }))
        }
    }

    private func readAuthorization() async {
        if let demo = SettingsDemo.authorization(model: model) {
            authorization = demo
            return
        }
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// The system's question through `Notifications`, then the registration that brings the
    /// device token and `PUT /devices/me/push`.
    private func askAuthorization() async {
        if await model.notifications.requestAuthorization() {
            model.notifications.registerForRemoteNotifications()
        }
        await readAuthorization()
    }
}

/// A repository or a computer whose pushes are muted.
private struct MutedSource: Identifiable {
    let name: String
    let isRepo: Bool

    var id: String { (isRepo ? "repo:" : "machine:") + name }
}

/// A group header shown on iPhone only: on Mac the control's own label already says it.
struct SettingsMacHidden: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        #if os(iOS)
        Text(text)
        #endif
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .section(.notifications)) }
        .previewEnvironment()
}

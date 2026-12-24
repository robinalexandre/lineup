import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Réglages › Assistant › Discussion principale: the chats where the assistant writes by itself
/// and asks its questions (`/main-channels`). Each configured one is a switch, several may be on,
/// the last one on stays on; the others the hub knows are greyed with what they need. Nothing
/// shows while the hub does not offer it or has a single chat configured.
/// The form holding it loads `state` (`load`): an empty section never runs a `.task` of its own.
struct MainChannelsSection: View {
    @Binding var state: MainChannels?
    @Environment(AppModel.self) private var model

    var body: some View {
        if let state, state.hasChoice, model.capabilities.offers(.mainChannels) {
            MainChannelsList(
                state: state, assistant: model.capabilities.assistantName,
                turn: { channel, on in Task { await turn(channel, on: on) } })
        }
    }

    /// The hub's main chats; `nil` when it has none to choose from. A hub that lists its
    /// features and leaves this one out is not asked.
    static func load(model: AppModel) async -> MainChannels? {
        guard !model.capabilities.isTurnedOff(.mainChannels) else { return nil }
        return try? await model.repository.client.send(Routes.MainChannels.get())
    }

    private func turn(_ channel: MainChannel, on: Bool) async {
        guard let before = state else { return }
        let wanted = before.turning(channel.id, on: on)
        await model.repository.mutate(
            channel.label, Routes.MainChannels.set(wanted.main), queues: false,
            apply: { state = wanted }, rollback: { state = before }, settle: { state = $0 },
            reason: { Self.message(for: $0) })
    }

    static func message(for error: APIError) -> String {
        switch error {
        case .invalid: SettingsCopy.string("settings.main_channels.refused")
        case .notFound, .disabled: SettingsCopy.string("settings.main_channels.off")
        default: ErrorCopy.message(for: error.settingsErrorCase())
        }
    }
}

/// The section itself, drawn from a state: what the snapshots render.
struct MainChannelsList: View {
    let state: MainChannels
    let assistant: String
    let turn: (MainChannel, Bool) -> Void

    var body: some View {
        Section {
            ForEach(state.channels) { channel in
                if channel.configured {
                    let locked = state.isLastOn(channel)
                    Toggle(isOn: Binding(get: { channel.main }, set: { turn(channel, $0) })) {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(channel.label)
                            if locked {
                                Text(SettingsCopy.string("settings.main_channels.last_one"))
                                    .font(.hub.footnote)
                                    .foregroundStyle(Color.hub.rowSecondary)
                            }
                            if let problem = Self.problemText(channel.problem) {
                                Text(problem)
                                    .font(.hub.footnote)
                                    .foregroundStyle(Color.hub.statusAttentionText)
                                    .accessibilityIdentifier("main-channel.\(channel.id).problem")
                            }
                        }
                    }
                    .disabled(locked)
                    .accessibilityHint(locked ? SettingsCopy.string("settings.main_channels.last_one") : "")
                    .accessibilityIdentifier("main-channel.\(channel.id)")
                } else {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(channel.label)
                            .foregroundStyle(Color.hub.rowSecondary)
                        Text(SettingsCopy.string("settings.main_channels.not_configured"))
                            .font(.hub.footnote)
                            .foregroundStyle(.tertiary)
                        if let missing = channel.missing {
                            Text(missing)
                                .font(.hub.footnote)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("main-channel.\(channel.id)")
                }
            }
        } header: {
            Text(SettingsCopy.string("settings.main_channels.title"))
        } footer: {
            SettingsFooter(SettingsCopy.string("settings.main_channels.footer \(assistant)"))
        }
    }

    /// What went wrong with the chat and what to do; nothing for a state this app does not know.
    static func problemText(_ problem: ChannelProblem?) -> String? {
        switch problem?.state {
        case .stuck: SettingsCopy.string("settings.main_channels.problem.stuck")
        case .relink: SettingsCopy.string("settings.main_channels.problem.relink")
        case .failed: SettingsCopy.string("settings.main_channels.problem.failed")
        case .unknown, nil: nil
        }
    }
}

#Preview {
    Form {
        MainChannelsList(
            state: MainChannels(channels: [
                MainChannel(id: "lineup", label: "Lineup", configured: true, main: true),
                MainChannel(id: "whatsapp", label: "WhatsApp", configured: true, main: false),
                MainChannel(id: "telegram", label: "Telegram", configured: false, main: false, missing: "Il faut TELEGRAM_BOT_TOKEN sur le serveur."),
            ]),
            assistant: "Sam", turn: { _, _ in })
    }
    .formStyle(.grouped)
}

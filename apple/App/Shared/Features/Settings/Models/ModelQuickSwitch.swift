import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The model that answers, picked by the chat's composer (hub-api.md §36): shown while the hub
/// offers `models` and two at least can be picked (the server's own drops out once turned off);
/// an older hub answers `404` and nothing shows. The
/// change applies from the next message on.
struct ModelQuickSwitch: View {
    @Environment(AppModel.self) private var app
    @State private var models: ModelsModel?

    var body: some View {
        Group {
            if let models, let page = models.page, page.hasChoice {
                Menu {
                    Picker(ModelsCopy.string("models.switcher.label"), selection: selection(models, page)) {
                        ForEach(page.choices) { entry in
                            Text(entry.label).tag(entry.id)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: Spacing.xxs) {
                        Image(systemName: "cpu")
                            .accessibilityHidden(true)
                        Text(page.activeModel?.label ?? "")
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .accessibilityHidden(true)
                    }
                    .font(.hub.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!models.working.isEmpty)
                .accessibilityLabel(ModelsCopy.string("models.switcher.label"))
                .accessibilityValue(page.activeModel?.label ?? "")
                .accessibilityIdentifier("chat.model-switch")
            }
        }
        .task(id: app.capabilities.offers(.models)) {
            guard app.capabilities.offers(.models), !app.capabilities.isTurnedOff(.models) else {
                models = nil
                return
            }
            let models = models ?? ModelsModel(client: app.repository.client)
            self.models = models
            await models.load()
        }
    }

    private func selection(_ models: ModelsModel, _ page: ModelsPage) -> Binding<String> {
        Binding(
            get: { page.active },
            set: { id in
                guard id != page.active, let target = page.choices.first(where: { $0.id == id }) else { return }
                Task {
                    if let failure = await models.pick(target) {
                        app.toasts.show(
                            ToastItem(
                                ModelsCopy.message(failure) ?? ModelsCopy.string("models.switcher.failed"),
                                symbol: "exclamationmark.triangle.fill", symbolColor: .hub.statusAttention))
                    } else {
                        app.toasts.show(
                            ToastItem(ModelsCopy.string("models.picked \(target.label)"), symbol: "checkmark.circle", symbolColor: .hub.statusOk))
                    }
                }
            })
    }
}

import HubCore
import HubDesign
import SwiftUI

/// A webhook's address and secret, the one time the hub gives the secret: each with Copy, and
/// the plain warning that it will not be shown again.
struct WebhookSecretView: View {
    let url: String?
    let secret: String
    let done: () -> Void
    @State private var copied: String?

    var body: some View {
        Form {
            Section {
                SettingsNotice(
                    symbol: "exclamationmark.triangle.fill", tone: .hub.statusPending,
                    text: AutomationsCopy.string("automations.secret.once"))
            }
            if let url {
                Section {
                    value(url, copyLabel: AutomationsCopy.string("automations.secret.copy.url"))
                } header: {
                    Text(AutomationsCopy.string("automations.secret.url"))
                }
            }
            Section {
                value(secret, copyLabel: AutomationsCopy.string("automations.secret.copy.secret"))
            } header: {
                Text(AutomationsCopy.string("automations.secret.secret"))
            } footer: {
                SettingsFooter(AutomationsCopy.string("automations.secret.footer"))
            }
        }
        .settingsForm()
        .navigationTitle(AutomationsCopy.string("automations.secret.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(CommonCopy.done, action: done)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .interactiveDismissDisabled()
    }

    private func value(_ text: String, copyLabel: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Text(verbatim: text)
                .font(.hub.rowContext.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Clipboard.copy(text)
                copied = text
            } label: {
                Label(copied == text ? CommonCopy.copied : CommonCopy.copy, systemImage: copied == text ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(copyLabel)
        }
    }
}

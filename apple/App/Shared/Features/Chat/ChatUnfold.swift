import HubDesign
import SwiftUI

extension EnvironmentValues {
    /// Called just before something folds or unfolds in the thread, which then keeps its place
    /// (`ChatScreen`).
    @Entry var holdThread: (@MainActor () -> Void)?
}

/// What the chat folds behind "Voir le détail": an action's exact line, a job's report.
struct ChatUnfold<Content: View>: View {
    /// What it details, for VoiceOver: several can follow each other.
    let about: String
    let content: Content
    @State private var isOpen: Bool
    @Environment(\.holdThread) private var holdThread

    init(about: String, startsOpen: Bool = false, @ViewBuilder content: () -> Content) {
        self.about = about
        self.content = content()
        _isOpen = State(initialValue: startsOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Button {
                // Not animated: a height that moves under the thread moves the thread.
                holdThread?()
                isOpen.toggle()
            } label: {
                Label(
                    ChatCopy.string(isOpen ? "chat.card.detail.hide" : "chat.card.detail"),
                    systemImage: isOpen ? "chevron.down" : "chevron.right"
                )
                .font(.hub.footnote)
                .frame(minHeight: HubSize.touchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityValue(ChatCopy.string(isOpen ? "chat.detail.unfolded" : "chat.detail.folded"))
            .accessibilityHint(about)
            .accessibilityIdentifier("ProposalDetail")
            if isOpen { content }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

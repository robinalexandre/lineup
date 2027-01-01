import HubCore
import HubDesign
import SwiftUI

#if os(iOS)
    import UIKit
#endif

/// What the screen in front of the user shows, for a message written from the chat opened over
/// it (API §20.10). A screen declares its item and its state (a filter, a day, a selection)
/// with `screenContext(type:id:title:state:)`; one that declares nothing is known by its name
/// alone. Only references leave the device, and from a
/// sensitive screen nothing but its name (`ChatScreenContext.nameOnly`).
@MainActor
@Observable
final class ScreenContextBoard {
    static let shared = ScreenContextBoard()

    /// What a screen shows: the item open on it and the state that matters.
    struct Declared: Equatable, Sendable {
        var item: ChatScreenContext.Item?
        var state: [String: ChatScreenContext.Value] = [:]

        var isEmpty: Bool { item == nil && state.isEmpty }
    }

    private(set) var declared: Declared?
    private var owner: UUID?

    func declare(_ declared: Declared, by owner: UUID) {
        self.declared = declared
        self.owner = owner
    }

    func withdraw(_ owner: UUID) {
        guard self.owner == owner else { return }
        declared = nil
        self.owner = nil
    }

    func context(screen: String) -> ChatScreenContext {
        ChatScreenContext(screen: screen, item: declared?.item, state: declared?.state ?? [:])
    }
}

private struct ScreenContextModifier: ViewModifier {
    let declared: ScreenContextBoard.Declared
    @State private var owner = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { update() }
            .onChange(of: declared) { update() }
            .onDisappear { ScreenContextBoard.shared.withdraw(owner) }
    }

    private func update() {
        if declared.isEmpty {
            ScreenContextBoard.shared.withdraw(owner)
        } else {
            ScreenContextBoard.shared.declare(declared, by: owner)
        }
    }
}

extension View {
    /// Declares what this screen shows, for as long as it is on screen: its item (none
    /// without an `id`) and its state.
    func screenContext(
        type: String, id: String?, title: String? = nil, state: [String: ChatScreenContext.Value] = [:]
    ) -> some View {
        modifier(
            ScreenContextModifier(
                declared: ScreenContextBoard.Declared(
                    item: id.map { ChatScreenContext.Item(type: type, id: $0, title: title) }, state: state)))
    }
}

/// The screen the chat was opened over: what a message sent from there carries, and the words
/// of the composer's chip.
struct AttachedScreen: Equatable, Sendable {
    var context: ChatScreenContext
    /// The screen's title as the app shows it; empty when it has none.
    var title: String

    /// The screen, then the item's title; "this screen" when neither has words.
    var label: String {
        let words = [title, context.item?.title ?? ""].filter { !$0.isEmpty }
        return words.isEmpty ? ChatCopy.string("chat.context.screen") : words.joined(separator: " · ")
    }
}

extension EnvironmentValues {
    /// Set in the chat opened over another screen; nil in the chat's own screen.
    @Entry var chatOverScreen: AttachedScreen? = nil
}

/// The assistant's face over every screen of a root view, and the chat it opens over the page
/// on a tap: a sheet, with the same thread and cards as the chat's own screen. Not on the
/// chat's own screen, which keeps the face in its thread.
struct FaceOverScreens: ViewModifier {
    @Environment(HubCapabilities.self) private var capabilities
    /// The name of the screen shown now, and its title.
    let screen: String
    let title: String
    let atChat: Bool
    @State private var attached: AttachedScreen?
    @State private var typing = false

    #if os(iOS)
        /// Clear of the navigation bar's buttons and of the tab bar.
        private let topRoom: CGFloat = 52
        private let bottomRoom: CGFloat = 64
    #else
        private let topRoom: CGFloat = 0
        private let bottomRoom: CGFloat = 0
    #endif

    func body(content: Content) -> some View {
        content
            .overlay {
                if capabilities.offers(Place.chat), !atChat, !typing {
                    FloatingFace(
                        expression: FaceExpression.shown(
                            activity: FaceActivity(recording: false, working: false, progress: nil), said: nil),
                        onOpen: {
                            attached = AttachedScreen(
                                context: ScreenContextBoard.shared.context(screen: screen), title: title)
                        }
                    )
                    .padding(.top, topRoom)
                    .padding(.bottom, bottomRoom)
                }
            }
            .sheet(isPresented: Binding { attached != nil } set: { if !$0 { attached = nil } }) {
                if let attached {
                    ChatOverScreen(attached: attached)
                }
            }
            #if os(iOS)
                // The keyboard is up: the face leaves the field being typed in alone.
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                    typing = true
                }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                    typing = false
                }
            #endif
    }
}

private struct ChatOverScreen: View {
    let attached: AttachedScreen
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ChatRootView(route: .thread)
                .environment(\.chatOverScreen, attached)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(ChatCopy.string("chat.panel.close")) { dismiss() }
                            .accessibilityIdentifier("Chat.panel.close")
                    }
                }
        }
        #if os(macOS)
            .frame(minWidth: 460, idealWidth: 520, minHeight: 560, idealHeight: 680)
        #else
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        #endif
    }
}

/// Above the composer in the chat opened over a screen: what is attached, and the button that
/// takes it off before sending.
struct ScreenChip: View {
    let label: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "paperclip")
                .accessibilityHidden(true)
            Text(ChatCopy.text("chat.context.attached \(label)"))
                .lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ChatCopy.string("chat.context.remove"))
            .accessibilityIdentifier("Chat.context.remove")
        }
        .font(.hub.footnote)
        .foregroundStyle(.secondary)
        .padding(.leading, Spacing.s)
        .background(.quaternary, in: Capsule())
        .accessibilityIdentifier("Chat.context")
    }
}

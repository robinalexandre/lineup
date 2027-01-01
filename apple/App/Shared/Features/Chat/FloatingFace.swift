import HubCore
import HubDesign
import SwiftUI

/// The assistant's face, larger, floating over the thread: dragged anywhere in it, hidden with
/// its button and brought back from the chat's toolbar (`ShowFaceButton`). Where it sits and
/// whether it is hidden are kept on the device. It is laid over the thread alone, so it never
/// reaches the title or the composer, and only the portrait itself takes a touch. With `onOpen`
/// (`FaceOverScreens`: the face over every other screen) a tap opens the chat over the page,
/// a drag never does, and a small button at the edge brings a hidden face back.
struct FloatingFace: View {
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(FloatingFace.hiddenKey) private var hidden = false
    @AppStorage("chat.face.x") private var x = FacePlace.corner.x
    @AppStorage("chat.face.y") private var y = FacePlace.corner.y
    @State private var drag: CGSize?
    /// What the face shows now (`FaceExpression.shown`).
    let expression: String
    /// Over another screen than the chat: what a tap on the portrait does.
    var onOpen: (() -> Void)?

    static let hiddenKey = "chat.face.hidden"
    #if os(iOS)
        private let size: CGFloat = 84
    #else
        private let size: CGFloat = 112
    #endif
    private let margin: CGFloat = Spacing.m

    var body: some View {
        if let face = capabilities.assistantFace, !hidden {
            GeometryReader { geometry in
                let room = CGSize(
                    width: max(geometry.size.width - size - 2 * margin, 1),
                    height: max(geometry.size.height - size - 2 * margin, 1))
                let spot = place(in: room)
                portrait(face)
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .global)
                            .onChanged { drag = $0.translation }
                            .onEnded { value in
                                let dropped = moved(by: value.translation, in: room)
                                x = dropped.x
                                y = dropped.y
                                drag = nil
                            }
                    )
                    .position(
                        x: margin + size / 2 + spot.x * room.width,
                        y: margin + size / 2 + spot.y * room.height
                    )
                    .animation(reduceMotion || drag != nil ? nil : .easeOut(duration: 0.18), value: spot)
            }
        } else if onOpen != nil, capabilities.assistantFace != nil {
            ShowFaceButton()
                .labelStyle(.iconOnly)
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .padding(Spacing.s)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }

    private func place(in room: CGSize) -> FacePlace {
        moved(by: drag ?? .zero, in: room)
    }

    private func moved(by translation: CGSize, in room: CGSize) -> FacePlace {
        FacePlace(x: x, y: y).moved(
            byWidth: translation.width, height: translation.height, roomWidth: room.width, roomHeight: room.height)
    }

    private func portrait(_ face: String) -> some View {
        AssistantAvatar(
            name: capabilities.assistantName, image: face, size: size, looks: capabilities.assistantExpressions,
            motions: capabilities.assistantExpressionMotions,
            expression: expression
        )
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .modifier(OpensChat(onOpen: onOpen))
        .overlay(alignment: .topTrailing) {
            Button {
                hidden = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 24)
                    .background(.regularMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ChatCopy.string("chat.face.hide"))
            .accessibilityIdentifier("Chat.face.hide")
        }
        .contextMenu {
            Button(ChatCopy.string("chat.face.hide"), systemImage: "eye.slash") { hidden = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ChatCopy.string("chat.face.portrait"))
        .accessibilityHint(ChatCopy.string("chat.face.hint"))
        .accessibilityIdentifier("Chat.face")
    }
}

/// A tap on the portrait opens the chat, for the face over another screen only.
private struct OpensChat: ViewModifier {
    let onOpen: (() -> Void)?

    func body(content: Content) -> some View {
        if let onOpen {
            content
                .onTapGesture(perform: onOpen)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: Text(ChatCopy.string("chat.face.open")), onOpen)
        } else {
            content
        }
    }
}

/// In the chat's toolbar, and at the edge of every other screen, while the portrait is hidden:
/// brings it back where it was.
struct ShowFaceButton: View {
    @AppStorage(FloatingFace.hiddenKey) private var hidden = false

    var body: some View {
        Button {
            hidden = false
        } label: {
            Label(ChatCopy.string("chat.face.show"), systemImage: "person.crop.circle")
        }
        .accessibilityIdentifier("Chat.face.show")
    }
}

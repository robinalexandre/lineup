import AppIntents
import HubCore
import HubDesign
import SwiftUI
import WidgetKit

/// "Assistant" (DESIGN §11.3): the assistant's name over "Question" and "Vocal", each one tap
/// from the chat, the keyboard up or a voice message recording. A widget can neither take text
/// nor use the microphone, so both open the app. Anywhere else opens the chat.
public struct AssistantWidgetView: View {
    let model: AssistantWidgetModel
    let family: WidgetFamily

    public init(model: AssistantWidgetModel, family: WidgetFamily) {
        self.model = model
        self.family = family
    }

    public var body: some View {
        Group {
            if model.availability != .ready {
                WidgetUnavailableView(availability: model.availability, family: family)
            } else {
                switch family {
                #if os(iOS)
                case .accessoryCircular: circular
                case .accessoryRectangular: rectangular
                #endif
                case .systemSmall: small
                default: medium
                }
            }
        }
        .widgetURL(HubLinks.chat)
        .widgetTypeCap(family)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            header
            tile(.question)
            tile(.voice)
        }
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            header
            HStack(spacing: Spacing.m) {
                tile(.question)
                tile(.voice)
            }
        }
    }

    private var header: some View {
        HStack(spacing: Spacing.s) {
            AssistantBadge(initial: model.initial)
            Text(model.heading)
                .font(.hub.cardTitle)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
    }

    private func tile(_ request: ChatRequest) -> some View {
        AssistantButton(request: request, name: model.spokenName) {
            Label(request.word, systemImage: request.symbol)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, Spacing.s)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .callToAction(in: .rect(cornerRadius: Radius.control), isProminent: request == .question)
        }
    }

    #if os(iOS)
    /// One target only: the question. The voice message has its Lock Screen control.
    private var circular: some View {
        AssistantButton(request: .question, name: model.spokenName) {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: ChatRequest.question.symbol)
                    .font(.title2.weight(.semibold))
                    .widgetAccentable()
            }
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(model.heading)
                .font(.headline)
                .lineLimit(1)
                .widgetAccentable()
            HStack(spacing: Spacing.s) {
                ForEach(ChatRequest.allCases, id: \.self) { request in
                    AssistantButton(request: request, name: model.spokenName) {
                        Image(systemName: request.symbol)
                            .font(.headline)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.quaternary, in: .capsule)
                    }
                }
            }
        }
    }
    #endif
}

/// A button that opens the chat on `request`; its plain label in a snapshot.
struct AssistantButton<Label: View>: View {
    let request: ChatRequest
    let name: String
    @ViewBuilder let label: Label
    @Environment(\.widgetSnapshot) private var snapshot

    var body: some View {
        if snapshot {
            label
        } else {
            button
                .buttonStyle(.plain)
                .accessibilityLabel(request.spoken(name))
        }
    }

    @ViewBuilder private var button: some View {
        switch request {
        case .question: Button(intent: WriteToAssistantIntent()) { label }
        case .voice: Button(intent: TalkToAssistantIntent()) { label }
        }
    }
}

/// The assistant's face: its picture once there is one to give, until then its initial on the
/// tint, or the sparkles without a name.
struct AssistantBadge: View {
    let initial: String?
    var picture: Image?
    @ScaledMetric(relativeTo: .headline) private var size: CGFloat = 28

    var body: some View {
        Group {
            if let picture {
                picture
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(.circle)
            } else {
                face
                    .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                    .frame(width: size, height: size)
                    .callToAction(in: .circle)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var face: some View {
        if let initial {
            Text(initial)
        } else {
            Image(systemName: "sparkles")
        }
    }
}

extension ChatRequest {
    var symbol: String {
        switch self {
        case .question: "text.bubble.fill"
        case .voice: "mic.fill"
        }
    }

    var word: String {
        switch self {
        case .question: WidgetCopy.string("widgets.assistant.question")
        case .voice: WidgetCopy.string("widgets.assistant.voice")
        }
    }

    func spoken(_ name: String) -> String {
        switch self {
        case .question: WidgetCopy.string("widgets.assistant.question.label \(name)")
        case .voice: WidgetCopy.string("widgets.assistant.voice.label \(name)")
        }
    }
}

import AppIntents
import Foundation
import HubAPI
import HubCore
import SwiftUI

#if canImport(UIKit)
    import UIKit
#elseif canImport(CoreGraphics)
    import CoreGraphics
#endif

/// "Dis Siri, demande à Lineup…": a message to the assistant in the app's chat, from Siri,
/// Shortcuts, Spotlight or the Action button, on the iPhone, the iPad and the Mac. Siri asks
/// what to say when the phrase did not, waits a little for the reply and says it; a reply that
/// takes longer comes in Lineup. Actions waiting for the user's go are never approved by voice:
/// Siri says they are there and offers to open the chat on their card.
public struct AskAssistantIntent: AppIntent {
    public static let title: LocalizedStringResource = "Envoyer un message à l’assistant"
    public static let description = IntentDescription("Écris à l’assistant dans la discussion de Lineup, et entends sa réponse.")
    public static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    /// Sending works from the Lock Screen, hands-free; on a locked device Siri never says the
    /// reply, and the hub lets that turn write nothing without a tap (`isLocked`, §20.3).
    public static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Message")
    public var text: String?

    public init() {}

    public init(text: String) {
        self.text = text
    }

    public static var parameterSummary: some ParameterSummary {
        Summary("Envoyer \(\.$text) à l’assistant")
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let runtime = IntentRuntime.current()
        guard runtime.isConnected else { throw IntentFailure.unpaired }
        try runtime.require(.chat)
        let name = AssistantName.saved
        var words = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if words.isEmpty {
            words = try await $text.requestValue(IntentDialog(stringLiteral: WidgetCopy.string("widgets.ask.prompt \(name)")))
                ?? ""
        }
        guard !words.isEmpty else {
            throw $text.needsValueError(IntentDialog(stringLiteral: WidgetCopy.string("widgets.ask.prompt \(name)")))
        }
        let label = WidgetCopy.string("widgets.ask.outbox \(name)")
        let ask = ChatAsk(client: runtime.repository.client) { message throws(APIError) in
            switch try await runtime.write(Routes.Chat.send(message, idempotencyKey: UUID().uuidString.lowercased()), label: label) {
            case .sent(let sent): sent
            case .pending: nil
            }
        }
        let locked = await Self.isLocked()
        let outcome: ChatAsk.Outcome
        do {
            outcome = try await ask.run(words, locked: locked)
        } catch {
            throw IntentFailure.unavailable
        }
        let said = AskAssistantSpeech(outcome: outcome, name: name)
        if case .replied(let reply) = outcome, reply.waiting > 0 {
            // Never approved by voice: the card is opened, and the user taps there.
            do {
                try await continueInForeground(IntentDialog(stringLiteral: said.dialog + "\n" + WidgetCopy.string("widgets.ask.open")))
                PendingLink.post(HubLinks.chat)
            } catch {}
        }
        return .result(dialog: IntentDialog(stringLiteral: said.dialog)) {
            AskAssistantSnippet(name: name, text: said.snippet)
        }
    }

    /// A locked device: whoever holds it may send, never hear what comes back.
    static func isLocked() async -> Bool {
        #if canImport(UIKit)
            return await MainActor.run { !UIApplication.shared.isProtectedDataAvailable }
        #elseif canImport(CoreGraphics)
            let session = CGSessionCopyCurrentDictionary() as? [String: Any]
            return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
        #else
            return false
        #endif
    }
}

/// What Siri says and shows for an outcome, worked out apart so it can be tested.
public struct AskAssistantSpeech: Sendable, Equatable {
    public var dialog: String
    public var snippet: String?

    public init(outcome: ChatAsk.Outcome, name: String) {
        switch outcome {
        case .sentLocked:
            dialog = WidgetCopy.string("widgets.ask.locked")
            snippet = nil
        case .queued:
            dialog = WidgetCopy.string("widgets.ask.queued")
            snippet = nil
        case .later:
            dialog = WidgetCopy.string("widgets.ask.later \(name)")
            snippet = nil
        case .failed:
            dialog = WidgetCopy.string("widgets.ask.failed")
            snippet = nil
        case .replied(let reply):
            var lines: [String] = []
            lines.append(reply.text.isEmpty ? WidgetCopy.string("widgets.ask.later \(name)") : reply.text)
            if reply.waiting == 1 {
                lines.append(WidgetCopy.string("widgets.ask.waiting.one"))
            } else if reply.waiting > 1 {
                lines.append(WidgetCopy.string("widgets.ask.waiting.many \(reply.waiting)"))
            }
            dialog = lines.joined(separator: "\n")
            snippet = reply.text.isEmpty ? nil : reply.text
        }
    }
}

/// The reply under Siri: the assistant's name and what it said.
struct AskAssistantSnippet: View {
    let name: String
    let text: String?

    var body: some View {
        if let text {
            VStack(alignment: .leading, spacing: 6) {
                Label(name, systemImage: "sparkles")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(text)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }
}

/// The control "Parler à l’assistant" (Control Center, the Action button, the Lock Screen) and
/// "Vocal" of the assistant widget: opens the chat with a voice message already recording.
public struct TalkToAssistantIntent: AppIntent {
    public static let title: LocalizedStringResource = "Parler à l’assistant"
    public static let description = IntentDescription("Ouvre la discussion de Lineup, micro ouvert.")
    public static let isDiscoverable = false
    public static let supportedModes: IntentModes = .foreground(.immediate)

    public init() {}

    public func perform() async throws -> some IntentResult {
        ChatRequest.post(.voice)
        return PendingLink.open(HubLinks.chat)
    }
}

/// "Question" of the assistant widget: opens the chat with the keyboard up.
public struct WriteToAssistantIntent: AppIntent {
    public static let title: LocalizedStringResource = "Écrire à l’assistant"
    public static let description = IntentDescription("Ouvre la discussion de Lineup, clavier ouvert.")
    public static let isDiscoverable = false
    public static let supportedModes: IntentModes = .foreground(.immediate)

    public init() {}

    public func perform() async throws -> some IntentResult {
        ChatRequest.post(.question)
        return PendingLink.open(HubLinks.chat)
    }
}

/// Opens the app's chat (a notification, a suggestion, Siri after a reply with a card).
public struct OpenChatIntent: AppIntent {
    public static let title: LocalizedStringResource = "Ouvrir la discussion"
    public static let isDiscoverable = false
    public static let supportedModes: IntentModes = .foreground(.immediate)

    public init() {}

    public func perform() async throws -> some IntentResult {
        PendingLink.open(HubLinks.chat)
    }
}

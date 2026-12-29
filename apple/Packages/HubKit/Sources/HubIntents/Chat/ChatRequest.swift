import Foundation
import HubStore

/// What the assistant widget, the control or the Action button asked the chat for: the keyboard
/// up, or a voice message recording. Kept apart from the link on purpose, so no link (a message,
/// a web page) can turn the microphone on: only an intent of the app, through the App Group,
/// within a few seconds.
public enum ChatRequest: String, Sendable, CaseIterable {
    case question
    case voice

    private static let key = "lineup.chat-request"
    private static let dateKey = "lineup.chat-request.at"
    private static let lifetime: TimeInterval = 30

    public static var appGroup: UserDefaults? { UserDefaults(suiteName: StorageLocation.appGroup) }

    public static func post(_ request: ChatRequest, at now: Date = Date(), in defaults: UserDefaults? = appGroup) {
        defaults?.set(request.rawValue, forKey: key)
        defaults?.set(now, forKey: dateKey)
    }

    /// What was asked for just now, left in place until `clear()`.
    public static func pending(at now: Date = Date(), in defaults: UserDefaults? = appGroup) -> ChatRequest? {
        guard let defaults, let request = defaults.string(forKey: key).flatMap(ChatRequest.init(rawValue:)),
            let at = defaults.object(forKey: dateKey) as? Date, now >= at, now.timeIntervalSince(at) < lifetime
        else { return nil }
        return request
    }

    public static func clear(in defaults: UserDefaults? = appGroup) {
        defaults?.removeObject(forKey: key)
        defaults?.removeObject(forKey: dateKey)
    }

    /// What the chat does about a request.
    public enum Answer: Sendable, Hashable {
        case write
        case record
        /// The hub has not said yet whether it understands voice messages.
        case wait
        /// It does not: say so, with the keyboard up.
        case voiceUnavailable
    }

    /// `hearsVoice` is nil until the hub has answered.
    public func answer(hearsVoice: Bool?) -> Answer {
        switch (self, hearsVoice) {
        case (.question, _): .write
        case (.voice, true?): .record
        case (.voice, false?): .voiceUnavailable
        case (.voice, nil): .wait
        }
    }
}

import AppIntents
import Foundation
import HubCore
import HubStore

/// The `hub://` links (DESIGN §3.6) the widgets, controls, intents and Spotlight open.
///
/// `today`, `newReminder` (`hub://reminders?new=1&space=…`), `newTimer` (`hub://timers?new=<s>`)
/// and `sessionSearch` (`hub://sessions?q=…`) are not in DESIGN §3.6 yet: the shell's
/// `DeepLink` has to learn them (A7, named in A19's report). Until it does they open the app.
public enum HubLinks {
    public static func pullRequest(_ id: String) -> URL { link("pr/\(segment(id))") }
    public static func run(_ id: String) -> URL { link("run/\(segment(id))") }
    public static func issue(_ id: String) -> URL { link("issue/\(segment(id))") }
    public static func reminder(_ id: String) -> URL { link("reminder/\(segment(id))") }
    public static func handoff(_ id: String) -> URL { link("handoff/\(segment(id))") }
    public static func session(_ id: String) -> URL { link("session/\(segment(id))") }
    public static func guide(_ id: String) -> URL { link("guide/\(segment(id))") }
    public static func workout(guideID: String, session: Int) -> URL { link("workout/\(segment(guideID))/\(session)") }
    public static var timers: URL { link("timers") }
    /// The app's chat with the assistant.
    public static var chat: URL { link("chat") }
    public static var today: URL { link("today") }

    public enum Capture: String, Sendable {
        case photo, text
    }

    public static func meals(_ day: LocalDay, new capture: Capture? = nil) -> URL {
        var path = "meals/\(day)"
        if let capture { path += "?new=\(capture.rawValue)" }
        return link(path)
    }

    /// Not `hub://reminder/new`, which reads as the reminder whose id is "new".
    public static func newReminder(space: Space?) -> URL {
        link("reminders?new=1" + (space.map { "&space=\($0.rawValue)" } ?? ""))
    }

    public static func newTimer(seconds: Int) -> URL { link("timers?new=\(max(1, seconds))") }

    public static func sessionSearch(_ query: String) -> URL {
        var components = URLComponents()
        components.scheme = "hub"
        components.host = "sessions"
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        return components.url ?? link("sessions")
    }

    /// The row of an overview: the resource it points to.
    public static func item(_ item: AttentionItem) -> URL {
        switch item.kind {
        case .pr, .review: pullRequest(item.itemID)
        case .build: run(item.itemID)
        case .issue: issue(item.itemID)
        case .reminder: reminder(item.itemID)
        case .handoff: handoff(item.itemID)
        case .prompt: item.sessionID.map(session) ?? today
        case .terminal: session(item.sessionID ?? item.itemID)
        case .deployment: link("deployment/\(segment(item.itemID))")
        case .tool: link("tools")
        case .task, .channel, .unknown: today
        }
    }

    private static func link(_ path: String) -> URL {
        URL(string: "hub://\(path)") ?? URL(string: "hub://today")!
    }

    private static func segment(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? id
    }
}

/// "Parler à l’assistant" asked for a voice message: the chat opens recording. Kept apart from
/// the link on purpose, so no link (a message, a web page) can turn the microphone on: only
/// the control or the Action button, through this flag, within a few seconds.
public enum VoiceRequest {
    private static let key = "lineup.voice-request.at"
    private static let lifetime: TimeInterval = 30

    private static var defaults: UserDefaults? { UserDefaults(suiteName: StorageLocation.appGroup) }

    public static func post(at now: Date = Date()) {
        defaults?.set(now, forKey: key)
    }

    /// Whether a recording was asked for just now; answers once.
    public static func take(at now: Date = Date()) -> Bool {
        guard let defaults, let at = defaults.object(forKey: key) as? Date else { return false }
        defaults.removeObject(forKey: key)
        return now.timeIntervalSince(at) < lifetime && now >= at
    }
}

/// How every opening intent hands its link to the app, from whichever process runs it.
///
/// `OpenURLIntent` is documented for universal links, and a custom scheme returned from the
/// widget extension's process (the controls) is known to be refused. So the opening intents
/// run in the foreground (`supportedModes = .foreground(.immediate)`: the system launches the
/// app first) and leave their link here, in the App Group, announced with `didPost` in the
/// process that ran them. The shell (A7) calls `take()` on activation and on `didPost`, and
/// routes the link as it routes `onOpenURL`.
public enum PendingLink {
    public static let didPost = Notification.Name("lineup.pending-link")

    private static let key = "lineup.pending-link"
    private static let dateKey = "lineup.pending-link.at"
    /// A link not taken within this delay is stale: the app was not the one opened.
    private static let lifetime: TimeInterval = 120

    private static var defaults: UserDefaults? { UserDefaults(suiteName: StorageLocation.appGroup) }

    public static func post(_ url: URL, at now: Date = Date()) {
        defaults?.set(url.absoluteString, forKey: key)
        defaults?.set(now, forKey: dateKey)
        NotificationCenter.default.post(name: didPost, object: nil, userInfo: ["url": url])
    }

    /// The link to open, once; nil when there is none or it is stale.
    public static func take(at now: Date = Date()) -> URL? {
        guard let defaults, let string = defaults.string(forKey: key) else { return nil }
        let postedAt = defaults.object(forKey: dateKey) as? Date ?? .distantPast
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: dateKey)
        guard now.timeIntervalSince(postedAt) < lifetime else { return nil }
        return URL(string: string)
    }

    /// The result of an opening intent's `perform()`.
    static func open(_ url: URL) -> IntentResultContainer<Never, Never, Never, Never> {
        post(url)
        return .result()
    }
}

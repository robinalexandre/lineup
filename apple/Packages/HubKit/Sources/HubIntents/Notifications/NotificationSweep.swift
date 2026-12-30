import Foundation
import HubAPI
import HubCore

/// The lists a silent push can name in `changed`, one per store of the app.
public enum RefreshedList: String, CaseIterable, Sendable {
    case dev, reminders, handoffs, tasks, sessions, guides, logs, meals
    case knowledge = "kb"
    /// A feature was turned off or on from another device: `GET /about` again (hub-api.md §2.5).
    case features
    /// The assistant's name or face was changed on another device: `GET /about` again (hub-api.md §44).
    case about
    /// Today's "Needs you" changed: a row opened on another device, a prompt raised or
    /// answered, a mute (hub-api.md §5.1). Every silent push reads the overview again; this
    /// also refreshes the sidebar's counts.
    case overview
}

extension SilentRefresh {
    /// The lists to fetch again, once each, in the push's order; a name the app does not know is
    /// skipped.
    public var lists: [RefreshedList] {
        var seen = Set<RefreshedList>()
        return changed.compactMap(RefreshedList.init(rawValue:)).filter { seen.insert($0).inserted }
    }
}

extension PushKind {
    /// The list a button on this kind of item changes.
    public var refreshedList: RefreshedList? {
        switch attentionKind {
        case .pr, .review, .build, .issue: .dev
        case .reminder: .reminders
        case .handoff: .handoffs
        default: nil
        }
    }
}

/// A notification shown in the Notification Center, as the sweeps read it.
public struct DeliveredNotification: Sendable {
    public var identifier: String
    public var payload: PushPayload?
    /// The system category (`aps.category`, or the one the service extension set).
    public var category: String
    /// The hub's `hub.thread`: `chat` on every push about the conversation (hub-api.md §20.7).
    public var thread: String?

    public init(identifier: String, userInfo: [AnyHashable: Any], category: String = "") {
        self.identifier = identifier
        payload = PushPayload(userInfo: userInfo)
        self.category = category
        thread = (userInfo["hub"] as? [String: Any])?["thread"] as? String
    }

    /// A push about the conversation: marked by the hub, or of a chat kind (an older hub's, a
    /// relayed one). A local notification the app posted (a reply that could not go) is not one.
    public var isChat: Bool {
        guard !identifier.hasPrefix(NotificationSweep.localPrefix) else { return false }
        if thread == NotificationSweep.chatThread || payload?.kind.isChat == true { return true }
        return PushKind(rawValue: category)?.isChat ?? false
    }
}

public enum NotificationSweep {
    /// `hub.thread` on the conversation's pushes.
    public static let chatThread = "chat"
    /// The identifiers of the notifications the app posts itself about a failed button.
    public static let localPrefix = "failure:"

    /// The delivered notifications about the conversation, and only those: opening the chat
    /// has shown what they said.
    public static func chat(in delivered: [DeliveredNotification]) -> [String] {
        delivered.filter(\.isChat).map(\.identifier)
    }

    /// The delivered notifications a silent push's `cleared` names (`n_…`).
    public static func cleared(_ notificationIDs: Set<String>, in delivered: [DeliveredNotification]) -> [String] {
        guard !notificationIDs.isEmpty else { return [] }
        return delivered.filter { $0.payload.map { notificationIDs.contains($0.notificationID) } ?? false }.map(\.identifier)
    }

    /// The delivered notifications that open one of `links`: the items now on screen.
    public static func opening(_ links: Set<URL>, in delivered: [DeliveredNotification]) -> [String] {
        guard !links.isEmpty else { return [] }
        return delivered.filter { $0.payload?.openURL.map(links.contains) ?? false }.map(\.identifier)
    }
}

extension PushPayload {
    /// A Azure DevOps push carries neither `id` nor `url`, so nothing on the Lock Screen names the item:
    /// they come from `GET /notifications/{n}`. Its text is never shown here, so a device that
    /// hides Azure DevOps titles still hides them.
    public func resolved(using client: any HubClientProtocol) async throws(APIError) -> PushPayload {
        guard id == nil else { return self }
        return resolved(with: try await client.send(Routes.notification(notificationID)))
    }

    public func resolved(with text: NotificationText) -> PushPayload {
        PushPayload(notificationID: notificationID, kind: text.kind, id: text.id, space: text.space, url: text.url ?? url)
    }
}

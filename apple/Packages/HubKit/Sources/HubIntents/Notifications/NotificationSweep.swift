import Foundation
import HubAPI
import HubCore

/// The lists a silent push can name in `changed`, one per store of the app.
public enum RefreshedList: String, CaseIterable, Sendable {
    case dev, reminders, handoffs, tasks, sessions, guides, logs, meals
    case knowledge = "kb"
    /// A feature was turned off or on from another device: `GET /about` again (hub-api.md §2.5).
    case features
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

    public init(identifier: String, userInfo: [AnyHashable: Any]) {
        self.identifier = identifier
        payload = PushPayload(userInfo: userInfo)
    }
}

public enum NotificationSweep {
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

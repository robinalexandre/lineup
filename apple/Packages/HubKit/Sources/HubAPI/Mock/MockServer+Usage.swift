import Foundation
import HubCore

// Usage analytics (§35): a small, fixed week of use, so the summary screen has something to show;
// the retention and "Effacer" work, events posted are checked as the hub checks them and dropped.
extension MockServer {
    func usageRoute(_ request: MockRequest, parts: [String]) throws(APIError) -> MockResponse {
        switch (request.method, parts.joined(separator: "/")) {
        case ("GET", "usage/settings"):
            return .json(usageSettings())

        case ("PUT", "usage/settings"):
            let change = try request.decode(UsageSettingsChange.self)
            guard UsageSettings.defaultOptions.contains(change.retentionDays) else {
                throw .invalid(field: "retention_days", detail: "retention_days must be one of 7, 30, 90, 180, 365.")
            }
            db.usageRetentionDays = change.retentionDays
            return .json(usageSettings())

        case ("POST", "usage/events"):
            let batch = try request.decode(UsageEventBatch.self)
            guard !batch.events.isEmpty, batch.events.count <= UsageSettings.defaultBatch else {
                throw .invalid(field: "events", detail: "events is a list of 1 to \(UsageSettings.defaultBatch) events.")
            }
            for event in batch.events where UsageName.slug(event.name) != event.name {
                throw .invalid(field: "name", detail: "name must be a short name: lowercase letters, digits, _ and . only.")
            }
            return .json(UsageStored(stored: batch.events.count))

        case ("GET", "usage/summary"):
            let days = Int(request.query["days"]?.last ?? "") ?? 30
            guard UsageSummary.windows.contains(days) else {
                throw .invalid(field: "days", detail: "days must be one of 7, 30, 90.")
            }
            return .json(db.usageCleared ? UsageSummary(days: days) : usageSummary(days: days))

        case ("DELETE", "usage"):
            db.usageCleared = true
            return .noContent

        default:
            throw .notFound
        }
    }

    private func usageSettings() -> UsageSettings {
        UsageSettings(
            retentionDays: db.usageRetentionDays, events: db.usageCleared ? 0 : 412,
            since: db.usageCleared ? nil : db.clock.now.addingTimeInterval(-9 * 86_400))
    }

    private func usageSummary(days: Int) -> UsageSummary {
        let scale = Double(days) / 30
        func rows(_ counts: [(String, Int)]) -> [UsageCount] {
            counts.map { UsageCount(name: $0.0, count: max(Int((Double($0.1) * scale).rounded()), 1)) }
        }
        return UsageSummary(
            days: days, events: Int(412 * scale), firstEventAt: db.clock.now.addingTimeInterval(-9 * 86_400),
            screens: UsageRanking(
                most: rows([("today", 140), ("reminders.list", 62), ("sessions.list", 48), ("dev.list", 31)]),
                least: rows([("watches.list", 1), ("settings.section.data", 2), ("night.dreams", 3)])),
            actions: UsageRanking(
                most: rows([("reminder.done", 34), ("pull_request.ack", 12)]),
                least: rows([("pull_request.merge", 1), ("handoff.cancel", 1)])),
            slow: [
                UsageSlow(name: "api.sessions", count: Int(9 * scale) + 1, medianMs: 1900, p90Ms: 3100, maxMs: 4200),
                UsageSlow(name: "api.dev", count: Int(4 * scale) + 1, medianMs: 1700, p90Ms: 2400, maxMs: 2600),
            ],
            notifications: [
                UsageNotification(name: "pr.attention", opened: Int(11 * scale) + 1, followed: Int(9 * scale) + 1),
                UsageNotification(name: "reminder.due", opened: Int(7 * scale) + 1, followed: Int(3 * scale) + 1),
            ])
    }
}

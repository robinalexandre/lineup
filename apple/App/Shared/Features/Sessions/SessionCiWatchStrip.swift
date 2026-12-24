import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// A session's PR news above its transcript (hub-api.md §8.14): the CI and review events as
/// lines, and the per-session switch that fixes failed checks by itself, at most N times. It
/// sits above the messages, never in the composer.
struct SessionCiWatchStrip: View {
    let sessionID: String

    @Environment(SessionsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @State private var state: CiWatchState?
    @State private var expanded = false
    @State private var busy = false

    private static let shown = 6

    var body: some View {
        Group {
            if let state, !(state.events.isEmpty && !state.watch.enabled && !state.watch.hasOpenPR) {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        expanded.toggle()
                    } label: {
                        head(state)
                    }
                    .buttonStyle(.plain)
                    if expanded {
                        ForEach(Array(state.events.suffix(expanded ? state.events.count : Self.shown))) { event in
                            Text(Self.line(event))
                                .font(.hub.meta)
                                .foregroundStyle(Self.isBad(event) ? Color.red : Color.secondary)
                                .padding(.horizontal, Spacing.l)
                                .padding(.vertical, 2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    switchRow(state.watch)
                }
                .frame(maxWidth: HubSize.readingWidth + 2 * Spacing.l)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(SessionsCopy.string("sessions.ciwatch.label")))
            }
        }
        .task(id: sessionID) { state = await store.ciWatch(sessionID) }
    }

    private func head(_ state: CiWatchState) -> some View {
        HStack(spacing: Spacing.s) {
            Text(SessionsCopy.string("sessions.ciwatch.label"))
                .font(.hub.rowTitle)
            Text(state.events.last.map(Self.line) ?? SessionsCopy.string("sessions.ciwatch.empty"))
                .font(.hub.meta)
                .foregroundStyle(Color.hub.rowSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.down")
                .font(.hub.meta)
                .foregroundStyle(Color.hub.rowSecondary)
                .rotationEffect(.degrees(expanded ? 180 : 0))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .contentShape(Rectangle())
    }

    private func switchRow(_ watch: CiWatch) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(
                SessionsCopy.string("sessions.ciwatch.switch \(watch.maxAttempts)"),
                isOn: Binding(get: { watch.enabled }, set: { change($0, watch) })
            )
            .disabled(busy || (!watch.enabled && !watch.hasOpenPR))
            Text(footnote(watch))
                .font(.hub.meta)
                .foregroundStyle(Color.hub.rowSecondary)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.xs)
    }

    private func footnote(_ watch: CiWatch) -> String {
        if watch.enabled {
            return SessionsCopy.string("sessions.ciwatch.attempts \(watch.attempts) \(watch.maxAttempts)")
        }
        if let reason = watch.stopped {
            return Self.line(CiWatchEvent(id: 0, kind: "auto_stop", reason: reason))
        }
        return watch.hasOpenPR
            ? SessionsCopy.string("sessions.ciwatch.note") : SessionsCopy.string("sessions.ciwatch.noOpenPr")
    }

    private func change(_ on: Bool, _ watch: CiWatch) {
        busy = true
        Task {
            defer { busy = false }
            do {
                state = try await store.setCiWatch(sessionID, enabled: on, maxAttempts: watch.maxAttempts)
            } catch {
                let code = (error as? APIError)?.code ?? ""
                let text = code == "not_your_pr" ? SessionsCopy.string("sessions.ciwatch.refused") : code
                toasts.show(ToastItem(text, symbol: "exclamationmark.triangle", duration: 4))
            }
        }
    }

    // MARK: Words

    static func isBad(_ event: CiWatchEvent) -> Bool {
        ["check_failed", "conflict", "auto_stop"].contains(event.kind)
    }

    /// The line of an event, in the app's own words; the host's names are shown as text.
    static func line(_ event: CiWatchEvent) -> String {
        let name = event.check ?? ""
        switch event.kind {
        case "check_failed": return SessionsCopy.string("sessions.ciwatch.event.check_failed \(name)")
        case "checks_passed": return SessionsCopy.string("sessions.ciwatch.event.checks_passed")
        case "conflict": return SessionsCopy.string("sessions.ciwatch.event.conflict")
        case "merged": return SessionsCopy.string("sessions.ciwatch.event.merged")
        case "closed": return SessionsCopy.string("sessions.ciwatch.event.closed")
        case "review":
            let who = event.author ?? ""
            switch event.verdict {
            case "approved": return SessionsCopy.string("sessions.ciwatch.event.approved \(who)")
            case "changes_requested": return SessionsCopy.string("sessions.ciwatch.event.changes_requested \(who)")
            default: return SessionsCopy.string("sessions.ciwatch.event.commented \(event.count ?? 1)")
            }
        case "auto_send":
            return SessionsCopy.string(
                "sessions.ciwatch.event.auto_send \(name) \(event.attempt ?? 0) \(event.maxAttempts ?? 0)")
        case "auto_stop":
            let reason = event.reason ?? ""
            let why = SessionsCopy.named("sessions.ciwatch.stop.\(reason)")
            return SessionsCopy.string("sessions.ciwatch.event.auto_stop \(why)")
        default: return event.kind
        }
    }
}

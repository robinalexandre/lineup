import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The ports a session's programs listen on, above its transcript (hub-api.md §8.15): the page's
/// program's name and port ("node · localhost:3000"), "Open" at the address the user set on that computer (never through
/// the hub), and "Stop" after a confirmation. It shows nothing while the computer reports none.
struct SessionDevServersStrip: View {
    let sessionID: String

    @Environment(SessionsStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.openURL) private var openURL
    @State private var found: SessionDevServers?
    @State private var stopping: DevServer?

    private static let every: Duration = .seconds(10)

    var body: some View {
        Group {
            if let found, !found.servers.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    ForEach(found.servers) { server in row(server) }
                }
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.xs)
                .frame(maxWidth: HubSize.readingWidth + 2 * Spacing.l, alignment: .leading)
                .frame(maxWidth: .infinity)
                .background(.bar)
                .overlay(alignment: .bottom) { Divider() }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(SessionsCopy.string("sessions.devservers.label")))
            }
        }
        .task(id: sessionID) {
            while !Task.isCancelled {
                found = await store.devServers(sessionID)
                try? await Task.sleep(for: Self.every)
            }
        }
        .confirmationDialog(
            stopping.map { Self.confirmation(port: $0.port) } ?? "",
            isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } }),
            titleVisibility: .visible
        ) {
            Button(SessionsCopy.string("sessions.devservers.stop"), role: .destructive) {
                if let server = stopping { stop(server) }
            }
        }
    }

    private func row(_ server: DevServer) -> some View {
        HStack(spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: 0) {
                Text([server.process, "localhost:\(server.port)"].compactMap { $0 }.joined(separator: " · "))
                    .font(.hub.meta)
                    .lineLimit(1)
                Text(detail(server))
                    .font(.hub.meta)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Spacing.s)
            if let url = server.url {
                Button(SessionsCopy.string("sessions.devservers.open")) { openURL(url) }
                    .font(.hub.meta)
            }
            Button(SessionsCopy.string("sessions.devservers.stop"), role: .destructive) { stopping = server }
                .font(.hub.meta)
                .disabled(server.isStopping)
        }
    }

    private func detail(_ server: DevServer) -> String {
        if let url = server.url { return url.absoluteString }
        let key = server.openBlocked == "local_only" ? "sessions.devservers.local" : "sessions.devservers.noAddress"
        return SessionsCopy.named(key)
    }

    private func stop(_ server: DevServer) {
        Task {
            do {
                try await store.stopDevServer(sessionID, port: server.port)
                found = await store.devServers(sessionID)
            } catch {
                toasts.show(
                    ToastItem(SessionsCopy.string("sessions.devservers.failed"), symbol: "exclamationmark.triangle", duration: 4))
            }
        }
    }

    static func confirmation(port: Int) -> String {
        String(format: SessionsCopy.string("sessions.devservers.confirm"), String(port))
    }
}

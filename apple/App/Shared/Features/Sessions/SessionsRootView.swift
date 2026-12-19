import SwiftUI

/// Sessions: list, search, transcript, outline, sub-agents (DESIGN §6.7).
struct SessionsRootView: View {
    let route: SessionsRoute

    var body: some View {
        switch route {
        case .list:
            SessionsScreen()
        case .search(let query):
            SessionsScreen(initialQuery: query)
        case .transcript(let id, let message):
            TranscriptScreen(target: .session(id, message: message))
        case .agent(let session, let agent):
            AgentTranscriptRoute(target: TranscriptTarget(sessionID: session, stream: agent))
        case .outline(let id):
            TranscriptOutlineRoute(sessionID: id)
        case .newSession:
            NewSessionSheet()
        case .newSessionFrom(let prefill):
            NewSessionSheet(prefill: prefill)
        case .rights(let id):
            SessionRightsScreen(sessionID: id)
        case .automations:
            AutomationsListScreen()
        case .automation(let id):
            AutomationDetailScreen(id: id)
        case .race(let id):
            RaceCompareScreen(raceID: id)
        case .races:
            RacesListScreen()
        case .changes(let id, let path):
            SessionChangesScreen(sessionID: id, focus: path)
        case .files(let id):
            SessionFilesScreen(sessionID: id)
        case .git(let id):
            SessionGitScreen(sessionID: id)
        }
    }
}

/// A sub-agent by its route, opened at the message a search hit left for it (the route itself
/// carries none).
private struct AgentTranscriptRoute: View {
    let target: TranscriptTarget
    @Environment(SessionsStore.self) private var store

    var body: some View {
        let anchored = store.selection(for: SessionsMacSelection.agentKey(target)) ?? target
        TranscriptScreen(target: anchored).id(anchored)
    }
}

#Preview("Sessions") {
    NavigationStack { SessionsRootView(route: .list) }
        .previewEnvironment()
}

#Preview("Sessions, dark") {
    NavigationStack { SessionsRootView(route: .list) }
        .previewEnvironment()
        .preferredColorScheme(.dark)
}

#Preview("Transcript") {
    NavigationStack { SessionsRootView(route: .transcript(id: "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f", message: nil)) }
        .previewEnvironment()
}

#Preview("Transcript, dark") {
    NavigationStack { SessionsRootView(route: .transcript(id: "3f2a9c1e-7b4d-4c2a-9e51-0a8b6c1d2e3f", message: 6)) }
        .previewEnvironment()
        .preferredColorScheme(.dark)
}

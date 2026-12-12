import Foundation
import HubCore

extension Routes.Dev {
    // The user's review notes pinned on a GitHub PR's files (hub-api.md §7.6, feature
    // `dev_pr_notes`). Nothing of them reaches GitHub; the unresolved ones go to the PR's session
    // through the draft's topic `notes`, on the user's tap only.

    /// The PR's notes, placed on its files at their head now.
    public static func notes(pr id: String) -> Endpoint<PullRequestNotes> {
        .get("/dev/prs/\(segment(id))/notes")
    }

    /// A note on lines of the files the app showed, at the head it read them at. One key per
    /// note: a retry after a lost answer adds it once.
    public static func addNote(pr id: String, _ note: NewPullRequestNote, idempotencyKey: String) -> Endpoint<PullRequestNoteResponse> {
        Endpoint.send(.post, "/dev/prs/\(segment(id))/notes", body: note, creating: true).idempotencyKey(idempotencyKey)
    }

    /// Its words, or whether it is resolved.
    public static func editNote(pr id: String, note noteID: String, _ edit: PullRequestNoteEdit) -> Endpoint<PullRequestNoteResponse> {
        .send(.put, "/dev/prs/\(segment(id))/notes/\(segment(noteID))", body: edit)
    }

    public static func deleteNote(pr id: String, note noteID: String) -> Endpoint<NoContent> {
        .send(.delete, "/dev/prs/\(segment(id))/notes/\(segment(noteID))")
    }

    /// The notes a message the user sent held (the draft's `notes`). Sends nothing.
    public static func notesSent(pr id: String, ids: [String]) -> Endpoint<PullRequestNotes> {
        .send(.post, "/dev/prs/\(segment(id))/notes/sent", body: PullRequestNotesSent(ids: ids))
    }
}

extension HubAbout {
    /// The hub keeps review notes on a GitHub PR's files: it lists `dev_pr_notes` with the
    /// files. An older hub, or one that lists no features, shows nothing of them.
    public var keepsPullRequestNotes: Bool {
        guard let features else { return false }
        return readsPullRequestFiles && features.contains(HubFeature.devPrNotes.rawValue)
    }

    /// Those notes can go to the PR's session as one message (topic `notes`).
    public var sendsPullRequestNotes: Bool { keepsPullRequestNotes && sendsDevToSessions }
}

import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Lier une PR" on a session (DESIGN §6.7, hub-api.md §8.8): one of the PRs the app already lists
/// in Dev, those of the session's repository first, or a number typed with its repository. The
/// sheet closes at once; the link shows on the session and a refusal comes back as a toast.
struct LinkPullRequestSheet: View {
    let session: SessionSummary

    @Environment(DevStore.self) private var dev
    @Environment(PrLinksStore.self) private var links
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var repo: String
    @State private var number = ""
    @State private var repoError: String?
    @State private var numberError: String?
    @FocusState private var focus: Field?

    private enum Field { case search, repo, number }

    init(session: SessionSummary) {
        self.session = session
        _repo = State(initialValue: Self.guessedRepo(session))
    }

    var body: some View {
        Form {
            Section {
                TextField(SessionsCopy.string("sessions.prlinks.search"), text: $search)
                    .focused($focus, equals: .search)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                if candidates.isEmpty {
                    Text(SessionsCopy.string(allCandidates.isEmpty ? "sessions.prlinks.none" : "sessions.prlinks.no_match"))
                        .font(.subheadline)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                ForEach(candidates, id: \.self) { pr in
                    Button {
                        link(pr)
                    } label: {
                        candidate(pr)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text(SessionsCopy.string("sessions.prlinks.pick"))
            }
            Section {
                TextField(SessionsCopy.string("sessions.prlinks.repo"), text: $repo, prompt: Text(SessionsCopy.string("sessions.prlinks.repo.prompt")))
                    .focused($focus, equals: .repo)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onChange(of: repo) { repoError = nil }
                if let repoError { problem(repoError) }
                TextField(SessionsCopy.string("sessions.prlinks.number"), text: $number)
                    .focused($focus, equals: .number)
                    .font(.body.monospacedDigit())
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .onChange(of: number) { numberError = nil }
                    .onSubmit(linkTyped)
                if let numberError { problem(numberError) }
                Button(SessionsCopy.string("sessions.prlinks.add"), systemImage: "link", action: linkTyped)
                    .disabled(number.isEmpty)
            } header: {
                Text(SessionsCopy.string("sessions.prlinks.typed"))
            } footer: {
                Text(SessionsCopy.string("sessions.prlinks.help"))
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SessionsCopy.string("sessions.prlinks.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(CommonCopy.cancel, systemImage: "xmark") { dismiss() }
                    #if os(macOS)
                    .labelStyle(.titleOnly)
                    #endif
            }
        }
        .task {
            let folder = (session.repo ?? "").lowercased()
            if repo.isEmpty, !folder.isEmpty, let guess = allCandidates.first(where: { $0.repoName == folder })?.repo { repo = guess }
        }
        .presentationDetents([.large])
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 540)
        #endif
    }

    // MARK: What the app lists

    /// The PRs of the dev activity, followed then recent, not linked yet.
    private var allCandidates: [PullRequestRef] {
        guard let activity = dev.activity else { return [] }
        let refs = activity.prs.map(PullRequestRef.init) + activity.recent.map(PullRequestRef.init)
        var seen = Set<String>()
        let fresh = refs.filter { ref in
            !session.prs.contains { $0.names(repo: ref.repo, number: ref.number) } && seen.insert(ref.id ?? "\(ref.repo ?? "")#\(ref.number)").inserted
        }
        let name = (session.repo ?? "").lowercased()
        let mine = fresh.filter { name.isEmpty ? false : $0.repoName == name }
        return mine + fresh.filter { !mine.contains($0) }
    }

    private var candidates: [PullRequestRef] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return Array(allCandidates.prefix(60)) }
        return allCandidates.filter { ref in
            let haystack = "\(ref.title ?? "") \(ref.repo ?? "") #\(ref.number)".lowercased()
            return words.allSatisfy(haystack.contains)
        }
        .prefix(60).map { $0 }
    }

    private func candidate(_ pr: PullRequestRef) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(pr.title ?? pr.label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(pr.title == nil ? (pr.status.map(Self.statusWord) ?? "") : "\(pr.label)\(pr.status.map { " · " + Self.statusWord($0) } ?? "")")
                .font(.footnote.monospaced())
                .foregroundStyle(Color.hub.rowSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(SessionsCopy.string("sessions.prlinks.add")))
    }

    private func problem(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(Color.hub.statusAttentionText)
    }

    static func statusWord(_ status: String) -> String {
        switch status {
        case "merged": DevCopy.status(.merged)
        case "closed": DevCopy.status(.closed)
        default: DevCopy.status(.open)
        }
    }

    /// The repository a typed number most likely means: the one of the session's latest PR, else
    /// (once the sheet is up) the owner and name of a listed PR whose repository is the session's folder.
    private static func guessedRepo(_ session: SessionSummary) -> String {
        session.prs.compactMap(\.repo).last ?? ""
    }

    // MARK: Writes

    private func link(_ pr: PullRequestRef) {
        let session = session
        Task { await links.link(pr, to: session) }
        dismiss()
    }

    private func linkTyped() {
        let trimmed = repo.trimmingCharacters(in: .whitespaces)
        repoError = PullRequestRef.isRepository(trimmed) ? nil : SessionsCopy.string("sessions.prlinks.error.repo")
        let value = Int(number.trimmingCharacters(in: .whitespaces).trimmingPrefix("#"))
        numberError = value.map { $0 > 0 && $0 <= 9_999_999 } == true ? nil : SessionsCopy.string("sessions.prlinks.error.number")
        guard repoError == nil, numberError == nil, let value else { return }
        if session.prs.contains(where: { $0.names(repo: trimmed, number: value) }) {
            numberError = SessionsCopy.string("sessions.prlinks.error.linked")
            return
        }
        link(PullRequestRef(repo: trimmed, number: value, url: "https://github.com/\(trimmed)/pull/\(value)"))
    }
}

extension PullRequestRef {
    /// The repository's name alone, lower case: how a session's folder names it.
    var repoName: String { (repo?.split(separator: "/").last.map(String.init) ?? "").lowercased() }
}

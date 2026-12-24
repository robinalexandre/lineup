import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Sessions" on a PR (DESIGN §6.3, hub-api.md §8.8), where the hub lets a PR be linked to a
/// session by hand: each session working on it with "Délier", and "Lier une session…". The link
/// and the unlink show at once; a refusal comes back as a toast.
struct PullRequestSessionsSection: View {
    let pr: PullRequest

    @Environment(SessionsStore.self) private var sessions
    @Environment(PrLinksStore.self) private var links
    @State private var isLinking = false

    private var ref: PullRequestRef { PullRequestRef(pr) }

    var body: some View {
        let listed = pr.sessions ?? []
        DetailSection(DevCopy.string("dev.sessions.section"), count: listed.isEmpty ? nil : listed.count) {
            if listed.isEmpty {
                Text(DevCopy.string("dev.sessions.empty"))
                    .font(.subheadline)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .padding(Spacing.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                CardRows(items: listed) { session in
                    row(session)
                }
            }
            Divider()
            Button {
                isLinking = true
            } label: {
                Label(DevCopy.string("dev.sessions.link"), systemImage: "link.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.hub.tint)
                    .padding(.horizontal, Spacing.cardPadding)
                    .padding(.vertical, Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $isLinking) {
            NavigationStack { LinkSessionSheet(pr: ref, linked: Set(listed.map(\.id))) }
        }
    }

    private func row(_ session: PRSession) -> some View {
        let title = session.title ?? SessionsCopy.string("sessions.session.untitled")
        return HStack(spacing: Spacing.m) {
            NavigationLink(value: Route.sessions(.transcript(id: session.id, message: nil))) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text([session.machine, session.branch].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Button(DevCopy.string("dev.sessions.unlink")) { unlink(session) }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.borderless)
                .tint(Color.hub.tint)
                .hubTouchTarget(width: false)
                .accessibilityLabel(DevCopy.string("dev.sessions.unlink_label \(title)"))
        }
        .contextMenu {
            Button(DevCopy.string("dev.sessions.unlink"), systemImage: "link.badge.minus") { unlink(session) }
        }
    }

    private func unlink(_ session: PRSession) {
        let summary = sessions.summary(session.id)
            ?? SessionSummary(id: session.id, machine: session.machine, branch: session.branch, title: session.title, open: session.open)
        let ref = ref
        Task { await links.unlink(ref, from: summary) }
    }
}

/// "Lier une session" on a PR: a recent session, those of the PR's repository first. The sheet
/// closes at once.
struct LinkSessionSheet: View {
    let pr: PullRequestRef
    let linked: Set<String>

    @Environment(SessionsStore.self) private var sessions
    @Environment(PrLinksStore.self) private var links
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        Form {
            Section {
                TextField(DevCopy.string("dev.sessions.search"), text: $search)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                if shown.isEmpty {
                    if sessions.state.value == nil, sessions.state.error == nil {
                        ForEach(0..<3, id: \.self) { SkeletonRow(seed: $0 + 1, density: .compact) }
                    } else {
                        Text(DevCopy.string(offered.isEmpty ? "dev.sessions.none" : "dev.sessions.no_match"))
                            .font(.subheadline)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                }
                ForEach(shown) { session in
                    Button {
                        link(session)
                    } label: {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(SessionsCopy.title(of: session))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text([session.place, session.branch, session.machine].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.footnote.monospaced())
                                .foregroundStyle(Color.hub.rowSecondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(DevCopy.string("dev.sessions.pick"))
            } footer: {
                Text(DevCopy.string("dev.sessions.help"))
            }
        }
        .formStyle(.grouped)
        .navigationTitle(DevCopy.string("dev.sessions.title"))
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
        .task { if sessions.state.value == nil { await sessions.refresh() } }
        .presentationDetents([.large])
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 480)
        #endif
    }

    /// The latest sessions not on the PR yet, those of its repository first.
    private var offered: [SessionSummary] {
        let all = (sessions.state.value?.sessions ?? []).filter { !linked.contains($0.id) }
        let name = pr.repoName
        let mine = all.filter { !name.isEmpty && ($0.repo ?? "").lowercased() == name }
        return mine + all.filter { session in !mine.contains { $0.id == session.id } }
    }

    private var shown: [SessionSummary] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return Array(offered.prefix(60)) }
        return offered.filter { session in
            let haystack = "\(SessionsCopy.title(of: session)) \(session.place ?? "") \(session.branch ?? "") \(session.machine)".lowercased()
            return words.allSatisfy(haystack.contains)
        }
        .prefix(60).map { $0 }
    }

    private func link(_ session: SessionSummary) {
        let pr = pr
        Task { await links.link(pr, to: session) }
        dismiss()
    }
}

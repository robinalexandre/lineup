import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Plusieurs points à envoyer" in a PR's detail (hub-api.md §8.5, topic `batch`, feature
/// `dev_batch_send`): its failed checks, the comments people wrote and its conflict, ticked, then
/// "Envoyer N à la session…" opens the usual message sheet. This list sends nothing: the hub
/// writes the one message and only the tap on that sheet sends it.
struct PullRequestBatchSection: View {
    let pr: PullRequest
    /// The news shown on the PR: where its comments come from.
    let news: [Change]

    @Environment(Router.self) private var router
    @State private var picked: Set<String> = []

    /// What the PR holds that can go to its session.
    struct Candidate: Identifiable, Hashable {
        let id: String
        let label: String
        let quote: String?
        let item: SessionMessageDraftRequest.Item
    }

    static func candidates(_ pr: PullRequest, news: [Change]) -> [Candidate] {
        var found = pr.failedChecks.map {
            Candidate(id: "ci:\($0.name)", label: DevCopy.string("dev.batch.ci \($0.name)"), quote: nil, item: .failedCheck($0.name))
        }
        for change in news where change.isHumanComment {
            let who = change.author ?? DevCopy.string("dev.change.someone")
            found.append(
                Candidate(
                    id: "comment:\(change.text)", label: DevCopy.string("dev.batch.comment \(who)"),
                    quote: change.excerpt, item: .comment(change)))
        }
        if pr.conflicts {
            found.append(
                Candidate(id: "conflict", label: DevCopy.string("dev.batch.conflict \(pr.target)"), quote: nil, item: .conflict))
        }
        return found
    }

    /// Shown where the hub batches, on a PR still open with at least two things to send.
    static func offers(_ pr: PullRequest, news: [Change]) -> Bool {
        HubCapabilities.batchingSessionMessages && !pr.status.isFinal && candidates(pr, news: news).count >= 2
    }

    var body: some View {
        let all = Self.candidates(pr, news: news)
        let chosen = all.filter { picked.contains($0.id) }
        let tooMany = chosen.count > SessionMessageDraftRequest.maxBatch
        DetailSection(DevCopy.string("dev.batch.title"), count: all.count) {
            VStack(alignment: .leading, spacing: 0) {
                Text(DevCopy.string("dev.batch.hint"))
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(Spacing.cardPadding)
                CardRows(items: all) { candidate in row(candidate) }
                Divider()
                HStack(spacing: Spacing.s) {
                    Button(DevCopy.string("dev.batch.send \(chosen.count)"), systemImage: "paperplane") {
                        router.open(.dev(.sendToSession(.batch(chosen.map(\.item), pr: pr.id))))
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(Color.hub.tint)
                    .disabled(chosen.count < 2 || tooMany)
                    if tooMany {
                        Text(DevCopy.string("dev.batch.too_many \(SessionMessageDraftRequest.maxBatch)"))
                            .font(.footnote)
                            .foregroundStyle(Color.hub.statusAttentionText)
                    }
                }
                .padding(Spacing.cardPadding)
            }
        }
    }

    private func row(_ candidate: Candidate) -> some View {
        let isPicked = picked.contains(candidate.id)
        return Button {
            if isPicked { picked.remove(candidate.id) } else { picked.insert(candidate.id) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isPicked ? Color.hub.tint : .secondary)
                    .frame(width: HubSize.statusGlyph)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(verbatim: candidate.label)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    if let quote = candidate.quote {
                        Text(verbatim: quote)
                            .font(.footnote)
                            .foregroundStyle(Color.hub.rowSecondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }
}

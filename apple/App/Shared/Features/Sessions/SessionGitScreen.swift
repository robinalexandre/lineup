import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// "Git" (DESIGN §6.7): what a session changed in its folder on its computer, read by its runner,
/// and the three writes that follow, "Commit…", "Push" and "Ouvrir une pull request…"
/// (hub-api.md §8.19, `sessions_git`). Every write opens a sheet that says the exact action,
/// carries what this screen read, and goes only on the user's confirmation; the hub needs a
/// trusted device and the computer's own switch (`git on`). A force push is its own, separate,
/// confirmed action and is never offered on `main`, `master`, `trunk` or `develop`.
struct SessionGitScreen: View {
    let sessionID: String

    @Environment(SessionGitStore.self) private var store
    @Environment(SessionsStore.self) private var sessions

    @State private var sheet: GitSheet?

    /// What a sheet shows and sends: the state as this screen read it when the sheet opened.
    struct GitSheet: Identifiable {
        enum Kind: String { case commit, push, force, pullRequest }

        let kind: Kind
        let state: SessionGitState
        /// The session's computer: where a message to the session goes.
        let machine: String
        var id: String { kind.rawValue }
    }

    private var loaded: Loadable<SessionGitAnswer> { store.answer(sessionID) }
    private var session: SessionSummary? { sessions.summary(sessionID) }
    private var machine: String { loaded.value?.machine ?? session?.machine ?? "" }

    var body: some View {
        DetailColumn {
            DetailHeader(
                title: SessionsCopy.string("sessions.git.title"), titleLanguage: nil,
                subtitle: session.map(SessionsCopy.title(of:)), subtitleMonospaced: false
            ) {
                if let state = loaded.value?.state {
                    if let branch = state.branch {
                        Chip(branch, symbol: "arrow.triangle.branch", tone: .neutral, size: .small, monospaced: true)
                    }
                    if state.ahead > 0 || state.behind > 0 {
                        Chip(SessionsCopy.string("sessions.git.ahead_behind \(state.ahead) \(state.behind)"), tone: .neutral, size: .small)
                    }
                    if !state.files.isEmpty {
                        Chip(DevCopy.string("dev.files.count \(state.files.count)"), symbol: "doc.on.doc", tone: .neutral, size: .small)
                    }
                }
            }
            content
        }
        .navigationTitle(SessionsCopy.string("sessions.git.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(SessionsCopy.string("sessions.git.refresh"), systemImage: "arrow.clockwise") {
                    Task { await store.refresh(session: sessionID) }
                }
                .disabled(store.isRefreshing(sessionID) || !canRefresh)
                .keyboardShortcut("r", modifiers: .command)
            }
        }
        .refreshable { await store.refresh(session: sessionID) }
        .task(id: sessionID) { await store.open(session: sessionID) }
        .sheet(item: $sheet) { item in
            NavigationStack {
                switch item.kind {
                case .commit: SessionGitCommitSheet(sessionID: sessionID, machine: item.machine, state: item.state)
                case .push: SessionGitPushSheet(sessionID: sessionID, machine: item.machine, state: item.state, force: false)
                case .force: SessionGitPushSheet(sessionID: sessionID, machine: item.machine, state: item.state, force: true)
                case .pullRequest: SessionGitPullRequestSheet(sessionID: sessionID, state: item.state)
                }
            }
        }
    }

    private var canRefresh: Bool {
        guard let runner = loaded.value?.runner else { return true }
        return runner != .needsUpdate
    }

    // MARK: States

    @ViewBuilder
    private var content: some View {
        switch loaded {
        case .empty:
            loading
        case .failed(let error, nil):
            failure(error)
        case .cached(let answer, _), .fresh(let answer, _), .failed(_, let answer?):
            status(answer)
            if let state = answer.state {
                folder(state, answer: answer)
            } else if answer.runner == .ready {
                EmptyState(
                    SessionsCopy.string("sessions.git.empty.none"), detail: SessionsCopy.string("sessions.git.empty.none.detail"),
                    symbol: "arrow.triangle.branch", actionTitle: SessionsCopy.string("sessions.git.refresh"), actionSymbol: "arrow.clockwise"
                ) { Task { await store.refresh(session: sessionID) } }
            }
        }
    }

    private var loading: some View {
        DetailSection(SessionsCopy.string("sessions.git.title")) {
            VStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { SkeletonRow(seed: $0, density: .compact) }
            }
            .padding(.horizontal, Spacing.cardPadding)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(SessionsCopy.string("sessions.git.loading"))
        }
    }

    @ViewBuilder
    private func failure(_ error: APIError) -> some View {
        if error == .notFound {
            EmptyState(SessionsCopy.string("sessions.git.unavailable"), symbol: "info.circle")
        } else {
            let errorCase = SessionsCopy.errorCase(error)
            EmptyState(
                ErrorCopy.message(for: errorCase), symbol: ErrorCopy.symbol(for: errorCase),
                actionTitle: CommonCopy.retry, actionSymbol: "arrow.clockwise"
            ) { Task { await store.open(session: sessionID) } }
        }
    }

    // MARK: The status card

    private func status(_ answer: SessionGitAnswer) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if let state = answer.state {
                if let upstream = state.upstream {
                    Label {
                        Text(verbatim: upstream).font(.hub.ref(.subheadline)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    } icon: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                } else if state.branch != nil {
                    Label(SessionsCopy.string("sessions.git.no_upstream"), systemImage: "arrow.up.arrow.down")
                        .font(.subheadline)
                }
                Label(Self.headLine(state, readAt: answer.readAt), systemImage: "number")
                    .font(.hub.ref(.footnote))
                    .foregroundStyle(Color.hub.rowSecondary)
                if let repo = state.repo {
                    Label {
                        Text(verbatim: repo).font(.hub.ref(.footnote)).lineLimit(1).truncationMode(.middle)
                    } icon: {
                        Image(systemName: "shippingbox")
                    }
                    .foregroundStyle(Color.hub.rowSecondary)
                }
            }
            if store.isRefreshing(sessionID) {
                HStack(spacing: Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text(SessionsCopy.string("sessions.git.reading")).font(.footnote).foregroundStyle(Color.hub.rowSecondary)
                }
            }
            if loaded.error?.isConnectivity == true {
                Label(SessionsCopy.string("sessions.git.offline_cached"), systemImage: "wifi.slash")
                    .font(.footnote)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(Self.notices(answer, failure: store.refreshFailure(sessionID)), id: \.self) { notice in
                Label(notice.text, systemImage: notice.symbol)
                    .font(.footnote)
                    .foregroundStyle(notice.isProblem ? Color.hub.statusAttentionText : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(Spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
    }

    static func headLine(_ state: SessionGitState, readAt: Date?) -> String {
        guard let readAt else { return SessionsCopy.string("sessions.git.head_only \(state.shortHead)") }
        let age = readAt.formatted(.relative(presentation: .named).locale(.hub))
        return SessionsCopy.string("sessions.git.head \(state.shortHead) \(age)")
    }

    struct Notice: Hashable {
        let text: String
        let symbol: String
        let isProblem: Bool
    }

    /// What is true about the runner, the computer's switch and the last refresh, each said once.
    static func notices(_ answer: SessionGitAnswer, failure: APIError?) -> [Notice] {
        var result: [Notice] = []
        switch answer.runner {
        case .needsUpdate:
            result.append(Notice(text: SessionsCopy.string("sessions.git.runner.needs_update"), symbol: "arrow.down.circle", isProblem: true))
        case .offline, .none:
            let key: String.LocalizationValue = answer.state == nil ? "sessions.git.runner.offline_empty" : "sessions.git.runner.offline"
            result.append(Notice(text: SessionsCopy.string(key), symbol: "desktopcomputer.trianglebadge.exclamationmark", isProblem: true))
        case .ready, .unknown:
            break
        }
        let runnerSaid = !result.isEmpty
        if answer.runner == .ready, answer.writes == .off {
            result.append(Notice(text: SessionsCopy.string("sessions.git.writes_off"), symbol: "lock", isProblem: false))
        }
        if let failure, !(runnerSaid && SessionGitStore.runnerCode(failure) != nil) {
            result.append(Notice(text: SessionGitCopy.message(failure), symbol: "exclamationmark.triangle", isProblem: true))
        }
        if !runnerSaid, let last = answer.requests.last, last.kind == .state {
            switch last.state {
            case .failed, .refused:
                result.append(Notice(text: SessionGitCopy.words(for: last), symbol: "exclamationmark.triangle", isProblem: true))
            case .expired:
                result.append(Notice(text: SessionsCopy.string("sessions.git.request.expired"), symbol: "clock.badge.exclamationmark", isProblem: true))
            case .queued, .sent, .done, .unknown:
                break
            }
        }
        return result
    }

    // MARK: The folder

    @ViewBuilder
    private func folder(_ state: SessionGitState, answer: SessionGitAnswer) -> some View {
        let canWrite = answer.runner == .ready && answer.writesAllowed
        actions(state, canWrite: canWrite)
        DetailSection(SessionsCopy.string("sessions.git.files"), count: state.files.isEmpty ? nil : state.files.count) {
            if state.files.isEmpty {
                Text(SessionsCopy.string("sessions.git.files.clean"))
                    .font(.subheadline)
                    .foregroundStyle(Color.hub.rowSecondary)
                    .padding(Spacing.cardPadding)
            } else {
                CardRows(items: state.files) { file in
                    HStack(spacing: Spacing.s) {
                        Text(verbatim: file.path)
                            .font(.hub.ref(.subheadline))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: Spacing.s)
                        Text(verbatim: file.status).font(.hub.meta).foregroundStyle(Color.hub.rowSecondary)
                    }
                }
            }
        }
        if state.truncated {
            Label(SessionsCopy.string("sessions.git.files.truncated"), systemImage: "ellipsis.circle")
                .font(.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .padding(.horizontal, Spacing.xs)
        }
        if !state.commits.isEmpty {
            DetailSection(SessionsCopy.string("sessions.git.commits"), count: state.commits.count) {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    ForEach(Array(state.commits.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line).font(.subheadline).lineLimit(2)
                    }
                }
                .padding(Spacing.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: The three writes

    private func actions(_ state: SessionGitState, canWrite: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(SessionsCopy.string("sessions.git.actions")).hubSectionHeaderStyle()
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, Spacing.xs)
            VStack(alignment: .leading, spacing: 0) {
                actionRow(
                    SessionsCopy.string("sessions.git.commit.action"), detail: SessionsCopy.string("sessions.git.commit.action.detail"),
                    symbol: "checkmark.circle", enabled: canWrite && state.canCommit && !store.isWriting(sessionID)
                ) { sheet = GitSheet(kind: .commit, state: state, machine: machine) }
                Divider().padding(.leading, Spacing.cardPadding)
                actionRow(
                    SessionsCopy.string("sessions.git.push.action"), detail: pushDetail(state),
                    symbol: "arrow.up.circle", enabled: canWrite && state.canPush && !store.isWriting(sessionID)
                ) { sheet = GitSheet(kind: .push, state: state, machine: machine) }
                Divider().padding(.leading, Spacing.cardPadding)
                actionRow(
                    SessionsCopy.string("sessions.git.pr.action"), detail: pullRequestDetail(state),
                    symbol: "arrow.triangle.pull", enabled: canWrite && state.canOpenPullRequest && !store.isWriting(sessionID)
                ) { sheet = GitSheet(kind: .pullRequest, state: state, machine: machine) }
                if !state.branchIsProtected, state.upstream != nil {
                    Divider().padding(.leading, Spacing.cardPadding)
                    actionRow(
                        SessionsCopy.string("sessions.git.force.action"), detail: SessionsCopy.string("sessions.git.force.action.detail"),
                        symbol: "exclamationmark.arrow.triangle.2.circlepath", enabled: canWrite && state.canForcePush && !store.isWriting(sessionID),
                        destructive: true
                    ) { sheet = GitSheet(kind: .force, state: state, machine: machine) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hubSecondaryGroupedBackground, in: .rect(cornerRadius: Radius.card, style: .continuous))
            Text(SessionsCopy.string("sessions.git.actions.footnote"))
                .font(.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.xs)
        }
    }

    private func pushDetail(_ state: SessionGitState) -> String {
        if state.branch == nil { return SessionsCopy.string("sessions.git.push.detached") }
        if state.upstream == nil { return SessionsCopy.string("sessions.git.push.new_branch") }
        if state.ahead > 0 { return SessionsCopy.string("sessions.git.push.ahead") }
        return SessionsCopy.string("sessions.git.push.nothing")
    }

    private func pullRequestDetail(_ state: SessionGitState) -> String {
        if state.repo == nil { return SessionsCopy.string("sessions.git.pr.no_repo") }
        if state.upstream == nil || state.ahead > 0 { return SessionsCopy.string("sessions.git.pr.push_first") }
        if state.branchIsProtected || state.branch == state.defaultBranch { return SessionsCopy.string("sessions.git.pr.on_default") }
        return SessionsCopy.string("sessions.git.pr.action.detail")
    }

    private func actionRow(
        _ title: String, detail: String, symbol: String, enabled: Bool, destructive: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Image(systemName: symbol)
                    .foregroundStyle(destructive ? Color.hub.statusAttentionText : Color.hub.tint)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(destructive ? Color.hub.statusAttentionText : .primary)
                    Text(detail).font(.footnote).foregroundStyle(Color.hub.rowSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
    }
}

/// The words of a refusal of the git routes, and of a request the runner settled without doing it.
enum SessionGitCopy {
    /// A refusal of a write or a read, by the code the hub gave.
    static func message(_ error: APIError) -> String {
        switch error {
        case .hostRefused(let detail):
            return detail.isEmpty ? SessionsCopy.named("sessions.git.error.host_refused") : SessionsCopy.string("sessions.git.error.host_refused.detail \(detail)")
        case .upstream:
            return SessionsCopy.named("sessions.git.error.upstream")
        case .disabled:
            return SessionsCopy.named("sessions.git.error.disabled")
        case .hostUnreachable:
            return SessionsCopy.named("sessions.git.error.host_unreachable")
        case .invalid(_, let detail) where !detail.isEmpty:
            return detail
        default:
            break
        }
        switch error.code {
        case "changed", "busy", "git_off", "runner_offline", "runner_too_old", "not_pushed", "not_read", "protected", "no_model":
            return SessionsCopy.named("sessions.git.error.\(error.code)")
        case "no_passkey", "passkey_required":
            return DevCopy.string("dev.session.refusal.passkey")
        case "untrusted_pairing", "forbidden":
            return DevCopy.string("dev.session.refusal.untrusted")
        default:
            return ErrorCopy.message(for: SessionsCopy.errorCase(error))
        }
    }

    /// What a request the runner did not do says: its code in words, the runner's own output
    /// (a failed hook, a rejected push) apart, in `detail`.
    static func words(for request: GitRequest) -> String {
        let code = request.code ?? "failed"
        switch code {
        case "off", "not_found", "invalid", "changed", "nothing", "detached", "protected", "no_remote", "hook_failed", "push_rejected", "failed",
            "no_model", "draft_failed":
            return SessionsCopy.named("sessions.git.code.\(code)")
        default:
            return SessionsCopy.named("sessions.git.code.failed")
        }
    }

    /// Whether a refusal means the folder moved: the screen reads it again.
    static func isMoved(_ error: APIError) -> Bool { error.code == "changed" }
}

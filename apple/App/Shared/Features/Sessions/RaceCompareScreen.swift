import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// "Course" (DESIGN §6.7, hub-api.md §8.10): one prompt's runs side by side, each with its
/// status, its diff, a test result guessed from its transcript and what it cost, and "Keep this
/// one". Columns on iPad and Mac, stacked on iPhone. Read again every few seconds while a run
/// waits or works.
struct RaceCompareScreen: View {
    let raceID: String

    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(SessionsStore.self) private var sessions
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    @State private var problem: APIError?
    @State private var keeping: RaceRun?
    @State private var isKeeping = false
    @State private var keepProblem: String?

    private var race: Race? { remote.raceDetails[raceID] }

    var body: some View {
        content
            .navigationTitle(SessionsRemoteCopy.string("sessions.race.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .task(id: raceID) { await follow() }
            .refreshable { await load() }
            .confirmationDialog(
                SessionsRemoteCopy.string("sessions.race.keep.confirm.title"),
                isPresented: Binding(get: { keeping != nil }, set: { if !$0 { keeping = nil } }),
                titleVisibility: .visible, presenting: keeping
            ) { run in
                Button(SessionsRemoteCopy.string("sessions.race.keep")) { keep(run) }
                Button(CommonCopy.cancel, role: .cancel) {}
            } message: { _ in
                Text(SessionsRemoteCopy.string("sessions.race.keep.confirm.message"))
            }
    }

    @ViewBuilder
    private var content: some View {
        if let race {
            columns(race)
        } else if let problem {
            let failure = SessionsCopy.errorCase(problem)
            EmptyState(
                ErrorCopy.message(for: failure), symbol: ErrorCopy.symbol(for: failure), placement: .center,
                actionTitle: ErrorCopy.isRetryable(failure) ? CommonCopy.retry : nil, actionSymbol: "arrow.clockwise"
            ) { Task { await load() } }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var isCompact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    @ViewBuilder
    private func columns(_ race: Race) -> some View {
        let header = VStack(alignment: .leading, spacing: Spacing.xs) {
            if let title = race.title { Text(title).font(.hub.rowTitle) }
            Text(verbatim: [race.repo, race.machine].compactMap { $0 }.joined(separator: " · "))
                .font(.hub.rowContext)
                .foregroundStyle(Color.hub.rowSecondary)
            if let keepProblem {
                Text(SessionsRemoteCopy.markdown(keepProblem)).foregroundStyle(Color.hub.statusAttentionText).font(.hub.footnote)
            }
        }
        if isCompact {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    header
                    ForEach(race.runs) { run in
                        RunCard(race: race, run: run, isKeeping: isKeeping, keep: { keeping = run }, open: { open(run) })
                    }
                }
                .padding(Spacing.m)
            }
        } else {
            VStack(alignment: .leading, spacing: Spacing.m) {
                header.padding([.horizontal, .top], Spacing.m)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Spacing.m) {
                        ForEach(race.runs) { run in
                            ScrollView {
                                RunCard(race: race, run: run, isKeeping: isKeeping, keep: { keeping = run }, open: { open(run) })
                            }
                            .frame(minWidth: 320, idealWidth: 380, maxWidth: 460)
                        }
                    }
                    .padding(.horizontal, Spacing.m)
                }
            }
        }
    }

    private func open(_ run: RaceRun) {
        router.open(.sessions(.transcript(id: run.sessionID, message: nil)))
    }

    private func load() async {
        do throws(APIError) {
            try await remote.refreshRace(raceID)
            problem = nil
        } catch {
            problem = error
        }
    }

    /// Read again every 5 seconds while a run waits or works, and once more after.
    private func follow() async {
        await load()
        await sessions.refreshPlanUsage()
        while !Task.isCancelled, race?.isActive == true {
            try? await Task.sleep(for: .seconds(5))
            await load()
        }
    }

    private func keep(_ run: RaceRun) {
        guard let race, !isKeeping else { return }
        isKeeping = true
        keepProblem = nil
        Task {
            defer { isKeeping = false }
            do throws(APIError) {
                try await remote.keep(race, run: run)
                toasts.show(ToastItem(SessionsRemoteCopy.string("sessions.race.kept.toast"), symbol: "checkmark.circle", duration: 3))
            } catch {
                keepProblem = SessionsRemoteCopy.message(for: error)
            }
        }
    }
}

/// One run: agent and model, branch, status, cost, test guess, its diff and "Keep this one".
private struct RunCard: View {
    let race: Race
    let run: RaceRun
    let isKeeping: Bool
    let keep: () -> Void
    let open: () -> Void

    @Environment(SessionsStore.self) private var sessions

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                StatusGlyph(run.workStatus).accessibilityHidden(true)
                Text(verbatim: run.label).font(.hub.rowTitle)
                Spacer(minLength: Spacing.xs)
                outcomeChip
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text(stateText))
            if let branch = run.branch {
                Label { Text(verbatim: branch).lineLimit(1).truncationMode(.middle) } icon: { Image(systemName: "arrow.triangle.branch") }
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
            }
            Text(stateText).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            if let line = UsageCopy.line(run.session?.usage, tightest: sessions.tightestWindow, withCost: true) {
                Text(line).font(.hub.meta).monospacedDigit().foregroundStyle(Color.hub.rowSecondary)
                    .help(UsageCopy.string("sessions.usage.cost.estimated"))
            }
            testsLine
            actions
            Divider()
            diffView
        }
        .padding(Spacing.cardPadding)
        .background(.fill.quinary, in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
    }

    private var stateText: String {
        if let command = run.command { return SessionsRemoteCopy.state(of: command) }
        return SessionsRemoteCopy.string("sessions.race.state.gone")
    }

    @ViewBuilder
    private var outcomeChip: some View {
        switch run.outcome {
        case .kept?: Chip(SessionsRemoteCopy.string("sessions.race.kept"), symbol: "checkmark", tone: .status(.ready), size: .small).fixedSize()
        case .discarded?: Chip(SessionsRemoteCopy.string("sessions.race.discarded"), tone: .neutral, size: .small).fixedSize()
        default: EmptyView()
        }
    }

    @ViewBuilder
    private var testsLine: some View {
        let text: String = {
            guard let tests = run.tests else { return SessionsRemoteCopy.string("sessions.race.tests.none") }
            switch tests.ok {
            case true?: return SessionsRemoteCopy.string("sessions.race.tests.passed \(tests.label)")
            case false?: return SessionsRemoteCopy.string("sessions.race.tests.failed \(tests.label)")
            case nil: return SessionsRemoteCopy.string("sessions.race.tests.unknown \(tests.label)")
            }
        }()
        Label {
            Text(text).lineLimit(2)
        } icon: {
            Image(systemName: run.tests?.ok == false ? "xmark.circle" : run.tests?.ok == true ? "checkmark.circle" : "questionmark.circle")
        }
        .font(.hub.footnote)
        .foregroundStyle(run.tests?.ok == false ? Color.hub.statusAttentionText : .secondary)
        .help(SessionsRemoteCopy.string("sessions.race.tests.help"))
        .accessibilityHint(SessionsRemoteCopy.string("sessions.race.tests.help"))
    }

    private var actions: some View {
        HStack(spacing: Spacing.s) {
            if run.session != nil {
                Button(SessionsRemoteCopy.string("sessions.race.open"), systemImage: "text.bubble", action: open)
                    .buttonStyle(.bordered)
            }
            if race.kept == nil {
                Button(SessionsRemoteCopy.string("sessions.race.keep"), systemImage: "checkmark.circle", action: keep)
                    .buttonStyle(.borderedProminent)
                    .disabled(isKeeping)
            }
        }
        .controlSize(.small)
        .tint(Color.hub.tint)
    }

    @ViewBuilder
    private var diffView: some View {
        if let diff = run.diff {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(SessionsRemoteCopy.string("sessions.race.diff.stats \(diff.changedFiles) \(diff.additions) \(diff.deletions)"))
                    .font(.hub.footnote.weight(.semibold))
                    .monospacedDigit()
                if diff.truncated {
                    Text(SessionsRemoteCopy.string("sessions.race.diff.truncated")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
                }
                ForEach(diff.files ?? []) { file in
                    FileDiff(file: file)
                }
            }
        } else {
            Text(SessionsRemoteCopy.string("sessions.race.diff.none")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
        }
    }
}

/// A file of a run's diff, folded; open, its hunks as the PR files screen draws them.
private struct FileDiff: View {
    let file: PullRequestFile
    @State private var isOpen = false

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            if file.hunks.isEmpty {
                Text(SessionsRemoteCopy.string("sessions.race.diff.binary")).font(.hub.footnote).foregroundStyle(Color.hub.rowSecondary)
            }
            ForEach(file.hunks) { hunk in
                let lines = hunk.numberedLines
                let digits = String(lines.compactMap { max($0.old ?? 0, $0.new ?? 0) }.max() ?? 0).count
                DiffLines(lines: lines, digits: digits, file: file, hunk: hunk)
            }
        } label: {
            HStack(spacing: Spacing.s) {
                Text(verbatim: file.path).font(.hub.ref(.caption)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: Spacing.xs)
                Text(verbatim: "+\(file.additions) −\(file.deletions)").font(.hub.meta).monospacedDigit().foregroundStyle(Color.hub.rowSecondary)
            }
        }
    }
}

/// "Courses": the latest races, each to its compare view.
struct RacesListScreen: View {
    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(Router.self) private var router

    var body: some View {
        Group {
            if remote.races.isEmpty {
                EmptyState(SessionsRemoteCopy.string("sessions.race.list.empty"), symbol: "flag.checkered", placement: .center)
            } else {
                List(remote.races) { race in
                    Button { router.open(.sessions(.race(id: race.id))) } label: { RaceRow(race: race) }
                        .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle(SessionsRemoteCopy.string("sessions.race.list.title"))
        .task { await remote.refreshRaces(offered: capabilities.raceOffered) }
        .refreshable { await remote.refreshRaces(offered: capabilities.raceOffered) }
    }
}

/// A race in a list: its prompt, its runs' glyphs and labels, the one kept.
struct RaceRow: View {
    let race: Race

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(verbatim: race.title ?? race.id).font(.hub.rowTitle).lineLimit(1)
            ForEach(race.runs) { run in
                HStack(spacing: Spacing.s) {
                    StatusGlyph(run.workStatus).accessibilityHidden(true)
                    Text(verbatim: run.label).lineLimit(1)
                    if let diff = run.diff {
                        Text(verbatim: "+\(diff.additions) −\(diff.deletions)").monospacedDigit().foregroundStyle(Color.hub.rowSecondary)
                    }
                    if run.outcome == .kept {
                        Image(systemName: "checkmark").foregroundStyle(Color.hub.statusOkText)
                            .accessibilityLabel(SessionsRemoteCopy.string("sessions.race.kept"))
                    }
                }
                .font(.hub.rowContext)
            }
        }
        .padding(.vertical, Spacing.xs)
        .contentShape(.rect)
    }
}

/// The Sessions screen's way in: shown once the hub races and there is a race.
struct RacesEntry: View {
    @Environment(SessionsRemoteStore.self) private var remote
    @Environment(HubCapabilities.self) private var capabilities
    @Environment(Router.self) private var router

    var body: some View {
        Group {
            if capabilities.raceOffered, !remote.races.isEmpty {
                Button { router.open(.sessions(.races)) } label: {
                    Label {
                        HStack {
                            Text(SessionsRemoteCopy.string("sessions.race.list.title"))
                            Spacer(minLength: Spacing.s)
                            Text(verbatim: "\(remote.races.count)").monospacedDigit().foregroundStyle(Color.hub.rowSecondary)
                            Image(systemName: "chevron.right").font(.hub.meta).foregroundStyle(.tertiary)
                        }
                    } icon: {
                        Image(systemName: "flag.checkered")
                    }
                }
                .buttonStyle(.plain)
                .font(.hub.footnote)
                .accessibilityIdentifier("SessionsRaces")
                .listRowInsets(EdgeInsets(top: Spacing.xs, leading: Spacing.m, bottom: Spacing.xs, trailing: Spacing.m))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
    }
}

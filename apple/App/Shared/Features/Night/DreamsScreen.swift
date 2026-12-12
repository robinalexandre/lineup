import HubAPI
import HubCore
import HubDesign
import HubStore
import SwiftUI

/// Rêves (`hub://dreams`, docs/hub-api.md §22): what the assistant thought about at night, dated.
/// Last night first, then the nights before, each named in words and holding only what it left:
/// the dream (its proposal apart), what it learned about the user, the idea for the morning
/// after, each with what the user can do with it, none of it required. A dream or an idea is
/// "Utile" or "Pas utile" (the hub's kept or dropped, which only steers the next nights), or
/// written into a reminder the user saves; what a night learned goes to the memory only on
/// "Retenir". Nothing here starts anything by itself.
struct DreamsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(HubCapabilities.self) private var capabilities
    @State private var page: DreamsPage?
    @State private var loaded = false
    @State private var error: APIError?
    @State private var notice: String?
    @State private var busy = false
    @State private var reminder: NightReminderDraft?

    private var off: String { NightCopy.string("night.error.off.dreams") }
    private var name: String { capabilities.assistantName }

    var body: some View {
        Form {
            Section {
                NightIntro(text: NightCopy.string("night.dreams.intro \(name)"))
            }
            if let error {
                Section {
                    NightErrorRow(error: error, off: off) {
                        self.error = nil
                        Task { await load() }
                    }
                }
            }
            if let notice {
                Section { NightNoticeRow(text: notice) }
            }
            if !loaded && error == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
            if let page {
                if page.nights.isEmpty {
                    Section {
                        EmptyState(NightCopy.string("night.dreams.empty \(name)"), symbol: "moon.stars")
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                    }
                } else {
                    if page.lastNight == nil {
                        Section {
                            Text(NightCopy.string("night.dreams.none_last"))
                                .font(.hub.rowContext)
                                .foregroundStyle(.secondary)
                        } header: {
                            Text(Formatters.nightTitle(page.today.adding(days: -1), today: page.today))
                        }
                    }
                    ForEach(page.nights) { night in
                        nightSection(night, today: page.today, isFinal: night.night == page.nights.last?.night)
                    }
                }
            }
        }
        .settingsForm()
        .navigationTitle(NightCopy.dreamsTitle)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { await load() }
        .refreshable { await load() }
        .nightReminderSheet($reminder)
    }

    private func nightSection(_ night: Night, today: LocalDay, isFinal: Bool) -> some View {
        Section {
            if let text = night.text {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(NightCopy.string("night.dreams.dream"))
                        .hubKickerStyle()
                    Text(text)
                        .font(.hub.body)
                        .textSelection(.enabled)
                    if let told = night.toldAt {
                        Text(NightCopy.told(told, today: today))
                            .font(.hub.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, Spacing.xxs)
            }
            if night.hasDream {
                answerRow(night.answer, feminine: false) { answer in
                    Task { await self.answer(.dream, of: night.night, answer, label: NightCopy.string("night.dreams.dream")) }
                }
            }
            if let proposal = night.proposal {
                proposalRow(proposal, dream: night.text ?? "")
            }
            if !night.facts.isEmpty {
                Text(NightCopy.string("night.dreams.facts"))
                    .hubKickerStyle()
                ForEach(night.facts) { fact in factRow(fact, night: night.night) }
                if night.facts.contains(where: { $0.answer == nil || $0.answer == .unknown }) {
                    note(NightCopy.string("night.keep.note \(name)"))
                }
            }
            if let idea = night.idea {
                ideaRows(idea, night: night.night)
            }
        } header: {
            Text(Formatters.nightTitle(night.night, today: today))
        } footer: {
            if isFinal { SettingsFooter(NightCopy.string("night.dreams.footer")) }
        }
    }

    private func proposalRow(_ proposal: String, dream: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(NightCopy.string("night.dreams.proposal"))
                        .hubKickerStyle()
                    Text(proposal)
                        .font(.hub.rowTitle)
                }
            } icon: {
                Image(systemName: "arrow.turn.down.right")
                    .foregroundStyle(Color.hub.assistantText)
            }
            if capabilities.offers(.reminders) {
                reminderButton(title: proposal, details: dream)
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    private func reminderButton(title: String, details: String) -> some View {
        Button {
            reminder = NightReminderDraft(title: title, details: details)
        } label: {
            Label(NightCopy.string("night.dreams.reminder"), systemImage: "bell.badge")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(busy)
    }

    private func answerRow(_ answer: NightAnswer?, feminine: Bool, choose: @escaping (NightAnswer) -> Void) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.s) {
                NightAnswerButtons(answer: answer, busy: busy, choose: choose)
                Spacer(minLength: 0)
                if let word = NightCopy.answered(answer, feminine: feminine) {
                    Text(word)
                        .font(.hub.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            note(NightCopy.string("night.dreams.useful.note"))
        }
    }

    /// What an answer does, under its buttons.
    private func note(_ text: String) -> some View {
        Text(text)
            .font(.hub.footnote)
            .foregroundStyle(.secondary)
    }

    private func factRow(_ fact: NightFact, night: LocalDay) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(fact.text)
                .font(.hub.rowTitle)
            if let answer = fact.answer, answer != .unknown {
                Label(
                    NightCopy.string(answer == .kept ? "night.dreams.facts.kept" : "night.dreams.facts.dropped"),
                    systemImage: answer == .kept ? "checkmark.circle.fill" : "xmark.circle"
                )
                .font(.hub.footnote)
                .foregroundStyle(answer == .kept ? Color.hub.statusOkText : .secondary)
            } else {
                NightAnswerButtons(
                    answer: nil,
                    keepTitle: NightCopy.string("night.keep.keep"), keepSymbol: "checkmark",
                    dropTitle: NightCopy.string("night.keep.drop"), dropSymbol: "xmark",
                    busy: busy
                ) { answer in
                    Task { await self.answer(.fact(fact.id), of: night, answer, label: fact.text) }
                }
            }
        }
        .padding(.vertical, Spacing.xxs)
    }

    @ViewBuilder
    private func ideaRows(_ idea: NightIdea, night: LocalDay) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(NightCopy.string("night.dreams.idea"))
                        .hubKickerStyle()
                    Text(idea.text)
                        .font(.hub.rowTitle)
                        .textSelection(.enabled)
                    if let taken = idea.taken {
                        Text(NightCopy.string(taken ? "night.dreams.idea.taken" : "night.dreams.idea.not_taken"))
                            .font(.hub.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: "lightbulb")
                    .foregroundStyle(Color.hub.assistantText)
            }
            if capabilities.offers(.reminders) {
                reminderButton(title: idea.text, details: "")
            }
        }
        .padding(.vertical, Spacing.xxs)
        answerRow(idea.answer, feminine: true) { answer in
            Task { await self.answer(.idea, of: night, answer, label: NightCopy.string("night.dreams.idea.label")) }
        }
    }

    // MARK: Hub

    private var client: any HubClientProtocol { model.repository.client }

    private func load() async {
        do throws(APIError) {
            page = try await client.send(Routes.Dreams.page())
            error = nil
        } catch {
            self.error = error
        }
        loaded = true
    }

    /// One answer, shown at once; the night comes back as it is now and takes its place in the
    /// page, and a refusal puts the answer before it back with its toast (DESIGN §4.5).
    private func answer(_ part: NightPart, of day: LocalDay, _ answer: NightAnswer, label: String) async {
        let before = page?.night(day)?.answer(of: part)
        func put(_ change: (Night) -> Night) {
            guard let night = page?.night(day) else { return }
            page = page?.replacing(change(night))
        }
        let endpoint: Endpoint<NightResponse> =
            switch part {
            case .dream: Routes.Dreams.answerDream(day, answer)
            case .fact(let id): Routes.Dreams.answerFact(day, id, answer)
            case .idea: Routes.Dreams.answerIdea(day, answer)
            }
        notice = nil
        let outcome = await model.repository.mutate(
            label, endpoint, queues: false,
            apply: { withAnimation { put { $0.answering(part, with: answer) } } },
            rollback: { withAnimation { put { $0.answering(part, with: before) } } },
            settle: { response in withAnimation { put { _ in response.night } } },
            reason: { NightCopy.message($0, off: off) })
        if case .rolledBack(.notFound) = outcome { await load() }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .dreams) }
        .previewEnvironment()
}

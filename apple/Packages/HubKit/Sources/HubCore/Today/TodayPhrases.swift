import Foundation

extension AttentionReason {
    /// What the item waits for, in the words of the PR list (DESIGN §5, §6.2): "CI à réparer",
    /// "Revue demandée", "Prête à fusionner". Nil for a reason this build does not know.
    public var phrase: String? {
        switch self {
        case .conflictFix: TodayText.string("today.reason.conflict_fix")
        case .ciRequeue: TodayText.string("today.reason.ci_requeue")
        case .ciFix: TodayText.string("today.reason.ci_fix")
        case .changesFromUs: TodayText.string("today.reason.changes_from_us")
        case .unreadComment: TodayText.string("today.reason.unread_comment")
        case .runFailed: TodayText.string("today.reason.run_failed")
        case .reviewRequested: TodayText.string("today.reason.review_requested")
        case .ciFailing: TodayText.string("today.reason.ci_failing")
        case .due: TodayText.string("today.reason.due")
        case .needsYou: TodayText.string("today.reason.needs_you")
        case .failed: TodayText.string("today.reason.failed")
        case .openElsewhere: TodayText.string("today.reason.open_elsewhere")
        case .prompt: TodayText.string("today.reason.prompt")
        case .question: TodayText.string("today.reason.question")
        case .plan: TodayText.string("today.reason.plan")
        case .deployWaiting: TodayText.string("today.reason.deploy_waiting")
        case .channelStuck: TodayText.string("today.reason.channel_stuck")
        case .channelRelink: TodayText.string("today.reason.channel_relink")
        case .channelFailed: TodayText.string("today.reason.channel_failed")
        case .permission: TodayText.string("today.reason.permission")
        case .auth: TodayText.string("today.reason.auth")
        case .input: TodayText.string("today.reason.input")
        case .toolRequest: TodayText.string("today.reason.tool_request")
        case .running: TodayText.string("today.reason.running")
        case .voted: TodayText.string("today.reason.voted")
        case .ciGreen: TodayText.string("today.reason.ci_green")
        case .commented: TodayText.string("today.reason.commented")
        case .runDone: TodayText.string("today.reason.run_done")
        case .merged: TodayText.string("today.reason.merged")
        case .closed: TodayText.string("today.reason.closed")
        case .updated: TodayText.string("today.reason.updated")
        case .estimated: TodayText.string("today.reason.estimated")
        case .merge: TodayText.string("today.reason.merge")
        case .unknown: nil
        }
    }
}

extension AttentionKind {
    /// The noun VoiceOver says before a row's title: "pull request", "pipeline", "rappel".
    public var noun: String {
        switch self {
        case .pr: TodayText.string("today.kind.pr")
        case .review: TodayText.string("today.kind.review")
        case .build: TodayText.string("today.kind.build")
        case .issue: TodayText.string("today.kind.issue")
        case .reminder: TodayText.string("today.kind.reminder")
        case .handoff: TodayText.string("today.kind.handoff")
        case .task: TodayText.string("today.kind.task")
        case .prompt: TodayText.string("today.kind.prompt")
        case .deployment: TodayText.string("today.kind.deployment")
        case .terminal: TodayText.string("today.kind.terminal")
        case .channel: TodayText.string("today.kind.channel")
        case .tool: TodayText.string("today.kind.tool")
        case .unknown: TodayText.string("today.kind.unknown")
        }
    }

    /// Whether the noun is feminine, for "non lu" / "non lue".
    public var isFeminine: Bool {
        switch self {
        case .pr, .review, .issue, .task, .prompt, .terminal, .channel: true
        case .build, .reminder, .handoff, .deployment, .tool, .unknown: false
        }
    }
}

extension AttentionItem {
    /// A row the app shows but cannot answer: the hub says so (`informational`), or it is a
    /// terminal session, answered in its terminal (§5.1).
    public var answeredElsewhere: Bool { informational || answersInTerminal }

    /// A terminal session's row: answered in its terminal.
    public var answersInTerminal: Bool { kind == .terminal }

    /// "Réponds sur windows", under a terminal session's row.
    public var answerThere: String {
        guard let machine, !machine.isEmpty else { return TodayText.string("today.terminal.answer_there") }
        return TodayText.string("today.terminal.answer_on \(machine)")
    }
}

extension SessionLiveReason {
    /// Why a terminal session needs the user, in the words of Today's rows: "Attend ton
    /// accord", "Connexion requise". Nil for a reason this build does not know.
    public var phrase: String? {
        switch self {
        case .permission: AttentionReason.permission.phrase
        case .question: AttentionReason.question.phrase
        case .plan: AttentionReason.plan.phrase
        case .auth: AttentionReason.auth.phrase
        case .input: AttentionReason.input.phrase
        case .unknown: nil
        }
    }
}

extension MealsToday {
    /// "3 repas · 68 g prot", or "Rien de noté aujourd'hui".
    public var summary: String {
        guard meals > 0 else { return TodayText.string("today.meals.none") }
        return TodayText.string("today.meals.summary \(meals) \(Int(proteinG.rounded()))")
    }

    public var proteinTarget: Band? { targets.shown("protein_g", \.proteinG, set: targetsSet) }
    public var kcalTarget: Band? { targets.shown("kcal", \.kcal, set: targetsSet) }

    /// `nil` when nobody set the target: a figure alone, measured against nothing.
    public var proteinGauge: Gauge? {
        proteinTarget.map { Gauge(value: proteinG, band: TargetBand(low: $0.low, high: $0.high)) }
    }

    public var kcalGauge: Gauge? {
        kcalTarget.map { Gauge(value: kcal, band: TargetBand(low: $0.low, high: $0.high)) }
    }
}

extension LastWorkout {
    /// "Dernière séance : mardi · Séance A".
    public func summary(today: LocalDay) -> String {
        let session = session.isEmpty ? guideTitle : session
        guard let day else { return TodayText.string("today.workout.last.undated \(session)") }
        return TodayText.string("today.workout.last \(TodayText.relativeDay(day, today: today)) \(session)")
    }
}

/// The collapsed lines of "Prêt" (DESIGN §5): "2 PR prêtes à fusionner", "1 issue mise à jour".
public enum ReadySummary {
    public static func lines(_ items: [AttentionItem]) -> [String] {
        let prs = items.filter { $0.kind == .pr }.count
        let others = items.filter { $0.kind == .issue }.count
        var lines: [String] = []
        if prs > 0 { lines.append(TodayText.string("today.ready.prs \(prs)")) }
        if others > 0 { lines.append(TodayText.string("today.ready.issues \(others)")) }
        let rest = items.count - prs - others
        if rest > 0 { lines.append(TodayText.string("today.ready.other \(rest)")) }
        return lines
    }
}

extension SessionSummary {
    /// The title a person reads: the session's own, else its last prompt, else the branch.
    public var todayTitle: String {
        displayTitle ?? branch ?? repo ?? id
    }
}

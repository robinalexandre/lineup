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
        case .unknown: TodayText.string("today.kind.unknown")
        }
    }

    /// Whether the noun is feminine, for "non lu" / "non lue".
    public var isFeminine: Bool {
        switch self {
        case .pr, .review, .issue, .task, .prompt: true
        case .build, .reminder, .handoff, .deployment, .unknown: false
        }
    }
}

extension MealsToday {
    /// "3 repas · 68 g prot", or "Rien de noté aujourd'hui".
    public var summary: String {
        guard meals > 0 else { return TodayText.string("today.meals.none") }
        return TodayText.string("today.meals.summary \(meals) \(Int(proteinG.rounded()))")
    }

    public var proteinGauge: Gauge {
        Gauge(value: proteinG, band: TargetBand(low: targets.proteinG.low, high: targets.proteinG.high))
    }

    public var kcalGauge: Gauge {
        Gauge(value: kcal, band: TargetBand(low: targets.kcal.low, high: targets.kcal.high))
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

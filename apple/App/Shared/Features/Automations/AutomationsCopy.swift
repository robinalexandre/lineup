import Foundation
import HubAPI
import HubCore
import HubDesign

/// The words of the Automations screens (`Automations.xcstrings`). The hub sends kinds, codes and
/// states only: every sentence is the app's; names, prompts, repositories, folders, branches,
/// checks and labels are the user's, shown as text.
enum AutomationsCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Automations", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func named(_ key: String) -> String { string(String.LocalizationValue(key)) }

    static var title: String { string("automations.title") }
    static let symbol = "clock.arrow.2.circlepath"

    // MARK: Target and trigger

    /// "mac · widgets · chore/deps", "Coding job · me/widgets".
    static func target(_ target: AutomationTarget) -> String {
        switch target {
        case .session(let machine, let repo, let branch, _):
            return ([machine, repo] + [branch].compactMap { $0 }).joined(separator: " · ")
        case .continueSession(let sessionID, _):
            return "\(AutomationsMoreCopy.string(.targetContinue)) · \(sessionID)"
        case .job(let repo, _):
            return string("automations.target.job \(repo)")
        case .unknown:
            return string("automations.target.unknown")
        }
    }

    static func targetSymbol(_ target: AutomationTarget) -> String {
        switch target {
        case .session(let machine, _, _, _): SessionsCopy.machineSymbol(machine)
        case .continueSession: "arrow.turn.down.right"
        case .job: "hammer"
        case .unknown: "questionmark.square.dashed"
        }
    }

    static func targetKind(_ kind: AutomationTargetKind) -> String {
        switch kind {
        case .session: string("automations.target.kind.session")
        case .continueSession: AutomationsMoreCopy.string(.targetContinue)
        case .job: string("automations.target.kind.job")
        case .unknown: string("automations.target.unknown")
        }
    }

    /// Why a target cannot be chosen on this server now.
    static func targetOff(_ kind: AutomationTargetKind) -> String {
        kind == .job ? string("automations.target.off.job") : string("automations.target.off.session")
    }

    /// "Every day at 03:00", "When a check fails on me/widgets", "When its webhook is called".
    static func trigger(_ trigger: AutomationTrigger) -> String {
        switch trigger {
        case .schedule(let cron, _): schedule(AutomationSchedule(cron: cron))
        case .checkFailed(let repo, let check?): string("automations.trigger.check_failed.named \(check) \(repo)")
        case .checkFailed(let repo, nil): string("automations.trigger.check_failed \(repo)")
        case .issueLabeled(let repo, let label): string("automations.trigger.issue_labeled \(label) \(repo)")
        case .webhook: string("automations.trigger.webhook")
        case .github(let event, let repo, let branch, let label, let authorMe):
            AutomationsMoreCopy.githubTrigger(event, repo: repo, branch: branch, label: label, authorMe: authorMe)
        case .unknown: string("automations.trigger.unknown")
        }
    }

    /// How late a schedule's missed time may still start, when the hub says.
    static func grace(_ minutes: Int?) -> String? {
        guard let minutes else { return nil }
        if minutes == 0 { return AutomationsMoreCopy.string(.graceNever) }
        return "\(AutomationsMoreCopy.string(.grace)) : \(minutes)"
    }

    static func triggerSymbol(_ kind: AutomationTriggerKind) -> String {
        switch kind {
        case .schedule: "clock"
        case .checkFailed: "xmark.octagon"
        case .issueLabeled: "tag"
        case .webhook: "link"
        case .github: "arrow.triangle.pull"
        case .unknown: "questionmark.circle"
        }
    }

    static func triggerKind(_ kind: AutomationTriggerKind) -> String {
        switch kind {
        case .schedule: string("automations.trigger.kind.schedule")
        case .checkFailed: string("automations.trigger.kind.check_failed")
        case .issueLabeled: string("automations.trigger.kind.issue_labeled")
        case .webhook: string("automations.trigger.kind.webhook")
        case .github: AutomationsMoreCopy.string(.githubTrigger)
        case .unknown: string("automations.trigger.unknown")
        }
    }

    static func triggerOff(_ kind: AutomationTriggerKind) -> String {
        kind == .schedule ? string("automations.trigger.off.schedule") : string("automations.trigger.off.events")
    }

    static func schedule(_ schedule: AutomationSchedule) -> String {
        switch schedule {
        case .hourly(let minute): string("automations.schedule.hourly \(String(format: "%02d", minute))")
        case .daily: string("automations.schedule.daily \(schedule.time ?? "")")
        case .weekdays: string("automations.schedule.weekdays \(schedule.time ?? "")")
        case .weekly(let weekday, _, _): string("automations.schedule.weekly \(self.weekday(weekday)) \(schedule.time ?? "")")
        case .custom(let line): string("automations.schedule.custom \(line)")
        }
    }

    /// "lundi", "Monday": cron counts from Sunday, 0.
    static func weekday(_ day: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .hub
        let names = calendar.weekdaySymbols
        return names.indices.contains(day) ? names[day] : String(day)
    }

    static func mode(_ mode: String) -> String {
        AutomationsPage.knownModes.contains(mode) ? named("automations.mode.\(mode)") : mode
    }

    static func complexity(_ complexity: String) -> String {
        AutomationsPage.knownComplexities.contains(complexity) ? named("automations.complexity.\(complexity)") : complexity
    }

    // MARK: Runs

    static func state(_ state: AutomationResultState) -> String {
        switch state {
        case .skippedPrecheck: AutomationsMoreCopy.string(.skippedPrecheck)
        case .precheckNotAccepted: AutomationsMoreCopy.string(.precheckNotAccepted)
        default: named("automations.state.\(state.rawValue)")
        }
    }

    static func status(_ state: AutomationResultState) -> WorkStatus {
        switch state {
        case .running: .working
        case .done: .done
        case .failed, .expired, .refused: .failed
        case .queued, .idle, .canceled, .stopped, .skipped, .skippedPrecheck, .precheckNotAccepted, .unknown: .idle
        }
    }

    static func cause(_ cause: AutomationCause) -> String { named("automations.cause.\(cause.rawValue)") }

    static let knownCodes: Set<String> = [
        "remote_off", "no_runner", "computer_off", "no_repo", "invalid", "job_refused", "job_failed", "rate_limited",
        "still_running", "acts_unasked", "no_plan_mode",
    ]

    /// Why a run was refused or skipped, in words; a code a later hub adds, with the hub's detail.
    static func refusal(_ run: AutomationRun) -> String? {
        guard let code = run.code, !code.isEmpty else { return run.detail }
        if knownCodes.contains(code) { return named("automations.code.\(code)") }
        return [code, run.detail].compactMap { $0 }.joined(separator: " · ")
    }

    /// "me/widgets #412 · check test · feat/export-csv": what the hub's code read of the event.
    static func facts(_ event: AutomationEvent) -> String? {
        var parts: [String] = []
        if let repo = event.repo {
            parts.append(event.number.map { "\(repo) #\($0)" } ?? repo)
        } else if let number = event.number {
            parts.append("#\(number)")
        }
        if let check = event.check { parts.append(string("automations.run.check \(check)")) }
        if let label = event.label { parts.append(string("automations.run.label \(label)")) }
        if let branch = event.branch { parts.append(branch) }
        if let author = event.author { parts.append(author) }
        if let environment = event.environment { parts.append(environment) }
        if let result = event.result { parts.append(result) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func held(_ held: RemoteCommandHeld) -> String? {
        held == .unknown ? nil : named("automations.held.\(held.rawValue)")
    }

    // MARK: Times

    /// "Sat 13 Dec, 03:00" in the device's own zone.
    static func moment(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().locale(.hub))
    }

    // MARK: Refusals

    /// A refused write in words; `nil` for one the app's usual sentence says best.
    static func refusal(_ error: APIError) -> String? {
        if let refusal = error.sessionRemoteRefusal, refusal.isTrust { return named("automations.error.\(refusal.rawValue)") }
        if error.isTooManyAutomations { return string("automations.error.too_many") }
        switch error {
        case .notFound: return string("automations.error.not_found")
        case .server(409, "paused"?, _): return string("automations.error.paused")
        default: return nil
        }
    }

    static func message(_ error: APIError) -> String {
        refusal(error) ?? ErrorCopy.message(for: SessionsCopy.errorCase(error))
    }

    /// The section of the form a refused field belongs to.
    enum Field: Hashable {
        case name, prompt, target, trigger, other
    }

    static func field(of error: APIError) -> (Field, String)? {
        guard case .invalid(let name, let detail) = error else { return nil }
        let field: Field =
            switch name ?? "" {
            case "name": .name
            case "prompt": .prompt
            case "target", "mode", "complexity": .target
            case let key where key.hasPrefix("target."): .target
            case "trigger": .trigger
            case let key where key.hasPrefix("trigger."): .trigger
            default: .other
            }
        return (field, detail.isEmpty ? string("automations.form.invalid") : detail)
    }
}

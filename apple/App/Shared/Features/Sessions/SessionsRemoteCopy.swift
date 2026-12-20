import Foundation
import HubAPI
import HubCore
import HubDesign

/// The words of talking to a session from the app (`Sessions.xcstrings`, `sessions.remote.*`).
/// The hub sends states and codes only: every sentence is the app's.
enum SessionsRemoteCopy {
    static func string(_ key: String.LocalizationValue) -> String { SessionsCopy.string(key) }

    static func named(_ key: String) -> String { SessionsCopy.named(key) }

    /// A sentence of the app's that names a command in backticks, shown as code.
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }

    /// What a refused write means, in plain words; a failure that is not a refusal reads as
    /// the app's usual error sentence.
    static func message(for error: APIError) -> String {
        if let refusal = error.terminalRefusal { return named("sessions.terminal.refusal.\(refusal.rawValue)") }
        if let refusal = error.sessionRemoteRefusal { return named("sessions.remote.refusal.\(refusal.rawValue)") }
        if case .server(409, "too_many"?, _) = error { return string("sessions.remote.shell.quick.too_many") }
        if case .invalid(let field?, _) = error, field == "base" || field.hasPrefix("source") {
            return string("sessions.remote.new.base.old")
        }
        if case .invalid(let field?, _) = error {
            if field == "repo" || field == "label" || field.hasPrefix("commands") { return string("sessions.remote.shell.quick.invalid") }
            if field == "branch" { return string("sessions.remote.new.branch.invalid") }
            if field == "scope" || field == "session_digest" { return string("sessions.remote.prompt.always.changed") }
            if field.hasPrefix("attachments") { return string("sessions.remote.composer.image.refused") }
            if ["command", "confirmed", "timeout_seconds", "expires_in_hours"].contains(field) {
                return string("sessions.remote.shell.invalid")
            }
        }
        return ErrorCopy.message(for: SessionsCopy.errorCase(error))
    }

    /// "Commande shell « npm test »": the first words of a shell command, for a cancel taken back.
    static func shellLabel(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let words = line.count > 40 ? String(line.prefix(40)) + "…" : line
        return string("sessions.remote.label.shell \(words)")
    }

    /// A shell command's time limit: "30 s", "2 min".
    static func timeout(_ seconds: Int) -> String {
        seconds >= 60 && seconds % 60 == 0
            ? string("sessions.remote.shell.timeout.minutes \(seconds / 60)")
            : string("sessions.remote.shell.timeout.seconds \(seconds)")
    }

    /// Why the `!` mode cannot be used on this computer, and how to turn it on there.
    static func shellOff(_ machine: RemoteMachine) -> String {
        machine.shell == nil
            ? string("sessions.remote.shell.off.old \(machine.machine)")
            : string("sessions.remote.shell.off \(machine.machine)")
    }

    /// Why dictation did not start or stopped.
    static func dictation(_ problem: Dictation.Problem) -> String {
        switch problem {
        case .denied: string("sessions.remote.composer.dictate.denied")
        case .unavailable: string("sessions.remote.composer.dictate.unavailable")
        case .failed: string("sessions.remote.composer.dictate.failed")
        }
    }

    /// Why a terminal cannot open on this computer, and how to turn it on there (hub-api.md §8.22).
    static func terminalBlocked(_ blocker: TerminalBlocker, machine: String) -> String {
        switch blocker {
        case .off: string("sessions.terminal.off \(machine)")
        case .unsaid: string("sessions.terminal.off.old \(machine)")
        }
    }

    /// "Message « Lance les tests »": the first words of a message, for the outbox and the line
    /// of a write taken back.
    static func messageLabel(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let words = line.count > 40 ? String(line.prefix(40)) + "…" : line
        return string("sessions.remote.label.message \(words)")
    }

    /// The risk's reasons as the runner names them ("force push"), in one line.
    static func riskLine(_ prompt: RemotePrompt) -> String {
        let reasons = (prompt.risk?.reasons ?? []).joined(separator: ", ")
        return reasons.isEmpty ? string("sessions.remote.prompt.risk") : string("sessions.remote.prompt.risk.reasons \(reasons)")
    }

    /// A computer's state in one line: ready, or what is missing, or how long it has been away.
    static func status(of machine: RemoteMachine, now: Date, ages: RelativeAge = RelativeAge()) -> String {
        if let blocker = machine.blocker { return named("sessions.remote.status.\(blocker.rawValue)") }
        if !machine.online {
            guard let seen = machine.lastPollAt else { return string("sessions.remote.status.offline.never") }
            return string("sessions.remote.status.offline \(ages.ago(seen, now: now))")
        }
        return string("sessions.remote.status.ready")
    }

    static func statusTone(of machine: RemoteMachine) -> ItemStatus {
        if machine.ready { return machine.online ? .ready : .waiting }
        return machine.enabled ? .attention : .quiet
    }

    /// A known permission mode in words; one a later hub adds, as it is named.
    static func mode(_ mode: String) -> String {
        labeledModes.contains(mode) ? named("sessions.remote.mode.\(mode)") : mode
    }

    /// An ACP agent's own mode as the picker names it: the agent's name for it, and for one that
    /// approves everything by itself, what it does, plainly.
    static func agentModeLabel(_ mode: AgentMode) -> String {
        mode.skipsEverything ? string("sessions.remote.composer.skip_tag \(mode.name)") : mode.name
    }

    /// The modes with words of their own: those every hub knows, and `auto`, which only a newer
    /// hub lists (so it is never offered to an older one).
    static let labeledModes = RemoteOverview.knownModes + ["auto"]

    static func state(of command: RemoteCommand) -> String {
        if command.state == .queued, let held = command.held, held != .unknown {
            return named("sessions.remote.command.held.\(held.rawValue)")
        }
        if command.state == .running, command.stopRequested { return string("sessions.remote.command.stopping") }
        return named("sessions.remote.command.\(command.state.rawValue)")
    }

    static func tone(of command: RemoteCommand) -> ItemStatus {
        ItemStatus(WorkStatus(command: command.state))
    }

    static func promptTitle(_ prompt: RemotePrompt) -> String {
        switch prompt.kind {
        case .question: string("sessions.remote.prompt.question")
        case .plan: string("sessions.remote.prompt.plan")
        case .permission, .unknown: string("sessions.remote.prompt.permission")
        }
    }

    /// `project`, `local`, `runner` in words; a source a later hub adds, as it is named.
    static func source(_ source: String?) -> String? {
        guard let source, !source.isEmpty else { return nil }
        return ["project", "local", "runner"].contains(source) ? named("sessions.remote.rights.source.\(source)") : source
    }
}

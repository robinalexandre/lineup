import Foundation
import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of Sessions (`Sessions.xcstrings`), and the small formatting the screens share.
enum SessionsCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Sessions", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    /// A key built at run time ("sessions.filter.period.week"), with no argument in it.
    static func named(_ key: String) -> String {
        string(String.LocalizationValue(key))
    }

    static func period(_ period: SessionFilter.Period) -> String { named("sessions.filter.period.\(period.rawValue)") }

    static func scope(_ scope: SessionSearchQuery.Scope) -> String { named("sessions.search.scope.\(scope.rawValue)") }

    static var title: String { string("sessions.title") }

    /// The title a row and a header show: the session's own, else "Session sans titre".
    static func title(of session: SessionSummary) -> String {
        session.displayTitle ?? string("sessions.session.untitled")
    }

    static let worktreeSymbol = "square.on.square.dashed"

    /// `lineup@hub-app · feat/hub/native-app · mac`, then the state a computer reports. Under
    /// the list's own computer, repository and branch headers (`placed`), the state alone.
    static func context(of session: SessionSummary, placed: Bool = false, status: WorkStatus = .idle) -> [ItemRow<EmptyView>.Part] {
        var parts: [ItemRow<EmptyView>.Part] = []
        // What it waits for leads: after a long branch it would be the part that is cut.
        let live = liveStatus(of: session)
        if let live, live.status == .attention {
            parts.append(.status(live.words, live.status))
        } else if status == .needsYou {
            // A prompt sent to the app, which the computer's own state does not tell.
            parts.append(.status(string("sessions.row.waits"), .attention))
        }
        if !placed {
            if let place = session.place, place != title(of: session) { parts.append(.ref(place)) }
            if let branch = session.branch, !branch.isEmpty { parts.append(.ref(branch)) }
            parts.append(.text(session.machine))
        }
        if let live {
            if live.status != .attention { parts.append(.status(live.words, live.status)) }
        } else if let state = session.state, knownStates.contains(state) {
            parts.append(.status(named("sessions.row.state.\(state)"), ItemStatus(WorkStatus(sessionState: state))))
        }
        return parts
    }

    /// The states a computer reports (the coder), each with its words in the table.
    private static let knownStates: Set<String> = ["running", "waiting", "silent", "cut"]

    /// What a terminal session's hooks said last (hub-api.md §8.3 `live`), in words: why it
    /// needs the user ("Attend ton accord · Bash"), else the state's own word. `nil` without
    /// one this build knows.
    static func liveStatus(of session: SessionSummary) -> (words: String, status: ItemStatus)? {
        guard let live = session.live, let work = WorkStatus(live: live) else { return nil }
        let status = ItemStatus(work)
        guard work == .needsYou, let phrase = live.reason?.phrase else { return (status.word, status) }
        guard let tool = live.tool?.trimmingCharacters(in: .whitespaces), !tool.isEmpty, live.reason == .permission else {
            return (phrase, status)
        }
        return ("\(phrase) · \(shortTool(tool))", status)
    }

    /// "mcp__calendar__list_events" reads "calendar · list_events", as on the web. Never on a
    /// card that asks for an approval: there the whole name shows.
    static func shortTool(_ name: String?) -> String {
        guard let name, !name.isEmpty else { return "?" }
        guard name.hasPrefix("mcp__") else { return name }
        let parts = name.components(separatedBy: "__").filter { !$0.isEmpty }
        return parts.count > 2 ? "\(parts[1]) · \(parts.dropFirst(2).joined(separator: "__"))" : name
    }

    /// "En revue", "En cours"…: the words of a phase a session set (§8.20).
    static func phase(_ phase: SessionPhase) -> String { named("sessions.phase.\(phase.rawValue)") }

    /// "En revue · Tests verts, il reste la doc": the phase, then the line the session wrote of
    /// itself, joined as the web row joins them; `nil` when it said neither. A phase this build
    /// does not know is left out.
    static func statusLine(of session: SessionSummary) -> String? {
        let parts = [session.sessionPhase.map { Self.phase($0) }, session.statusText].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The glyph before the line: the phase's own, else a plain bubble for a line with none.
    static func phaseSymbol(of session: SessionSummary) -> String {
        switch session.sessionPhase {
        case .todo: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .inReview: "eye"
        case .done: "checkmark.circle"
        case nil: "text.bubble"
        }
    }

    static func prLabel(_ pr: SessionPR) -> String { "#\(pr.number)" }

    /// "Toi", the session's agent, or what a sub-agent's prompt is: the order it was given.
    static func role(_ role: MessageRole, inAgent: Bool = false, agent: String? = nil) -> String {
        switch role {
        case .user: inAgent ? string("sessions.transcript.role.brief") : string("sessions.transcript.role.you")
        case .assistant: MachineAgent.speaker(agent)
        case .marker, .tool, .unknown: string("sessions.transcript.role.system")
        }
    }

    static func machineSymbol(_ machine: String) -> String {
        machine.lowercased().contains("win") ? "pc" : "laptopcomputer"
    }

    static func entrypoint(_ value: String?) -> String? {
        switch value {
        case "cli": string("sessions.transcript.entrypoint.cli")
        case "claude-desktop": string("sessions.transcript.entrypoint.desktop")
        case "sdk-cli", "sdk-py": string("sessions.transcript.entrypoint.sdk")
        case let other?: other
        case nil: nil
        }
    }

    /// "Indexé depuis le 1er oct." with the French ordinal for the first of the month.
    static func indexedSince(_ day: LocalDay, today: LocalDay) -> String {
        let text = day.day == 1 && HubLanguage.isFrench
            ? Formatters.dayAndMonth(day, today: today).replacingOccurrences(of: "1 ", with: "1er ", options: .anchored)
            : Formatters.dayAndMonth(day, today: today)
        return string("sessions.footer.indexed_since \(text)")
    }

    /// "mac · il y a 5 min · windows · il y a 3 j".
    static func uploads(_ uploads: SessionUploads?, now: Date, ages: RelativeAge = RelativeAge()) -> String? {
        guard let machines = uploads?.machines, !machines.isEmpty else { return nil }
        return machines.map { machine in
            let age = machine.lastUploadAt.map { ages.ago($0, now: now) } ?? string("sessions.footer.never")
            return "\(machine.machine) · \(age)"
        }
        .joined(separator: " · ")
    }

    /// "26 nov., 14:02 – 14:24", or two dates when it ran over midnight.
    static func span(from start: Date?, to end: Date?, now: Date, ages: RelativeAge = RelativeAge()) -> String? {
        guard let start else { return nil }
        let startText = "\(ages.shortDate(start, now: now)), \(ages.clock(start))"
        guard let end, end.timeIntervalSince(start) >= 60 else { return startText }
        if ages.calendar.isDate(start, inSameDayAs: end) { return "\(startText) – \(ages.clock(end))" }
        return "\(startText) – \(ages.shortDate(end, now: now)), \(ages.clock(end))"
    }

    static func duration(from start: Date?, to end: Date?) -> String? {
        guard let start, let end else { return nil }
        let seconds = Int(end.timeIntervalSince(start))
        guard seconds >= 60 else { return nil }
        return Formatters.duration(seconds - seconds % 60)
    }

    /// The error of DESIGN §10 for an API failure. Sessions never reach GitHub: a 502 there is
    /// the proxy while the agent restarts, so it reads as the server not answering.
    static func errorCase(_ error: APIError, lastSync: Date? = nil) -> ErrorCase {
        switch error {
        case .unauthorized, .notPaired: .unauthorized
        case .notFound: .notFound
        case .runsByItself: .runsByItself
        case .hostUnreachable: .hostUnreachable
        case .hostRefused(let detail): .hostRefused(detail: detail)
        case .nameTaken: .nameTaken
        case .changedElsewhere: .changedElsewhere
        case .tooLarge: .tooLarge
        case .invalid(let field, let detail): .invalid(field: field, detail: detail)
        case .rateLimited: .rateLimited
        case .offline: .offline
        case .upstream, .timedOut, .server: .server(lastSync: lastSync)
        default: error.isConnectivity ? .offline : .unknown
        }
    }

    /// A search snippet without the inline markdown of the message it comes from: code
    /// backticks, bold and italic stars, heading marks. The server's « » marks are kept.
    static func plainSnippet(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "**", with: "")
        result = result.replacingOccurrences(of: #"(?m)^\s{0,3}#{1,6}\s+"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(?<![\w*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\w*])"#, with: "$1", options: .regularExpression)
        return result
    }

    /// Redacted secrets (`[secret]`) become a quiet "secret masqué" mark in plain text.
    static func redacted(_ text: String, mark: Color = .secondary) -> AttributedString {
        var result = AttributedString()
        var rest = Substring(text)
        while let range = rest.range(of: SessionsCopy.secretMark) {
            result += AttributedString(String(rest[..<range.lowerBound]))
            var masked = AttributedString("\u{2009}\(string("sessions.transcript.secret"))\u{2009}")
            masked.foregroundColor = mark
            masked.backgroundColor = Color.secondary.opacity(0.16)
            masked.font = Font.hub.footnote.weight(.medium)
            result += masked
            rest = rest[range.upperBound...]
        }
        result += AttributedString(String(rest))
        return result
    }

    /// In markdown, the mark becomes an inline code span so it reads as a capsule.
    static func redactedMarkdown(_ text: String) -> String {
        text.replacingOccurrences(of: secretMark, with: "`\(string("sessions.transcript.secret"))`")
    }

    /// Copied and shared text says "secret masqué" as the screen does, never the server's mark.
    static func redactedPlain(_ text: String) -> String {
        text.replacingOccurrences(of: secretMark, with: string("sessions.transcript.secret"))
    }

    static let secretMark = "[secret]"
}

/// `cd <folder> && claude --resume <id>` (`claude --resume <id>` without a known folder), offered
/// only for a real session id (a UUID), never for anything else the server might send.
enum ResumeCommand {
    static func command(for id: String, cwd: String? = nil, agent: String? = nil) -> String? {
        guard let uuid = UUID(uuidString: id), uuid.uuidString.lowercased() == id.lowercased() else { return nil }
        return SessionResumeCommand.line(sessionID: id.lowercased(), cwd: cwd, agent: agent)
    }
}

enum SessionsClipboard {
    @MainActor
    static func copy(_ string: String) {
        #if os(iOS)
        UIPasteboard.general.string = string
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        #endif
    }

    /// What the system clipboard holds as text, for a paste into the terminal.
    @MainActor
    static func text() -> String? {
        #if os(iOS)
        UIPasteboard.general.string
        #else
        NSPasteboard.general.string(forType: .string)
        #endif
    }
}

/// Days of the list, newest first, from each session's last activity.
enum SessionDays {
    struct Group: Identifiable, Hashable {
        var day: LocalDay
        var sessions: [SessionSummary]
        var id: LocalDay { day }
    }

    static func group(_ sessions: [SessionSummary], in timeZone: TimeZone = .current) -> [Group] {
        var groups: [Group] = []
        for session in sessions {
            let day = LocalDay(session.lastAt ?? session.startedAt ?? .distantPast, in: timeZone)
            if let last = groups.indices.last, groups[last].day == day {
                groups[last].sessions.append(session)
            } else if let index = groups.firstIndex(where: { $0.day == day }) {
                groups[index].sessions.append(session)
            } else {
                groups.append(Group(day: day, sessions: [session]))
            }
        }
        return groups.sorted { $0.day > $1.day }
    }
}

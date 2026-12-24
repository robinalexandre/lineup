import Foundation
import HubCore
import HubDesign
import SwiftUI

/// The three sections of the list (DESIGN §6.6).
enum HandoffSection: String, CaseIterable, Identifiable, Sendable {
    /// Open plain notes written on another computer, and run notes that came back.
    case forYou
    case open
    /// Done or cancelled in the last 60 days, collapsed.
    case closed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .forYou: HandoffsCopy.string("handoffs.section.for_you")
        case .open: HandoffsCopy.string("handoffs.section.open")
        case .closed: HandoffsCopy.string("handoffs.section.closed")
        }
    }
}

/// Notes under one repo inside a section; "Général" for the ones without.
struct HandoffGroup: Identifiable, Hashable {
    var id: String { name ?? "" }
    let name: String?
    let handoffs: [Handoff]

    var title: String { name ?? HandoffsCopy.string("handoffs.group.general") }
}

/// Which actions a note offers, from DESIGN §6.6 "Actions by case".
enum HandoffCase: Hashable {
    case openPlain
    /// A run that came back with a question, or failed: the reply composer shows.
    case awaitingAnswer
    case runDone
    /// Queued, scheduled or running on a computer.
    case runPending
    case closed
}

extension Handoff {
    var section: HandoffSection {
        if state != .open { return .closed }
        return waitsForYou && !(runsByItself && status == .done) ? .forYou : .open
    }

    var actionCase: HandoffCase {
        if state != .open { return .closed }
        guard runsByItself else { return .openPlain }
        switch status {
        case .needsYou, .failed: return .awaitingAnswer
        case .done: return .runDone
        default: return .runPending
        }
    }

    /// The computer a self-running note runs on, or the one a plain note is meant for.
    var machine: String? { runBy ?? self.for }

    /// Queued or scheduled, not started yet.
    var isQueued: Bool { runsByItself && (status == nil || status == .queued) && state == .open }

    /// An unsigned run note (a reply from the app dropped its signature): it does not run by
    /// itself until a trusted computer signs it (DESIGN §6.6). One that runs now or has finished
    /// asks for nothing.
    var needsSigning: Bool { runsByItself && state == .open && !signed && status != .running && status != .done }

    var itemStatus: ItemStatus {
        switch state {
        case .done: return .ready
        case .canceled, .unknown: return .quiet
        case .open: break
        }
        if runsByItself {
            let work = WorkStatus(handoffRun: status)
            return work == .idle ? .waiting : ItemStatus(work)
        }
        return waitsForYou ? .attention : .quiet
    }

    /// The status word of the context line, in its colour: "en cours", "attend ta réponse"…
    var statusWord: (String, ItemStatus)? {
        switch state {
        case .done: return (HandoffsCopy.string("handoffs.status.closed_done"), .ready)
        case .canceled: return (HandoffsCopy.string("handoffs.status.canceled"), .quiet)
        default: break
        }
        guard runsByItself else { return waitsForYou ? (HandoffsCopy.string("handoffs.status.pick_up"), .attention) : nil }
        switch status {
        case .running: return (HandoffsCopy.string("handoffs.status.running"), .running)
        case .done: return (HandoffsCopy.string("handoffs.status.done"), .ready)
        case .needsYou: return (HandoffsCopy.string("handoffs.status.needs_you"), .attention)
        case .failed: return (HandoffsCopy.string("handoffs.status.failed"), .failed)
        case nil, .queued, .unknown:
            if let run, run != "now", let when = NoteDates.moment(run) {
                return (HandoffsCopy.string("handoffs.status.scheduled \(when)"), .waiting)
            }
            return (HandoffsCopy.string("handoffs.status.queued"), .waiting)
        }
    }

    /// "en cours · de mac · widgets · s'exécute seul sur windows" (DESIGN §6.6, status moved first).
    /// The date is the row's trailing age. Under a repo's group label the repo is left out.
    func contextParts<Unfold: View>(showsRepo: Bool = true) -> [ItemRow<Unfold>.Part] {
        var parts: [ItemRow<Unfold>.Part] = []
        // The status word leads, so a folded phone never truncates it away.
        if let word = statusWord { parts.append(.status(word.0.prefix(1).uppercased() + word.0.dropFirst(), word.1)) }
        if let from { parts.append(.text(HandoffsCopy.string("handoffs.row.from \(HandoffsCopy.machine(from))"))) }
        if showsRepo, let repoName { parts.append(.ref(repoName)) }
        if needsSigning {
            parts.append(.status(HandoffsCopy.string("handoffs.row.to_sign"), .attention))
        } else if runsByItself {
            if let machine {
                parts.append(.text(HandoffsCopy.string("handoffs.row.runs_on \(HandoffsCopy.machine(machine))")))
            } else {
                parts.append(.text(HandoffsCopy.string("handoffs.row.runs_alone")))
            }
        } else if let target = self.for {
            parts.append(.text(HandoffsCopy.string("handoffs.row.for \(HandoffsCopy.machine(target))")))
        }
        return parts
    }

    /// Its latest event, as Aujourd'hui dates it.
    var latestStamp: String? { closed ?? ended ?? started ?? date }

    var dateValue: Date? { NoteDates.date(latestStamp) }

    /// What a session types to pick the note up on a computer.
    var resumeCommand: String { "claude \"pick up the handoff \(id)\"" }

    /// Only an open plain note is picked up by hand; a run note runs by itself.
    var offersResumeCommand: Bool { actionCase == .openPlain && !HandoffsStore.isLocal(id) }

    var bodySegments: [HandoffBodySegment] { HandoffBodySegment.parse(body) }

    /// The note's first paragraph on one line, without its Markdown headings, for the peek.
    var peekText: String? {
        for segment in bodySegments {
            guard case .note(let text) = segment else { continue }
            let lines = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
            let line = HandoffBodySegment.oneLine(lines.joined(separator: "\n"))
            if !line.isEmpty { return line }
        }
        return nil
    }
}

/// A handoff row's peek: the note's first lines (DESIGN §3.4).
struct HandoffPeek: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.hub.rowContext)
            .foregroundStyle(Color.hub.rowSecondary)
            .lineLimit(3)
            .padding(.bottom, Spacing.xs)
    }
}

extension [Handoff] {
    /// Each section's notes grouped by the tail of their repo, newest first, "Général" last.
    func grouped(in section: HandoffSection) -> [HandoffGroup] {
        let notes = filter { $0.section == section }
            .sorted { ($0.latestStamp ?? "") > ($1.latestStamp ?? "") }
        var order: [String?] = []
        var groups: [String?: [Handoff]] = [:]
        for note in notes {
            if groups[note.repoName] == nil { order.append(note.repoName) }
            groups[note.repoName, default: []].append(note)
        }
        let named = order.compactMap { $0 }.map { HandoffGroup(name: $0, handoffs: groups[$0] ?? []) }
        let general = groups[String?.none].map { [HandoffGroup(name: nil, handoffs: $0)] } ?? []
        return named + general
    }

    var mixesSpaces: Bool { Set(map(\.space)).count > 1 }
}

/// A note's markdown cut where a computer reported or Sam replied, so each part can be drawn
/// for what it is (DESIGN §6.6: "Run on <machine>" report, replies).
enum HandoffBodySegment: Identifiable, Hashable {
    case note(String)
    case report(machine: String, stamp: String?, text: String)
    case reply(stamp: String?, text: String)

    var id: String {
        switch self {
        case .note(let text): "note-\(text.hashValue)"
        case .report(let machine, let stamp, _): "report-\(machine)-\(stamp ?? "")"
        case .reply(let stamp, let text): "reply-\(stamp ?? "")-\(text.hashValue)"
        }
    }

    var isReport: Bool {
        if case .report = self { return true }
        return false
    }

    /// Cuts at the headings `handoff.sh` writes (`## Run on windows, 2026-11-26 15:05 · done`,
    /// `## Replies` with one `- <stamp> · <machine>: <text>` line per reply) and at the older
    /// `## Run on windows (…)` and `## Reply (…)`. The author's own text is cut at each of its
    /// headings too, so the reading position lands on the section being read (DESIGN §19.5).
    /// A heading inside a code fence is text.
    static func parse(_ body: String) -> [HandoffBodySegment] {
        var segments: [HandoffBodySegment] = []
        var current: (kind: Kind, lines: [String]) = (.note, [])
        var fence: String?

        func close() {
            let text = current.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            switch current.kind {
            case .note: if !text.isEmpty { segments.append(.note(text)) }
            case .report(let machine, let stamp): segments.append(.report(machine: machine, stamp: stamp, text: text))
            case .reply(let stamp): if !text.isEmpty { segments.append(.reply(stamp: stamp, text: text)) }
            case .replies: segments += replies(in: current.lines)
            }
        }

        for line in body.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) { fence = nil }
            } else if let marker = ["```", "~~~"].first(where: trimmed.hasPrefix) {
                fence = marker
            } else if let kind = Kind(heading: trimmed) {
                close()
                current = (kind, [])
                continue
            } else if case .note = current.kind, isHeading(trimmed) {
                close()
                current = (.note, [])
            }
            current.lines.append(line)
        }
        close()
        return segments
    }

    /// `# Title` to `###### Title`.
    private static func isHeading(_ line: String) -> Bool {
        let hashes = line.prefix { $0 == "#" }.count
        return (1...6).contains(hashes) && line.dropFirst(hashes).first == " "
    }

    /// The `## Replies` section: `- 2026-11-26 16:00 · iphone: Only the new ones.`; a line that
    /// is not a new reply continues the one above.
    private static func replies(in lines: [String]) -> [HandoffBodySegment] {
        var found: [(stamp: String?, text: String)] = []
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("- "), let reply = replyLine(String(trimmed.dropFirst(2))) {
                found.append(reply)
            } else if !trimmed.isEmpty {
                if found.isEmpty { found.append((nil, trimmed)) } else { found[found.count - 1].text += "\n" + trimmed }
            }
        }
        return found.map { .reply(stamp: $0.stamp, text: $0.text) }
    }

    private static func replyLine(_ line: String) -> (stamp: String?, text: String)? {
        guard let dot = line.range(of: " · "), let colon = line.range(of: ": ", range: dot.upperBound..<line.endIndex) else {
            return nil
        }
        let stamp = String(line[..<dot.lowerBound])
        guard LocalMoment(stamp) != nil else { return nil }
        return (stamp, String(line[colon.upperBound...]))
    }

    /// The body with a reply added as `handoff.sh reply` writes it, for a reply that waits in
    /// the outbox. The script keeps a reply on one line.
    static func appendingReply(_ text: String, at stamp: String, by author: String, to body: String) -> String {
        let line = "- \(stamp) · \(author): \(oneLine(text))"
        var lines = body.components(separatedBy: "\n")
        guard let heading = lines.firstIndex(of: "## Replies") else {
            return body.trimmingCharacters(in: .newlines) + "\n\n## Replies\n" + line
        }
        var end = lines[(heading + 1)...].firstIndex { $0.hasPrefix("## ") } ?? lines.endIndex
        while end > heading + 1, lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty { end -= 1 }
        lines.insert(line, at: end)
        return lines.joined(separator: "\n")
    }

    /// A reply as the note will hold it: its lines joined by spaces.
    static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private enum Kind {
        case note
        case report(machine: String, stamp: String?)
        case reply(stamp: String?)
        case replies

        init?(heading trimmed: String) {
            guard trimmed.hasPrefix("## ") else { return nil }
            let title = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            if title == "Replies" {
                self = .replies
            } else if title.hasPrefix("Run on ") {
                let rest = title.dropFirst("Run on ".count)
                if let comma = rest.firstIndex(of: ",") {
                    // `windows, 2026-11-26 15:05 · done`
                    let machine = rest[..<comma].trimmingCharacters(in: .whitespaces)
                    let tail = rest[rest.index(after: comma)...]
                    let stamp = (tail.range(of: " · ").map { tail[..<$0.lowerBound] } ?? tail).trimmingCharacters(in: .whitespaces)
                    guard !machine.isEmpty, LocalMoment(stamp) != nil else { return nil }
                    self = .report(machine: machine, stamp: stamp)
                } else {
                    let (machine, stamp) = Self.split(String(rest))
                    guard !machine.isEmpty, stamp != nil else { return nil }
                    self = .report(machine: machine, stamp: stamp)
                }
            } else {
                let (head, stamp) = Self.split(title)
                guard head == "Reply", stamp != nil else { return nil }
                self = .reply(stamp: stamp)
            }
        }

        /// `windows (2026-11-26 15:05)` → ("windows", "2026-11-26 15:05").
        private static func split(_ title: String) -> (String, String?) {
            guard title.hasSuffix(")"), let open = title.lastIndex(of: "(") else {
                return (title.trimmingCharacters(in: .whitespaces), nil)
            }
            let head = title[..<open].trimmingCharacters(in: .whitespaces)
            let stamp = String(title[title.index(after: open)..<title.index(before: title.endIndex)])
            return (head, LocalMoment(stamp) != nil ? stamp : nil)
        }
    }
}

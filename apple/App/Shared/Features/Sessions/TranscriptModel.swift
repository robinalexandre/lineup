import Foundation
import HubAPI
import HubCore
import Observation

/// What a transcript shows: a session's main stream or one of its sub-agents, opened at a message.
struct TranscriptTarget: Hashable, Sendable, Identifiable {
    var sessionID: String
    var stream: String = "main"
    var message: Int?
    /// The sub-agent's description, for the title before its header loads.
    var agentTitle: String?

    var isAgent: Bool { stream != "main" }

    var id: String { "\(sessionID)/\(stream)/\(message.map(String.init) ?? "-")" }

    static func session(_ id: String, message: Int? = nil) -> TranscriptTarget {
        TranscriptTarget(sessionID: id, message: message)
    }

    var route: Route {
        isAgent ? .sessions(.agent(session: sessionID, agent: stream)) : .sessions(.transcript(id: sessionID, message: message))
    }

    init(sessionID: String, stream: String = "main", message: Int? = nil, agentTitle: String? = nil) {
        self.sessionID = sessionID
        self.stream = stream
        self.message = message
        self.agentTitle = agentTitle
    }

    /// The transcript a Sessions route names, if it names one.
    init?(route: Route?) {
        switch route {
        case .sessions(.transcript(let id, let message))?: self.init(sessionID: id, message: message)
        case .sessions(.agent(let session, let agent))?: self.init(sessionID: session, stream: agent)
        default: return nil
        }
    }
}

/// One stream's messages, loaded by fixed pages from where the reading starts (DESIGN §6.7),
/// with the find state of ⌘F. The loaded window is always one run of consecutive indexes.
@Observable @MainActor
final class TranscriptModel {
    enum Phase: Equatable {
        case loading
        case loaded
        case failed(APIError)
    }

    /// How much of the stream find and share cover.
    enum Coverage: Equatable {
        /// The pages read so far.
        case loadedPart
        /// Reading the rest of the stream.
        case loading
        case whole
        /// The rest could not be read: only the loaded part is covered.
        case failed
    }

    enum PageEdge: Hashable {
        case top
        case bottom
    }

    let target: TranscriptTarget
    private(set) var messages: [Message] = []
    private(set) var phase: Phase = .loading
    private(set) var total = 0
    private(set) var isLoadingEarlier = false
    private(set) var isLoadingLater = false
    private(set) var coverage: Coverage = .loadedPart
    /// The message at the top of the screen when this transcript was last shown, if any.
    private(set) var restoredPosition: Int?
    /// The message to highlight once, for 2 s, when the transcript opens at a search hit.
    var highlighted: Int?
    /// The tools line that says, once, that tool outputs are not kept: the first one unfolded.
    private(set) var retentionNoteIndex: Int?

    var findText = "" {
        didSet { if findText != oldValue { updateMatches() } }
    }
    private(set) var matches: [Int] = []
    private(set) var currentMatch: Int?

    private var pageFailedAtEdge: Set<PageEdge> = []
    @ObservationIgnored private var anchored = false
    @ObservationIgnored private var wholeStreamRead: Task<Void, Never>?

    init(target: TranscriptTarget) {
        self.target = target
    }

    /// Shows what this transcript showed last time in this run at once, at the same message;
    /// `load` then revalidates it.
    func seed(from store: SessionsStore) {
        guard messages.isEmpty, let reading = store.reading(for: target), !reading.messages.isEmpty else { return }
        messages = reading.messages
        total = max(reading.total, (reading.messages.last?.index ?? -1) + 1)
        phase = .loaded
        restoredPosition = reading.position
        if restoredPosition == nil { highlightAnchor() }
        updateCoverage()
    }

    private func highlightAnchor() {
        if let message = target.message, messages.contains(where: { $0.index == message }) {
            highlighted = message
        }
    }

    /// Where the transcript scrolls as it first shows, given once in the life of the model (the
    /// view re-runs its load each time it appears): the current find match while find is open,
    /// else the message it was opened at. A reading that came back from the store stays put.
    func takeAnchor(findOpen: Bool) -> Int? {
        guard !anchored else { return nil }
        let anchor: Int?
        if findOpen {
            anchor = currentMatch
        } else if restoredPosition != nil {
            anchored = true
            return nil
        } else {
            anchor = target.message.flatMap { message in messages.contains { $0.index == message } ? message : nil }
        }
        if anchor != nil { anchored = true }
        return anchor
    }

    var firstIndex: Int? { messages.first?.index }
    var lastIndex: Int? { messages.last?.index }
    var hasEarlier: Bool { (firstIndex ?? 0) > 0 }
    var hasLater: Bool { (lastIndex ?? -1) < total - 1 }

    /// The first and last times of the stream, once all of it is loaded: a sub-agent's own span.
    var loadedSpan: (start: Date, end: Date)? {
        guard !hasEarlier, !hasLater, let start = messages.lazy.compactMap(\.ts).first,
              let end = messages.reversed().lazy.compactMap(\.ts).first
        else { return nil }
        return (start, end)
    }

    /// The prompts of the loaded messages, for a sub-agent's Sommaire and when the session's
    /// outline is not there yet.
    var promptIndices: [Int] {
        messages.filter { $0.role == .user && [.prompt, .command, .shell].contains($0.kind) }.map(\.index)
    }

    func load(using store: SessionsStore) async {
        let seeded = !messages.isEmpty
        if !seeded { phase = .loading }
        do {
            let page = try await store.messages(target.sessionID, stream: target.stream, around: target.message)
            if seeded {
                _ = merge(page)
            } else {
                replace(with: page)
                highlightAnchor()
            }
            phase = .loaded
            keep(in: store)
        } catch {
            if !seeded { phase = .failed(error) }
        }
    }

    /// Jumps to a message that may not be loaded yet: its page joins the window when it touches
    /// it, and replaces the window otherwise.
    func reveal(_ index: Int, using store: SessionsStore) async -> Bool {
        if messages.contains(where: { $0.index == index }) { return true }
        do {
            let page = try await store.messages(target.sessionID, stream: target.stream, around: index)
            if !merge(page) { replace(with: page) }
            keep(in: store)
            return messages.contains { $0.index == index }
        } catch {
            return false
        }
    }

    func loadEarlier(using store: SessionsStore) async {
        guard hasEarlier, !isLoadingEarlier, let first = firstIndex else { return }
        isLoadingEarlier = true
        defer { isLoadingEarlier = false }
        do {
            let page = try await store.messages(target.sessionID, stream: target.stream, page: store.page(of: first - 1))
            pageFailedAtEdge.remove(.top)
            _ = merge(page)
            keep(in: store)
        } catch {
            pageFailedAtEdge.insert(.top)
        }
    }

    func loadLater(using store: SessionsStore) async {
        guard hasLater, !isLoadingLater, let last = lastIndex else { return }
        isLoadingLater = true
        defer { isLoadingLater = false }
        do {
            let page = try await store.messages(target.sessionID, stream: target.stream, page: store.page(of: last + 1))
            pageFailedAtEdge.remove(.bottom)
            _ = merge(page)
            keep(in: store)
        } catch {
            pageFailedAtEdge.insert(.bottom)
        }
    }

    /// ⌘R: reads the last page again, which grows while the session runs.
    func refreshTail(using store: SessionsStore) async {
        guard let last = lastIndex, !isLoadingLater else { return }
        isLoadingLater = true
        defer { isLoadingLater = false }
        if let page = try? await store.messages(target.sessionID, stream: target.stream, page: store.page(of: last)) {
            _ = merge(page)
            keep(in: store)
        }
    }

    /// Reads the rest of the stream, 500 messages a request, so find and share cover all of it.
    /// A second caller (share while find is still reading) waits for the read under way.
    func loadWholeStream(using store: SessionsStore) async {
        if let running = wholeStreamRead {
            await running.value
            return
        }
        guard coverage == .loadedPart || coverage == .failed, phase == .loaded else { return }
        coverage = .loading
        let read = Task { await readWholeStream(using: store) }
        wholeStreamRead = read
        await read.value
        wholeStreamRead = nil
    }

    private func readWholeStream(using store: SessionsStore) async {
        do {
            while hasEarlier, let first = firstIndex {
                let page = try await store.messages(target.sessionID, stream: target.stream, span: .before(first))
                guard !page.messages.isEmpty, merge(page) else { break }
            }
            while hasLater, let last = lastIndex {
                let page = try await store.messages(target.sessionID, stream: target.stream, span: .after(last))
                guard !page.messages.isEmpty, merge(page) else { break }
            }
            keep(in: store)
            coverage = hasEarlier || hasLater ? .failed : .whole
        } catch {
            keep(in: store)
            coverage = .failed
        }
    }

    func failed(at edge: PageEdge) -> Bool { pageFailedAtEdge.contains(edge) }

    func retry(using store: SessionsStore) async {
        messages = []
        await load(using: store)
    }

    func noteUnfolded(_ index: Int) {
        if retentionNoteIndex == nil { retentionNoteIndex = index }
    }

    /// Lines that start unfolded appear in no set order: the note goes to the earliest.
    func noteShownUnfolded(_ index: Int) {
        retentionNoteIndex = min(retentionNoteIndex ?? index, index)
    }

    /// Adds a page that overlaps or touches the window, or replaces the window when empty.
    func apply(_ page: MessagesPage) {
        if !merge(page) { replace(with: page) }
    }

    @discardableResult
    private func merge(_ page: MessagesPage) -> Bool {
        guard let pageFirst = page.messages.first?.index, let pageLast = page.messages.last?.index else {
            total = max(total, page.total)
            return messages.isEmpty
        }
        if let first = firstIndex, let last = lastIndex, pageFirst > last + 1 || pageLast < first - 1 {
            return false
        }
        total = max(page.total, pageLast + 1)
        var byIndex = Dictionary(messages.map { ($0.index, $0) }, uniquingKeysWith: { _, new in new })
        for message in page.messages { byIndex[message.index] = message }
        messages = byIndex.values.sorted { $0.index < $1.index }
        updateCoverage()
        if !findText.isEmpty { updateMatches() }
        return true
    }

    private func replace(with page: MessagesPage) {
        messages = []
        total = 0
        pageFailedAtEdge = []
        if coverage == .whole { coverage = .loadedPart }
        merge(page)
    }

    private func updateCoverage() {
        if !hasEarlier, !hasLater {
            coverage = .whole
        } else if coverage == .whole {
            coverage = .loadedPart
        }
    }

    private func keep(in store: SessionsStore) {
        store.keep(messages: messages, total: total, for: target)
    }

    // MARK: Find

    func nextMatch() -> Int? { stepMatch(by: 1) }
    func previousMatch() -> Int? { stepMatch(by: -1) }

    private func stepMatch(by step: Int) -> Int? {
        guard !matches.isEmpty else { return nil }
        let position = currentMatch.flatMap { matches.firstIndex(of: $0) }
        let next = position.map { ($0 + step + matches.count) % matches.count } ?? (step > 0 ? 0 : matches.count - 1)
        currentMatch = matches[next]
        return currentMatch
    }

    var matchPosition: Int? {
        currentMatch.flatMap { matches.firstIndex(of: $0) }.map { $0 + 1 }
    }

    private func updateMatches() {
        let needle = Self.fold(findText.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else {
            matches = []
            currentMatch = nil
            return
        }
        matches = messages.filter { message in
            Self.searchableText(of: message).map { Self.fold($0).contains(needle) } ?? false
        }
        .map(\.index)
        if let currentMatch, matches.contains(currentMatch) { return }
        currentMatch = matches.first
    }

    static func searchableText(of message: Message) -> String? {
        if message.kind == .tools {
            return message.tools?.map { [$0.name, $0.label].compactMap { $0 }.joined(separator: " ") }.joined(separator: " ")
        }
        return message.text
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
    }

    // MARK: Share

    /// The whole stream as plain text, read first when only part of it is loaded. When the rest
    /// cannot be read, the text says that it covers the loaded part only.
    func exportText(using store: SessionsStore, title: String, ages: (Date) -> String) async -> String {
        await loadWholeStream(using: store)
        var text = plainText(title: title, ages: ages)
        if coverage != .whole {
            text += "\n\n" + SessionsCopy.string("sessions.transcript.share.partial")
        }
        return text
    }

    func plainText(title: String, ages: (Date) -> String) -> String {
        var lines = [title, ""]
        for message in messages {
            switch message.kind {
            case .prompt, .command, .shell:
                let time = message.ts.map(ages).map { " · \($0)" } ?? ""
                lines.append("\(SessionsCopy.role(.user, inAgent: target.isAgent))\(time)")
                lines.append(message.text ?? "")
                lines.append("")
            case .text, .question, .plan:
                if let text = message.text {
                    lines.append(text)
                    lines.append("")
                }
            case .shellOutput:
                var header = SessionsCopy.string("sessions.transcript.shell.output")
                if message.ok == false { header += " · " + SessionsCopy.string("sessions.transcript.shell.failed") }
                lines.append("[\(header)]")
                if let text = message.text, !text.isEmpty { lines.append(text) }
                lines.append("")
            case .tools:
                let names = message.toolCounts.map { "\($0.name.isEmpty ? "?" : $0.name) \($0.count)" }.joined(separator: " · ")
                lines.append("[\(names)]")
                lines.append("")
            case .compact:
                lines.append("— \(SessionsCopy.string("sessions.transcript.marker.compact")) —")
                lines.append("")
            case .turn:
                if let duration = message.durationMS {
                    lines.append(SessionsCopy.string("sessions.transcript.marker.turn \(Formatters.duration(duration / 1000))"))
                    lines.append("")
                }
            case .away:
                if let text = message.text, !text.isEmpty {
                    lines.append("(\(text))")
                    lines.append("")
                }
            case .unknown:
                break
            }
        }
        return SessionsCopy.redactedPlain(lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Keeps the reading on the same message through a relayout (a fold, the column resized, the
/// view rebuilt). Text reflows at the new width while the scroll offset stays in points, so the
/// scroll view reports the next message as the one at the top, just before or just after the
/// size change; that report is undone, and the position stays pinned for a short window.
struct ReadingPin {
    var window: TimeInterval = 0.8
    /// How long before a relayout a position change still counts as caused by it.
    var settle: TimeInterval = 0.15

    private(set) var pinned: Int?
    private var pinnedAt: Date = .distantPast
    private var lastChange: (from: Int?, at: Date)?

    /// Pins the position the view shows now, as it first appears.
    mutating func pin(_ id: Int?, at now: Date) {
        guard let id, id >= 0 else { return }
        pinned = id
        pinnedAt = now
    }

    /// A jump the app makes or a scroll the reader starts is never undone: only layout drift is.
    mutating func release() {
        pinned = nil
        lastChange = nil
    }

    /// A new position reported by the scroll view: the pinned one to go back to, or nil to keep it.
    mutating func reported(_ new: Int?, previous old: Int?, at now: Date) -> Int? {
        if let pinned, now.timeIntervalSince(pinnedAt) < window {
            return new == pinned ? nil : pinned
        }
        pinned = nil
        lastChange = (old, now)
        return nil
    }

    /// The width changed: the position to go back to, if the scroll view already moved off it.
    mutating func relayout(showing current: Int?, at now: Date) -> Int? {
        var keep = current
        if let change = lastChange, now.timeIntervalSince(change.at) < settle, let from = change.from {
            keep = from
        }
        guard let keep, keep >= 0 else { return nil }
        pin(keep, at: now)
        return keep == current ? nil : keep
    }
}

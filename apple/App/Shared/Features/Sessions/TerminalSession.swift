import Foundation
import HubAPI
import HubCore
import Observation

/// The screen a terminal draws on (the SwiftTerm view, behind `TerminalSurface`): what the session
/// writes to it and what it can be asked.
@MainActor
protocol TerminalScreen: AnyObject {
    /// Output of the shell, to draw.
    func write(_ text: String)
    /// The output starts again from here (the hub no longer kept the offset read last).
    func reset()
    /// The text selected on the screen, for "Copier".
    func selection() -> String?
    /// Brings the keyboard up.
    func focus()
}

/// An interactive terminal in a session's folder (hub-api.md §8.22, `sessions_terminal`), as the
/// web app's `TerminalDialog` drives it: open once the user confirmed, long-poll what the shell
/// says from an offset, send the keys in order and in pieces, resize, and close on leaving. Nothing
/// typed or shown is kept: the screen's scrollback lives in the view and goes with it.
@Observable @MainActor
final class TerminalSession {
    enum Phase: Equatable {
        case opening
        case open
        /// The shell ended or the link was lost; the note says which.
        case ended
        /// It could not open.
        case failed
    }

    let sessionID: String
    let machine: String
    private(set) var phase: Phase = .opening
    /// What happened, in words, once something did.
    private(set) var note: String?
    /// Sticky: the next key typed goes with Ctrl (or Alt), then both let go.
    var ctrl = false
    var alt = false

    @ObservationIgnored weak var screen: (any TerminalScreen)?
    @ObservationIgnored private let store: SessionsRemoteStore
    @ObservationIgnored private var terminalID: String?
    /// What the screen last said it holds, in columns and rows.
    @ObservationIgnored private var size = (cols: 80, rows: 24)
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var sender: Task<Void, Never>?
    /// One key per terminal as confirmed: a second open of the same one never makes a second shell.
    @ObservationIgnored private let openKey = UUID().uuidString.lowercased()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var closed = false

    /// A hub that answers after its wait; one that answers at once with nothing is not hammered.
    private static let readWait = 20
    private static let minimumRead: Duration = .milliseconds(250)
    private static let retries = 3

    init(sessionID: String, machine: String, store: SessionsRemoteStore) {
        self.sessionID = sessionID
        self.machine = machine
        self.store = store
    }

    var isLive: Bool { phase == .open }

    /// Opens the terminal at the size the screen has; once only.
    func start() {
        guard !started else { return }
        started = true
        reader = Task { [self] in await run() }
    }

    private func run() async {
        do throws(APIError) {
            let opened = try await store.openTerminal(
                sessionID: sessionID, cols: size.cols, rows: size.rows, key: openKey)
            terminalID = opened.id
            guard !closed, !Task.isCancelled else {
                await endOnHub()
                return
            }
            phase = .open
            screen?.focus()
        } catch {
            guard error != .cancelled, !closed else { return }
            note = "\(SessionsCopy.string("sessions.terminal.failed")) \(SessionsRemoteCopy.message(for: error))"
            phase = .failed
            return
        }
        await readLoop()
    }

    private func readLoop() async {
        guard let id = terminalID else { return }
        var offset = 0
        var failures = 0
        while !Task.isCancelled, !closed {
            let asked = ContinuousClock.now
            do throws(APIError) {
                let read = try await store.readTerminal(id, after: offset, wait: Self.readWait)
                failures = 0
                if read.reset { screen?.reset() }
                if !read.data.isEmpty { screen?.write(read.data) }
                offset = read.offset
                if read.terminal.isClosed {
                    note = Self.ending(read.terminal)
                    phase = .ended
                    return
                }
                let elapsed = ContinuousClock.now - asked
                if read.data.isEmpty, elapsed < Self.minimumRead {
                    try? await Task.sleep(for: Self.minimumRead - elapsed)
                }
            } catch {
                if error == .cancelled || Task.isCancelled || closed { return }
                failures += 1
                if failures >= Self.retries {
                    note = "\(SessionsCopy.string("sessions.terminal.lost")) \(SessionsRemoteCopy.message(for: error))"
                    phase = .ended
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// "Le shell s’est terminé (code 0)." and why, in the hub's words.
    static func ending(_ terminal: RemoteTerminal) -> String {
        let first =
            terminal.exitCode.map { SessionsCopy.string("sessions.terminal.exited \($0)") }
            ?? SessionsCopy.string("sessions.terminal.closed")
        return [first, terminal.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: Keys

    /// What was typed on the keyboard, with Ctrl and Alt when they are held; they let go after it.
    func type(_ data: String) {
        let sent = TerminalKeys.applying(ctrl: ctrl, alt: alt, to: data)
        if ctrl || alt {
            ctrl = false
            alt = false
        }
        send(sent)
    }

    /// A key of the row (Esc, Tab, an arrow), sent as it is.
    func press(_ keys: String) {
        send(keys)
        screen?.focus()
    }

    /// Keys to the shell, in order, a piece at a time; a failure is said once and the rest dropped.
    /// Typed before the shell opened, they are dropped: the shell was not there to read them.
    private func send(_ data: String) {
        guard !data.isEmpty, phase == .open else { return }
        let previous = sender
        sender = Task { [self] in
            await previous?.value
            guard let id = terminalID, !closed else { return }
            for piece in TerminalKeys.pieces(of: data) {
                do throws(APIError) {
                    try await store.typeInTerminal(id, data: piece)
                } catch {
                    if error != .cancelled { note = SessionsRemoteCopy.message(for: error) }
                    return
                }
            }
        }
    }

    /// The screen has another size: the shell is told, once it is there.
    func resize(cols: Int, rows: Int) {
        guard cols > 0, rows > 0, (cols, rows) != (size.cols, size.rows) else { return }
        size = (cols, rows)
        guard let id = terminalID, phase == .open else { return }
        Task { [self] in
            try? await store.resizeTerminal(id, cols: cols, rows: rows)
        }
    }

    // MARK: Closing

    /// Leaving the screen ends the shell; the hub closes it by itself if this call is lost.
    func close() {
        guard !closed else { return }
        closed = true
        reader?.cancel()
        sender?.cancel()
        Task { [self] in await endOnHub() }
    }

    private func endOnHub() async {
        guard let id = terminalID else { return }
        terminalID = nil
        try? await store.closeTerminal(id)
    }
}

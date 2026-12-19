import SwiftTerm
import SwiftUI

/// SwiftTerm's `TerminalView` (UIKit on iPhone and iPad, AppKit on the Mac) in SwiftUI, drawing what
/// a `TerminalSession` receives and handing it the keys typed and the size the view settles on.
/// Nothing but SwiftTerm is imported here: the types of `HubCore` stay out of this file, a few of
/// them sharing their names with SwiftTerm's.
@MainActor
final class TerminalCoordinator: TerminalViewDelegate, TerminalScreen {
    private let session: TerminalSession
    private weak var view: TerminalView?

    init(session: TerminalSession) {
        self.session = session
    }

    func attach(_ view: TerminalView) {
        self.view = view
        session.screen = self
    }

    func detach() {
        if session.screen === self { session.screen = nil }
        view = nil
    }

    // MARK: TerminalScreen

    func write(_ text: String) { view?.feed(text: text) }

    func reset() { view?.resetToInitialState() }

    func selection() -> String? { view?.getSelection() }

    func focus() {
        guard let view else { return }
        #if os(iOS)
        _ = view.becomeFirstResponder()
        #else
        view.window?.makeFirstResponder(view)
        #endif
    }

    // MARK: TerminalViewDelegate

    /// The view settled on a number of columns and rows: the shell is told (and opened with them).
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        session.resize(cols: newCols, rows: newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {}

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    /// The keys typed on the keyboard, as bytes the shell reads. Never fed back to the screen from
    /// here: the callback runs with the terminal's lock held.
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        session.type(String(decoding: Array(data), as: UTF8.self))
    }

    func scrolled(source: TerminalView, position: Double) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

#if os(iOS)
struct TerminalSurface: UIViewRepresentable {
    let session: TerminalSession
    let fontSize: CGFloat

    func makeCoordinator() -> TerminalCoordinator { TerminalCoordinator(session: session) }

    func makeUIView(context: Context) -> TerminalView {
        let view = TerminalView(frame: .zero)
        view.terminalDelegate = context.coordinator
        view.font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        context.coordinator.attach(view)
        return view
    }

    func updateUIView(_ view: TerminalView, context: Context) {
        if view.font.pointSize != fontSize {
            view.font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        }
    }

    static func dismantleUIView(_ view: TerminalView, coordinator: TerminalCoordinator) {
        coordinator.detach()
    }
}
#else
struct TerminalSurface: NSViewRepresentable {
    let session: TerminalSession
    let fontSize: CGFloat

    func makeCoordinator() -> TerminalCoordinator { TerminalCoordinator(session: session) }

    func makeNSView(context: Context) -> TerminalView {
        let view = TerminalView(frame: .zero)
        view.terminalDelegate = context.coordinator
        view.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        context.coordinator.attach(view)
        return view
    }

    func updateNSView(_ view: TerminalView, context: Context) {
        if view.font.pointSize != fontSize {
            view.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        }
    }

    static func dismantleNSView(_ view: TerminalView, coordinator: TerminalCoordinator) {
        coordinator.detach()
    }
}
#endif

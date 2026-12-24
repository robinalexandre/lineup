import HubCore
import HubDesign
import SwiftUI

/// A terminal opened for a session, as `.sheet(item:)` takes it.
struct TerminalLaunch: Identifiable, Equatable {
    let id = UUID()
    let sessionID: String
    let machine: String
}

/// The interactive terminal of a session (hub-api.md §8.22), shown once the user confirmed: the
/// SwiftTerm screen, what happened under it, and the key row of the web app's terminal (Esc, Tab,
/// sticky Ctrl and Alt, the arrows, copy, paste and the text size). Closing it, or leaving the
/// screen, ends the shell.
struct TerminalSheet: View {
    @State private var session: TerminalSession
    @Environment(\.dismiss) private var dismiss
    @Environment(ToastCenter.self) private var toasts
    @AppStorage("sessions.terminal.fontSize") private var fontSize = 13.0
    /// The user's own keys, kept on this device only (never sent to the hub): at most 12.
    @AppStorage("sessions.terminal.customKeys") private var storedKeys = "[]"
    @State private var addingKey = false
    @State private var newLabel = ""
    @State private var newKeys = ""

    private static let sizes: [Double] = [10, 12, 13, 14, 16, 18, 22]

    private var customKeys: [TerminalCustomKey] { TerminalCustomKeys.decode(storedKeys) }

    init(launch: TerminalLaunch, store: SessionsRemoteStore) {
        _session = State(initialValue: TerminalSession(sessionID: launch.sessionID, machine: launch.machine, store: store))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TerminalSurface(session: session, fontSize: CGFloat(fontSize))
                    .accessibilityLabel(Text(SessionsCopy.string("sessions.terminal.screen")))
                    .accessibilityIdentifier("TerminalScreen")
                status
                keyRow
            }
            .navigationTitle(SessionsCopy.string("sessions.terminal.title \(session.machine)"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.isLive || session.phase == .opening ? SessionsCopy.string("sessions.terminal.close") : CommonCopy.close) {
                        dismiss()
                    }
                    .accessibilityIdentifier("TerminalClose")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 640, idealWidth: 780, minHeight: 440, idealHeight: 540)
        #endif
        // The screen has its size once it is laid out; the shell opens with it.
        .task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            session.start()
        }
        .onDisappear { session.close() }
        .interactiveDismissDisabled(session.isLive)
        .alert(SessionsCopy.string("sessions.terminal.key.add"), isPresented: $addingKey) {
            TextField(SessionsCopy.string("sessions.terminal.key.label"), text: $newLabel)
            TextField(SessionsCopy.string("sessions.terminal.key.sends"), text: $newKeys)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            Button(SessionsCopy.string("sessions.terminal.key.save")) { saveKey() }
            Button(CommonCopy.cancel, role: .cancel) { newLabel = ""; newKeys = "" }
        } message: {
            Text(SessionsCopy.string("sessions.terminal.key.help"))
        }
    }

    // MARK: Parts

    @ViewBuilder
    private var status: some View {
        if session.phase == .opening {
            Text(SessionsCopy.string("sessions.terminal.opening"))
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.xs)
        }
        if let note = session.note {
            Text(SessionsRemoteCopy.markdown(note))
                .font(.hub.footnote)
                .foregroundStyle(session.phase == .ended || session.phase == .failed ? Color.hub.statusAttentionText : .secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.xs)
                .accessibilityIdentifier("TerminalNote")
        }
    }

    private var keyRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                key(SessionsCopy.string("sessions.terminal.esc")) { session.press(TerminalKeys.escape) }
                key(SessionsCopy.string("sessions.terminal.tab")) { session.press(TerminalKeys.tab) }
                modifier(SessionsCopy.string("sessions.terminal.ctrl"), isOn: Binding(get: { session.ctrl }, set: { session.ctrl = $0 }))
                modifier(SessionsCopy.string("sessions.terminal.alt"), isOn: Binding(get: { session.alt }, set: { session.alt = $0 }))
                arrow("arrow.left", label: "sessions.terminal.left", keys: TerminalKeys.left)
                arrow("arrow.down", label: "sessions.terminal.down", keys: TerminalKeys.down)
                arrow("arrow.up", label: "sessions.terminal.up", keys: TerminalKeys.up)
                arrow("arrow.right", label: "sessions.terminal.right", keys: TerminalKeys.right)
                Divider().frame(height: 20)
                ForEach(customKeys) { custom in
                    key(custom.label) { session.press(custom.data) }
                        .contextMenu {
                            Button(SessionsCopy.string("sessions.terminal.key.remove \(custom.label)"), role: .destructive) { remove(custom) }
                        }
                        .accessibilityHint(Text(SessionsCopy.string("sessions.terminal.key.hint")))
                }
                if customKeys.count < TerminalCustomKeys.maxCount {
                    Button(SessionsCopy.string("sessions.terminal.key.add"), systemImage: "plus") { addingKey = true }
                        .labelStyle(.iconOnly)
                        .accessibilityLabel(SessionsCopy.string("sessions.terminal.key.add"))
                }
                Divider().frame(height: 20)
                key(SessionsCopy.string("sessions.terminal.copy"), action: copySelection)
                key(SessionsCopy.string("sessions.terminal.paste"), action: paste)
                Button { step(-1) } label: { Text(verbatim: "A−").frame(minWidth: 24) }
                    .accessibilityLabel(SessionsCopy.string("sessions.terminal.smaller"))
                    .help(SessionsCopy.string("sessions.terminal.smaller"))
                Button { step(1) } label: { Text(verbatim: "A+").frame(minWidth: 24) }
                    .accessibilityLabel(SessionsCopy.string("sessions.terminal.larger"))
                    .help(SessionsCopy.string("sessions.terminal.larger"))
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
        }
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(SessionsCopy.string("sessions.terminal.keys")))
    }

    private func key(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .disabled(!session.isLive)
    }

    private func modifier(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .toggleStyle(.button)
            .disabled(!session.isLive)
    }

    private func arrow(_ symbol: String, label: String.LocalizationValue, keys: String) -> some View {
        Button { session.press(keys) } label: { Image(systemName: symbol).frame(minWidth: 20) }
            .accessibilityLabel(SessionsCopy.string(label))
            .disabled(!session.isLive)
    }

    // MARK: Actions

    private func copySelection() {
        guard let text = session.screen?.selection(), !text.isEmpty else { return }
        SessionsClipboard.copy(text)
        toasts.show(ToastItem(SessionsCopy.string("sessions.terminal.copied"), symbol: "doc.on.doc", duration: 2))
    }

    private func paste() {
        guard let text = SessionsClipboard.text(), !text.isEmpty else { return }
        session.press(text)
    }

    private func saveKey() {
        defer {
            newLabel = ""
            newKeys = ""
        }
        guard customKeys.count < TerminalCustomKeys.maxCount, let made = TerminalCustomKeys.make(label: newLabel, keys: newKeys) else { return }
        storedKeys = TerminalCustomKeys.encode(customKeys + [made])
    }

    private func remove(_ custom: TerminalCustomKey) {
        storedKeys = TerminalCustomKeys.encode(customKeys.filter { $0 != custom })
    }

    private func step(_ by: Int) {
        let at = Self.sizes.firstIndex(where: { $0 >= fontSize }) ?? 2
        let next = min(max(at + by, 0), Self.sizes.count - 1)
        fontSize = Self.sizes[next]
    }
}

extension View {
    /// What opening a terminal shows on a session's screen: the confirmation, the sheet, and the
    /// hint when the computer's own switch is off.
    func terminalPresentation(
        machine: String, sessionID: String, store: SessionsRemoteStore, confirms: Binding<Bool>,
        launch: Binding<TerminalLaunch?>, hint: Binding<String?>
    ) -> some View {
        modifier(
            TerminalPresentation(
                machine: machine, sessionID: sessionID, store: store, confirms: confirms, launch: launch, hint: hint))
    }
}

private struct TerminalPresentation: ViewModifier {
    let machine: String
    let sessionID: String
    let store: SessionsRemoteStore
    @Binding var confirms: Bool
    @Binding var launch: TerminalLaunch?
    @Binding var hint: String?

    func body(content: Content) -> some View {
        content
            .sheet(item: $launch) { launch in
                TerminalSheet(launch: launch, store: store)
            }
            .alert(SessionsCopy.string("sessions.terminal.confirm.title \(machine)"), isPresented: $confirms) {
                Button(SessionsCopy.string("sessions.terminal.confirm.action")) {
                    launch = TerminalLaunch(sessionID: sessionID, machine: machine)
                }
                Button(CommonCopy.cancel, role: .cancel) {}
            } message: {
                Text(message)
            }
            .alert(
                SessionsCopy.string("sessions.terminal.action"),
                isPresented: Binding(get: { hint != nil }, set: { if !$0 { hint = nil } })
            ) {
                Button(CommonCopy.close, role: .cancel) {}
            } message: {
                Text(SessionsRemoteCopy.markdown(hint ?? ""))
            }
    }

    private var message: String {
        [
            SessionsCopy.string("sessions.terminal.confirm.body"), SessionsCopy.string("sessions.terminal.confirm.kept"),
            SessionsCopy.string("sessions.terminal.confirm.idle"),
        ].joined(separator: "\n\n")
    }
}

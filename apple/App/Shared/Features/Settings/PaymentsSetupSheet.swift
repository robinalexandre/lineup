import HubAPI
import HubCore
import HubDesign
import SwiftUI
import UniformTypeIdentifiers

/// Configurer les paiements (hub-api.md §45.1): the remote browser, the card's key made by the
/// server, the user's validation code kept once their authenticator app gave a first one, then
/// the switch and the restart. The code's secret stays in this view's state, and goes with it.
struct PaymentsSetupSheet: View {
    /// The sheet's `guide` field that opens this screen.
    static let target = "payments_setup"

    /// Payments run: the caller opens Paiements, where the card is saved.
    let finished: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var setup: PaymentsSetup?
    @State private var loadError: APIError?
    @State private var makingKey = false
    @State private var keyProblem: String?
    @State private var enrollment: CodeEnrollment?
    @State private var code = ""
    @State private var startingCode = false
    @State private var confirming = false
    @State private var codeProblem: String?
    @State private var phase = Phase.idle
    @State private var turnProblem: String?

    enum Phase: Equatable {
        case idle
        case turningOn
        /// The server restarts: its setup is read until payments run.
        case waiting
        /// It did not answer as running in time.
        case slow
        /// Turned on, on a server its user restarts by hand.
        case byHand
    }

    var body: some View {
        NavigationStack {
            Form {
                if let setup {
                    if setup.available {
                        steps(setup)
                    } else {
                        Section {
                            SettingsNotice(
                                symbol: "exclamationmark.triangle.fill", tone: .hub.statusPending,
                                text: PaymentsCopy.string("payments.setup.unavailable"))
                        }
                    }
                } else if let loadError {
                    Section { SettingsErrorRow(error: loadError) { Task { await load() } } }
                } else {
                    Section { ProgressView().frame(maxWidth: .infinity) }
                }
            }
            .settingsForm()
            .navigationTitle(PaymentsCopy.string("payments.setup.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.close) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 540, idealWidth: 580, minHeight: 620, idealHeight: 720)
        #endif
        .task { await load() }
        .task(id: phase) {
            guard phase == .waiting else { return }
            await waitUntilRunning()
        }
        .onDisappear { forgetCode() }
    }

    // MARK: The steps

    @ViewBuilder private func steps(_ setup: PaymentsSetup) -> some View {
        Section {
            Text(PaymentsCopy.string("payments.setup.intro"))
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .listRowBackground(Color.clear)
        }
        browserStep(setup)
        keyStep(setup)
        codeStep(setup)
        turnOnStep(setup)
    }

    private func browserStep(_ setup: PaymentsSetup) -> some View {
        Section {
            if setup.browserSet {
                done("payments.setup.browser.ready", id: "payments-setup.browser.ready")
            } else {
                SettingsNotice(
                    symbol: "globe", tone: .hub.statusPending, text: PaymentsCopy.string("payments.setup.browser.missing"),
                    action: (title: PaymentsCopy.string("payments.setup.check_again"), perform: { Task { await load() } }))
            }
        } header: {
            Text(PaymentsCopy.string("payments.setup.browser"))
        }
    }

    private func keyStep(_ setup: PaymentsSetup) -> some View {
        Section {
            if setup.keySet {
                done("payments.setup.key.ready", id: "payments-setup.key.ready")
            } else {
                Button(PaymentsCopy.string("payments.setup.key.make"), systemImage: "key") { Task { await makeKey() } }
                    .disabled(makingKey)
                    .showsProgress(makingKey)
                    .accessibilityIdentifier("payments-setup.key.make")
            }
            problem(keyProblem, id: "payments-setup.key.problem")
        } header: {
            Text(PaymentsCopy.string("payments.setup.key"))
        } footer: {
            SettingsFooter(PaymentsCopy.string("payments.setup.key.footer"))
        }
    }

    private func codeStep(_ setup: PaymentsSetup) -> some View {
        Section {
            if setup.codeSet {
                done("payments.setup.code.ready", id: "payments-setup.code.ready")
            } else {
                Text(PaymentsCopy.string("payments.setup.code.text"))
                    .fixedSize(horizontal: false, vertical: true)
                if let enrollment {
                    enrolling(enrollment)
                } else {
                    Button(PaymentsCopy.string("payments.setup.code.start"), systemImage: "qrcode") { Task { await startCode() } }
                        .disabled(startingCode)
                        .showsProgress(startingCode)
                        .accessibilityIdentifier("payments-setup.code.start")
                }
                problem(codeProblem, id: "payments-setup.code.problem")
            }
        } header: {
            Text(PaymentsCopy.string("payments.setup.code"))
        } footer: {
            SettingsFooter(PaymentsCopy.string(setup.codeSet ? "payments.setup.code.ready.footer" : "payments.setup.code.footer"))
        }
    }

    /// An iPhone cannot scan its own screen: the link that opens its authenticator app comes
    /// first, the code to scan is for another device.
    @ViewBuilder private func enrolling(_ enrollment: CodeEnrollment) -> some View {
        if let url = enrollment.url {
            Button(PaymentsCopy.string("payments.setup.code.open"), systemImage: "key.horizontal") {
                openURL(url) { opened in
                    if !opened { codeProblem = PaymentsCopy.string("payments.setup.code.no_app") }
                }
            }
            .accessibilityIdentifier("payments-setup.code.open")
        }
        VStack(spacing: Spacing.s) {
            Text(PaymentsCopy.string("payments.setup.code.scan"))
                .font(.hub.rowContext)
                .foregroundStyle(Color.hub.rowSecondary)
                .multilineTextAlignment(.center)
            SettingsQRCode(text: enrollment.uri)
                .frame(width: 180, height: 180)
                .padding(Spacing.m)
                .background(.white, in: .rect(cornerRadius: 12))
                .privacySensitive()
                .accessibilityElement()
                .accessibilityLabel(PaymentsCopy.string("payments.setup.code.qr"))
                .accessibilityIdentifier("payments-setup.code.qr")
        }
        .frame(maxWidth: .infinity)
        Button(PaymentsCopy.string("payments.setup.code.copy"), systemImage: "doc.on.doc") { copy(enrollment.secret) }
            .accessibilityIdentifier("payments-setup.code.copy")
        TextField(PaymentsCopy.string("payments.setup.code.field"), text: $code)
            .monospacedDigit()
            .autocorrectionDisabled()
            #if os(iOS)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
            #endif
            .onSubmit { Task { await confirmCode() } }
            .onChange(of: code) { _, typed in if !typed.isEmpty { codeProblem = nil } }
            .accessibilityIdentifier("payments-setup.code.field")
        Button(PaymentsCopy.string("payments.setup.code.confirm"), systemImage: "checkmark") { Task { await confirmCode() } }
            .disabled(trimmedCode.isEmpty || confirming || startingCode)
            .showsProgress(confirming)
            .accessibilityIdentifier("payments-setup.code.confirm")
        Button(PaymentsCopy.string("payments.setup.code.again"), systemImage: "arrow.clockwise") { Task { await startCode() } }
            .disabled(confirming || startingCode)
            .showsProgress(startingCode)
    }

    private func turnOnStep(_ setup: PaymentsSetup) -> some View {
        Section {
            if setup.running {
                done("payments.setup.running", id: "payments-setup.running")
                Button(PaymentsCopy.string("payments.setup.card"), systemImage: "creditcard") {
                    dismiss()
                    finished()
                }
                .accessibilityIdentifier("payments-setup.card")
            } else {
                switch phase {
                case .idle:
                    Button(PaymentsCopy.string("payments.setup.turn_on"), systemImage: "power") { Task { await turnOn() } }
                        .disabled(!setup.isComplete)
                        .accessibilityIdentifier("payments-setup.turn-on")
                case .turningOn, .waiting:
                    HStack(spacing: Spacing.m) {
                        ProgressView()
                        Text(PaymentsCopy.string("payments.setup.restarting"))
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                case .slow, .byHand:
                    SettingsNotice(
                        symbol: "clock", tone: .hub.statusPending,
                        text: PaymentsCopy.string(phase == .slow ? "payments.setup.slow" : "payments.setup.by_hand"),
                        action: (title: PaymentsCopy.string("payments.setup.check_again"), perform: { phase = .waiting }))
                }
                problem(turnProblem, id: "payments-setup.turn-on.problem")
            }
        } header: {
            Text(PaymentsCopy.string("payments.setup.on"))
        } footer: {
            if !setup.running {
                SettingsFooter(PaymentsCopy.string(setup.isComplete ? "payments.setup.on.footer" : "payments.setup.on.wait"))
            }
        }
    }

    private func done(_ key: String.LocalizationValue, id: String) -> some View {
        Label(PaymentsCopy.string(key), systemImage: "checkmark.circle.fill")
            .foregroundStyle(Color.hub.statusOkText)
            .accessibilityIdentifier(id)
    }

    @ViewBuilder private func problem(_ text: String?, id: String) -> some View {
        if let text {
            Label(text, systemImage: "exclamationmark.circle.fill")
                .foregroundStyle(Color.hub.statusAttentionText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id)
        }
    }

    // MARK: Calls

    private var client: any HubClientProtocol { model.repository.client }
    private var trimmedCode: String { code.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func load() async {
        do throws(APIError) {
            setup = try await client.send(Routes.Payments.setup()).setup
            loadError = nil
        } catch {
            loadError = error
        }
    }

    private func makeKey() async {
        guard !makingKey else { return }
        makingKey = true
        defer { makingKey = false }
        keyProblem = nil
        do throws(APIError) {
            setup = try await client.send(Routes.Payments.makeKey()).setup
        } catch {
            keyProblem = Self.words(error)
        }
    }

    private func startCode() async {
        guard !startingCode else { return }
        startingCode = true
        defer { startingCode = false }
        forgetCode()
        do throws(APIError) {
            enrollment = try await client.send(Routes.Payments.startCode()).enrollment
        } catch {
            codeProblem = Self.words(error)
            if error.code == "already_set" { await load() }
        }
    }

    private func confirmCode() async {
        guard !confirming, !trimmedCode.isEmpty else { return }
        confirming = true
        defer { confirming = false }
        codeProblem = nil
        do throws(APIError) {
            setup = try await client.send(Routes.Payments.confirmCode(trimmedCode)).setup
            forgetCode()
        } catch {
            if error.code == "expired" || error.code == "already_set" { forgetCode() }
            code = ""
            codeProblem = Self.words(error)
            if error.code == "already_set" { await load() }
        }
    }

    private func turnOn() async {
        turnProblem = nil
        phase = .turningOn
        do throws(APIError) {
            _ = try await FeatureSwitching.turn("payments", on: true, model: model)
        } catch {
            turnProblem = FeatureSwitching.message(for: error)
            phase = .idle
            return
        }
        guard setup?.restartAvailable == true else {
            phase = .byHand
            return
        }
        phase = await FeatureSwitching.restart(model: model) ? .waiting : .idle
    }

    /// The setup read every two seconds; the server does not answer while it restarts.
    private func waitUntilRunning() async {
        for _ in 0..<45 {
            try? await Task.sleep(for: .seconds(2))
            if Task.isCancelled { return }
            guard let found = try? await client.send(Routes.Payments.setup()).setup else { continue }
            setup = found
            if found.running {
                await model.capabilities.refresh(using: client)
                phase = .idle
                return
            }
        }
        phase = .slow
    }

    private func forgetCode() {
        enrollment = nil
        code = ""
        codeProblem = nil
    }

    /// Kept to this device and for two minutes where the system allows it: it is a secret.
    private func copy(_ secret: String) {
        #if os(iOS)
        UIPasteboard.general.setItems(
            [[UTType.plainText.identifier: secret]], options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
        #else
        let pasteboard = NSPasteboard.general
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(secret, forType: .string)
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        #endif
        model.toasts.show(ToastItem(PaymentsCopy.string("payments.setup.code.copied"), symbol: "doc.on.doc"))
    }

    static func words(_ error: APIError) -> String {
        switch error {
        case .proofBlocked: PaymentsCopy.string("payments.setup.error.blocked")
        case .server(_, "proof_refused"?, _), .invalid: PaymentsCopy.string("payments.setup.error.wrong")
        case .server(_, "expired"?, _): PaymentsCopy.string("payments.setup.error.expired")
        case .server(_, "already_set"?, _): PaymentsCopy.string("payments.setup.error.already_set")
        case .server(_, "not_available"?, _): PaymentsCopy.string("payments.setup.unavailable")
        case .server(_, "untrusted_pairing"?, _): PaymentsCopy.string("payments.setup.error.untrusted")
        default: FeatureConfigureSheet.message(for: error)
        }
    }
}

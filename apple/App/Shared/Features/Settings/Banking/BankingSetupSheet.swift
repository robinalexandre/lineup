import HubAPI
import HubCore
import HubDesign
import SwiftUI
import UniformTypeIdentifiers

/// Configurer pas à pas (hub-api.md §41.1): the server makes its own keys, the user creates an
/// Enable Banking account and registers an application with the server's certificate and
/// redirect URL, pastes its ID, and the app turns the connector on and restarts the server.
/// No key ever goes through the app: only the certificate, which is public.
struct BankingSetupSheet: View {
    /// The sheet's `guide` field that opens this screen.
    static let target = "banking_setup"

    /// Called once a bank is connected from the last step, or on Open Bank accounts: the caller
    /// opens the Bank accounts screen.
    let finished: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var setup: BankingSetup?
    @State private var loadError: APIError?
    @State private var keysError: APIError?
    @State private var appID = ""
    @State private var checking = false
    @State private var application: BankingApplication?
    @State private var checkError: APIError?
    @State private var phase = Phase.idle
    @State private var turnError: APIError?
    @State private var exporting = false
    @State private var certificateFile: URL?
    @State private var connecting: BankConnectStart?
    @State private var connectModel: BankingModel?

    enum Phase: Equatable {
        case idle
        case turningOn
        /// The server restarts: its setup is read until the connector runs.
        case waiting
        /// It did not answer as running in time.
        case slow
    }

    var body: some View {
        NavigationStack {
            Form {
                if let setup {
                    steps(setup)
                } else if let loadError {
                    Section { BankingSetupErrorRow(error: loadError) { Task { await load() } } }
                } else {
                    Section { ProgressView().frame(maxWidth: .infinity) }
                }
            }
            .settingsForm()
            .navigationTitle(BankingCopy.string("banking.setup.title"))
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
        .fileExporter(
            isPresented: $exporting, document: CertificateDocument(text: setup?.certificate ?? ""),
            contentType: CertificateDocument.type, defaultFilename: CertificateDocument.filename
        ) { _ in }
        .sheet(item: $connecting) { start in
            if let connectModel {
                BankConnectSheet(banking: connectModel, start: start) { _ in
                    connecting = nil
                    open()
                }
            }
        }
        .task { await load() }
        .task(id: phase) {
            guard phase == .waiting else { return }
            await waitUntilRunning()
        }
    }

    // MARK: The steps

    @ViewBuilder private func steps(_ setup: BankingSetup) -> some View {
        Section {
            Text(BankingCopy.string("banking.setup.intro"))
                .font(.hub.footnote)
                .foregroundStyle(Color.hub.rowSecondary)
                .listRowBackground(Color.clear)
        }
        accountStep(setup)
        applicationStep(setup)
        appIDStep(setup)
        turnOnStep(setup)
        if setup.running, phase == .idle { connectStep() }
    }

    /// The console's own linking only activated the application: the consent Lineup reads with
    /// is asked here, once, on the bank's page.
    private func connectStep() -> some View {
        Section {
            Text(BankingCopy.string("banking.setup.step5.text"))
                .font(.hub.rowContext)
                .foregroundStyle(Color.hub.rowSecondary)
            Button(BankingCopy.string("banking.setup.connect"), systemImage: "link") {
                if connectModel == nil { connectModel = BankingModel(client: model.repository.client) }
                connecting = BankConnectStart(bank: "", country: "")
            }
            .accessibilityIdentifier("banking-setup.connect")
        } header: {
            Text(BankingCopy.string("banking.setup.step5"))
        }
    }

    private func accountStep(_ setup: BankingSetup) -> some View {
        Section {
            Text(BankingCopy.string("banking.setup.step1.text"))
            if let console = setup.consoleURL {
                Link(destination: console) {
                    Label(BankingCopy.string("banking.setup.console"), systemImage: "safari")
                }
                .accessibilityIdentifier("banking-setup.console")
            }
        } header: {
            Text(BankingCopy.string("banking.setup.step1"))
        }
    }

    @ViewBuilder private func applicationStep(_ setup: BankingSetup) -> some View {
        Section {
            Label(BankingCopy.string("banking.setup.step2.environment"), systemImage: "building.columns")
            Label(BankingCopy.string("banking.setup.step2.name"), systemImage: "character.cursor.ibeam")
        } header: {
            Text(BankingCopy.string("banking.setup.step2"))
        } footer: {
            SettingsFooter(BankingCopy.string("banking.setup.step2.production"))
        }
        Section {
            if let redirect = setup.redirectURL {
                Text(redirect)
                    .font(.hub.ref(.footnote))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("banking-setup.redirect")
                Button(CommonCopy.copy, systemImage: "doc.on.doc") { copy(redirect) }
            } else {
                SettingsNotice(
                    symbol: "exclamationmark.triangle.fill", tone: .hub.statusPending,
                    text: BankingCopy.string("banking.setup.redirect.missing"))
            }
        } header: {
            Text(BankingCopy.string("banking.setup.redirect"))
        }
        Section {
            if let certificate = setup.certificate {
                Text(BankingCopy.string("banking.setup.certificate.text"))
                Button(BankingCopy.string("banking.setup.certificate.save"), systemImage: "square.and.arrow.down") { exporting = true }
                    .accessibilityIdentifier("banking-setup.certificate.save")
                if let certificateFile {
                    ShareLink(item: certificateFile) {
                        Label(BankingCopy.string("banking.setup.certificate.share"), systemImage: "square.and.arrow.up")
                    }
                }
                Button(CommonCopy.copy, systemImage: "doc.on.doc") { copy(certificate) }
                    .accessibilityIdentifier("banking-setup.certificate.copy")
            } else if let keysError {
                BankingSetupErrorRow(error: keysError) { Task { await makeKeys() } }
            } else {
                HStack(spacing: Spacing.m) {
                    ProgressView()
                    Text(BankingCopy.string("banking.setup.certificate.making"))
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            }
        } header: {
            Text(BankingCopy.string("banking.setup.certificate"))
        }
    }

    private func appIDStep(_ setup: BankingSetup) -> some View {
        Section {
            HStack {
                TextField(BankingCopy.string("banking.setup.app_id"), text: $appID, prompt: Text(verbatim: "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"))
                    .font(.hub.ref())
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { Task { await check() } }
                    .accessibilityIdentifier("banking-setup.app-id")
                if checking {
                    ProgressView().controlSize(.small)
                } else {
                    Button(BankingCopy.string("banking.setup.check")) { Task { await check() } }
                        .buttonStyle(.borderless)
                        .disabled(trimmedID.isEmpty || !setup.hasKeys)
                        .accessibilityIdentifier("banking-setup.check")
                }
            }
            if let application {
                Label(BankingCopy.string("banking.setup.checked \(application.name) \(BankingCopy.environment(application))"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.hub.statusOkText)
                    .accessibilityIdentifier("banking-setup.checked")
                if application.isSandbox {
                    SettingsNotice(symbol: "exclamationmark.triangle.fill", tone: .hub.statusPending, text: BankingCopy.string("banking.setup.sandbox"))
                }
                if !application.redirectOK {
                    SettingsNotice(
                        symbol: "exclamationmark.triangle.fill", tone: .hub.statusPending,
                        text: BankingCopy.string("banking.setup.redirect.not_listed"))
                }
                if !application.active {
                    SettingsNotice(symbol: "hand.raised.fill", tone: .hub.statusPending, text: BankingCopy.string("banking.setup.inactive"))
                        .accessibilityIdentifier("banking-setup.inactive")
                }
            }
            if let checkError {
                Label(BankingCopy.setupMessage(checkError), systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(Color.hub.statusAttentionText)
                    .accessibilityIdentifier("banking-setup.check-error")
            }
        } header: {
            Text(BankingCopy.string("banking.setup.step3"))
        } footer: {
            SettingsFooter(BankingCopy.string("banking.setup.step3.footer"))
        }
    }

    @ViewBuilder private func turnOnStep(_ setup: BankingSetup) -> some View {
        Section {
            if setup.running, phase == .idle, application == nil {
                Label(BankingCopy.string("banking.setup.running"), systemImage: "checkmark.seal.fill")
                    .foregroundStyle(Color.hub.statusOkText)
                Button(BankingCopy.string("banking.setup.open_banking"), systemImage: "building.columns") { open() }
            } else {
                switch phase {
                case .idle:
                    Button(BankingCopy.string("banking.setup.turn_on"), systemImage: "power") { Task { await turnOn() } }
                        .disabled(application?.active != true)
                        .accessibilityIdentifier("banking-setup.turn-on")
                case .turningOn, .waiting:
                    HStack(spacing: Spacing.m) {
                        ProgressView()
                        Text(BankingCopy.string("banking.setup.restarting"))
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                case .slow:
                    SettingsNotice(
                        symbol: "clock", tone: .hub.statusPending, text: BankingCopy.string("banking.setup.slow"),
                        action: (title: BankingCopy.string("banking.setup.check_again"), perform: { phase = .waiting }))
                }
                if let turnError {
                    Label(BankingCopy.setupMessage(turnError), systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(Color.hub.statusAttentionText)
                }
            }
        } header: {
            Text(BankingCopy.string("banking.setup.step4"))
        } footer: {
            SettingsFooter(
                BankingCopy.string(application?.active == true || setup.running ? "banking.setup.step4.footer" : "banking.setup.step4.check_first"))
        }
    }

    // MARK: Calls

    private var trimmedID: String { appID.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func load() async {
        do throws(APIError) {
            let found = try await model.repository.client.send(Routes.Banking.setup()).setup
            show(found)
            loadError = nil
            if appID.isEmpty, let kept = found.appID { appID = kept }
            if !found.hasKeys { await makeKeys() }
        } catch {
            loadError = error
        }
    }

    /// Idempotent on the server: a key already set is kept, so the certificate stays the same.
    private func makeKeys() async {
        keysError = nil
        do throws(APIError) {
            show(try await model.repository.client.send(Routes.Banking.makeKeys()).setup)
        } catch {
            withAnimation { keysError = error }
        }
    }

    private func check() async {
        guard !trimmedID.isEmpty, !checking else { return }
        checking = true
        defer { checking = false }
        checkError = nil
        do throws(APIError) {
            let answer = try await model.repository.client.send(Routes.Banking.checkApplication(trimmedID))
            show(answer.setup)
            withAnimation { application = answer.application }
        } catch {
            withAnimation {
                application = nil
                checkError = error
            }
        }
    }

    /// The feature on, then the server restarted so the connector starts with the application.
    private func turnOn() async {
        turnError = nil
        phase = .turningOn
        do throws(APIError) {
            _ = try await FeatureSwitching.turn("banking", on: true, model: model)
        } catch {
            turnError = error
            phase = .idle
            return
        }
        guard await FeatureSwitching.restart(model: model) else {
            phase = .idle
            return
        }
        phase = .waiting
    }

    /// The setup read every two seconds; the server does not answer while it restarts.
    private func waitUntilRunning() async {
        let client = model.repository.client
        for _ in 0..<45 {
            try? await Task.sleep(for: .seconds(2))
            if Task.isCancelled { return }
            guard let found = try? await client.send(Routes.Banking.setup()).setup else { continue }
            show(found)
            if found.running {
                await model.capabilities.refresh(using: client)
                application = nil
                phase = .idle
                return
            }
        }
        phase = .slow
    }

    private func open() {
        dismiss()
        finished()
    }

    private func show(_ found: BankingSetup) {
        setup = found
        writeCertificateFile(found.certificate)
    }

    /// The certificate as a file to share: the console asks for a file to upload.
    private func writeCertificateFile(_ certificate: String?) {
        guard let certificate else {
            certificateFile = nil
            return
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(CertificateDocument.filename)
        do {
            try Data(certificate.utf8).write(to: url, options: .atomic)
            certificateFile = url
        } catch {
            certificateFile = nil
        }
    }

    private func copy(_ text: String) {
        SettingsAppInfo.copyToPasteboard(text)
        model.toasts.show(ToastItem(CommonCopy.copied, symbol: "doc.on.doc"))
    }
}

/// A refusal said in the server's words, or the shared error row with its retry.
private struct BankingSetupErrorRow: View {
    let error: APIError
    let retry: @MainActor () -> Void

    var body: some View {
        switch error {
        case .offline, .timedOut, .transport, .hostUnreachable, .notPaired:
            SettingsErrorRow(error: error, retry: retry)
        default:
            SettingsNotice(
                symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: BankingCopy.setupMessage(error),
                action: (title: CommonCopy.retry, perform: retry))
        }
    }
}

/// `lineup-banking.crt`, the PEM text the server serves.
struct CertificateDocument: FileDocument {
    static let filename = "lineup-banking.crt"
    static let type = UTType(filenameExtension: "crt") ?? .x509Certificate
    static let readableContentTypes: [UTType] = [type]

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

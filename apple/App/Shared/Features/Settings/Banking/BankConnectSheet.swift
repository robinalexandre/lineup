import AuthenticationServices
import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Ajouter une banque: a country, the bank searched by name, personal or business when it signs
/// in both, then the bank's own consent page in `ASWebAuthenticationSession` and the hub read
/// every few seconds until it says how the consent ended. A renewal skips the search. The app
/// never holds a session: the hub keeps it.
struct BankConnectSheet: View {
    let banking: BankingModel
    let start: BankConnectStart
    let done: (BankConnection) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path: [BankFlow] = []
    @State private var error: APIError?

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if start.renews != nil {
                    Form {
                        Section {
                            if let error {
                                BankingErrorRow(error: error) { Task { await renew() } }
                            } else {
                                HStack(spacing: Spacing.m) {
                                    ProgressView()
                                    Text(BankingCopy.string("banking.flow.renewing \(start.bank)"))
                                        .font(.hub.rowContext)
                                        .foregroundStyle(Color.hub.rowSecondary)
                                }
                            }
                        }
                    }
                    .settingsForm()
                } else {
                    BankSearchView(banking: banking, country: start.country) { flow in path.append(flow) }
                }
            }
            .navigationTitle(BankingCopy.string(start.renews == nil ? "banking.connect.title" : "banking.renew"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationDestination(for: BankFlow.self) { flow in
                BankConsentView(banking: banking, flow: flow, done: finish) {
                    if start.renews == nil { path.removeLast() } else { dismiss() }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 600, idealHeight: 680)
        #endif
        .task {
            guard start.renews != nil, path.isEmpty else { return }
            await renew()
        }
    }

    private func renew() async {
        error = nil
        do throws(APIError) {
            path = [try await banking.client.send(Routes.Banking.connect(start)).flow]
        } catch {
            withAnimation { self.error = error }
        }
    }

    private func finish(_ connection: BankConnection) {
        banking.connected(connection)
        done(connection)
    }
}

// MARK: The bank

/// The country and the bank's name, searched as it is typed; a tap starts the consent.
struct BankSearchView: View {
    let banking: BankingModel
    var country: String
    let started: (BankFlow) -> Void

    @State private var region: String
    @State private var query = ""
    @State private var banks: [Bank] = []
    @State private var searching = false
    @State private var starting: Bank?
    @State private var askingKind: Bank?
    @State private var error: APIError?

    init(banking: BankingModel, country: String, started: @escaping (BankFlow) -> Void) {
        self.banking = banking
        self.country = country
        self.started = started
        let preset = country.trimmingCharacters(in: .whitespaces).uppercased()
        _region = State(initialValue: preset.count == 2 ? preset : Self.defaultRegion)
    }

    /// The person's region when the aggregator serves two-letter codes; France otherwise.
    static var defaultRegion: String {
        let region = Locale.hub.region?.identifier ?? ""
        return region.count == 2 ? region : "FR"
    }

    private static let regions: [(code: String, name: String)] = {
        Locale.Region.isoRegions
            .map(\.identifier)
            .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) }
            .compactMap { code in Locale.hub.localizedString(forRegionCode: code).map { (code, $0) } }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }()

    var body: some View {
        Form {
            Section {
                Picker(BankingCopy.string("banking.connect.country"), selection: $region) {
                    ForEach(Self.regions, id: \.code) { region in
                        Text(region.name).tag(region.code)
                    }
                }
                TextField(BankingCopy.string("banking.connect.search"), text: $query)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.words)
                    #endif
            } footer: {
                SettingsFooter(BankingCopy.string("banking.connect.footer"))
            }

            if let error {
                Section { BankingErrorRow(error: error) { Task { await search() } } }
            }

            Section {
                if searching, banks.isEmpty {
                    ForEach(0..<3, id: \.self) { index in
                        SkeletonRow(seed: index, density: .compact).shimmering()
                    }
                } else if banks.isEmpty, error == nil {
                    Text(BankingCopy.string("banking.connect.none"))
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                ForEach(banks) { bank in
                    Button {
                        if bank.asksCustomerKind { askingKind = bank } else { Task { await start(bank, kind: bank.psuTypes.first) } }
                    } label: {
                        BankRow(bank: bank, working: starting == bank)
                    }
                    .buttonStyle(.plain)
                    .disabled(starting != nil)
                }
            } header: {
                Text(BankingCopy.string("banking.banks"))
            }
        }
        .settingsForm()
        .task(id: "\(region)|\(query)") {
            // A pause after the last letter, so a word typed in one go asks the hub once.
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            await search()
        }
        .confirmationDialog(
            BankingCopy.string("banking.connect.kind.title"), isPresented: Binding(get: { askingKind != nil }, set: { if !$0 { askingKind = nil } }),
            titleVisibility: .visible, presenting: askingKind
        ) { bank in
            Button(BankingCopy.string("banking.connect.kind.personal")) { Task { await start(bank, kind: "personal") } }
            Button(BankingCopy.string("banking.connect.kind.business")) { Task { await start(bank, kind: "business") } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { bank in
            Text(bank.name)
        }
    }

    private func search() async {
        searching = true
        defer { searching = false }
        do throws(APIError) {
            banks = try await banking.client.send(Routes.Banking.banks(country: region, query: query.trimmingCharacters(in: .whitespaces))).banks
            error = nil
        } catch {
            if error.isConnectivity || !Task.isCancelled { withAnimation { self.error = error } }
        }
    }

    private func start(_ bank: Bank, kind: String?) async {
        starting = bank
        defer { starting = nil }
        do throws(APIError) {
            started(try await banking.client.send(Routes.Banking.connect(BankConnectStart(bank: bank.name, country: bank.country, psuType: kind))).flow)
        } catch {
            withAnimation { self.error = error }
        }
    }
}

private struct BankRow: View {
    let bank: Bank
    let working: Bool

    var body: some View {
        HStack(spacing: Spacing.m) {
            SettingsIcon(symbol: "building.columns.fill", color: .green)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(bank.name)
                    .font(.hub.rowTitle)
                if let line {
                    Text(line)
                        .font(.hub.rowContext)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
            }
            Spacer(minLength: 0)
            if working {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var line: String? {
        var parts: [String] = []
        if let days = bank.maxConsentDays { parts.append(BankingCopy.string("banking.connect.max_days \(days)")) }
        if bank.beta { parts.append(BankingCopy.string("banking.connect.beta")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: The consent

/// The bank's consent page, opened in `ASWebAuthenticationSession` on the app's `hub://` scheme,
/// and the hub read every three seconds until the consent is given, refused or run out. Closing
/// the page leaves the flow waiting: the bank may still answer, and Annuler gives it up.
struct BankConsentView: View {
    let banking: BankingModel
    @State var flow: BankFlow
    let done: (BankConnection) -> Void
    let back: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var session: Task<Void, Never>?
    @State private var opened = false
    @State private var error: APIError?
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                switch flow.status {
                case .waiting:
                    HStack(spacing: Spacing.m) {
                        ProgressView()
                        Text(waitingLine)
                            .font(.hub.rowContext)
                            .foregroundStyle(Color.hub.rowSecondary)
                    }
                    if opened, flow.authorizeURL != nil {
                        Button(BankingCopy.string("banking.flow.open"), systemImage: "safari") { open() }
                            .disabled(session != nil)
                    }
                    Button(CommonCopy.cancel, role: .cancel) { Task { await cancel() } }
                case .done:
                    Label(BankingCopy.string("banking.flow.done \(flow.connection?.bank ?? flow.bank)"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.hub.statusOk)
                default:
                    SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: BankingCopy.flowEnded(flow))
                    Button(BankingCopy.string("banking.flow.again")) { back() }
                }
                if let failure {
                    SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: failure)
                }
                if let error {
                    BankingErrorRow(error: error) { self.error = nil }
                }
            } footer: {
                SettingsFooter(BankingCopy.string("banking.flow.waiting.footer"))
            }
        }
        .settingsForm()
        .navigationTitle(flow.bank)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .navigationBarBackButtonHidden(flow.status == .waiting)
        .task(id: flow.id) {
            open()
            await follow()
            session?.cancel()
        }
    }

    private var waitingLine: String {
        guard let expires = flow.expiresAt else { return BankingCopy.string("banking.flow.waiting") }
        let time = expires.formatted(.dateTime.hour().minute().locale(.hub))
        return BankingCopy.string("banking.flow.waiting.until \(time)")
    }

    /// The bank's page, beside the reading of the flow: the hub sends the browser back to
    /// `hub://banking/consent`, which ends the session; an older hub sends it to its web path
    /// instead, so `follow()` cancels the session (closing the page) once the flow is no longer
    /// waiting. Closed by the user, the flow keeps waiting here.
    private func open() {
        guard flow.status == .waiting, session == nil, let page = flow.authorizeURL else { return }
        failure = nil
        // The demo's bank gives its consent by itself: its page is not opened.
        if model.mode.isMock {
            opened = true
            return
        }
        guard page.scheme == "https" else {
            failure = BankingCopy.string("banking.flow.no_callback")
            return
        }
        session = Task { await authenticate(page) }
    }

    private func authenticate(_ page: URL) async {
        defer {
            session = nil
            opened = true
        }
        do {
            let callback = try await webAuthenticationSession.authenticate(
                using: page, callback: .customScheme(BankConsent.appScheme), preferredBrowserSession: .ephemeral,
                additionalHeaderFields: [:])
            if try BankConsent.flowID(fromApp: callback) != flow.id {
                withAnimation { failure = BankingCopy.string("banking.flow.wrong_flow") }
            }
        } catch is BankConsent.CallbackError {
            withAnimation { failure = BankingCopy.string("banking.flow.wrong_flow") }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // Closed by the user: the bank may still answer, the hub is read on.
        } catch {
            // Cancelled because the flow ended is no failure; anything else is shown.
            if !Task.isCancelled, !(error is CancellationError), flow.status == .waiting {
                withAnimation { failure = BankingCopy.string("banking.flow.open_failed") }
            }
        }
        await read()
    }

    private func follow() async {
        while flow.status == .waiting, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            if Task.isCancelled { return }
            await read()
        }
        if flow.status == .done, let connection = flow.connection { done(connection) }
    }

    private func read() async {
        guard flow.status == .waiting else { return }
        do throws(APIError) {
            flow = try await banking.client.send(Routes.Banking.flow(flow.id)).flow
            error = nil
        } catch {
            if case .notFound = error {
                flow.status = .expired
            } else if !error.isConnectivity {
                self.error = error
            }
        }
    }

    private func cancel() async {
        session?.cancel()
        let id = flow.id
        _ = try? await banking.client.send(Routes.Banking.cancelFlow(id))
        flow.status = .declined
        flow.error = nil
        back()
    }
}

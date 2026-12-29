import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// Ajouter un modèle: a provider, how it answers (its API, a Claude, ChatGPT or GitHub Copilot
/// plan), the model's name, and a key, a plan's token or a local server's address. Tester asks the model
/// one short question before anything is kept. The key and the token go to the hub in the body
/// and are cleared here once the model is added.
struct AddModelSheet: View {
    let models: ModelsModel
    let done: (AssistantModel) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var providerID = ""
    @State private var engine: ModelEngine = .api
    @State private var name = ""
    @State private var label = ""
    @State private var url = ""
    @State private var apiKey = ""
    @State private var token = ""
    @State private var working = false
    @State private var testing = false
    @State private var problem: String?
    @State private var tested: ModelTest?
    /// One key per attempt that reached the hub, so a retry never adds the model twice.
    @State private var key = UUID().uuidString.lowercased()

    private var provider: ModelProvider? { models.providers.first { $0.id == providerID } ?? models.providers.first }
    private var plan: Bool { engine != .api }
    private var keyNeeded: Bool { engine == .api && provider?.needsKey == true }
    private var modelNeeded: Bool {
        provider?.modelRequired == true && !(engine.signInAccount != nil && trimmed(apiKey).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(ModelsCopy.string("models.sheet.provider"), selection: $providerID) {
                        ForEach(models.providers) { entry in
                            Text(entry.name).tag(entry.id)
                        }
                    }
                    if let provider, provider.engines.count > 1 {
                        Picker(ModelsCopy.string("models.sheet.engine"), selection: $engine) {
                            ForEach(provider.engines, id: \.self) { entry in
                                Text(ModelsCopy.engine(entry)).tag(entry)
                            }
                        }
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        SettingsFooter(ModelsCopy.string("models.sheet.gemini"))
                        SettingsFooter(ModelsCopy.string("models.sheet.cursor"))
                    }
                }
                Section {
                    TextField(ModelsCopy.string("models.sheet.model"), text: $name, prompt: Text(provider?.defaultModel ?? "gpt-5, llama3.1:8b…"))
                        .modelField()
                    TextField(ModelsCopy.string("models.sheet.label"), text: $label)
                } footer: {
                    if let fallback = provider?.defaultModel {
                        SettingsFooter(ModelsCopy.string("models.sheet.model.default \(fallback)"))
                    } else if engine.signInAccount != nil, !modelNeeded {
                        SettingsFooter(ModelsCopy.string("models.sheet.model.plan_default"))
                    }
                }
                if provider?.local == true {
                    Section {
                        TextField(ModelsCopy.string("models.sheet.url"), text: $url, prompt: Text(verbatim: "http://192.168.1.50:11434/v1"))
                            .modelField()
                            #if os(iOS)
                            .keyboardType(.URL)
                            #endif
                    } footer: {
                        SettingsFooter(ModelsCopy.string("models.sheet.url.footer"))
                    }
                }
                if engine == .claudePlan {
                    Section {
                        SecureField(ModelsCopy.string("models.sheet.token"), text: $token)
                    } footer: {
                        SettingsFooter(ModelsCopy.string("models.sheet.token.footer"))
                    }
                }
                if engine.takesAPIKey {
                    Section {
                        SecureField(apiKeyTitle, text: $apiKey)
                    } footer: {
                        VStack(alignment: .leading, spacing: 4) {
                            SettingsFooter(ModelsCopy.string(plan ? "models.sheet.fallback.footer" : "models.sheet.key.footer"))
                            if provider?.id == "opencode" {
                                SettingsFooter(ModelsCopy.string("models.sheet.opencode.footer"))
                            }
                        }
                    }
                }
                if let account = engine.signInAccount {
                    Section {
                        note(ModelsCopy.string("models.sheet.sign_in.footer \(account)"))
                        if engine == .copilotPlan {
                            note(ModelsCopy.string("models.sheet.copilot.footer"))
                            if let settings = URL(string: "https://github.com/settings/copilot") {
                                Link(ModelsCopy.string("models.sheet.copilot.settings"), destination: settings)
                            }
                        }
                    }
                }
                if let problem {
                    Section {
                        SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem)
                    }
                }
                if let tested {
                    Section {
                        Label(ModelsCopy.test(tested, added: false), systemImage: tested.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(tested.ok ? Color.hub.statusOk : Color.hub.statusAttention)
                    }
                }
                Section {
                    Button(ModelsCopy.string("models.test"), systemImage: "stethoscope") { Task { await test() } }
                        .disabled(working && !testing)
                        .showsProgress(testing)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(ModelsCopy.string("models.sheet.title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CommonCopy.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if working && !testing {
                        ProgressView()
                    } else {
                        Button(ModelsCopy.string("models.sheet.save")) { Task { await save() } }
                            .disabled(testing)
                    }
                }
            }
            .onChange(of: providerID) {
                engine = provider?.engines.first ?? .api
                url = ""
                changed()
            }
            .onChange(of: engine) { changed() }
            .onChange(of: name) { changed() }
            .onChange(of: url) { changed() }
            .onChange(of: apiKey) { changed() }
            .onChange(of: token) { changed() }
            .task {
                if providerID.isEmpty { providerID = models.providers.first?.id ?? "" }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 520, minHeight: 560, idealHeight: 620)
        #endif
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.hub.footnote)
            .foregroundStyle(Color.hub.rowSecondary)
    }

    private var apiKeyTitle: String {
        if plan { return ModelsCopy.string("models.sheet.api_key.fallback") }
        return ModelsCopy.string(keyNeeded ? "models.sheet.api_key" : "models.sheet.api_key.optional")
    }

    private func trimmed(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func changed() {
        tested = nil
        problem = nil
        key = UUID().uuidString.lowercased()
    }

    /// The form as the hub takes it, or what is missing.
    private func form() -> NewModel? {
        guard let provider else { return nil }
        if modelNeeded, trimmed(name).isEmpty {
            problem = ModelsCopy.string("models.sheet.need_model")
            return nil
        }
        if keyNeeded, trimmed(apiKey).isEmpty {
            problem = ModelsCopy.string("models.sheet.need_key")
            return nil
        }
        if engine == .claudePlan, trimmed(token).isEmpty {
            problem = ModelsCopy.string("models.sheet.need_token")
            return nil
        }
        if provider.local, trimmed(url).isEmpty {
            problem = ModelsCopy.string("models.sheet.need_url")
            return nil
        }
        problem = nil
        func value(_ text: String) -> String? { trimmed(text).isEmpty ? nil : trimmed(text) }
        return NewModel(
            provider: provider.id, engine: engine, model: value(name), label: value(label),
            apiKey: engine.takesAPIKey ? value(apiKey) : nil,
            token: engine == .claudePlan ? value(token) : nil, baseURL: provider.local ? value(url) : nil)
    }

    private func test() async {
        guard let form = form() else { return }
        working = true
        testing = true
        defer {
            working = false
            testing = false
        }
        do throws(APIError) {
            tested = try await models.client.send(Routes.Models.test(form)).test
        } catch {
            problem = ModelsCopy.message(error) ?? ErrorCopy.message(for: error.settingsErrorCase())
        }
    }

    private func save() async {
        guard let form = form() else { return }
        working = true
        defer { working = false }
        do throws(APIError) {
            let added = try await models.client.send(Routes.Models.add(form, idempotencyKey: key)).model
            apiKey = ""
            token = ""
            done(added)
        } catch {
            key = UUID().uuidString.lowercased()
            problem = ModelsCopy.message(error) ?? ErrorCopy.message(for: error.settingsErrorCase())
        }
    }
}

private extension View {
    func modelField() -> some View {
        self
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
    }
}

/// The device code of a model on a ChatGPT or GitHub Copilot plan: the hub starts the sign-in and
/// answers a page and a code to type there. One login per server and plan, for every model on it.
struct ModelSignInSheet: View {
    let client: any HubClientProtocol
    let model: AssistantModel
    let done: () -> Void

    var body: some View {
        DeviceCodeSheet(account: ModelsCopy.account(model), after: ModelsCopy.string("models.sign_in.after"), done: done) {
            do throws(APIError) {
                return .success(try await client.send(Routes.Models.signIn(model.id)).signIn)
            } catch {
                return .failure(error)
            }
        }
    }
}

/// A sign-in the hub starts with a device code: the page to open and the code to type there.
/// `after` says what to do once the code is typed.
struct DeviceCodeSheet: View {
    let account: String
    let after: String
    let done: () -> Void
    let start: @MainActor () async -> Result<ModelSignIn, APIError>
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var found: ModelSignIn?
    @State private var error: APIError?

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Section {
                        ModelsErrorRow(error: error) { Task { await run() } }
                    }
                } else if let found {
                    if found.signedIn {
                        Section { Text(ModelsCopy.string("models.sign_in.done \(account)")) }
                    } else if let code = found.code {
                        Section {
                            Text(ModelsCopy.string("models.sign_in.step \(account)"))
                            Text(verbatim: code)
                                .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity)
                                .accessibilityIdentifier("model.sign-in.code")
                            Button(ModelsCopy.string("models.sign_in.copy"), systemImage: "doc.on.doc") {
                                SettingsAppInfo.copyToPasteboard(code)
                                app.toasts.show(ToastItem(ModelsCopy.string("models.sign_in.copied"), symbol: "doc.on.doc"))
                            }
                            if let url = found.url {
                                Button(ModelsCopy.string("models.sign_in.open"), systemImage: "safari") { openURL(url) }
                            }
                        } footer: {
                            SettingsFooter(after)
                        }
                    }
                } else {
                    Section { ProgressView().frame(maxWidth: .infinity) }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(ModelsCopy.string("models.sign_in \(account)"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(CommonCopy.close) { done() }
                }
            }
            .task { await run() }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 360)
        #endif
    }

    private func run() async {
        error = nil
        switch await start() {
        case .success(let signIn): found = signIn
        case .failure(let failure): error = failure
        }
    }
}

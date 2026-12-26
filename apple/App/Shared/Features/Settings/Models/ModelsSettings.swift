import HubAPI
import HubCore
import HubDesign
import Observation
import SwiftUI

/// What the Models screen and the chat's switch hold: the hub's list (docs/hub-api.md §36),
/// read when they open and changed by each tap. A key or a token goes to the hub and is
/// forgotten here; the hub never sends one back.
@Observable @MainActor
final class ModelsModel {
    private(set) var page: ModelsPage?
    var error: APIError?
    private(set) var loaded = false
    private(set) var working: Set<String> = []
    private(set) var tests: [String: ModelTest] = [:]
    @ObservationIgnored let client: any HubClientProtocol

    init(client: any HubClientProtocol) {
        self.client = client
    }

    var models: [AssistantModel] { page?.models ?? [] }
    var providers: [ModelProvider] { page?.providers ?? [] }

    func load() async {
        do throws(APIError) {
            page = try await client.send(Routes.Models.list())
            error = nil
        } catch {
            self.error = error
        }
        loaded = true
    }

    /// The one that answers from the next message on; the hub answers the whole list.
    func pick(_ model: AssistantModel) async -> APIError? {
        working.insert(model.id)
        defer { working.remove(model.id) }
        do throws(APIError) {
            page = try await client.send(Routes.Models.pick(model.id))
            return nil
        } catch {
            return error
        }
    }

    func test(_ model: AssistantModel) async -> APIError? {
        working.insert(model.id)
        defer { working.remove(model.id) }
        do throws(APIError) {
            tests[model.id] = try await client.send(Routes.Models.test(id: model.id)).test
            return nil
        } catch {
            return error
        }
    }

    func remove(_ model: AssistantModel) async -> APIError? {
        working.insert(model.id)
        defer { working.remove(model.id) }
        do throws(APIError) {
            _ = try await client.send(Routes.Models.remove(model.id))
        } catch {
            return error
        }
        await load()
        return nil
    }

    /// The server's own model turned off or on again: its settings live on the server, so it is never
    /// removed. The hub answers the whole list; `409 answering` while it is the one answering.
    func turnServer(_ model: AssistantModel, on: Bool) async -> APIError? {
        working.insert(model.id)
        defer { working.remove(model.id) }
        do throws(APIError) {
            page = try await client.send(Routes.Models.turnServer(on: on))
            return nil
        } catch {
            return error
        }
    }

    /// The background work given to a model of the list, or back to the chat's (`nil`), from the
    /// next call; the hub answers the whole list.
    func setBackground(_ id: String?) async -> APIError? {
        working.insert("background")
        defer { working.remove("background") }
        do throws(APIError) {
            page = try await client.send(Routes.Models.setBackground(id))
            return nil
        } catch {
            return error
        }
    }

    func added(_ model: AssistantModel) {
        guard page?.models.contains(where: { $0.id == model.id }) == false else { return }
        withAnimation { page?.models.append(model) }
    }
}

/// Réglages › Modèles: the models that may answer, the server's own first and shown like the
/// others, the one answering marked; each can be used, tested, signed in (ChatGPT, GitHub
/// Copilot) or removed (the server's own turned off and on, its settings being the server's), and
/// Ajouter un modèle.
struct ModelsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var models: ModelsModel?
    @State private var adding = false
    @State private var removing: AssistantModel?
    @State private var signingIn: AssistantModel?

    var body: some View {
        Form {
            if let models {
                content(models)
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .task {
            let models = models ?? ModelsModel(client: model.repository.client)
            self.models = models
            await models.load()
        }
        .refreshable { await models?.load() }
        .sheet(isPresented: $adding) {
            if let models {
                AddModelSheet(models: models) { added in
                    adding = false
                    models.added(added)
                    model.toasts.show(ToastItem(ModelsCopy.string("models.added"), symbol: "checkmark.circle", symbolColor: .hub.statusOk))
                    if added.needsSignIn { signingIn = added }
                }
            }
        }
        .sheet(item: $signingIn) { signing in
            ModelSignInSheet(client: model.repository.client, model: signing) {
                signingIn = nil
                Task { await models?.load() }
            }
        }
        .confirmationDialog(
            removing.map { ModelsCopy.string("models.remove.title \($0.label)") } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            Button(ModelsCopy.string("models.remove"), role: .destructive) {
                guard let target = removing, let models else { return }
                removing = nil
                Task { await act(models.remove(target), done: ModelsCopy.string("models.removed")) }
            }
        } message: {
            Text(ModelsCopy.string("models.remove.message"))
        }
    }

    @ViewBuilder
    private func content(_ models: ModelsModel) -> some View {
        if let error = models.error {
            Section {
                ModelsErrorRow(error: error) { Task { await models.load() } }
            }
        } else if !models.loaded {
            Section { ProgressView().frame(maxWidth: .infinity) }
        }
        if models.page != nil {
            Section {
                ForEach(models.models) { entry in
                    ModelRow(
                        model: entry, result: models.tests[entry.id], working: models.working.contains(entry.id),
                        use: { Task { await act(models.pick(entry), done: ModelsCopy.string("models.picked \(entry.label)")) } },
                        runTest: { Task { await act(models.test(entry), done: nil) } },
                        signIn: { signingIn = entry },
                        remove: { removing = entry },
                        turn: { on in
                            Task {
                                let done =
                                    on
                                    ? ModelsCopy.string("models.turned_on \(entry.label)")
                                    : ModelsCopy.string("models.turned_off \(entry.label)")
                                await act(models.turnServer(entry, on: on), done: done)
                            }
                        })
                }
                Button {
                    adding = true
                } label: {
                    Label(ModelsCopy.string("models.add"), systemImage: "plus.circle.fill")
                }
                .disabled(models.providers.isEmpty)
            } header: {
                Text(ModelsCopy.string("models.list"))
            } footer: {
                SettingsFooter(ModelsCopy.string("models.footer"))
            }
        }
        // Only a server that sends roles lets the background work have its own model.
        if let page = models.page, let roles = page.roles {
            Section {
                Picker(ModelsCopy.string("models.background.label"), selection: backgroundSelection(models, roles: roles)) {
                    Text(ModelsCopy.string("models.background.same")).tag(String?.none)
                    ForEach(page.backgroundChoices) { choice in
                        Text(choice.label).tag(String?.some(choice.id))
                    }
                }
                .disabled(models.working.contains("background"))
            } header: {
                Text(ModelsCopy.string("models.background.title"))
            } footer: {
                SettingsFooter(ModelsCopy.string("models.background.footer"))
            }
        }
    }

    private func backgroundSelection(_ models: ModelsModel, roles: ModelRoles) -> Binding<String?> {
        Binding(
            get: { roles.background.flatMap { id in models.page?.backgroundChoices.contains { $0.id == id } == true ? id : nil } },
            set: { id in
                let label = id.flatMap { id in models.models.first { $0.id == id }?.label }
                let done =
                    label.map { ModelsCopy.string("models.background.changed \($0)") }
                    ?? ModelsCopy.string("models.background.follows_chat")
                Task { await act(models.setBackground(id), done: done) }
            })
    }

    private func act(_ failure: APIError?, done: String?) async {
        if let failure {
            model.toasts.show(
                ToastItem(
                    ModelsCopy.message(failure) ?? ErrorCopy.message(for: failure.settingsErrorCase()),
                    symbol: "exclamationmark.triangle.fill", symbolColor: .hub.statusAttention))
        } else if let done {
            model.toasts.show(ToastItem(done, symbol: "checkmark.circle", symbolColor: .hub.statusOk))
        }
    }
}

/// One model: its name, provider, how it answers, whether it answers now; its actions.
struct ModelRow: View {
    let model: AssistantModel
    let result: ModelTest?
    let working: Bool
    let use: () -> Void
    let runTest: () -> Void
    let signIn: () -> Void
    let remove: () -> Void
    let turn: (Bool) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            Image(systemName: model.active ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(model.active ? Color.hub.statusOk : .secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(model.label)
                    .font(.hub.rowTitle)
                Text(ModelsCopy.line(model))
                    .font(.hub.rowContext)
                    .foregroundStyle(Color.hub.rowSecondary)
                if let url = model.baseURL {
                    Text(url)
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if model.isServers {
                    Text(ModelsCopy.string("models.server_settings"))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                } else if model.hasAPIKey {
                    Text(ModelsCopy.string("models.key_kept"))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                if model.off {
                    Text(ModelsCopy.string("models.off"))
                        .font(.footnote)
                        .foregroundStyle(Color.hub.rowSecondary)
                }
                if model.needsSignIn {
                    Label(ModelsCopy.string("models.not_signed_in"), systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.hub.statusAttention)
                }
                if let result {
                    Text(ModelsCopy.test(result, added: true))
                        .font(.footnote)
                        .foregroundStyle(result.ok ? Color.hub.statusOk : Color.hub.statusAttention)
                }
            }
            Spacer(minLength: 0)
            if working {
                ProgressView()
            } else {
                actions
            }
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
        .accessibilityValue(
            model.active ? ModelsCopy.string("models.answering") : model.off ? ModelsCopy.string("models.off") : "")
        .accessibilityAction(named: ModelsCopy.string("models.test"), runTest)
        .accessibilityIdentifier("model.\(model.id)")
    }

    private var actions: some View {
        Menu {
            if model.off {
                Button(ModelsCopy.string("models.turn_on"), systemImage: "power") { turn(true) }
            } else if !model.active {
                Button(ModelsCopy.string("models.use"), systemImage: "checkmark.circle", action: use)
            }
            if model.needsSignIn {
                Button(ModelsCopy.signIn(model), systemImage: "person.badge.key", action: signIn)
            }
            Button(ModelsCopy.string("models.test"), systemImage: "stethoscope", action: runTest)
            if model.isServers {
                if !model.off {
                    Button(ModelsCopy.string("models.turn_off"), systemImage: "power") { turn(false) }
                }
            } else if model.removable {
                Button(ModelsCopy.string("models.remove"), systemImage: "trash", role: .destructive, action: remove)
            }
        } label: {
            Label(ModelsCopy.string("models.title"), systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .section(.models)) }
        .previewEnvironment()
}

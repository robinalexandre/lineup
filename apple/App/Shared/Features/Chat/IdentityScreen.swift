import HubAPI
import HubCore
import HubDesign
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The assistant's name, character and face (hub-api.md §44), opened from its card. The name and
/// the character are saved together; a picture imported or generated is a version, shown as a
/// preview, and only "Utiliser comme visage" changes the face. Generating is billed by the image
/// provider: it leaves on the button's press only, and the screen says so.
struct IdentityScreen: View {
    @Environment(AppModel.self) private var model
    @State private var store: IdentityStore?

    var body: some View {
        Group {
            if let store {
                IdentityForm(store: store)
            } else {
                Color.clear
            }
        }
        .navigationTitle(IdentityCopy.string("identity.title"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear(perform: prepare)
    }

    private func prepare() {
        guard store == nil else { return }
        let client = model.repository.client
        let capabilities = model.capabilities
        store = IdentityStore(client: client) { await capabilities.refresh(using: client) }
    }
}

struct IdentityForm: View {
    @Bindable var store: IdentityStore
    @Environment(Router.self) private var router
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.paneContext) private var pane
    @State private var showsLibrary = false
    @State private var showsFiles = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var deleting: NumberedVersion?
    @State private var asksServerPersona = false

    private struct NumberedVersion {
        var version: FaceVersion
        var number: Int
    }

    private var isBusy: Bool { store.work != nil }

    var body: some View {
        Form {
            if let error = store.loadError {
                Section {
                    AssistantErrorRow(error: error, off: IdentityCopy.string("identity.off")) {
                        Task { await store.load() }
                    }
                }
            }
            if let identity = store.identity {
                nameSection(identity)
                personaSection(identity)
                faceSection(identity)
                generationSection(identity.generation)
            } else if store.loadError == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .settingsForm()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(CommonCopy.save) { Task { await save() } }
                    .disabled(store.work != .saving && (isBusy || store.patch == nil))
                    .showsProgress(store.work == .saving, expecting: .quick)
            }
        }
        .task { await store.load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.load() } }
        }
        .refreshable { await store.load() }
        .photosPicker(isPresented: $showsLibrary, selection: $libraryItem, matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: libraryItem) { _, item in
            guard let item else { return }
            libraryItem = nil
            Task { await store.importFace { await FacePicture.read(item) } }
        }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            Task { await store.importFace { await FacePicture.read(url) } }
        }
        .confirmationDialog(
            deleting.map { IdentityCopy.string("identity.version.delete.title \($0.number)") } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting
        ) { asked in
            Button(IdentityCopy.string("identity.version.delete"), role: .destructive) { Task { await store.delete(asked.version) } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { _ in
            Text(IdentityCopy.string("identity.version.delete.message"))
        }
        .confirmationDialog(
            IdentityCopy.string("identity.persona.server.title"), isPresented: $asksServerPersona, titleVisibility: .visible
        ) {
            Button(IdentityCopy.string("identity.persona.server"), role: .destructive) { Task { await store.takeServerPersona() } }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(IdentityCopy.string("identity.persona.server.message"))
        }
        .sensoryFeedback(.error, trigger: store.problem) { _, new in new != nil }
    }

    // MARK: The name and the character

    private func nameSection(_ identity: AssistantIdentity) -> some View {
        Section {
            problemRow(.identity)
            TextField(IdentityCopy.string("identity.name"), text: $store.draft.name)
                .labelsHidden()
                .autocorrectionDisabled()
                .accessibilityIdentifier("Identity.name")
                .onChange(of: store.draft.name) { _, name in
                    if name.count > identity.nameLimit { store.draft.name = String(name.prefix(identity.nameLimit)) }
                }
            if identity.nameSetHere {
                Button(IdentityCopy.string("identity.name.server")) { Task { await store.takeServerName() } }
                    .disabled(isBusy)
            }
        } header: {
            Text(IdentityCopy.string("identity.name"))
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                SettingsFooter(IdentityCopy.string("identity.name.help"))
                if identity.restartNeeded { SettingsFooter(IdentityCopy.string("identity.name.restart")) }
            }
        }
    }

    private func personaSection(_ identity: AssistantIdentity) -> some View {
        Section {
            TextField(IdentityCopy.string("identity.persona"), text: $store.draft.persona, axis: .vertical)
                .labelsHidden()
                .lineLimit(3...12)
                .accessibilityIdentifier("Identity.persona")
                .onChange(of: store.draft.persona) { _, persona in
                    if persona.count > identity.personaLimit { store.draft.persona = String(persona.prefix(identity.personaLimit)) }
                }
            if identity.personaSource == .app {
                Button(IdentityCopy.string("identity.persona.server")) { asksServerPersona = true }
                    .disabled(isBusy)
            }
        } header: {
            Text(IdentityCopy.string("identity.persona"))
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                SettingsFooter(IdentityCopy.string("identity.persona.help"))
                if identity.personaSource == .file, !identity.persona.isEmpty {
                    SettingsFooter(IdentityCopy.string("identity.persona.from_file"))
                }
            }
        }
    }

    private func save() async {
        guard await store.save() else { return }
        toasts.show(ToastItem(IdentityCopy.string("identity.saved"), symbol: "checkmark.circle.fill"))
    }

    // MARK: The face

    private func faceSection(_ identity: AssistantIdentity) -> some View {
        Section {
            problemRow(.face)
            VStack(spacing: Spacing.s) {
                AssistantAvatar(name: identity.name, image: store.shown?.image, size: 120)
                Text(caption)
                    .font(.hub.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xs)
            if !identity.versions.isEmpty { versionStrip(identity) }
            if let shown = store.shown, !store.showsCurrentFace {
                Button(IdentityCopy.string("identity.face.use")) { Task { await store.useShown() } }
                    .fontWeight(.semibold)
                    .disabled(isBusy)
                    .accessibilityIdentifier("Identity.use")
                Button(IdentityCopy.string("identity.version.delete"), role: .destructive) {
                    deleting = NumberedVersion(version: shown, number: number(of: shown, in: identity))
                }
                .disabled(isBusy)
            }
            if identity.face != nil {
                Button(IdentityCopy.string("identity.face.remove")) { Task { await store.removeFace() } }
                    .disabled(isBusy)
            }
            if let shown = store.shown, let offered = identity.expressions {
                expressionRows(shown, offered: offered, identity: identity)
            }
            Menu {
                Button(IdentityCopy.string("identity.import.library"), systemImage: "photo.on.rectangle") { showsLibrary = true }
                Button(IdentityCopy.string("identity.import.file"), systemImage: "folder") { showsFiles = true }
            } label: {
                Label(IdentityCopy.string("identity.import"), systemImage: "square.and.arrow.down")
            }
            .disabled(isBusy)
            .showsProgress(store.work == .importing)
            .accessibilityIdentifier("Identity.import")
        } header: {
            Text(IdentityCopy.string("identity.face"))
        } footer: {
            SettingsFooter(IdentityCopy.string("identity.import.help"))
        }
    }

    /// The expressions of the version looked at: those made, the press that makes the others
    /// (each a picture billed by the provider) and the one that takes them off.
    @ViewBuilder private func expressionRows(_ shown: FaceVersion, offered: FaceExpressions, identity: AssistantIdentity) -> some View {
        let made = offered.names.filter { shown.expressions[$0] != nil }
        let missing = store.missingExpressions
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(IdentityCopy.string("identity.expressions"))
            Text(IdentityCopy.string(made.isEmpty ? "identity.expressions.none" : "identity.expressions.help"))
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
            if !made.isEmpty {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Spacing.m) {
                        ForEach(made, id: \.self) { name in
                            VStack(spacing: Spacing.xs) {
                                AssistantAvatar(name: identity.name, image: shown.expressions[name], size: 48)
                                Text(IdentityCopy.expression(name))
                                    .font(.hub.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .accessibilityIdentifier("Identity.expressions")
        if !missing.isEmpty {
            Button {
                Task { await store.makeExpressions() }
            } label: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(expressionsAction(made: made.count, missing: missing.count))
                    Text(IdentityCopy.string("identity.expressions.billed \(identity.generation.provider ?? "")"))
                        .font(.hub.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(isBusy)
            .showsProgress(store.work == .expressing)
            .accessibilityIdentifier("Identity.expressions.make")
        }
        if !made.isEmpty {
            Button(IdentityCopy.string("identity.expressions.remove"), role: .destructive) {
                Task { await store.removeExpressions() }
            }
            .disabled(isBusy)
        }
        if let auto = offered.auto {
            Toggle(isOn: Binding(get: { auto.enabled }, set: { enabled in Task { await store.setAutoExpressions(enabled) } })) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(IdentityCopy.string("identity.expressions.auto"))
                    Text(IdentityCopy.string("identity.expressions.auto.help \(auto.limit)"))
                        .font(.hub.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(isBusy || (!offered.available && !auto.enabled))
            .accessibilityIdentifier("Identity.expressions.auto")
        }
        ForEach(offered.custom) { added in
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(added.name)
                    Text(added.look)
                        .font(.hub.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(IdentityCopy.string("identity.expressions.forget"), role: .destructive) {
                    Task { await store.forgetExpression(added.name) }
                }
                .buttonStyle(.borderless)
                .disabled(isBusy)
            }
        }
    }

    private func expressionsAction(made: Int, missing: Int) -> String {
        if let progress = store.expressing {
            return IdentityCopy.string("identity.expressions.making \(progress.done) \(progress.total)")
        }
        return made == 0
            ? IdentityCopy.string("identity.expressions.make \(missing)") : IdentityCopy.string("identity.expressions.missing \(missing)")
    }

    private var caption: String {
        guard store.shown != nil else { return IdentityCopy.string("identity.face.none") }
        return store.showsCurrentFace ? IdentityCopy.string("identity.face.in_use") : IdentityCopy.string("identity.face.preview")
    }

    private func number(of version: FaceVersion, in identity: AssistantIdentity) -> Int {
        (identity.versions.firstIndex { $0.id == version.id } ?? 0) + 1
    }

    private func versionStrip(_ identity: AssistantIdentity) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.s) {
                ForEach(identity.versions) { version in
                    let isShown = version.id == store.picked
                    let isFace = version.id == identity.face
                    Button { store.pick(version) } label: {
                        AssistantAvatar(name: identity.name, image: version.image, size: 48)
                            .padding(Spacing.xs)
                            .overlay { Circle().strokeBorder(isShown ? Color.hub.tint : .clear, lineWidth: 2) }
                            .overlay(alignment: .bottomTrailing) {
                                if isFace {
                                    Image(systemName: "checkmark.circle.fill")
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, Color.hub.tint)
                                }
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(IdentityCopy.version(version, number: number(of: version, in: identity), isFace: isFace))
                    .accessibilityAddTraits(isShown ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(IdentityCopy.string("identity.versions"))
    }

    // MARK: Generating

    @ViewBuilder private func generationSection(_ generation: FaceGeneration) -> some View {
        if generation.available {
            Section {
                TextField(
                    IdentityCopy.string("identity.generate.describe"), text: $store.request,
                    prompt: Text(IdentityCopy.string(store.shown == nil ? "identity.generate.new" : "identity.generate.change")),
                    axis: .vertical
                )
                .labelsHidden()
                .lineLimit(1...4)
                .accessibilityIdentifier("Identity.request")
                .onChange(of: store.request) { _, text in
                    if text.count > generation.descriptionLimit { store.request = String(text.prefix(generation.descriptionLimit)) }
                }
                generateButton("identity.generate", symbol: "sparkles", refining: false)
                if store.shown != nil {
                    generateButton("identity.generate.refine", symbol: "paintbrush", refining: true)
                }
            } header: {
                Text(IdentityCopy.string("identity.generate.describe"))
            } footer: {
                SettingsFooter(IdentityCopy.string("identity.generate.billed \(generation.provider ?? "")"))
            }
        } else {
            Section {
                Button(IdentityCopy.string("identity.generate.open_features")) {
                    AssistantCard.open(.settings(.section(.features)), in: pane, router: router)
                }
            } footer: {
                SettingsFooter(IdentityCopy.string("identity.generate.no_provider"))
            }
        }
    }

    private func generateButton(_ title: String.LocalizationValue, symbol: String, refining: Bool) -> some View {
        let running = store.work == (refining ? .refining : .generating)
        let stage = IdentityCopy.string("identity.generate.running")
        return Button { Task { await store.generate(refining: refining) } } label: {
            PendingLabel(IdentityCopy.string(title), systemImage: symbol, stages: [stage])
        }
        .disabled(!store.canGenerate && !running)
        .pendingFeedback(running, expecting: .long, stage: stage)
    }

    @ViewBuilder private func problemRow(_ part: IdentityStore.Part) -> some View {
        if let problem = store.problem, problem.part == part {
            SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: IdentityCopy.problem(problem.cause))
        }
    }
}

/// A picture picked for the face, read off the main actor and made ready for the hub.
enum FacePicture {
    @MainActor static func read(_ item: PhotosPickerItem) async -> FaceUpload? {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        return await prepare(data)
    }

    static func read(_ url: URL) async -> FaceUpload? {
        let data = await Task.detached(priority: .userInitiated) { () -> Data? in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try? Data(contentsOf: url)
        }.value
        guard let data else { return nil }
        return await prepare(data)
    }

    static func prepare(_ data: Data) async -> FaceUpload? {
        await Task.detached(priority: .userInitiated) { upload(data) }.value
    }

    static func upload(_ data: Data) -> FaceUpload? {
        guard let size = PhotoProcessing.pixelSize(of: data) else { return nil }
        if let asIs = FaceUpload(asIs: data) { return asIs }
        let longSide = FaceUpload.longSide(width: size.width, height: size.height)
        return PhotoProcessing.resized(data, longSide: longSide).map { FaceUpload(mimeType: "image/jpeg", data: $0) }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .assistantIdentity) }
        .previewEnvironment()
}

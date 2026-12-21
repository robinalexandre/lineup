import HubAPI
import HubCore
import HubDesign
import SwiftUI

/// The words of the Animal translation screen (`Animal.xcstrings`). Every one says this is a guess
/// about one animal, never a translation.
enum AnimalCopy {
    static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, table: "Animal", bundle: Bundle.main.inAppLanguage, locale: .hub)
    }

    static func level(_ level: AnimalGuessLevel) -> String {
        switch level {
        case .high: string("animal.level.high")
        case .medium: string("animal.level.medium")
        case .low: string("animal.level.low")
        }
    }

    static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)).locale(.hub))
    }

    static func seconds(_ value: Double) -> String {
        string("animal.seconds \(value.formatted(.number.precision(.fractionLength(1)).locale(.hub)))")
    }

    static func message(for error: APIError) -> String {
        switch error {
        case .invalid("audio"?, _): string("animal.error.audio")
        case .notFound, .disabled: string("animal.off")
        case .server(409, "not_trained"?, _): string("animal.interpret.locked")
        case .tooLarge: string("animal.error.large")
        case .invalid: SettingsCopy.string("settings.assistant.error.invalid")
        default: ErrorCopy.message(for: error.settingsErrorCase())
        }
    }
}

/// Traduction animale (docs/hub-api.md §40), under test: where the training stands, the two things
/// to do (teach sounds, interpret one), and the recordings kept.
struct AnimalTranslationScreen: View {
    @Environment(AnimalTranslationStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @State private var sheet: AnimalSoundSheet.Mode?
    @State private var name = ""
    @FocusState private var isNaming: Bool
    @State private var nameProblem: String?
    @State private var player = VoicePlayer()
    @State private var problems: [String: String] = [:]
    @State private var loading: String?
    @State private var relabelling: AnimalRecording?
    @State private var newContext = ""
    @State private var deleting: AnimalRecording?

    static let nameLimit = 40

    var body: some View {
        Form {
            if let error = store.error {
                Section {
                    AssistantErrorRow(error: error, off: AnimalCopy.string("animal.off")) { Task { await store.refresh() } }
                }
            }
            if let page = store.page {
                about
                actions(page.training)
                training(page.training)
                recordings(page.recordings)
            } else if store.error == nil {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .settingsForm()
        .navigationTitle(Place.animalTranslation.title)
        .task { await store.refresh() }
        .refreshable { await store.refresh() }
        .onChange(of: store.page?.animal, initial: true) { _, animal in
            if !isNaming { name = animal ?? "" }
        }
        .onChange(of: isNaming) { _, naming in if !naming { rename() } }
        .onDisappear { player.stop() }
        .sheet(item: $sheet) { AnimalSoundSheet(mode: $0) }
        .alert(
            AnimalCopy.string("animal.recording.relabel"),
            isPresented: Binding(get: { relabelling != nil }, set: { if !$0 { relabelling = nil } }), presenting: relabelling
        ) { recording in
            TextField(AnimalCopy.string("animal.context"), text: $newContext)
            Button(CommonCopy.save) { relabel(recording) }
                .disabled(newContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button(CommonCopy.cancel, role: .cancel) {}
        }
        .confirmationDialog(
            AnimalCopy.string("animal.recording.delete.title"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible,
            presenting: deleting
        ) { recording in
            Button(CommonCopy.delete, role: .destructive) { delete(recording) }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: { _ in
            Text(AnimalCopy.string("animal.recording.delete.message"))
        }
    }

    // MARK: Sections

    private var about: some View {
        Section {
            Text(AnimalCopy.string("animal.subtitle"))
                .font(.hub.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LabeledContent(AnimalCopy.string("animal.name")) {
                TextField(AnimalCopy.string("animal.name"), text: $name, prompt: Text(AnimalCopy.string("animal.name.placeholder")))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($isNaming)
                    .submitLabel(.done)
                    .onSubmit { isNaming = false }
                    .onChange(of: name) { _, text in if text.count > Self.nameLimit { name = String(text.prefix(Self.nameLimit)) } }
                    .accessibilityIdentifier("Animal.name")
            }
            if let nameProblem { problemRow(nameProblem) }
        } header: {
            Text(AnimalCopy.string("animal.beta"))
        }
    }

    private func training(_ training: AnimalTraining) -> some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(AnimalCopy.string(training.trained ? "animal.training.trained" : "animal.training.untrained"))
                        .font(.hub.rowTitle.weight(.semibold))
                    Text(standing(training)).font(.hub.rowContext).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: training.trained ? "checkmark.circle.fill" : "circle.dotted")
                    .foregroundStyle(training.trained ? Color.hub.statusOk : .secondary)
            }
            .accessibilityElement(children: .combine)
            ForEach(training.contexts) { item in
                LabeledContent {
                    Text(
                        item.isReady
                            ? AnimalCopy.string("animal.context.ready \(item.count)")
                            : AnimalCopy.string("animal.context.missing \(item.count) \(training.minPerContext)")
                    )
                    .monospacedDigit()
                    .foregroundStyle(item.isReady ? Color.hub.statusOkText : .secondary)
                } label: {
                    Text(verbatim: item.context)
                }
            }
        } header: {
            Text(AnimalCopy.string("animal.training.title"))
        } footer: {
            SettingsFooter(
                training.trained
                    ? AnimalCopy.string("animal.training.more")
                    : AnimalCopy.string("animal.training.rule \(training.minPerContext) \(training.minContexts)"))
        }
    }

    private func standing(_ training: AnimalTraining) -> String {
        let have = AnimalCopy.string("animal.training.have \(training.recordings)")
        return training.trained ? have : have + " · " + AnimalCopy.string("animal.training.missing \(training.missingRecordings)")
    }

    private func actions(_ training: AnimalTraining) -> some View {
        Section {
            Button(AnimalCopy.string("animal.add.title"), systemImage: "plus") { sheet = .add }
                .accessibilityIdentifier("Animal.add")
            Button(AnimalCopy.string("animal.interpret.title"), systemImage: "waveform.badge.magnifyingglass") { sheet = .interpret }
                .disabled(!training.trained)
                .accessibilityIdentifier("Animal.interpret")
        } footer: {
            if !training.trained { SettingsFooter(AnimalCopy.string("animal.interpret.locked")) }
        }
    }

    private func recordings(_ recordings: [AnimalRecording]) -> some View {
        Section {
            if recordings.isEmpty {
                Text(AnimalCopy.string("animal.recordings.empty")).foregroundStyle(.secondary)
            }
            ForEach(recordings) { recording in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    row(recording)
                    if let problem = problems[recording.id] { problemRow(problem) }
                }
                .swipeActions {
                    Button(CommonCopy.delete, systemImage: "trash", role: .destructive) { deleting = recording }
                }
            }
        } header: {
            Text(AnimalCopy.string("animal.recordings.title"))
        }
    }

    private func row(_ recording: AnimalRecording) -> some View {
        let isPlaying = player.current == recording.id && player.isPlaying
        return HStack(spacing: Spacing.m) {
            Button {
                play(recording)
            } label: {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                    .opacity(loading == recording.id ? 0 : 1)
                    .overlay { if loading == recording.id { ProgressView().controlSize(.small) } }
                    .frame(width: HubSize.touchTarget, height: HubSize.touchTarget)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .disabled(loading != nil)
            .accessibilityLabel(AnimalCopy.string(isPlaying ? "animal.sound.stop" : "animal.sound.play"))
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: recording.context).font(.hub.rowTitle)
                Text(verbatim: detail(recording)).font(.hub.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Menu {
                Button(AnimalCopy.string("animal.recording.relabel"), systemImage: "pencil") {
                    newContext = recording.context
                    relabelling = recording
                }
                Button(CommonCopy.delete, systemImage: "trash", role: .destructive) { deleting = recording }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: HubSize.touchTarget, height: HubSize.touchTarget)
                    .contentShape(.rect)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .fixedSize()
            .accessibilityLabel(CommonCopy.more)
        }
    }

    private func detail(_ recording: AnimalRecording) -> String {
        [
            recording.name, AnimalCopy.seconds(recording.seconds),
            recording.addedAt?.formatted(.dateTime.day().month(.abbreviated).locale(.hub)),
        ]
        .compactMap { $0 }.joined(separator: " · ")
    }

    private func problemRow(_ text: String) -> some View {
        SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: text)
    }

    // MARK: Actions

    private func rename() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let page = store.page, typed != (page.animal ?? "") else { return }
        Task {
            do throws(APIError) {
                try await store.rename(typed.isEmpty ? nil : typed)
                nameProblem = nil
            } catch {
                nameProblem = AnimalCopy.message(for: error)
            }
        }
    }

    private func play(_ recording: AnimalRecording) {
        if player.current == recording.id {
            player.stop()
            return
        }
        problems[recording.id] = nil
        loading = recording.id
        Task {
            defer { loading = nil }
            do throws(APIError) {
                player.toggle(recording.id, data: try await store.audio(of: recording))
                if player.failed.contains(recording.id) { problems[recording.id] = AnimalCopy.string("animal.sound.unplayable") }
            } catch {
                problems[recording.id] =
                    error == .notFound ? AnimalCopy.string("animal.sound.unplayable") : AnimalCopy.message(for: error)
            }
        }
    }

    private func relabel(_ recording: AnimalRecording) {
        let context = String(newContext.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Routes.AnimalTranslation.contextLimit))
        guard !context.isEmpty, context != recording.context else { return }
        change(recording) { () throws(APIError) in try await store.relabel(recording, context: context) }
    }

    private func delete(_ recording: AnimalRecording) {
        if player.current == recording.id { player.stop() }
        change(recording) { () throws(APIError) in try await store.delete(recording) }
    }

    private func change(_ recording: AnimalRecording, _ write: @escaping @MainActor () async throws(APIError) -> Void) {
        problems[recording.id] = nil
        Task {
            do throws(APIError) {
                try await write()
            } catch {
                problems[recording.id] = AnimalCopy.message(for: error)
            }
        }
    }
}

#Preview {
    NavigationStack { AnimalTranslationScreen() }
        .previewEnvironment()
}

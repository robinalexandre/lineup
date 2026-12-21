import HubAPI
import HubCore
import HubDesign
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A sound chosen and not sent yet. One the hub refused stays here with why.
private struct ChosenSound: Identifiable {
    let id = UUID().uuidString
    let sound: AnimalSound
    var problem: String?
    /// What was sent for a context, kept so that sending again never adds the sound twice.
    var sent: (context: String, request: Endpoint<AnimalRecordingResponse>)?

    /// Known for the sounds converted here only.
    var seconds: Double? {
        sound.mimetype == "audio/wav" ? Double(max(0, sound.data.count - 44)) / Double(AnimalAudio.rate * 2) : nil
    }
}

/// Teaches sounds with their context, or interprets one: recorded here, picked from files, or taken
/// from videos of the photo library.
struct AnimalSoundSheet: View {
    enum Mode: String, Identifiable {
        case add
        case interpret

        var id: String { rawValue }
    }

    let mode: Mode

    @Environment(AnimalTranslationStore.self) private var store
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var sounds: [ChosenSound] = []
    @State private var context = ""
    @State private var guess: AnimalGuess?
    @State private var problem: String?
    @State private var progress: String?
    @State private var isReading = false
    @State private var recorder = VoiceRecorder()
    @State private var player = VoicePlayer()
    @State private var showsFiles = false
    @State private var showsVideos = false
    @State private var videos: [PhotosPickerItem] = []
    @State private var micDenied = false
    @State private var confirmsDiscard = false

    private static let most = 20

    private var isBusy: Bool { progress != nil || isReading || recorder.isActive }
    private var typedContext: String { context.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                soundsSection
                if mode == .add, !sounds.isEmpty { contextSection(AnimalCopy.string("animal.context.hint")) }
                if let problem {
                    Section { SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem) }
                }
                if let guess {
                    guessSection(guess)
                    contextSection(AnimalCopy.string("animal.teach.hint"))
                    Section {
                        Button(AnimalCopy.string("animal.add.submit")) { send() }
                            .disabled(isBusy || typedContext.isEmpty)
                            .accessibilityIdentifier("Animal.teach")
                    }
                }
            }
            .settingsForm()
            .navigationTitle(AnimalCopy.string(mode == .add ? "animal.add.title" : "animal.interpret.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(guess == nil ? CommonCopy.cancel : CommonCopy.close) { close() }
                        .disabled(progress != nil)
                        .confirmationDialog(CommonCopy.discardTitle, isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button(CommonCopy.discardConfirm, role: .destructive) { dismiss() }
                            Button(CommonCopy.discardKeep, role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) { confirm }
            }
        }
        .interactiveDismissDisabled(isBusy || (guess == nil && !sounds.isEmpty))
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.audio, .movie], allowsMultipleSelection: mode == .add) { result in
            if case .success(let urls) = result { read(files: urls) }
        }
        .photosPicker(isPresented: $showsVideos, selection: $videos, maxSelectionCount: mode == .add ? Self.most : 1, matching: .videos)
        .onChange(of: videos) { _, items in
            guard !items.isEmpty else { return }
            videos = []
            read(videos: items)
        }
        .alert(AnimalCopy.string("animal.record"), isPresented: $micDenied) {
            Button(ChatCopy.string("chat.voice.open_settings")) { openSettings() }
            Button(CommonCopy.cancel, role: .cancel) {}
        } message: {
            Text(AnimalCopy.string("animal.record.denied"))
        }
        .onDisappear {
            recorder.cancel()
            player.stop()
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 520, minHeight: 480, idealHeight: 600)
        #endif
    }

    // MARK: Parts

    @ViewBuilder private var confirm: some View {
        if progress != nil {
            ProgressView().controlSize(.small)
        } else if mode == .add {
            Button(AnimalCopy.string("animal.add.confirm")) { send() }
                .disabled(isBusy || sounds.isEmpty || typedContext.isEmpty)
                .accessibilityIdentifier("Animal.send")
        } else if guess == nil {
            Button(AnimalCopy.string("animal.interpret.confirm")) { interpret() }
                .disabled(isBusy || sounds.isEmpty)
                .accessibilityIdentifier("Animal.send")
        }
    }

    private var soundsSection: some View {
        Section {
            ForEach(sounds) { chosen in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    row(chosen)
                    if let problem = chosen.problem {
                        SettingsNotice(symbol: "exclamationmark.circle.fill", tone: .hub.statusPending, text: problem)
                    }
                }
            }
            if let progress {
                Text(progress).foregroundStyle(.secondary).monospacedDigit()
            } else if isReading {
                HStack(spacing: Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text(AnimalCopy.string("animal.reading")).foregroundStyle(.secondary)
                }
            } else {
                sources
            }
        } footer: {
            SettingsFooter(AnimalCopy.string(mode == .add ? "animal.add.hint" : "animal.interpret.hint"))
        }
    }

    @ViewBuilder private var sources: some View {
        Button {
            if recorder.isActive { finishRecording() } else { record() }
        } label: {
            if recorder.isActive {
                Label {
                    HStack {
                        Text(AnimalCopy.string("animal.record.stop"))
                        Spacer()
                        Text(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond))).monospacedDigit()
                    }
                } icon: {
                    Image(systemName: "stop.circle.fill")
                        .scaleEffect(1 + CGFloat(recorder.levels.last ?? 0) * 0.25)
                }
                .foregroundStyle(Color.hub.statusAttention)
            } else {
                Label(AnimalCopy.string("animal.record"), systemImage: "mic")
            }
        }
        .accessibilityIdentifier("Animal.record")
        Button(AnimalCopy.string("animal.files"), systemImage: "folder") { showsFiles = true }
            .disabled(recorder.isActive)
        Button(AnimalCopy.string("animal.videos"), systemImage: "video") { showsVideos = true }
            .disabled(recorder.isActive)
    }

    private func row(_ chosen: ChosenSound) -> some View {
        let isPlaying = player.current == chosen.id && player.isPlaying
        return HStack(spacing: Spacing.m) {
            Button {
                if isPlaying { player.stop() } else { player.toggle(chosen.id, data: chosen.sound.data) }
            } label: {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                    .frame(width: HubSize.touchTarget, height: HubSize.touchTarget)
                    .contentShape(.rect)
            }
            .disabled(recorder.isActive)
            .accessibilityLabel(AnimalCopy.string(isPlaying ? "animal.sound.stop" : "animal.sound.play"))
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(verbatim: chosen.sound.name ?? "").font(.hub.rowTitle).lineLimit(1).truncationMode(.middle)
                if let seconds = chosen.seconds {
                    Text(AnimalCopy.seconds(seconds)).font(.hub.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button {
                if player.current == chosen.id { player.stop() }
                sounds.removeAll { $0.id == chosen.id }
                guess = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: HubSize.touchTarget, height: HubSize.touchTarget)
                    .contentShape(.rect)
            }
            .disabled(progress != nil)
            .accessibilityLabel(AnimalCopy.string("animal.sound.remove"))
        }
        .buttonStyle(.borderless)
    }

    private func contextSection(_ hint: String) -> some View {
        let known = (store.page?.training.contexts ?? []).map(\.context)
        return Section {
            TextField(AnimalCopy.string("animal.context"), text: $context, prompt: Text(AnimalCopy.string("animal.context.placeholder")))
                .onChange(of: context) { _, text in
                    let limit = Routes.AnimalTranslation.contextLimit
                    if text.count > limit { context = String(text.prefix(limit)) }
                }
                .accessibilityIdentifier("Animal.context")
            if !known.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: Spacing.s) {
                        ForEach(known, id: \.self) { word in
                            Button { context = word } label: { Text(verbatim: word) }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .tint(word == typedContext ? Color.hub.tint : .secondary)
                                .accessibilityAddTraits(word == typedContext ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        } header: {
            Text(AnimalCopy.string(mode == .add ? "animal.context" : "animal.teach"))
        } footer: {
            SettingsFooter(hint)
        }
    }

    private func guessSection(_ guess: AnimalGuess) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(AnimalCopy.string("animal.guess \(guess.context)"))
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(
                    AnimalCopy.level(guess.level) + " · "
                        + AnimalCopy.string("animal.guess.confidence \(AnimalCopy.percent(guess.confidence))")
                )
                .font(.hub.rowContext)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("Animal.guess")
            if !guess.familiar {
                SettingsNotice(symbol: "questionmark.circle", tone: .hub.statusPending, text: AnimalCopy.string("animal.guess.unfamiliar"))
            }
            ForEach(guess.ranking.dropFirst()) { other in
                LabeledContent {
                    Text(AnimalCopy.percent(other.probability)).monospacedDigit()
                } label: {
                    Text(verbatim: other.context)
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Choosing

    private func record() {
        problem = nil
        player.stop()
        switch VoiceRecorder.permission {
        case .granted: startRecorder()
        case .denied: micDenied = true
        case .undetermined:
            Task { if await VoiceRecorder.requestPermission() { startRecorder() } }
        }
    }

    private func startRecorder() {
        recorder.maxSeconds = AnimalAudio.maxSeconds
        recorder.onLimit = { finishRecording() }
        if !recorder.start() { problem = AnimalCopy.string("animal.record.failed") }
    }

    private func finishRecording() {
        guard recorder.isActive else { return }
        guard let note = recorder.finish() else {
            problem = AnimalCopy.string("animal.error.audio")
            return
        }
        let time = HubClock.now.formatted(.dateTime.hour().minute().second().locale(.hub))
        let file = FileManager.default.temporaryDirectory.appending(path: "lineup-animal-\(UUID().uuidString).m4a")
        reading {
            defer { try? FileManager.default.removeItem(at: file) }
            guard (try? note.data.write(to: file)) != nil else { return problem = AnimalCopy.string("animal.record.failed") }
            await take(file, name: AnimalCopy.string("animal.record.name \(time)"))
        }
    }

    private func read(files: [URL]) {
        reading {
            for url in files.prefix(Self.most) {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                await take(url, name: url.lastPathComponent)
            }
        }
    }

    private func read(videos: [PhotosPickerItem]) {
        reading {
            for (index, item) in videos.enumerated() {
                let name = AnimalCopy.string("animal.video.name \(index + 1)")
                guard let video = try? await item.loadTransferable(type: PickedVideo.self) else {
                    problem = AnimalCopy.string("animal.error.unreadable \(name)")
                    continue
                }
                defer { try? FileManager.default.removeItem(at: video.url) }
                await take(video.url, name: name)
            }
        }
    }

    private func reading(_ work: @escaping @MainActor () async -> Void) {
        problem = nil
        isReading = true
        Task {
            await work()
            isReading = false
        }
    }

    private func take(_ url: URL, name: String) async {
        do throws(AnimalAudio.Problem) {
            let chosen = ChosenSound(sound: try await AnimalAudio.sound(at: url, name: name))
            if mode == .interpret {
                player.stop()
                sounds = [chosen]
                guess = nil
            } else {
                sounds.append(chosen)
            }
        } catch {
            switch error {
            case .unreadable: problem = AnimalCopy.string("animal.error.unreadable \(name)")
            case .tooLarge: problem = AnimalCopy.string("animal.error.large")
            }
        }
    }

    // MARK: Sending

    private func interpret() {
        guard let chosen = sounds.first else { return }
        problem = nil
        player.stop()
        progress = AnimalCopy.string("animal.interpret.working")
        Task {
            defer { progress = nil }
            do throws(APIError) {
                let answer = try await store.interpret(chosen.sound)
                guess = answer
                context = answer.context
            } catch {
                problem = AnimalCopy.message(for: error)
                if error.code == "not_trained" { await store.refresh() }
            }
        }
    }

    /// Sends one sound after the other; those refused stay in the sheet with why.
    private func send() {
        let words = typedContext
        let waiting = sounds
        guard !words.isEmpty, !waiting.isEmpty else { return }
        problem = nil
        player.stop()
        Task {
            defer { progress = nil }
            var added = 0
            for (index, chosen) in waiting.enumerated() {
                progress = AnimalCopy.string("animal.add.sending \(index + 1) \(waiting.count)")
                let request =
                    chosen.sent.flatMap { $0.context == words ? $0.request : nil }
                    ?? Routes.AnimalTranslation.add(chosen.sound, context: words)
                do throws(APIError) {
                    try await store.add(request)
                    added += 1
                    sounds.removeAll { $0.id == chosen.id }
                } catch {
                    guard let row = sounds.firstIndex(where: { $0.id == chosen.id }) else { continue }
                    sounds[row].sent = (words, request)
                    sounds[row].problem = AnimalCopy.message(for: error)
                }
            }
            if added > 0 {
                toasts.show(
                    ToastItem(AnimalCopy.string("animal.add.added \(added)"), symbol: "checkmark.circle", symbolColor: .hub.statusOk))
            }
            if sounds.isEmpty { dismiss() }
        }
    }

    private func close() {
        if guess == nil, !sounds.isEmpty || recorder.isActive { confirmsDiscard = true } else { dismiss() }
    }

    private func openSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        #else
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { openURL(url) }
        #endif
    }
}

#Preview {
    AnimalSoundSheet(mode: .add)
        .previewEnvironment()
}

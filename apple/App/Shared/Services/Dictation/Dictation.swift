import AVFoundation
import Foundation
import HubCore
import Observation
import Speech

/// Dictation into a session's composer (#570), the Speech framework's counterpart of the web app's
/// `useDictation`: what is said is recognised in the app's language, on the device where the
/// language allows it (`requiresOnDeviceRecognition`), and handed over as one piece of text when
/// the person stops, to be added to the message with `ComposerAids.withSpoken`. Nothing is kept
/// and nothing goes to the hub.
@Observable @MainActor
final class Dictation {
    enum Problem: Equatable {
        /// The microphone or the speech recognition was refused.
        case denied
        /// The recogniser does not take the app's language, or is not available now.
        case unavailable
        /// It stopped by itself with nothing heard.
        case failed
    }

    private(set) var isListening = false
    private(set) var problem: Problem?

    /// What was said, once the person stopped (or the recogniser ended): the box takes it.
    @ObservationIgnored var onSpoken: (@MainActor (String) -> Void)?

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    /// The latest transcription of this go, whole: what is added when it ends.
    @ObservationIgnored private var latest = ""
    @ObservationIgnored private var stoppedByPerson = false
    @ObservationIgnored private var starting = false
    /// Counts the goes, so a flush scheduled by an earlier stop never ends a later one.
    @ObservationIgnored private var generation = 0

    /// How long the recogniser has to give its last words after the audio ended.
    private static let flushAfter: Duration = .seconds(3)

    /// The app's language has a recogniser here (a Mac or a phone whose languages it takes).
    let isSupported: Bool = Dictation.makeRecognizer() != nil

    private static func makeRecognizer() -> SFSpeechRecognizer? {
        SFSpeechRecognizer(locale: Locale(identifier: ComposerAids.speechLocaleIdentifier(for: HubLanguage.current)))
    }

    func toggle() async {
        if isListening { stop() } else { await start() }
    }

    func start() async {
        guard !isListening, !starting else { return }
        starting = true
        defer { starting = false }
        problem = nil
        guard await Self.speechAllowed(), await Self.microphoneAllowed() else {
            problem = .denied
            return
        }
        guard let recognizer = Self.makeRecognizer(), recognizer.isAvailable else {
            problem = .unavailable
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // On the device where the language allows it; else Apple's recogniser takes the audio.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        request.addsPunctuation = true
        let engine = AVAudioEngine()
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: [.notifyOthersOnDeactivation])
            #endif
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tap(AudioFeed(request)))
            engine.prepare()
            try engine.start()
        } catch {
            engine.inputNode.removeTap(onBus: 0)
            releaseSession()
            problem = .failed
            return
        }
        latest = ""
        stoppedByPerson = false
        generation += 1
        self.engine = engine
        self.request = request
        task = recognizer.recognitionTask(with: request, resultHandler: Self.handler(for: self))
        isListening = true
    }

    /// The person is done: the audio ends, and the last words are taken when the recogniser gives them.
    func stop() {
        guard isListening else { return }
        stoppedByPerson = true
        stopAudio()
        let mine = generation
        Task { [self] in
            try? await Task.sleep(for: Self.flushAfter)
            if mine == generation { finish() }
        }
    }

    /// Leaves without adding anything (the message was sent, the screen went away).
    func cancel() {
        guard isListening else { return }
        latest = ""
        stoppedByPerson = true
        finish()
    }

    private func stopAudio() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        request?.endAudio()
    }

    private func releaseSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        #endif
    }

    /// What the recogniser said, from whatever thread it called on.
    fileprivate func heard(_ text: String?, isFinal: Bool, failed: Bool) {
        guard isListening else { return }
        if let text, !text.isEmpty { latest = text }
        if isFinal || failed { finish() }
    }

    private func finish() {
        guard isListening else { return }
        stopAudio()
        task?.cancel()
        task = nil
        engine = nil
        request = nil
        releaseSession()
        isListening = false
        let said = latest
        latest = ""
        if said.isEmpty {
            if !stoppedByPerson { problem = .failed }
        } else {
            onSpoken?(said)
        }
    }

    // MARK: Off the main actor

    /// Hands the microphone's buffers to the request. Built where no actor is assumed: the audio
    /// thread calls it, and a closure made in a main-actor method would be checked there.
    private nonisolated static func tap(_ feed: AudioFeed) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { buffer, _ in feed.append(buffer) }
    }

    /// The recogniser's answers, brought back to the main actor.
    private nonisolated static func handler(
        for owner: Dictation
    ) -> @Sendable (SFSpeechRecognitionResult?, (any Error)?) -> Void {
        { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in owner.heard(text, isFinal: isFinal, failed: failed) }
        }
    }

    private nonisolated static func speechAllowed() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        default: return false
        }
    }

    private static func microphoneAllowed() async -> Bool {
        switch VoiceRecorder.permission {
        case .granted: return true
        case .denied: return false
        case .undetermined: return await VoiceRecorder.requestPermission()
        }
    }
}

/// The request the microphone's buffers go to, shared with the audio thread.
private final class AudioFeed: @unchecked Sendable {
    private let request: SFSpeechAudioBufferRecognitionRequest

    init(_ request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
    }
}

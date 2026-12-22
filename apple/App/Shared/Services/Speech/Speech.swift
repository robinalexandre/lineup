import AVFoundation
import Foundation
import HubCore
#if os(iOS)
import UIKit
#endif

/// Spoken cues in the app's language at a rate equivalent to 1.05 (DESIGN §7.3, §7.8, §13.3), through the
/// system synthesizer. A new cue cuts the one still speaking. Skipped while VoiceOver runs:
/// the ring announces the phase changes itself (DESIGN §14). The audio session is held through
/// `CueAudioSession` from the first word until the synthesizer has finished or been cancelled.
@MainActor
final class Speech {
    /// The "Voix" setting and the runner's sound toggle together.
    var isEnabled = true

    private let synthesizer = AVSpeechSynthesizer()
    private lazy var voice = Self.defaultVoice

    /// The person's own region's voice for the app's language, else any voice of that language.
    static var defaultVoice: AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice(language: HubLanguage.locale.identifier(.bcp47))
            ?? AVSpeechSynthesisVoice(language: HubLanguage.languageCode)
    }
    private let session: CueAudioSession
    private let observer = Observer()
    /// Utterances queued and not yet finished or cancelled.
    private var speaking = 0

    init(session: CueAudioSession = .shared) {
        self.session = session
        #if os(iOS)
        synthesizer.usesApplicationAudioSession = true
        #endif
        synthesizer.delegate = observer
        observer.done = { [weak self] in self?.utteranceEnded() }
    }

    func say(_ text: String) {
        say(text, force: false)
    }

    func say(_ text: String, force: Bool) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !DeviceSettingsStorage.isThrowaway, isEnabled || force, !text.isEmpty, !Self.isVoiceOverRunning else { return }
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .word) }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, AVSpeechUtteranceDefaultSpeechRate * 1.05)
        utterance.preUtteranceDelay = 0.05
        speaking += 1
        session.begin(.speech)
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func utteranceEnded() {
        speaking = max(0, speaking - 1)
        if speaking == 0 { session.end(.speech) }
    }

    private static var isVoiceOverRunning: Bool {
        #if os(iOS)
        UIAccessibility.isVoiceOverRunning
        #else
        false
        #endif
    }

    /// The synthesizer's delegate, which calls back on any thread.
    private final class Observer: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
        @MainActor var done: (() -> Void)?

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            Task { @MainActor in self.done?() }
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            Task { @MainActor in self.done?() }
        }
    }
}

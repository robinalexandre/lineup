import AVFoundation
import HubCore
import HubDesign
import SwiftUI

/// Séance: what the runner plays and shows (DESIGN §7.3, §13). Haptics, the silent switch, the
/// screen and the Live Activity only exist on iPhone.
struct WorkoutSettings: View {
    @Environment(SettingsStore.self) private var settings
    @State private var preview = SettingsVoicePreview()

    var body: some View {
        Form {
            Section {
                Toggle(isOn: settings.preference(\.sound)) {
                    Label(SettingsCopy.string("settings.workout.sounds"), systemImage: "speaker.wave.2.fill")
                }
                #if os(iOS)
                Toggle(isOn: settings.device(\.soundsInSilentMode)) {
                    Label(SettingsCopy.string("settings.workout.silent"), systemImage: "bell.slash.fill")
                }
                .disabled(!settings.preferences.sound)
                Toggle(isOn: settings.preference(\.haptics)) {
                    Label(SettingsCopy.string("settings.workout.haptics"), systemImage: "iphone.radiowaves.left.and.right")
                }
                #endif
            } header: {
                Text(SettingsCopy.string("settings.workout.cues"))
            } footer: {
                #if os(iOS)
                SettingsFooter(SettingsCopy.string("settings.workout.silent.footer"))
                #endif
            }

            Section {
                Toggle(isOn: settings.preference(\.voice)) {
                    Label(SettingsCopy.string("settings.workout.voice"), systemImage: "waveform")
                }
                if settings.preferences.voice {
                    Picker(selection: settings.device(\.voiceIdentifier)) {
                        Text(SettingsCopy.string("settings.workout.voice.system")).tag(String?.none)
                        ForEach(SettingsVoicePreview.voices, id: \.identifier) { voice in
                            Text(SettingsVoicePreview.name(of: voice)).tag(String?.some(voice.identifier))
                        }
                    } label: {
                        Label(SettingsCopy.string("settings.workout.voice.choice"), systemImage: "person.wave.2.fill")
                    }
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        Label(SettingsCopy.string("settings.workout.voice.rate"), systemImage: "speedometer")
                        Slider(value: settings.device(\.voiceRate), in: DeviceSettings.voiceRates) {
                            Text(SettingsCopy.string("settings.workout.voice.rate"))
                        } minimumValueLabel: {
                            Image(systemName: "tortoise.fill").accessibilityLabel(SettingsCopy.string("settings.workout.voice.slow"))
                        } maximumValueLabel: {
                            Image(systemName: "hare.fill").accessibilityLabel(SettingsCopy.string("settings.workout.voice.fast"))
                        }
                        .labelsHidden()
                        .foregroundStyle(Color.hub.rowSecondary)
                    }
                    .padding(.vertical, Spacing.xxs)
                    Button {
                        preview.toggle(voice: settings.device.voiceIdentifier, rate: settings.device.voiceRate)
                    } label: {
                        Label(
                            preview.isSpeaking
                                ? SettingsCopy.string("settings.workout.voice.stop") : SettingsCopy.string("settings.workout.voice.listen"),
                            systemImage: preview.isSpeaking ? "stop.fill" : "play.fill")
                    }
                }
            } header: {
                Text(SettingsCopy.string("settings.workout.voice.header"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.workout.voice.footer"))
            }

            Section {
                #if os(iOS)
                Toggle(isOn: settings.device(\.keepScreenOn)) {
                    Label(SettingsCopy.string("settings.workout.screen"), systemImage: "sun.max.fill")
                }
                Toggle(isOn: settings.device(\.liveActivity)) {
                    Label(SettingsCopy.string("settings.workout.live_activity"), systemImage: "platter.filled.top.iphone")
                }
                #endif
                LabeledContent {
                    Text(SettingsCopy.string("settings.workout.preparation.value \(DeviceSettings.preparationSeconds)"))
                        .foregroundStyle(Color.hub.rowSecondary)
                        .monospacedDigit()
                } label: {
                    Label(SettingsCopy.string("settings.workout.preparation"), systemImage: "timer")
                }
            } header: {
                Text(SettingsCopy.string("settings.workout.during"))
            } footer: {
                SettingsFooter(SettingsCopy.string("settings.workout.preparation.footer"))
            }
        }
        .onDisappear { preview.stop() }
    }
}

/// "Écouter": one cue as the runner says it, with the voice and rate chosen.
@Observable @MainActor
final class SettingsVoicePreview: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var isSpeaking = false
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    static var voices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(HubLanguage.languageCode) }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
    }

    static func name(of voice: AVSpeechSynthesisVoice) -> String {
        let region = Locale.hub.localizedString(forRegionCode: String(voice.language.suffix(2))) ?? voice.language
        switch voice.quality {
        case .premium: return SettingsCopy.string("settings.workout.voice.premium \(voice.name) \(region)")
        case .enhanced: return SettingsCopy.string("settings.workout.voice.enhanced \(voice.name) \(region)")
        default: return "\(voice.name) · \(region)"
        }
    }

    func toggle(voice identifier: String?, rate: Double) {
        if synthesizer.isSpeaking {
            stop()
            return
        }
        let utterance = AVSpeechUtterance(string: SettingsCopy.string("settings.workout.voice.sample"))
        utterance.voice = identifier.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? Speech.defaultVoice
        utterance.rate = Float(rate)
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
}

#Preview {
    NavigationStack { SettingsRootView(route: .section(.workout)) }
        .previewEnvironment()
}

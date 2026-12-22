import AVFoundation
import Foundation

/// The runner's tones and the timer alarm (DESIGN §7.3, §7.8, §13.3) at the PWA's pitches:
/// work bell 1046 Hz, rest double tone 587 Hz, countdown 784 Hz, three rising bells at the end,
/// alarm triple 988 Hz. The tones are synthesised once into PCM buffers and played through an
/// `AVAudioEngine`. The audio session belongs to `CueAudioSession`: it is active while a tone
/// or the voice plays, so cues play over music and with the silent switch on, and the music
/// comes back to full volume between them.
@MainActor
final class AudioCues {
    enum Cue: Hashable, Sendable {
        case workStarts
        case restStarts
        case countdown
        case sessionComplete
        case timerAlarm
    }

    /// The runner's sound toggle. Off, `play` does nothing; A15's alarm passes `force`.
    var isEnabled = true

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)
    private var buffers: [Cue: AVAudioPCMBuffer] = [:]
    private var isSetUp = false
    /// Bumped by every `play` and `stop`: only the last scheduled buffer's end makes the tones idle.
    private var generation = 0
    private let session: CueAudioSession

    init(session: CueAudioSession = .shared) {
        self.session = session
        session.onIdle(.tones) { [weak self] in self?.idle() }
    }

    func play(_ cue: Cue) {
        play(cue, force: false)
    }

    func play(_ cue: Cue, force: Bool) {
        guard !DeviceSettingsStorage.isThrowaway, isEnabled || force, let buffer = buffer(for: cue) else { return }
        session.begin(.tones)
        guard start() else {
            session.end(.tones)
            return
        }
        generation += 1
        let current = generation
        player.scheduleBuffer(buffer, at: nil, options: [.interrupts], completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.session.end(.tones)
            }
        }
        if !player.isPlaying { try? player.playAudio() }
    }

    func stop() {
        generation += 1
        player.stop()
        session.end(.tones)
    }

    /// Right before the session goes inactive: nothing of ours may still hold the output.
    private func idle() {
        player.stop()
        if engine.isRunning { engine.stop() }
    }

    private func start() -> Bool {
        guard let format else { return false }
        if !isSetUp {
            engine.attach(player)
            do { try engine.connectNode(player, to: engine.mainMixerNode, format: format) } catch { return false }
            isSetUp = true
        }
        if !engine.isRunning {
            do { try engine.start() } catch { return false }
        }
        return true
    }

    private func buffer(for cue: Cue) -> AVAudioPCMBuffer? {
        if let cached = buffers[cue] { return cached }
        guard let format else { return nil }
        let made = ToneSynth.buffer(for: ToneSynth.score(cue), format: format)
        buffers[cue] = made
        return made
    }

}

/// The notes of each cue and their synthesis: a sine with two soft partials and an
/// exponential decay for the bells, a short enveloped sine for the beeps.
enum ToneSynth {
    struct Note: Equatable {
        var frequency: Double
        var start: Double
        var length: Double
        var bell: Bool
        var gain: Double = 0.55
    }

    static func score(_ cue: AudioCues.Cue) -> [Note] {
        switch cue {
        case .workStarts:
            [Note(frequency: 1046.5, start: 0, length: 0.9, bell: true)]
        case .restStarts:
            [Note(frequency: 587.3, start: 0, length: 0.16, bell: false),
             Note(frequency: 587.3, start: 0.24, length: 0.16, bell: false)]
        case .countdown:
            [Note(frequency: 784, start: 0, length: 0.11, bell: false, gain: 0.45)]
        case .sessionComplete:
            [Note(frequency: 1046.5, start: 0, length: 0.8, bell: true),
             Note(frequency: 1318.5, start: 0.22, length: 0.8, bell: true),
             Note(frequency: 1568, start: 0.44, length: 1.1, bell: true)]
        case .timerAlarm:
            [Note(frequency: 988, start: 0, length: 0.14, bell: false),
             Note(frequency: 988, start: 0.22, length: 0.14, bell: false),
             Note(frequency: 988, start: 0.44, length: 0.14, bell: false)]
        }
    }

    static func buffer(for notes: [Note], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        let end = notes.map { $0.start + $0.length }.max() ?? 0
        let frames = AVAudioFrameCount((end + 0.05) * rate)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let channel = buffer.floatChannelData?[0]
        else { return nil }
        buffer.frameLength = frames
        for i in 0..<Int(frames) { channel[i] = 0 }
        for note in notes {
            let first = Int(note.start * rate)
            let count = Int(note.length * rate)
            for n in 0..<count where first + n < Int(frames) {
                let t = Double(n) / rate
                channel[first + n] += Float(sample(note, at: t))
            }
        }
        var peak: Float = 0
        for i in 0..<Int(frames) { peak = max(peak, abs(channel[i])) }
        if peak > 0.95 {
            let scale = 0.95 / peak
            for i in 0..<Int(frames) { channel[i] *= scale }
        }
        return buffer
    }

    static func sample(_ note: Note, at t: Double) -> Double {
        let attack = min(1, t / 0.004)
        let phase = 2 * Double.pi * note.frequency * t
        if note.bell {
            let decay = exp(-t / 0.32)
            let tone = sin(phase) + 0.32 * sin(2 * phase) + 0.12 * sin(3.01 * phase)
            return note.gain * attack * decay * tone / 1.44
        }
        let release = min(1, max(0, (note.length - t) / 0.02))
        return note.gain * attack * release * sin(phase)
    }
}

import AVFoundation
import Foundation

@MainActor
protocol SoundCuePlaying: AnyObject {
    func playEndOfSpeechTum()
    func playPauseCue()
    func startThinkingPulse()
    func stopThinkingPulse()
}

@MainActor
final class SoundCueManager: SoundCuePlaying {
    private var oneShotPlayer: AVAudioPlayer?
    private var pulsePlayer: AVAudioPlayer?
    private var thinkingPulseTask: Task<Void, Never>?

    private lazy var endOfSpeechWAV: Data = Self.makeTumWAV()
    private lazy var pauseWAV: Data = Self.makePauseWAV()
    private lazy var thinkingDotsWAV: Data = Self.makeThinkingDotsWAV()

    /// Subtle iPhone-style warm "TUM" chime when the user finishes speaking.
    func playEndOfSpeechTum() {
        playOneShot(data: endOfSpeechWAV, volume: 0.42)
    }

    /// Soft descending confirmation cue when "merci maya" pauses the conversation.
    func playPauseCue() {
        playOneShot(data: pauseWAV, volume: 0.30)
    }

    /// Starts a very delicate ". . ." acoustic pulse while Maya is thinking / searching.
    func startThinkingPulse() {
        stopThinkingPulse()
        let wav = thinkingDotsWAV
        thinkingPulseTask = Task { @MainActor [weak self] in
            // Small initial delay so instant responses don't play unnecessary pulses.
            try? await Task.sleep(nanoseconds: 450_000_000)
            while !Task.isCancelled {
                guard let self else { return }
                self.playPulse(data: wav, volume: 0.22)
                try? await Task.sleep(nanoseconds: 2_100_000_000)
            }
        }
    }

    func stopThinkingPulse() {
        thinkingPulseTask?.cancel()
        thinkingPulseTask = nil
        pulsePlayer?.stop()
        pulsePlayer = nil
    }

    private func playOneShot(data: Data, volume: Float) {
        do {
            let player = try AVAudioPlayer(data: data)
            player.volume = volume
            player.prepareToPlay()
            player.play()
            oneShotPlayer = player
        } catch {
            // Non-critical feedback cue.
        }
    }

    private func playPulse(data: Data, volume: Float) {
        do {
            let player = try AVAudioPlayer(data: data)
            player.volume = volume
            player.prepareToPlay()
            player.play()
            pulsePlayer = player
        } catch {
            // Non-critical feedback cue.
        }
    }

    // MARK: - Pure PCM WAV Synthesis (zero external audio files required, works over Bluetooth & speaker)

    /// Warm Apple-style "TUM" tone: soft fundamental + subtle octave harmonic with smooth decay (~170 ms).
    nonisolated static func makeTumWAV(sampleRate: Int = 24000) -> Data {
        let duration = 0.17
        let count = Int(Double(sampleRate) * duration)
        var samples = [Int16](repeating: 0, count: count)

        for i in 0..<count {
            let t = Double(i) / Double(sampleRate)
            // Smooth pitch glide 460 Hz -> 340 Hz (warm "TUM")
            let freq = 460.0 - 120.0 * min(1.0, t / 0.12)
            let attack = min(1.0, t / 0.008)
            let decay = exp(-t * 20.0)
            let env = attack * decay
            let wave = 0.78 * sin(2.0 * .pi * freq * t) + 0.22 * sin(2.0 * .pi * (freq * 1.5) * t)
            let val = max(-1.0, min(1.0, wave * env * 0.85))
            samples[i] = Int16(val * Double(Int16.max))
        }
        return encodeWAV(samples: samples, sampleRate: sampleRate)
    }

    /// Subtle three-dot ". . ." soft water-drop pulse (~720 ms total).
    nonisolated static func makeThinkingDotsWAV(sampleRate: Int = 24000) -> Data {
        let duration = 0.75
        let count = Int(Double(sampleRate) * duration)
        var samples = [Int16](repeating: 0, count: count)

        let dots: [(start: Double, freq: Double)] = [
            (0.00, 620.0),
            (0.22, 700.0),
            (0.44, 780.0)
        ]

        for dot in dots {
            let dotDur = 0.075
            let startIdx = Int(dot.start * Double(sampleRate))
            let dotSamples = Int(dotDur * Double(sampleRate))
            for j in 0..<dotSamples {
                let idx = startIdx + j
                guard idx < count else { break }
                let t = Double(j) / Double(sampleRate)
                let env = sin(.pi * (t / dotDur)) * exp(-t * 28.0)
                let wave = sin(2.0 * .pi * dot.freq * t)
                let mixed = Double(samples[idx]) / Double(Int16.max) + wave * env * 0.45
                samples[idx] = Int16(max(-1.0, min(1.0, mixed)) * Double(Int16.max))
            }
        }
        return encodeWAV(samples: samples, sampleRate: sampleRate)
    }

    /// Gentle two-note downward pause confirmation (~200 ms).
    nonisolated static func makePauseWAV(sampleRate: Int = 24000) -> Data {
        let duration = 0.22
        let count = Int(Double(sampleRate) * duration)
        var samples = [Int16](repeating: 0, count: count)

        let notes: [(start: Double, freq: Double)] = [
            (0.00, 520.0),
            (0.09, 390.0)
        ]

        for note in notes {
            let noteDur = 0.11
            let startIdx = Int(note.start * Double(sampleRate))
            let noteSamples = Int(noteDur * Double(sampleRate))
            for j in 0..<noteSamples {
                let idx = startIdx + j
                guard idx < count else { break }
                let t = Double(j) / Double(sampleRate)
                let attack = min(1.0, t / 0.006)
                let decay = exp(-t * 24.0)
                let wave = sin(2.0 * .pi * note.freq * t)
                let mixed = Double(samples[idx]) / Double(Int16.max) + wave * attack * decay * 0.65
                samples[idx] = Int16(max(-1.0, min(1.0, mixed)) * Double(Int16.max))
            }
        }
        return encodeWAV(samples: samples, sampleRate: sampleRate)
    }

    nonisolated private static func encodeWAV(samples: [Int16], sampleRate: Int) -> Data {
        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let dataSize = UInt32(samples.count * 2)
        let chunkSize = 36 + dataSize
        let byteRate = UInt32(sampleRate * 2)
        let blockAlign: UInt16 = 2

        var data = Data(capacity: 44 + Int(dataSize))
        data.append(contentsOf: "RIFF".utf8)
        appendLE(&data, chunkSize)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(&data, UInt32(16))
        appendLE(&data, UInt16(1))
        appendLE(&data, numChannels)
        appendLE(&data, UInt32(sampleRate))
        appendLE(&data, byteRate)
        appendLE(&data, blockAlign)
        appendLE(&data, bitsPerSample)
        data.append(contentsOf: "data".utf8)
        appendLE(&data, dataSize)

        samples.withUnsafeBytes { rawBuf in
            data.append(contentsOf: rawBuf)
        }
        return data
    }

    nonisolated private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

import Accelerate
import AVFoundation
import Combine
import Foundation

// MARK: - Captured Audio & Thread-Safe Ring Buffer

struct CapturedVoiceAudio: Sendable {
    let samples: [Float]
    let sampleRate: Double

    /// Encodes captured mono PCM audio into a compact 16 kHz 16-bit mono WAV clip
    /// suitable for direct multimodal speech understanding (e.g. Gemini audio translation).
    nonisolated func makeWAVData16kHz(maxSeconds: Double = 10.0) -> Data? {
        guard sampleRate >= 8000, !samples.isEmpty else { return nil }

        let targetRate = 16000.0
        let maxInputSamples = Int(sampleRate * maxSeconds)
        let slice: ArraySlice<Float> = samples.count > maxInputSamples
            ? samples[(samples.count - maxInputSamples)...]
            : samples[...]

        let resampled: [Float]
        if abs(sampleRate - targetRate) < 100 {
            resampled = Array(slice)
        } else {
            let ratio = sampleRate / targetRate
            let outCount = max(1, Int(Double(slice.count) / ratio))
            var out = [Float](repeating: 0, count: outCount)
            let baseIndex = slice.startIndex
            let lastValid = slice.count - 1
            for i in 0..<outCount {
                let srcPos = Double(i) * ratio
                let idx0 = min(lastValid, Int(srcPos))
                let idx1 = min(lastValid, idx0 + 1)
                let frac = Float(srcPos - Double(idx0))
                let s0 = slice[baseIndex + idx0]
                let s1 = slice[baseIndex + idx1]
                out[i] = s0 + (s1 - s0) * frac
            }
            resampled = out
        }

        // Skip near-silent buffers (< -55 dBFS RMS) so we don't upload empty noise.
        var energy: Float = 0
        for s in resampled { energy += s * s }
        let rms = sqrt(energy / Float(max(1, resampled.count)))
        guard rms > 0.0015 else { return nil }

        let numChannels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let sampleRateU32 = UInt32(targetRate)
        let dataSize = UInt32(resampled.count * 2)
        let chunkSize = 36 + dataSize
        let byteRate = sampleRateU32 * UInt32(numChannels) * UInt32(bitsPerSample / 8)
        let blockAlign = numChannels * (bitsPerSample / 8)

        var wav = Data(capacity: 44 + Int(dataSize))
        func appendLE<T: FixedWidthInteger>(_ val: T) {
            var le = val.littleEndian
            Swift.withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) }
        }
        wav.append(contentsOf: "RIFF".utf8)
        appendLE(chunkSize)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(numChannels)
        appendLE(sampleRateU32)
        appendLE(byteRate)
        appendLE(blockAlign)
        appendLE(bitsPerSample)
        wav.append(contentsOf: "data".utf8)
        appendLE(dataSize)

        for s in resampled {
            let clamped = max(-1.0, min(1.0, s))
            let int16Sample = Int16(clamped * 32767.0)
            appendLE(int16Sample)
        }
        return wav
    }
}

/// Lock-protected ring buffer fed directly from AVAudioEngine's real-time tap without MainActor overhead.
final class AudioSampleCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let maxDurationSeconds: Double
    private var buffer: [Float] = []
    private var currentSampleRate: Double = 16000

    init(maxDurationSeconds: Double = 4.5) {
        self.maxDurationSeconds = maxDurationSeconds
    }

    func reset() {
        lock.lock()
        buffer.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    func append(pcmBuffer: AVAudioPCMBuffer) {
        guard let channelData = pcmBuffer.floatChannelData else { return }
        let frameCount = Int(pcmBuffer.frameLength)
        guard frameCount > 0 else { return }

        let sr = pcmBuffer.format.sampleRate
        guard sr > 0 else { return }

        let channelCount = Int(pcmBuffer.format.channelCount)
        var mono = [Float](repeating: 0, count: frameCount)
        if channelCount == 1 {
            let ptr = channelData[0]
            for i in 0..<frameCount {
                mono[i] = ptr[i]
            }
        } else {
            let inv = 1.0 / Float(channelCount)
            for i in 0..<frameCount {
                var sum: Float = 0
                for ch in 0..<channelCount {
                    sum += channelData[ch][i]
                }
                mono[i] = sum * inv
            }
        }

        lock.lock()
        if abs(currentSampleRate - sr) > 1.0 {
            buffer.removeAll(keepingCapacity: true)
            currentSampleRate = sr
        }
        buffer.append(contentsOf: mono)
        let maxSamples = Int(sr * maxDurationSeconds)
        if buffer.count > maxSamples {
            buffer.removeFirst(buffer.count - maxSamples)
        }
        lock.unlock()
    }

    func snapshot() -> CapturedVoiceAudio? {
        lock.lock()
        let copy = buffer
        let sr = currentSampleRate
        lock.unlock()

        guard !copy.isEmpty, sr > 0 else { return nil }
        return CapturedVoiceAudio(samples: copy, sampleRate: sr)
    }
}

// MARK: - Speaker Identification Types

struct VoiceProfileSnapshot: Sendable, Equatable {
    let id: UUID
    let name: String
    let relationship: String
    let embedding: [Float]
    let sampleCount: Int
}

struct SpeakerIdentificationResult: Sendable, Equatable {
    let profileID: UUID
    let name: String
    let relationship: String
    let similarity: Float

    var confidencePercent: Int {
        let clamped = max(0, min(1, similarity))
        return Int(round(clamped * 100))
    }

    var displayBadge: String {
        relationship.isEmpty ? name : "\(name) (\(relationship))"
    }
}

// MARK: - Pure On-Device MFCC + Pitch Voiceprint Extractor (Accelerate vDSP)

enum SpeakerFeatureExtractor {
    static let embeddingDimension = 28 // 13 MFCC means + 13 MFCC stds + 2 F0 pitch stats
    private static let numMelFilters = 24
    private static let numMFCC = 13

    /// Extracts a 28-dimensional L2-normalized acoustic voiceprint from mono PCM float audio.
    /// Uses the 80 Hz–3700 Hz speech band so voiceprints match across iPhone mic, AirPods, and Ray-Ban Meta Bluetooth.
    nonisolated static func extractVoiceprint(
        samples: [Float],
        sampleRate: Double
    ) -> [Float]? {
        guard sampleRate >= 8000, samples.count >= Int(sampleRate * 0.35) else {
            return nil
        }

        let frameLength = max(128, Int(sampleRate * 0.025)) // 25 ms
        let hopLength = max(64, Int(sampleRate * 0.010))    // 10 ms
        guard samples.count >= frameLength else { return nil }

        // 1. Compute per-frame RMS energy for Voice Activity Detection (VAD)
        var frameStarts: [Int] = []
        var frameEnergies: [Float] = []
        var pos = 0
        while pos + frameLength <= samples.count {
            var meanSq: Float = 0
            samples.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    vDSP_measqv(base + pos, 1, &meanSq, vDSP_Length(frameLength))
                }
            }
            frameStarts.append(pos)
            frameEnergies.append(sqrt(meanSq))
            pos += hopLength
        }

        guard !frameEnergies.isEmpty else { return nil }
        let sortedEnergies = frameEnergies.sorted()
        let p75 = sortedEnergies[min(sortedEnergies.count - 1, Int(Double(sortedEnergies.count) * 0.75))]
        let vadThreshold = max(Float(0.006), p75 * 0.22)

        var activeStarts: [Int] = []
        for (idx, energy) in frameEnergies.enumerated() where energy >= vadThreshold {
            activeStarts.append(frameStarts[idx])
        }

        // Require at least ~18 active frames (~200 ms of voiced/active speech)
        guard activeStarts.count >= 18 else { return nil }

        // 2. Prepare FFT, Hamming window, Mel filterbank (80 Hz .. min(3700 Hz, Nyquist*0.95)), and DCT matrix
        let fftSize = nextPowerOfTwo(frameLength)
        let log2n = vDSP_Length(log2(Double(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return nil
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        let halfFFT = fftSize / 2
        var hamming = [Float](repeating: 0, count: frameLength)
        vDSP_hamm_window(&hamming, vDSP_Length(frameLength), 0)

        let maxMelFreq = min(3700.0, sampleRate * 0.47)
        let filterbank = buildMelFilterbank(
            numFilters: numMelFilters,
            fftSize: fftSize,
            sampleRate: sampleRate,
            minFreq: 80.0,
            maxFreq: maxMelFreq
        )
        let dctMatrix = buildDCTMatrix(numCoeffs: numMFCC, numFilters: numMelFilters)

        var mfccFrames: [[Double]] = []
        mfccFrames.reserveCapacity(activeStarts.count)
        var pitchValues: [Double] = []
        pitchValues.reserveCapacity(activeStarts.count)

        var windowed = [Float](repeating: 0, count: fftSize)
        var realPart = [Float](repeating: 0, count: halfFFT)
        var imagPart = [Float](repeating: 0, count: halfFFT)
        var powerSpec = [Float](repeating: 0, count: halfFFT + 1)

        for start in activeStarts {
            // Pre-emphasis + Hamming window
            for i in 0..<frameLength {
                let current = samples[start + i]
                let prev = i > 0 ? samples[start + i - 1] : current
                windowed[i] = (current - 0.97 * prev) * hamming[i]
            }
            if frameLength < fftSize {
                for i in frameLength..<fftSize {
                    windowed[i] = 0
                }
            }

            // Real FFT via Accelerate vDSP
            realPart.withUnsafeMutableBufferPointer { realBuf in
                imagPart.withUnsafeMutableBufferPointer { imagBuf in
                    var split = DSPSplitComplex(realp: realBuf.baseAddress!, imagp: imagBuf.baseAddress!)
                    windowed.withUnsafeBufferPointer { winBuf in
                        winBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfFFT) { complexPtr in
                            vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(halfFFT))
                        }
                    }
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))

                    powerSpec[0] = split.realp[0] * split.realp[0]
                    powerSpec[halfFFT] = split.imagp[0] * split.imagp[0]
                    for k in 1..<halfFFT {
                        let re = split.realp[k]
                        let im = split.imagp[k]
                        powerSpec[k] = re * re + im * im
                    }
                }
            }

            // Mel filterbank energies -> log
            var logMel = [Double](repeating: 0, count: numMelFilters)
            for m in 0..<numMelFilters {
                let weights = filterbank[m]
                var energy: Double = 1e-10
                for (bin, w) in weights {
                    energy += Double(powerSpec[bin]) * w
                }
                logMel[m] = log(energy)
            }

            // DCT-II for C1..C13 (skipping C0 overall loudness so distance/volume doesn't skew matching)
            var mfcc = [Double](repeating: 0, count: numMFCC)
            for c in 0..<numMFCC {
                var sum: Double = 0
                let row = dctMatrix[c]
                for m in 0..<numMelFilters {
                    sum += row[m] * logMel[m]
                }
                mfcc[c] = sum
            }
            mfccFrames.append(mfcc)

            // Pitch F0 estimation via normalized autocorrelation on raw frame
            if let f0 = estimatePitchF0(samples: samples, start: start, length: frameLength, sampleRate: sampleRate) {
                pitchValues.append(f0)
            }
        }

        guard !mfccFrames.isEmpty else { return nil }

        // 3. Aggregate MFCC Mean (13) + MFCC StdDev (13)
        let nFrames = Double(mfccFrames.count)
        var means = [Double](repeating: 0, count: numMFCC)
        for frame in mfccFrames {
            for c in 0..<numMFCC {
                means[c] += frame[c]
            }
        }
        for c in 0..<numMFCC {
            means[c] /= nFrames
        }

        var stds = [Double](repeating: 0, count: numMFCC)
        for frame in mfccFrames {
            for c in 0..<numMFCC {
                let d = frame[c] - means[c]
                stds[c] += d * d
            }
        }
        for c in 0..<numMFCC {
            stds[c] = sqrt(stds[c] / nFrames)
        }

        // 4. Aggregate Pitch F0 stats (2)
        let pitchMedianFeature: Double
        let pitchSpreadFeature: Double
        if pitchValues.count >= 4 {
            let sortedF0 = pitchValues.sorted()
            let medianF0 = sortedF0[sortedF0.count / 2]
            let q1 = sortedF0[sortedF0.count / 4]
            let q3 = sortedF0[(sortedF0.count * 3) / 4]
            pitchMedianFeature = log2(max(60.0, medianF0) / 155.0) * 4.5
            pitchSpreadFeature = log2(max(1.0, q3 / max(60.0, q1))) * 3.0
        } else {
            pitchMedianFeature = 0
            pitchSpreadFeature = 0
        }

        // Assemble 28-dim vector with balanced weighting between vocal-tract MFCCs and pitch
        var rawVector = [Float](repeating: 0, count: embeddingDimension)
        for c in 0..<numMFCC {
            rawVector[c] = Float(means[c])
            rawVector[numMFCC + c] = Float(stds[c] * 0.75)
        }
        rawVector[26] = Float(pitchMedianFeature)
        rawVector[27] = Float(pitchSpreadFeature)

        return normalizeL2(rawVector)
    }

    /// Weighted average of an existing voiceprint and a new enrollment sample, re-normalized to unit L2 norm.
    nonisolated static func mergeVoiceprint(
        existing: [Float],
        existingCount: Int,
        newSample: [Float]
    ) -> [Float] {
        guard existing.count == newSample.count, !existing.isEmpty else {
            return normalizeL2(newSample)
        }
        let wOld = Float(max(1, existingCount))
        let total = wOld + 1.0
        var merged = [Float](repeating: 0, count: existing.count)
        for i in 0..<existing.count {
            merged[i] = (existing[i] * wOld + newSample[i]) / total
        }
        return normalizeL2(merged)
    }

    nonisolated static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        vDSP_dotpr(a, 1, b, 1, &dot, vDSP_Length(a.count))
        return max(-1, min(1, dot))
    }

    nonisolated static func normalizeL2(_ vector: [Float]) -> [Float] {
        var normSq: Float = 0
        vDSP_svesq(vector, 1, &normSq, vDSP_Length(vector.count))
        let norm = sqrt(normSq)
        guard norm > 1e-6 else { return vector }
        var inv = 1.0 / norm
        var out = [Float](repeating: 0, count: vector.count)
        vDSP_vsmul(vector, 1, &inv, &out, 1, vDSP_Length(vector.count))
        return out
    }

    nonisolated static func encodeEmbedding(_ vector: [Float]) -> Data {
        vector.withUnsafeBytes { Data($0) }
    }

    nonisolated static func decodeEmbedding(_ data: Data) -> [Float] {
        let count = data.count / MemoryLayout<Float>.stride
        guard count > 0 else { return [] }
        return data.withUnsafeBytes { raw in
            let typed = raw.bindMemory(to: Float.self)
            return Array(typed.prefix(count))
        }
    }

    // MARK: - Private DSP Helpers

    nonisolated private static func nextPowerOfTwo(_ n: Int) -> Int {
        var p = 1
        while p < n { p <<= 1 }
        return p
    }

    nonisolated private static func hzToMel(_ hz: Double) -> Double {
        2595.0 * log10(1.0 + hz / 700.0)
    }

    nonisolated private static func melToHz(_ mel: Double) -> Double {
        700.0 * (pow(10.0, mel / 2595.0) - 1.0)
    }

    nonisolated private static func buildMelFilterbank(
        numFilters: Int,
        fftSize: Int,
        sampleRate: Double,
        minFreq: Double,
        maxFreq: Double
    ) -> [[(Int, Double)]] {
        let minMel = hzToMel(minFreq)
        let maxMel = hzToMel(maxFreq)
        let step = (maxMel - minMel) / Double(numFilters + 1)

        var binPoints = [Int](repeating: 0, count: numFilters + 2)
        for i in 0..<(numFilters + 2) {
            let hz = melToHz(minMel + Double(i) * step)
            let bin = Int(floor(Double(fftSize + 1) * hz / sampleRate))
            binPoints[i] = max(0, min(fftSize / 2, bin))
        }

        var filters: [[(Int, Double)]] = []
        filters.reserveCapacity(numFilters)
        for m in 1...numFilters {
            let left = binPoints[m - 1]
            let center = binPoints[m]
            let right = binPoints[m + 1]
            var sparse: [(Int, Double)] = []
            if center > left {
                for k in left..<center {
                    let w = Double(k - left) / Double(center - left)
                    if w > 0 { sparse.append((k, w)) }
                }
            }
            if right > center {
                for k in center...right {
                    let w = Double(right - k) / Double(right - center)
                    if w > 0 { sparse.append((k, w)) }
                }
            }
            filters.append(sparse)
        }
        return filters
    }

    nonisolated private static func buildDCTMatrix(numCoeffs: Int, numFilters: Int) -> [[Double]] {
        let scale = sqrt(2.0 / Double(numFilters))
        var matrix: [[Double]] = []
        matrix.reserveCapacity(numCoeffs)
        // Compute C1..C{numCoeffs} (index c+1) so C0 energy is excluded
        for c in 1...numCoeffs {
            var row = [Double](repeating: 0, count: numFilters)
            for m in 0..<numFilters {
                row[m] = scale * cos(.pi * Double(c) * (Double(m) + 0.5) / Double(numFilters))
            }
            matrix.append(row)
        }
        return matrix
    }

    nonisolated private static func estimatePitchF0(
        samples: [Float],
        start: Int,
        length: Int,
        sampleRate: Double
    ) -> Double? {
        let minLag = max(2, Int(sampleRate / 360.0)) // 360 Hz max
        let maxLag = min(length - 2, Int(sampleRate / 75.0)) // 75 Hz min
        guard maxLag > minLag else { return nil }

        // Remove DC mean
        var mean: Double = 0
        for i in 0..<length {
            mean += Double(samples[start + i])
        }
        mean /= Double(length)

        var zeroLag: Double = 0
        for i in 0..<length {
            let v = Double(samples[start + i]) - mean
            zeroLag += v * v
        }
        guard zeroLag > 1e-6 else { return nil }

        var bestLag = 0
        var bestCorr: Double = 0

        for lag in minLag...maxLag {
            var corr: Double = 0
            let limit = length - lag
            for i in 0..<limit {
                let a = Double(samples[start + i]) - mean
                let b = Double(samples[start + i + lag]) - mean
                corr += a * b
            }
            let normalized = corr / zeroLag
            if normalized > bestCorr {
                bestCorr = normalized
                bestLag = lag
            }
        }

        // Voiced threshold: strong periodicity required
        guard bestCorr >= 0.36, bestLag > 0 else { return nil }
        return sampleRate / Double(bestLag)
    }
}

// MARK: - Speaker Recognition Service

protocol SpeakerRecognitionProviding: Sendable {
    func identifySpeaker(
        from audio: CapturedVoiceAudio,
        profiles: [VoiceProfileSnapshot]
    ) -> SpeakerIdentificationResult?
}

final class SpeakerRecognitionService: SpeakerRecognitionProviding, @unchecked Sendable {
    private let similarityThreshold: Float
    private let minimumMargin: Float

    init(similarityThreshold: Float = 0.78, minimumMargin: Float = 0.025) {
        self.similarityThreshold = similarityThreshold
        self.minimumMargin = minimumMargin
    }

    func identifySpeaker(
        from audio: CapturedVoiceAudio,
        profiles: [VoiceProfileSnapshot]
    ) -> SpeakerIdentificationResult? {
        guard !profiles.isEmpty,
              let queryEmbedding = SpeakerFeatureExtractor.extractVoiceprint(
                  samples: audio.samples,
                  sampleRate: audio.sampleRate
              ) else {
            return nil
        }

        var scored: [(VoiceProfileSnapshot, Float)] = []
        for profile in profiles where profile.embedding.count == queryEmbedding.count {
            let sim = SpeakerFeatureExtractor.cosineSimilarity(queryEmbedding, profile.embedding)
            scored.append((profile, sim))
        }

        scored.sort { $0.1 > $1.1 }
        guard let best = scored.first, best.1 >= similarityThreshold else {
            return nil
        }

        if scored.count >= 2 {
            let second = scored[1]
            if (best.1 - second.1) < minimumMargin {
                return nil
            }
        }

        return SpeakerIdentificationResult(
            profileID: best.0.id,
            name: best.0.name,
            relationship: best.0.relationship,
            similarity: best.1
        )
    }
}

// MARK: - Voice Enrollment Recorder (4-second capture for Settings UI)

enum VoiceEnrollmentError: LocalizedError {
    case permissionDenied
    case audioEngineFailed
    case insufficientSpeech

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Autorisation microphone refusée."
        case .audioEngineFailed:
            return "Impossible de démarrer le microphone pour l'enregistrement."
        case .insufficientSpeech:
            return "Voix trop courte ou trop faible. Parle naturellement pendant 3 à 4 secondes et réessaie."
        }
    }
}

@MainActor
final class VoiceEnrollmentRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var liveLevel: Float = 0

    private let audioEngine = AVAudioEngine()
    private let collector = AudioSampleCollector(maxDurationSeconds: 5.0)
    private var recordingTask: Task<Void, Never>?

    func recordVoiceprint(durationSeconds: Double = 4.0) async throws -> [Float] {
        stopRecording()

        let granted = await requestMicPermission()
        guard granted else {
            throw VoiceEnrollmentError.permissionDenied
        }

        collector.reset()
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw VoiceEnrollmentError.audioEngineFailed
        }

        let collectorRef = self.collector
        Self.installEnrollmentTap(on: inputNode, format: format, collector: collectorRef) { [weak self] rms in
            Task { @MainActor [weak self] in
                self?.liveLevel = min(1.0, rms * 10.0)
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            stopRecording()
            throw VoiceEnrollmentError.audioEngineFailed
        }

        isRecording = true
        progress = 0

        let steps = 40
        let stepNanos = UInt64((durationSeconds / Double(steps)) * 1_000_000_000)
        for i in 1...steps {
            try? await Task.sleep(nanoseconds: stepNanos)
            if !isRecording { break }
            progress = Double(i) / Double(steps)
        }

        let captured = collector.snapshot()
        stopRecording()

        guard let captured,
              let embedding = SpeakerFeatureExtractor.extractVoiceprint(
                  samples: captured.samples,
                  sampleRate: captured.sampleRate
              ) else {
            throw VoiceEnrollmentError.insufficientSpeech
        }

        return embedding
    }

    func stopRecording() {
        recordingTask?.cancel()
        recordingTask = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        isRecording = false
        liveLevel = 0
    }

    private nonisolated static func installEnrollmentTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        collector: AudioSampleCollector,
        onLevel: @escaping @Sendable (Float) -> Void
    ) {
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            collector.append(pcmBuffer: buffer)
            if let data = buffer.floatChannelData, buffer.frameLength > 0 {
                var meanSq: Float = 0
                vDSP_measqv(data[0], 1, &meanSq, vDSP_Length(buffer.frameLength))
                onLevel(sqrt(meanSq))
            }
        }
    }

    private nonisolated func requestMicPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}

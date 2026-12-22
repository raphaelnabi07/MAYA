import Foundation
import XCTest
@testable import Maya

final class SpeakerRecognitionTests: XCTestCase {
    func testVoiceprintDistinguishesTwoDifferentSpeakersAcrossSampleRates() {
        // Speaker A: deeper male-like pitch + lower formants (enrolled on iPhone 48 kHz)
        let speakerAEnroll = makeSyntheticVoice(
            f0: 115.0,
            formants: [(480.0, 1.0), (1180.0, 0.7), (2400.0, 0.4)],
            duration: 1.5,
            sampleRate: 48000
        )
        // Speaker B: higher female-like pitch + brighter formants (enrolled on iPhone 48 kHz)
        let speakerBEnroll = makeSyntheticVoice(
            f0: 230.0,
            formants: [(780.0, 1.0), (2050.0, 0.8), (3050.0, 0.5)],
            duration: 1.5,
            sampleRate: 48000
        )

        guard let embA = SpeakerFeatureExtractor.extractVoiceprint(samples: speakerAEnroll, sampleRate: 48000),
              let embB = SpeakerFeatureExtractor.extractVoiceprint(samples: speakerBEnroll, sampleRate: 48000) else {
            XCTFail("Failed to extract voiceprints")
            return
        }

        XCTAssertEqual(embA.count, SpeakerFeatureExtractor.embeddingDimension)
        XCTAssertEqual(embB.count, SpeakerFeatureExtractor.embeddingDimension)

        let profiles = [
            VoiceProfileSnapshot(id: UUID(), name: "Raphaël", relationship: "Propriétaire", embedding: embA, sampleCount: 1),
            VoiceProfileSnapshot(id: UUID(), name: "Sarah", relationship: "Amie", embedding: embB, sampleCount: 1)
        ]

        let service = SpeakerRecognitionService()

        // Test Speaker A speaking later over 16 kHz Bluetooth HFP (Ray-Ban Meta / AirPods)
        let speakerABluetooth = makeSyntheticVoice(
            f0: 118.0,
            formants: [(490.0, 1.0), (1200.0, 0.65), (2420.0, 0.38)],
            duration: 1.2,
            sampleRate: 16000
        )
        let matchA = service.identifySpeaker(
            from: CapturedVoiceAudio(samples: speakerABluetooth, sampleRate: 16000),
            profiles: profiles
        )
        XCTAssertEqual(matchA?.name, "Raphaël")

        // Test Speaker B speaking over 16 kHz Bluetooth HFP
        let speakerBBluetooth = makeSyntheticVoice(
            f0: 226.0,
            formants: [(760.0, 1.0), (2020.0, 0.78), (3020.0, 0.48)],
            duration: 1.2,
            sampleRate: 16000
        )
        let matchB = service.identifySpeaker(
            from: CapturedVoiceAudio(samples: speakerBBluetooth, sampleRate: 16000),
            profiles: profiles
        )
        XCTAssertEqual(matchB?.name, "Sarah")
    }

    func testMergeVoiceprintMaintainsUnitNormAndEncodingRoundTrips() {
        let v1 = SpeakerFeatureExtractor.normalizeL2((0..<28).map { Float($0 + 1) })
        let v2 = SpeakerFeatureExtractor.normalizeL2((0..<28).map { Float($0 + 2) })
        let merged = SpeakerFeatureExtractor.mergeVoiceprint(existing: v1, existingCount: 2, newSample: v2)

        XCTAssertEqual(merged.count, 28)
        let selfSim = SpeakerFeatureExtractor.cosineSimilarity(merged, merged)
        XCTAssertEqual(selfSim, 1.0, accuracy: 0.001)

        let encoded = SpeakerFeatureExtractor.encodeEmbedding(merged)
        let decoded = SpeakerFeatureExtractor.decodeEmbedding(encoded)
        XCTAssertEqual(decoded.count, merged.count)
        for i in 0..<merged.count {
            XCTAssertEqual(decoded[i], merged[i], accuracy: 1e-6)
        }
    }

    func testSilenceAudioReturnsNilVoiceprint() {
        let silence = [Float](repeating: 0.0, count: 16000)
        XCTAssertNil(SpeakerFeatureExtractor.extractVoiceprint(samples: silence, sampleRate: 16000))
    }

    // MARK: - Synthetic Speech Generator (harmonic glottal pulse + formant resonances)

    private func makeSyntheticVoice(
        f0: Double,
        formants: [(freq: Double, amp: Double)],
        duration: Double,
        sampleRate: Double
    ) -> [Float] {
        let count = Int(duration * sampleRate)
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            // Gentle prosodic pitch modulation +/- 2%
            let instF0 = f0 * (1.0 + 0.02 * sin(2.0 * .pi * 2.5 * t))
            var sample = 0.25 * sin(2.0 * .pi * instF0 * t)
            sample += 0.15 * sin(2.0 * .pi * (instF0 * 2.0) * t)
            for (f, a) in formants {
                sample += a * 0.22 * sin(2.0 * .pi * f * t)
            }
            // Syllable envelope so audio mimics natural speech cadence
            let env = 0.65 + 0.35 * sin(2.0 * .pi * 3.2 * t)
            out[i] = Float(sample * env * 0.45)
        }
        return out
    }
}

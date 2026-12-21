import Foundation
import XCTest
@testable import Maya

final class VoiceUXAndMemoryTests: XCTestCase {
    func testEndOfSpeechDetectorTriggersOnTrailingPointAndStripsIt() {
        let cases: [(input: String, expected: String)] = [
            ("quelle heure est-il point", "quelle heure est-il"),
            ("Quel temps fait-il à Paris, Point.", "Quel temps fait-il à Paris"),
            ("mets un réveil à 7 heures point !", "mets un réveil à 7 heures"),
            ("merci Maya point", "merci Maya")
        ]

        for item in cases {
            let result = EndOfSpeechDetector.detectSpokenPoint(in: item.input)
            XCTAssertTrue(result.triggered, "Expected trigger for: \(item.input)")
            XCTAssertEqual(result.cleanedText, item.expected)
        }
    }

    func testEndOfSpeechDetectorIgnoresFrenchNounIdiomsAndMidSentencePoint() {
        let nonTriggerInputs = [
            "fais le point",
            "est-ce que c'est au point",
            "quel est le point culminant de France",
            "on est sur le point de partir",
            "quel temps fait-il aujourd'hui"
        ]

        for input in nonTriggerInputs {
            let result = EndOfSpeechDetector.detectSpokenPoint(in: input)
            XCTAssertFalse(result.triggered, "Should not trigger for: \(input)")
            XCTAssertEqual(result.cleanedText, input)
        }
    }

    func testSoundCueWAVSynthesizersProduceValidRIFFWaveHeaders() {
        let waves: [Data] = [
            SoundCueManager.makeTumWAV(),
            SoundCueManager.makeThinkingDotsWAV(),
            SoundCueManager.makePauseWAV()
        ]

        for wav in waves {
            XCTAssertGreaterThan(wav.count, 44)
            let riff = String(data: wav.subdata(in: 0..<4), encoding: .ascii)
            let wave = String(data: wav.subdata(in: 8..<12), encoding: .ascii)
            XCTAssertEqual(riff, "RIFF")
            XCTAssertEqual(wave, "WAVE")
        }
    }

    func testSystemPromptEnforcesConcisionAndInjectsMemoryContext() {
        let prompt = AIService.buildSystemPrompt(
            userFirstName: "Raphaël",
            memoryContext: "Faits mémorisés sur l'utilisateur :\n- Prend son café sans sucre"
        )

        XCTAssertTrue(prompt.contains("1 à 2 phrases maximum"))
        XCTAssertTrue(prompt.contains("save_memory"))
        XCTAssertTrue(prompt.contains("Prend son café sans sucre"))
        XCTAssertTrue(prompt.contains("Raphaël"))
    }
}

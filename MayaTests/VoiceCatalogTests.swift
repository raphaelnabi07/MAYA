import XCTest
@testable import Maya

final class VoiceCatalogTests: XCTestCase {
    @MainActor
    func testFrenchVoicesSortedByQualityThenFranceLocaleThenName() {
        let input = [
            AppleVoiceOption(id: "1", name: "Thomas", language: "fr-FR", qualityRank: 1),
            AppleVoiceOption(id: "2", name: "Amélie", language: "fr-CA", qualityRank: 2),
            AppleVoiceOption(id: "3", name: "Audrey", language: "fr-FR", qualityRank: 3),
            AppleVoiceOption(id: "4", name: "Aurélie", language: "fr-FR", qualityRank: 2),
            AppleVoiceOption(id: "5", name: "Chloé", language: "fr-CA", qualityRank: 3)
        ]

        let sorted = SpeechSynthesisService.sortFrenchVoices(input)
        XCTAssertEqual(sorted.map(\.id), ["3", "5", "4", "2", "1"])
        XCTAssertEqual(sorted.first?.qualityLabel, "Premium")
        XCTAssertEqual(sorted.last?.qualityLabel, "Standard")
    }
}

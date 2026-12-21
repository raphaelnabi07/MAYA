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

    func testElevenLabsQuotaExhaustedDetectionTriggersInstantAppleFallback() {
        XCTAssertTrue(SpeechSynthesisService.isElevenLabsQuotaExhausted(statusCode: 401, responseData: Data()))
        XCTAssertTrue(SpeechSynthesisService.isElevenLabsQuotaExhausted(statusCode: 402, responseData: Data()))
        XCTAssertTrue(SpeechSynthesisService.isElevenLabsQuotaExhausted(statusCode: 429, responseData: Data()))
        let quotaBody = Data("{\"detail\":{\"status\":\"quota_exceeded\"}}".utf8)
        XCTAssertTrue(SpeechSynthesisService.isElevenLabsQuotaExhausted(statusCode: 400, responseData: quotaBody))
        XCTAssertFalse(SpeechSynthesisService.isElevenLabsQuotaExhausted(statusCode: 500, responseData: Data("server error".utf8)))
    }

    @MainActor
    func testAppThemeModeDefaultsToDarkAndPersistsChanges() {
        let suite = "maya.theme.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.themeMode, .dark)
        XCTAssertEqual(settings.themeMode.colorScheme, .dark)

        settings.themeMode = .light
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.themeMode, .light)
        XCTAssertEqual(reloaded.themeMode.colorScheme, .light)

        reloaded.themeMode = .system
        XCTAssertNil(reloaded.themeMode.colorScheme)
    }
}

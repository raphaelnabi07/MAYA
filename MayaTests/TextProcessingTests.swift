import XCTest
@testable import Maya

final class TextProcessingTests: XCTestCase {
    func testEndsWithQuestionDetection() {
        XCTAssertTrue(TextProcessing.endsWithQuestion("Veux-tu que je continue ?"))
        XCTAssertTrue(TextProcessing.endsWithQuestion("Tu préfères cette option ? »  "))
        XCTAssertTrue(TextProcessing.endsWithQuestion("On y va ? 😊"))

        XCTAssertFalse(TextProcessing.endsWithQuestion("Il fait 22 degrés à Paris."))
        XCTAssertFalse(TextProcessing.endsWithQuestion("C'est noté !"))
        XCTAssertFalse(TextProcessing.endsWithQuestion(""))
    }

    func testCleanForSpeechStripsMarkdown() {
        let raw = "### Résumé\n- **Point 1** : voir [Google](https://google.com)\n- `code`"
        let cleaned = TextProcessing.cleanForSpeech(raw)
        XCTAssertFalse(cleaned.contains("###"))
        XCTAssertFalse(cleaned.contains("**"))
        XCTAssertFalse(cleaned.contains("`"))
        XCTAssertFalse(cleaned.contains("https://google.com"))
        XCTAssertTrue(cleaned.contains("Point 1"))
        XCTAssertTrue(cleaned.contains("Google"))
    }

    func testMakeConversationTitleTruncatesLongInput() {
        let longPrompt = String(repeating: "bonjour ", count: 15)
        let title = TextProcessing.makeConversationTitle(from: longPrompt, maxLength: 32)
        XCTAssertLessThanOrEqual(title.count, 32)
        XCTAssertTrue(title.hasSuffix("…"))
    }
}

import XCTest
@testable import Maya

final class WakeWordDetectorTests: XCTestCase {
    func testDetectsExactWakeWordWithoutPrompt() {
        let match = WakeWordDetector.detect(in: "Maya")
        XCTAssertEqual(match, WakeWordMatch(matchedToken: "Maya", remainingPrompt: ""))
        XCTAssertEqual(match?.hasPrompt, false)
    }

    func testDetectsPhoneticVariants() {
        for variant in ["Maïa", "maia", "Mayah", "Malla", "mya", "M’aïa"] {
            let match = WakeWordDetector.detect(in: variant)
            XCTAssertNotNil(match, "Expected wake word match for variant: \(variant)")
            XCTAssertEqual(match?.hasPrompt, false)
        }
    }

    func testExtractsInlinePromptAfterWakeWord() {
        let match = WakeWordDetector.detect(in: "Maya quel temps fait-il demain à Paris ?")
        XCTAssertNotNil(match)
        XCTAssertEqual(match?.hasPrompt, true)
        XCTAssertEqual(match?.remainingPrompt, "quel temps fait-il demain à Paris ?")
    }

    func testExtractsPromptWhenPrecededByGreetingAndPunctuation() {
        let match = WakeWordDetector.detect(in: "Salut Maïa, raconte-moi une blague")
        XCTAssertNotNil(match)
        XCTAssertEqual(match?.remainingPrompt, "raconte-moi une blague")
    }

    func testIgnoresUnrelatedSpeech() {
        XCTAssertNil(WakeWordDetector.detect(in: "Bonjour, comment ça va aujourd'hui ?"))
        XCTAssertNil(WakeWordDetector.detect(in: ""))
        XCTAssertNil(WakeWordDetector.detect(in: "   "))
    }
}

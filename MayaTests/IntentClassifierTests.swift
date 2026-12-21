import XCTest
@testable import Maya

final class IntentClassifierTests: XCTestCase {
    func testRecognizesStopPhrases() {
        let stopInputs = [
            "stop",
            "Stop.",
            "merci",
            "Merci.",
            "ok merci",
            "merci beaucoup",
            "merci bien",
            "super merci",
            "parfait merci",
            "non merci",
            "Non, merci !",
            "c'est tout",
            "C’est tout.",
            "non c'est tout",
            "ok c'est tout",
            "Maya stop",
            "c'est tout Maya",
            "merci Maya",
            "Merci Maïa !",
            "ok merci maya",
            "merci beaucoup Maya",
            "parfait merci maya",
            "mets-toi en pause",
            "en pause"
        ]

        for input in stopInputs {
            XCTAssertEqual(
                IntentClassifier.classify(input),
                .closeConversation,
                "Expected closeConversation for: \(input)"
            )
        }
    }

    func testDoesNotFalseTriggerStopOnLongerQuestion() {
        let prompt = "C'est tout ce que j'ai dans mon frigo, quelle recette puis-je faire ?"
        XCTAssertEqual(
            IntentClassifier.classify(prompt),
            .textQuestion(prompt: prompt)
        )

        let politePrompt = "Merci de me rappeler demain à 9 heures"
        XCTAssertEqual(
            IntentClassifier.classify(politePrompt),
            .textQuestion(prompt: politePrompt)
        )
    }

    func testRecognizesGalleryPhotoCommand() {
        let prompt = "Analyse la dernière photo de ma galerie et dis-moi ce que c'est"
        XCTAssertEqual(
            IntentClassifier.classify(prompt),
            .photoQuestion(command: .lastGalleryPhoto, prompt: prompt)
        )
    }

    func testRecognizesLiveCameraCommands() {
        let frontPrompt = "Qu'est-ce qu'il y a devant moi ?"
        XCTAssertEqual(
            IntentClassifier.classify(frontPrompt),
            .photoQuestion(command: .liveCamera, prompt: frontPrompt)
        )

        let oppositePrompt = "Dis-moi ce qu'il y a en face de moi"
        XCTAssertEqual(
            IntentClassifier.classify(oppositePrompt),
            .photoQuestion(command: .liveCamera, prompt: oppositePrompt)
        )
    }

    func testRecognizesPureTakePhotoCommands() {
        let inputs = [
            "prends une photo",
            "Prends une photo s'il te plaît",
            "fais une photo",
            "tu peux prendre une photo maintenant",
            "capture une photo"
        ]

        for input in inputs {
            XCTAssertEqual(
                IntentClassifier.classify(input),
                .takeAndSavePhoto(prompt: input),
                "Expected takeAndSavePhoto for: \(input)"
            )
        }

        let questionWithPhoto = "Prends une photo et dis-moi ce que c'est"
        XCTAssertEqual(
            IntentClassifier.classify(questionWithPhoto),
            .photoQuestion(command: .liveCamera, prompt: questionWithPhoto)
        )
    }

    func testRecognizesShutdownCommands() {
        let inputs = [
            "désactive-toi",
            "Désactive toi",
            "Maya désactive-toi",
            "désactive-toi s'il te plaît",
            "éteins-toi",
            "ferme l'application",
            "Maya ferme-toi"
        ]

        for input in inputs {
            XCTAssertEqual(
                IntentClassifier.classify(input),
                .shutdownApp,
                "Expected shutdownApp for: \(input)"
            )
        }
    }

    func testPlainQuestionClassifiedAsText() {
        let prompt = "Donne-moi la capitale du Japon"
        XCTAssertEqual(
            IntentClassifier.classify(prompt),
            .textQuestion(prompt: prompt)
        )
    }
}

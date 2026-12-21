import Foundation
import XCTest
@testable import Maya

final class AIServiceTests: XCTestCase {
    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: config)
    }

    override func tearDown() {
        MockURLProtocol.setHandler(nil)
        super.tearDown()
    }

    func testVertexAISendsHistoryAndImageWithXGoogAPIKey() async throws {
        var capturedBody: [String: Any]?
        var capturedHeaders: [String: String] = [:]
        var capturedURL: URL?

        MockURLProtocol.setHandler { request in
            capturedURL = request.url
            capturedHeaders = request.allHTTPHeaderFields ?? [:]
            if let data = Self.readBody(from: request) {
                capturedBody = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            }
            let responseJSON = """
            {
              "candidates": [
                {
                  "content": {
                    "parts": [
                      { "text": "Je vois une tasse de café sur un bureau." }
                    ]
                  }
                }
              ]
            }
            """.data(using: .utf8)!
            let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (http, responseJSON)
        }

        let service = AIService(session: makeMockSession())
        let config = AIRequestConfig(
            model: "gemini-2.5-flash-lite",
            fallbackEnabled: true,
            fallbackModel: "gemini-2.5-flash",
            apiKey: "vertex-test-key",
            userFirstName: "Raphaël"
        )

        let fakeJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let result = try await service.generateReply(
            history: [
                AIChatTurn(role: .user, text: "Bonjour"),
                AIChatTurn(role: .assistant, text: "Salut Raphaël !"),
                AIChatTurn(role: .user, text: "Qu'est-ce qu'il y a devant moi ?", imageJPEGData: fakeJPEG)
            ],
            config: config
        )

        XCTAssertEqual(result.text, "Je vois une tasse de café sur un bureau.")
        XCTAssertEqual(result.usedModel, "gemini-2.5-flash-lite")
        XCTAssertFalse(result.usedFallback)
        XCTAssertEqual(capturedHeaders["x-goog-api-key"], "vertex-test-key")
        XCTAssertTrue(capturedURL?.absoluteString.contains("aiplatform.googleapis.com/v1/publishers/google/models/gemini-2.5-flash-lite:generateContent") == true)
        XCTAssertNotNil(capturedBody?["systemInstruction"])

        let contents = capturedBody?["contents"] as? [[String: Any]]
        XCTAssertEqual(contents?.count, 3)
        let lastParts = contents?.last?["parts"] as? [[String: Any]]
        let inlineData = lastParts?.first?["inlineData"] as? [String: Any]
        XCTAssertEqual(inlineData?["mimeType"] as? String, "image/jpeg")
        XCTAssertEqual(inlineData?["data"] as? String, fakeJPEG.base64EncodedString())
    }

    func testVertexAIFallsBackAutomaticallyOnHTTP429() async throws {
        var requestedURLs: [String] = []

        MockURLProtocol.setHandler { request in
            let urlStr = request.url?.absoluteString ?? ""
            requestedURLs.append(urlStr)

            if urlStr.contains("gemini-2.5-flash-lite") {
                let http = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!
                return (http, Data("{\"error\":{\"message\":\"Quota exceeded\"}}".utf8))
            }

            let json = """
            {"candidates":[{"content":{"parts":[{"text":"Réponse depuis le modèle de secours Vertex AI."}]}}]}
            """.data(using: .utf8)!
            let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (http, json)
        }

        let service = AIService(session: makeMockSession())
        let config = AIRequestConfig(
            model: "gemini-2.5-flash-lite",
            fallbackEnabled: true,
            fallbackModel: "gemini-2.5-flash",
            apiKey: "vertex-secret-key",
            userFirstName: "Raphaël"
        )

        let result = try await service.generateReply(
            history: [AIChatTurn(role: .user, text: "Test quota")],
            config: config
        )

        XCTAssertEqual(result.text, "Réponse depuis le modèle de secours Vertex AI.")
        XCTAssertEqual(result.usedModel, "gemini-2.5-flash")
        XCTAssertTrue(result.usedFallback)
        XCTAssertEqual(requestedURLs.count, 2)
        XCTAssertTrue(requestedURLs[0].contains("gemini-2.5-flash-lite:generateContent"))
        XCTAssertTrue(requestedURLs[1].contains("gemini-2.5-flash:generateContent"))
    }

    func testMissingAPIKeyThrowsError() async {
        let service = AIService(session: makeMockSession())
        let config = AIRequestConfig(
            model: "gemini-2.5-flash-lite",
            fallbackEnabled: true,
            fallbackModel: "gemini-2.5-flash",
            apiKey: "   ",
            userFirstName: ""
        )

        do {
            _ = try await service.generateReply(history: [AIChatTurn(role: .user, text: "Test")], config: config)
            XCTFail("Expected missingAPIKey error")
        } catch let error as AIServiceError {
            XCTAssertEqual(error, .missingAPIKey)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    @MainActor
    func testElevenLabsVoicesParsingAndSorting() async throws {
        MockURLProtocol.setHandler { request in
            let json = """
            {
              "voices": [
                { "voice_id": "v2", "name": "Zoé", "category": "premade" },
                { "voice_id": "v1", "name": "Camille", "category": "cloned" }
              ]
            }
            """.data(using: .utf8)!
            let http = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (http, json)
        }

        let tts = SpeechSynthesisService(urlSession: makeMockSession())
        let voices = try await tts.fetchElevenLabsVoices(apiKey: "el-test-key")
        XCTAssertEqual(voices.map(\.name), ["Camille", "Zoé"])
        XCTAssertEqual(voices.first?.voiceID, "v1")
    }

    private static func readBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
            } else {
                break
            }
        }
        return data
    }
}

private final class MockURLProtocol: URLProtocol {
    typealias Handler = (URLRequest) throws -> (HTTPURLResponse, Data)

    private static let lock = NSLock()
    private static var handler: Handler?

    static func setHandler(_ newHandler: Handler?) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let currentHandler = Self.handler
        Self.lock.unlock()

        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

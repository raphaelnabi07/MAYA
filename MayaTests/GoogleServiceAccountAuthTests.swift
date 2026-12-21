import Foundation
import Security
import XCTest
@testable import Maya

final class GoogleServiceAccountAuthTests: XCTestCase {
    override func tearDown() {
        SAMockURLProtocol.setHandler(nil)
        super.tearDown()
    }

    private func makeMockSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SAMockURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testPKCS8ExtractionAndJWTRS256SignatureVerifiesCryptographically() throws {
        // Generate a real 2048-bit RSA keypair using iOS Security.framework
        let params: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048
        ]
        var cfError: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(params as CFDictionary, &cfError),
              let publicKey = SecKeyCopyPublicKey(privateKey),
              let pkcs1DER = SecKeyCopyExternalRepresentation(privateKey, &cfError) as Data? else {
            return XCTFail("Failed to generate RSA test keypair")
        }

        // Wrap PKCS#1 into PKCS#8 PEM exactly like Google Cloud Service Account JSON
        let pkcs8PEM = GoogleServiceAccountAuth.wrapPKCS1AsPKCS8PEM(pkcs1DER)
        let creds = GoogleServiceAccountCredentials(
            type: "service_account",
            projectID: "maya-vertex-test",
            privateKey: pkcs8PEM,
            clientEmail: "maya-bot@maya-vertex-test.iam.gserviceaccount.com",
            tokenURI: "https://oauth2.googleapis.com/token"
        )

        let jwt = try GoogleServiceAccountAuth.makeSignedJWT(credentials: creds)
        let segments = jwt.split(separator: ".")
        XCTAssertEqual(segments.count, 3)

        let signedPayload = "\(segments[0]).\(segments[1])".data(using: .utf8)!
        let sigData = base64URLDecode(String(segments[2]))!

        var verifyError: Unmanaged<CFError>?
        let isValid = SecKeyVerifySignature(
            publicKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            signedPayload as CFData,
            sigData as CFData,
            &verifyError
        )
        XCTAssertTrue(isValid, "RS256 JWT signature must verify cleanly against RSA public key")
    }

    func testAIServiceUsesServiceAccountBearerTokenAndCachesIt() async throws {
        let params: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048
        ]
        var cfError: Unmanaged<CFError>?
        guard let privateKey = SecKeyCreateRandomKey(params as CFDictionary, &cfError),
              let pkcs1DER = SecKeyCopyExternalRepresentation(privateKey, &cfError) as Data? else {
            return XCTFail("Failed to generate RSA test keypair")
        }

        let pkcs8PEM = GoogleServiceAccountAuth.wrapPKCS1AsPKCS8PEM(pkcs1DER)
        let jsonObject: [String: String] = [
            "type": "service_account",
            "project_id": "maya-vertex-123",
            "private_key": pkcs8PEM,
            "client_email": "maya@maya-vertex-123.iam.gserviceaccount.com",
            "token_uri": "https://oauth2.googleapis.com/token"
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: jsonObject)
        let jsonString = String(data: jsonData, encoding: .utf8)!

        var tokenCalls = 0
        var lastAuthHeader: String?
        var lastVertexURL: String?

        SAMockURLProtocol.setHandler { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr.contains("oauth2.googleapis.com/token") {
                tokenCalls += 1
                let resp = Data("{\"access_token\":\"ya29.test-bearer\",\"expires_in\":3600}".utf8)
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, resp)
            }
            lastAuthHeader = request.value(forHTTPHeaderField: "Authorization")
            lastVertexURL = urlStr
            let resp = Data("{\"candidates\":[{\"content\":{\"role\":\"model\",\"parts\":[{\"text\":\"Bonjour depuis Vertex OAuth2.\"}]}}]}".utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, resp)
        }

        let service = AIService(session: makeMockSession())
        let config = AIRequestConfig(
            model: "gemini-2.5-flash-lite",
            apiKey: jsonString,
            userFirstName: "Raphaël",
            webSearchEnabled: false,
            toolsEnabled: false
        )

        let r1 = try await service.generateReply(history: [AIChatTurn(role: .user, text: "Test 1")], config: config)
        let r2 = try await service.generateReply(history: [AIChatTurn(role: .user, text: "Test 2")], config: config)

        XCTAssertEqual(r1.text, "Bonjour depuis Vertex OAuth2.")
        XCTAssertEqual(r2.text, "Bonjour depuis Vertex OAuth2.")
        XCTAssertEqual(tokenCalls, 1, "OAuth2 token should be cached between requests")
        XCTAssertEqual(lastAuthHeader, "Bearer ya29.test-bearer")
        XCTAssertTrue(lastVertexURL?.contains("/v1/projects/maya-vertex-123/locations/global/publishers/google/models/gemini-2.5-flash-lite:generateContent") == true)
    }

    private func base64URLDecode(_ input: String) -> Data? {
        var b64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: b64)
    }
}

private final class SAMockURLProtocol: URLProtocol {
    typealias Handler = (URLRequest) throws -> (HTTPURLResponse, Data)
    private static let lock = NSLock()
    private static var handler: Handler?

    static func setHandler(_ newHandler: Handler?) {
        lock.lock(); handler = newHandler; lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let current = Self.handler
        Self.lock.unlock()
        guard let current else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (resp, data) = try current(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

import Foundation
import Security

struct GoogleServiceAccountCredentials: Decodable, Sendable {
    let type: String?
    let projectID: String
    let privateKey: String
    let clientEmail: String
    let tokenURI: String?

    enum CodingKeys: String, CodingKey {
        case type
        case projectID = "project_id"
        case privateKey = "private_key"
        case clientEmail = "client_email"
        case tokenURI = "token_uri"
    }

    static func parse(from raw: String) -> GoogleServiceAccountCredentials? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) else {
            return nil
        }
        guard let decoded = try? JSONDecoder().decode(GoogleServiceAccountCredentials.self, from: data),
              !decoded.projectID.isEmpty,
              !decoded.clientEmail.isEmpty,
              !decoded.privateKey.isEmpty else {
            return nil
        }
        return decoded
    }
}

enum GoogleServiceAccountError: LocalizedError, Equatable {
    case invalidPEMKey
    case signingFailed
    case tokenExchangeFailed(Int, String)

    var errorDescription: String? {
        switch self {
        case .invalidPEMKey:
            return "Clé privée RSA invalide dans le JSON du compte de service Google Cloud."
        case .signingFailed:
            return "Échec de la signature JWT RS256."
        case .tokenExchangeFailed(let code, let detail):
            return "Échec d'authentification OAuth2 Google (HTTP \(code)) : \(detail)"
        }
    }
}

final class GoogleServiceAccountAuth: @unchecked Sendable {
    private let session: URLSession
    private let lock = NSLock()
    private var cachedToken: String?
    private var cachedExpiry: Date = .distantPast
    private var cachedEmail: String?

    init(session: URLSession = .shared) {
        self.session = session
    }

    func accessToken(for credentials: GoogleServiceAccountCredentials) async throws -> String {
        if let existing = validCachedToken(for: credentials.clientEmail) {
            return existing
        }

        let jwt = try Self.makeSignedJWT(credentials: credentials)
        let tokenEndpoint = credentials.tokenURI ?? "https://oauth2.googleapis.com/token"
        guard let url = URL(string: tokenEndpoint) else {
            throw GoogleServiceAccountError.tokenExchangeFailed(0, "URL token_uri invalide")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")

        var bodyComps = URLComponents()
        bodyComps.queryItems = [
            URLQueryItem(name: "grant_type", value: "urn:ietf:params:oauth:grant-type:jwt-bearer"),
            URLQueryItem(name: "assertion", value: jwt)
        ]
        request.httpBody = bodyComps.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = String(data: data, encoding: .utf8)?.prefix(180).description ?? "erreur inconnue"
            throw GoogleServiceAccountError.tokenExchangeFailed(status, msg)
        }

        struct TokenResponse: Decodable {
            let accessToken: String
            let expiresIn: Int?
            enum CodingKeys: String, CodingKey {
                case accessToken = "access_token"
                case expiresIn = "expires_in"
            }
        }

        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        let lifetime = TimeInterval(decoded.expiresIn ?? 3600)
        cacheToken(decoded.accessToken, email: credentials.clientEmail, expiry: Date().addingTimeInterval(max(60, lifetime - 180)))
        return decoded.accessToken
    }

    private func validCachedToken(for email: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard cachedEmail == email, Date() < cachedExpiry else { return nil }
        return cachedToken
    }

    private func cacheToken(_ token: String, email: String, expiry: Date) {
        lock.lock()
        cachedToken = token
        cachedEmail = email
        cachedExpiry = expiry
        lock.unlock()
    }

    // MARK: - JWT RS256 Signing (Native iOS Security.framework)

    static func makeSignedJWT(credentials: GoogleServiceAccountCredentials, now: Date = Date()) throws -> String {
        let header: [String: String] = ["alg": "RS256", "typ": "JWT"]
        let iat = Int(now.timeIntervalSince1970)
        let exp = iat + 3600
        let audience = credentials.tokenURI ?? "https://oauth2.googleapis.com/token"

        let claims: [String: Any] = [
            "iss": credentials.clientEmail,
            "scope": "https://www.googleapis.com/auth/cloud-platform",
            "aud": audience,
            "iat": iat,
            "exp": exp
        ]

        let headerData = try JSONSerialization.data(withJSONObject: header)
        let claimsData = try JSONSerialization.data(withJSONObject: claims)

        let signingInput = "\(base64URLEncode(headerData)).\(base64URLEncode(claimsData))"
        guard let signingBytes = signingInput.data(using: .utf8) else {
            throw GoogleServiceAccountError.signingFailed
        }

        let secKey = try makePrivateSecKey(fromPEM: credentials.privateKey)
        var cfError: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            secKey,
            .rsaSignatureMessagePKCS1v15SHA256,
            signingBytes as CFData,
            &cfError
        ) as Data? else {
            throw GoogleServiceAccountError.signingFailed
        }

        return "\(signingInput).\(base64URLEncode(signature))"
    }

    static func makePrivateSecKey(fromPEM pem: String) throws -> SecKey {
        let normalized = pem
            .replacingOccurrences(of: "\\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let isPKCS8 = normalized.contains("BEGIN PRIVATE KEY")
        let stripped = normalized
            .components(separatedBy: .newlines)
            .filter { !$0.hasPrefix("-----") }
            .joined()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\r", with: "")

        guard let derData = Data(base64Encoded: stripped), !derData.isEmpty else {
            throw GoogleServiceAccountError.invalidPEMKey
        }

        let pkcs1Data: Data
        if isPKCS8 {
            pkcs1Data = try extractPKCS1FromPKCS8(derData)
        } else {
            pkcs1Data = derData
        }

        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate
        ]

        var cfError: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(pkcs1Data as CFData, attributes as CFDictionary, &cfError) else {
            throw GoogleServiceAccountError.invalidPEMKey
        }
        return key
    }

    /// Extracts the inner PKCS#1 RSAPrivateKey OCTET STRING from a PKCS#8 PrivateKeyInfo DER sequence.
    static func extractPKCS1FromPKCS8(_ pkcs8: Data) throws -> Data {
        let bytes = [UInt8](pkcs8)
        var offset = 0

        // Outer SEQUENCE (0x30)
        let outer = try readDERElement(bytes: bytes, offset: &offset, expectedTag: 0x30)
        var innerOffset = outer.valueStart

        // 1. Version INTEGER (0x02)
        let version = try readDERElement(bytes: bytes, offset: &innerOffset, expectedTag: 0x02)
        innerOffset = version.nextOffset

        // 2. AlgorithmIdentifier SEQUENCE (0x30)
        let algID = try readDERElement(bytes: bytes, offset: &innerOffset, expectedTag: 0x30)
        innerOffset = algID.nextOffset

        // 3. PrivateKey OCTET STRING (0x04) -> payload IS the PKCS#1 DER bytes
        let privOctet = try readDERElement(bytes: bytes, offset: &innerOffset, expectedTag: 0x04)
        return Data(bytes[privOctet.valueStart..<privOctet.nextOffset])
    }

    /// Helper used in unit tests to wrap PKCS#1 DER into a valid PKCS#8 PEM just like Google Cloud JSON keys.
    static func wrapPKCS1AsPKCS8PEM(_ pkcs1: Data) -> String {
        let versionBytes: [UInt8] = [0x02, 0x01, 0x00]
        // RSA OID 1.2.840.113549.1.1.1 + NULL
        let algIDBytes: [UInt8] = [
            0x30, 0x0D,
            0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01,
            0x05, 0x00
        ]
        let octetHeader: [UInt8] = [0x04] + encodeDERLength(pkcs1.count)
        let inner = versionBytes + algIDBytes + octetHeader + [UInt8](pkcs1)
        let full = [0x30] + encodeDERLength(inner.count) + inner
        let b64 = Data(full).base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN PRIVATE KEY-----\n\(b64)\n-----END PRIVATE KEY-----\n"
    }

    private struct DERElement {
        let valueStart: Int
        let nextOffset: Int
    }

    private static func readDERElement(bytes: [UInt8], offset: inout Int, expectedTag: UInt8) throws -> DERElement {
        guard offset < bytes.count, bytes[offset] == expectedTag else {
            throw GoogleServiceAccountError.invalidPEMKey
        }
        offset += 1
        guard offset < bytes.count else { throw GoogleServiceAccountError.invalidPEMKey }

        let firstLen = bytes[offset]
        offset += 1

        let length: Int
        if firstLen < 0x80 {
            length = Int(firstLen)
        } else {
            let count = Int(firstLen & 0x7F)
            guard count > 0, count <= 4, offset + count <= bytes.count else {
                throw GoogleServiceAccountError.invalidPEMKey
            }
            var acc = 0
            for _ in 0..<count {
                acc = (acc << 8) | Int(bytes[offset])
                offset += 1
            }
            length = acc
        }

        let valueStart = offset
        let nextOffset = valueStart + length
        guard nextOffset <= bytes.count else {
            throw GoogleServiceAccountError.invalidPEMKey
        }
        return DERElement(valueStart: valueStart, nextOffset: nextOffset)
    }

    private static func encodeDERLength(_ length: Int) -> [UInt8] {
        if length < 0x80 {
            return [UInt8(length)]
        }
        var temp = length
        var lenBytes: [UInt8] = []
        while temp > 0 {
            lenBytes.insert(UInt8(temp & 0xFF), at: 0)
            temp >>= 8
        }
        return [UInt8(0x80 | lenBytes.count)] + lenBytes
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

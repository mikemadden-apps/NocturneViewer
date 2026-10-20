import Foundation
import CryptoKit

/// The ways a Nightscout-compatible server might accept a token.
/// The app tries them in order and remembers the first one that works,
/// because it isn't documented which of these Nocturne accepts for reads.
enum AuthMode: String, CaseIterable, Sendable {
    /// SHA-1 of the token in an `api-secret` header — what Trio and Loop send.
    case apiSecretHeader
    /// `Authorization: Bearer <token>`.
    case bearerToken
    /// Exchange the token for a JWT at /api/v2/authorization/request, then Bearer.
    case jwtExchange
    /// `?token=<token>` on the URL — classic Nightscout access tokens.
    case queryToken

    var label: String {
        switch self {
        case .apiSecretHeader: return "hashed api-secret header"
        case .bearerToken: return "Bearer token"
        case .jwtExchange: return "JWT exchange"
        case .queryToken: return "URL token"
        }
    }
}

enum NocturneError: LocalizedError {
    case unauthorized
    case allAuthMethodsFailed
    case http(Int)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            return "Nocturne refused the token."
        case .allAuthMethodsFailed:
            return "Nocturne refused the token with every sign-in method. Check that the token is complete and allowed to read health data."
        case .http(let code):
            return "Nocturne returned HTTP \(code)."
        case .badResponse:
            return "Nocturne sent a response the app couldn't read."
        }
    }
}

actor NocturneClient {
    private let baseURL: URL
    private let token: String
    private(set) var mode: AuthMode?
    private var jwt: String?

    init(baseURL: URL, token: String, mode: AuthMode?) {
        self.baseURL = baseURL
        self.token = token
        self.mode = mode
    }

    /// GET a JSON endpoint, working out the auth method first if needed.
    func fetchJSON(path: String, query: [URLQueryItem] = []) async throws -> JSONValue {
        if let mode {
            do {
                return try await request(path: path, query: query, mode: mode)
            } catch NocturneError.unauthorized where mode == .jwtExchange {
                jwt = nil // JWT may have expired; get a fresh one once.
                return try await request(path: path, query: query, mode: mode)
            }
        }
        let detected = try await detectMode()
        return try await request(path: path, query: query, mode: detected)
    }

    /// Work out the auth method once, before firing parallel requests.
    func ensureMode() async throws {
        if mode == nil { try await detectMode() }
    }

    /// Try each auth method against a cheap endpoint and keep the first that works.
    @discardableResult
    func detectMode() async throws -> AuthMode {
        for candidate in AuthMode.allCases {
            do {
                _ = try await request(
                    path: "api/v1/entries.json",
                    query: [URLQueryItem(name: "count", value: "1")],
                    mode: candidate
                )
                mode = candidate
                return candidate
            } catch NocturneError.unauthorized {
                continue
            } catch NocturneError.http(let code) where code == 404 || code == 400 {
                continue // e.g. the v2 JWT endpoint doesn't exist
            }
        }
        throw NocturneError.allAuthMethodsFailed
    }

    private func request(path: String, query: [URLQueryItem], mode: AuthMode) async throws -> JSONValue {
        guard var comps = URLComponents(url: baseURL.appendingPathComponent(path),
                                        resolvingAgainstBaseURL: false) else {
            throw NocturneError.badResponse
        }
        var items = query
        if mode == .queryToken { items.append(URLQueryItem(name: "token", value: token)) }
        if !items.isEmpty { comps.queryItems = items }
        guard let url = comps.url else { throw NocturneError.badResponse }

        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        switch mode {
        case .apiSecretHeader:
            req.setValue(Self.sha1Hex(token), forHTTPHeaderField: "api-secret")
        case .bearerToken:
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        case .jwtExchange:
            req.setValue("Bearer \(try await jwtToken())", forHTTPHeaderField: "Authorization")
        case .queryToken:
            break
        }

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw NocturneError.badResponse }
        switch http.statusCode {
        case 200..<300: break
        case 401, 403: throw NocturneError.unauthorized
        default: throw NocturneError.http(http.statusCode)
        }
        do {
            return try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw NocturneError.badResponse
        }
    }

    private func jwtToken() async throws -> String {
        if let jwt { return jwt }
        let url = baseURL.appendingPathComponent("api/v2/authorization/request")
            .appendingPathComponent(token)
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw NocturneError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw http.statusCode == 404 ? NocturneError.http(404) : NocturneError.unauthorized
        }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: data),
              let token = json["token"]?.string else {
            throw NocturneError.unauthorized
        }
        jwt = token
        return token
    }

    private static func sha1Hex(_ s: String) -> String {
        Insecure.SHA1.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Normalise what the user typed into a base URL like https://name.nocturne.run
    static func normalizedURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        guard let url = URL(string: s), url.scheme?.lowercased() == "https", url.host != nil else {
            return nil
        }
        return url
    }
}

import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

enum AuthError: LocalizedError {
    case missingClientID
    case notSignedIn
    case badCallback
    case token(String)

    var errorDescription: String? {
        switch self {
        case .missingClientID: "No Google client ID is set. Add it to Config.xcconfig and rebuild."
        case .notSignedIn: "You’re signed out of Google."
        case .badCallback: "Google didn’t return a sign-in code."
        case .token(let body): "Google sign-in failed: \(body.prefix(200))"
        }
    }
}

/// Google OAuth for an iOS client: authorization code + PKCE through
/// ASWebAuthenticationSession. iOS clients have no secret, so no server is needed.
@MainActor
final class GoogleAuth: NSObject, ObservableObject {
    @Published private(set) var isSignedIn: Bool

    let clientID: String?

    /// Full read/write access to calendars and events.
    static let scope = "https://www.googleapis.com/auth/calendar"
    private static let refreshKey = "google.refreshToken"

    private var accessTokenValue: String?
    private var accessTokenExpiry = Date.distantPast
    private var refreshTask: Task<String, Error>?
    private var webSession: ASWebAuthenticationSession?

    override init() {
        let id = (Bundle.main.object(forInfoDictionaryKey: "GoogleClientID") as? String)?
            .trimmingCharacters(in: .whitespaces)
        clientID = (id?.hasSuffix(".apps.googleusercontent.com") == true) ? id : nil
        isSignedIn = Keychain.read(Self.refreshKey) != nil
        super.init()
    }

    /// Google's iOS redirect scheme is the client ID reversed.
    private var redirectScheme: String {
        (clientID ?? "").split(separator: ".").reversed().joined(separator: ".")
    }

    private var redirectURI: String { "\(redirectScheme):/oauth2redirect" }

    func signIn() async throws {
        guard let clientID else { throw AuthError.missingClientID }

        let verifier = Self.randomURLSafeString(byteCount: 48)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))

        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: Self.scope),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]

        let scheme = redirectScheme
        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: comps.url!, callbackURLScheme: scheme) { url, error in
                if let url {
                    cont.resume(returning: url)
                } else {
                    cont.resume(throwing: error ?? AuthError.badCallback)
                }
            }
            session.presentationContextProvider = self
            webSession = session
            session.start()
        }
        webSession = nil

        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "code" })?.value
        else { throw AuthError.badCallback }

        let token = try await tokenRequest([
            "client_id": clientID,
            "code": code,
            "code_verifier": verifier,
            "grant_type": "authorization_code",
            "redirect_uri": redirectURI,
        ])
        guard let refresh = token.refresh_token else {
            throw AuthError.token("Google didn’t return a refresh token.")
        }
        Keychain.write(refresh, for: Self.refreshKey)
        keep(token)
        isSignedIn = true
    }

    func signOut() {
        if let refresh = Keychain.read(Self.refreshKey) {
            // Best effort: tell Google to revoke the grant.
            var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
            req.httpMethod = "POST"
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data("token=\(refresh)".utf8)
            URLSession.shared.dataTask(with: req).resume()
        }
        Keychain.delete(Self.refreshKey)
        accessTokenValue = nil
        accessTokenExpiry = .distantPast
        isSignedIn = false
    }

    func invalidateAccessToken() {
        accessTokenExpiry = .distantPast
    }

    /// A valid access token, refreshing it if needed. Concurrent callers share one refresh.
    func accessToken() async throws -> String {
        if let token = accessTokenValue, accessTokenExpiry > Date().addingTimeInterval(60) {
            return token
        }
        if let refreshTask { return try await refreshTask.value }

        let task = Task { () throws -> String in
            defer { self.refreshTask = nil }
            guard let clientID = self.clientID, let refresh = Keychain.read(Self.refreshKey) else {
                throw AuthError.notSignedIn
            }
            do {
                let token = try await self.tokenRequest([
                    "client_id": clientID,
                    "refresh_token": refresh,
                    "grant_type": "refresh_token",
                ])
                self.keep(token)
                return token.access_token
            } catch AuthError.token(let body) where body.contains("invalid_grant") {
                // Grant revoked or expired: send the user back to sign-in.
                self.signOut()
                throw AuthError.notSignedIn
            }
        }
        refreshTask = task
        return try await task.value
    }

    // MARK: - Token endpoint

    private struct TokenResponse: Decodable {
        let access_token: String
        let expires_in: Double
        let refresh_token: String?
        let scope: String?
    }

    /// The permissions Google actually granted, which can be fewer than requested.
    var grantedScope: String? { UserDefaults.standard.string(forKey: "google.grantedScope") }

    private func keep(_ token: TokenResponse) {
        if let scope = token.scope { UserDefaults.standard.set(scope, forKey: "google.grantedScope") }
        accessTokenValue = token.access_token
        accessTokenExpiry = Date().addingTimeInterval(token.expires_in)
    }

    private func tokenRequest(_ params: [String: String]) async throws -> TokenResponse {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = params
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw AuthError.token(String(decoding: data, as: UTF8.self))
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    // MARK: - PKCE helpers

    private static func randomURLSafeString(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension GoogleAuth: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
        }
    }
}

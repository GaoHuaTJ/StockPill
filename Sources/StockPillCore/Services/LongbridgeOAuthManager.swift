import AppKit
import CryptoKit
import Foundation
import Network
import Security

/// 长桥 OpenAPI 区域节点
public enum LongbridgeRegion: String, Codable, Sendable, CaseIterable {
    case cn = "中国内地 (.cn)"
    case global = "海外 (.com)"

    public var baseURL: String {
        switch self {
        case .cn: return "https://openapi.longbridge.cn"
        case .global: return "https://openapi.longbridge.com"
        }
    }
}

/// 长桥连接状态
public enum LongbridgeConnectionStatus: Sendable, Equatable {
    case connected
    case expired
    case disconnected
}

/// 长桥 OAuth 2.0 凭证模型
public struct LongbridgeTokenBundle: Codable, Sendable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresAt: Date
    public let clientId: String
    public let region: LongbridgeRegion
}

/// 长桥 OAuth 2.0 网页授权与令牌管理（PKCE + 本地回环回调 + Keychain 持久化）
public actor LongbridgeOAuthManager {
    public static let shared = LongbridgeOAuthManager()

    private let callbackPort: UInt16 = 60355
    private var redirectURI: String { "http://127.0.0.1:\(callbackPort)/callback" }

    private let keychainService = "com.stockpill.app.longbridge.oauth"
    private let keychainAccount = "token_bundle"
    private let clientIdKeyPrefix = "StockPill.lb.clientId."

    private var cachedBundle: LongbridgeTokenBundle?
    private var tokenRefreshFailed: Bool = false
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
        self.cachedBundle = Self.loadFromKeychain(service: "com.stockpill.app.longbridge.oauth", account: "token_bundle")
    }

    public func isConnected() -> Bool {
        cachedBundle != nil && !tokenRefreshFailed
    }

    public func connectionStatus() -> LongbridgeConnectionStatus {
        guard let bundle = cachedBundle else { return .disconnected }
        if tokenRefreshFailed { return .expired }
        if bundle.expiresAt.timeIntervalSinceNow <= 0 && bundle.refreshToken == nil {
            return .expired
        }
        return .connected
    }

    public func currentRegion() -> LongbridgeRegion? {
        cachedBundle?.region
    }

    /// 获取当前有效的 Access Token（过期前自动使用 refresh_token 续期）
    public func validAccessToken() async -> (token: String, region: LongbridgeRegion)? {
        guard let bundle = cachedBundle else { return nil }
        if bundle.expiresAt.timeIntervalSinceNow > 60 {
            return (bundle.accessToken, bundle.region)
        }
        guard let refreshToken = bundle.refreshToken else {
            return (bundle.accessToken, bundle.region)
        }
        if let refreshed = await refreshAccessToken(bundle: bundle, refreshToken: refreshToken) {
            tokenRefreshFailed = false
            return (refreshed.accessToken, refreshed.region)
        }
        tokenRefreshFailed = true
        return nil
    }

    /// 启动浏览器 OAuth 2.0 网页授权流程
    public func authorize(region: LongbridgeRegion) async throws -> LongbridgeTokenBundle {
        let clientId = try await ensureClientId(region: region)
        let verifier = Self.generateCodeVerifier()
        let challenge = Self.codeChallenge(for: verifier)
        let state = UUID().uuidString.replacingOccurrences(of: "-", with: "")

        var comps = URLComponents(string: "\(region.baseURL)/oauth2/authorize")
        comps?.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: "quote"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let authURL = comps?.url else {
            throw OAuthError.invalidURL
        }

        let code = try await waitForCallbackCode(expectedState: state) {
            await MainActor.run {
                _ = NSWorkspace.shared.open(authURL)
            }
        }

        let bundle = try await exchangeCodeForToken(
            region: region,
            clientId: clientId,
            code: code,
            verifier: verifier
        )
        cachedBundle = bundle
        tokenRefreshFailed = false
        Self.saveToKeychain(bundle, service: keychainService, account: keychainAccount)
        return bundle
    }

    public func disconnect() {
        cachedBundle = nil
        tokenRefreshFailed = false
        Self.deleteFromKeychain(service: keychainService, account: keychainAccount)
    }

    // MARK: - 动态注册 OAuth Client
    private func ensureClientId(region: LongbridgeRegion) async throws -> String {
        let key = "\(clientIdKeyPrefix)\(region == .cn ? "cn" : "global")"
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }

        guard let url = URL(string: "\(region.baseURL)/oauth2/register") else {
            throw OAuthError.invalidURL
        }

        let payload: [String: Any] = [
            "client_name": "StockPill",
            "redirect_uris": [redirectURI],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"]
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let clientId = json["client_id"] as? String, !clientId.isEmpty else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OAuthError.registrationFailed(body)
        }

        UserDefaults.standard.set(clientId, forKey: key)
        return clientId
    }

    // MARK: - Code 换取 Token
    private func exchangeCodeForToken(
        region: LongbridgeRegion,
        clientId: String,
        code: String,
        verifier: String
    ) async throws -> LongbridgeTokenBundle {
        guard let url = URL(string: "\(region.baseURL)/oauth2/token") else {
            throw OAuthError.invalidURL
        }

        let params: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("client_id", clientId),
            ("redirect_uri", redirectURI),
            ("code", code),
            ("code_verifier", verifier)
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formURLEncoded(params)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OAuthError.tokenExchangeFailed(body)
        }

        let refreshToken = json["refresh_token"] as? String
        let expiresIn = (json["expires_in"] as? Double) ?? Double(json["expires_in"] as? Int ?? 7200)
        return LongbridgeTokenBundle(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: Date().addingTimeInterval(expiresIn),
            clientId: clientId,
            region: region
        )
    }

    // MARK: - 刷新 Token
    private func refreshAccessToken(bundle: LongbridgeTokenBundle, refreshToken: String) async -> LongbridgeTokenBundle? {
        guard let url = URL(string: "\(bundle.region.baseURL)/oauth2/token") else { return nil }
        let params: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("client_id", bundle.clientId),
            ("refresh_token", refreshToken)
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formURLEncoded(params)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let accessToken = json["access_token"] as? String else {
                return nil
            }
            let newRefresh = (json["refresh_token"] as? String) ?? refreshToken
            let expiresIn = (json["expires_in"] as? Double) ?? Double(json["expires_in"] as? Int ?? 7200)
            let updated = LongbridgeTokenBundle(
                accessToken: accessToken,
                refreshToken: newRefresh,
                expiresAt: Date().addingTimeInterval(expiresIn),
                clientId: bundle.clientId,
                region: bundle.region
            )
            cachedBundle = updated
            Self.saveToKeychain(updated, service: keychainService, account: keychainAccount)
            return updated
        } catch {
            return nil
        }
    }

    // MARK: - 本地 HTTP 回调监听（127.0.0.1:60355）
    private func waitForCallbackCode(
        expectedState: String,
        onReady: @Sendable @escaping () async -> Void
    ) async throws -> String {
        let port = NWEndpoint.Port(rawValue: callbackPort)!
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: port)

        return try await withCheckedThrowingContinuation { continuation in
            let stateBox = CallbackStateBox(continuation: continuation, listener: listener)

            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    Task { await onReady() }
                case .failed(let err):
                    stateBox.finish(with: .failure(err))
                default:
                    break
                }
            }

            listener.newConnectionHandler = { connection in
                connection.start(queue: .global(qos: .userInitiated))
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
                    guard let data, let reqText = String(data: data, encoding: .utf8) else {
                        connection.cancel()
                        return
                    }
                    guard let firstLine = reqText.components(separatedBy: "\r\n").first else {
                        connection.cancel()
                        return
                    }
                    let parts = firstLine.components(separatedBy: " ")
                    guard parts.count >= 2,
                          let comps = URLComponents(string: "http://127.0.0.1\(parts[1])") else {
                        connection.cancel()
                        return
                    }

                    let queryItems = comps.queryItems ?? []
                    let code = queryItems.first(where: { $0.name == "code" })?.value
                    let returnedState = queryItems.first(where: { $0.name == "state" })?.value
                    let errDesc = queryItems.first(where: { $0.name == "error_description" })?.value
                        ?? queryItems.first(where: { $0.name == "error" })?.value

                    let html: String
                    if let code, returnedState == expectedState {
                        html = """
                        <html><meta charset="utf-8"><body style="font-family:-apple-system,sans-serif;text-align:center;padding:60px;">
                        <h2>StockPill 授权成功</h2><p>可以关闭此页面并返回 StockPill。</p></body></html>
                        """
                        let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n\(html)"
                        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                        stateBox.finish(with: .success(code))
                    } else {
                        let msg = errDesc ?? "授权状态校验失败"
                        html = """
                        <html><meta charset="utf-8"><body style="font-family:-apple-system,sans-serif;text-align:center;padding:60px;">
                        <h2>授权未完成</h2><p>\(msg)</p></body></html>
                        """
                        let response = "HTTP/1.1 400 Bad Request\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\n\r\n\(html)"
                        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                        stateBox.finish(with: .failure(OAuthError.authorizationDenied(msg)))
                    }
                }
            }

            listener.start(queue: .global(qos: .userInitiated))

            // 180 秒超时
            DispatchQueue.global().asyncAfter(deadline: .now() + 180) {
                stateBox.finish(with: .failure(OAuthError.timeout))
            }
        }
    }

    // MARK: - PKCE & Form Helpers
    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formURLEncoded(_ pairs: [(String, String)]) -> Data? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        let body = pairs.map { key, val in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = val.addingPercentEncoding(withAllowedCharacters: allowed) ?? val
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return body.data(using: .utf8)
    }

    // MARK: - Keychain 持久化
    private static func saveToKeychain(_ bundle: LongbridgeTokenBundle, service: String, account: String) {
        guard let data = try? JSONEncoder().encode(bundle) else { return }
        deleteFromKeychain(service: service, account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func loadFromKeychain(service: String, account: String) -> LongbridgeTokenBundle? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(LongbridgeTokenBundle.self, from: data)
    }

    private static func deleteFromKeychain(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    public enum OAuthError: LocalizedError {
        case invalidURL
        case registrationFailed(String)
        case tokenExchangeFailed(String)
        case authorizationDenied(String)
        case timeout

        public var errorDescription: String? {
            switch self {
            case .invalidURL: return "无效的授权地址"
            case .registrationFailed(let msg): return "客户端注册失败：\(msg)"
            case .tokenExchangeFailed(let msg): return "换取令牌失败：\(msg)"
            case .authorizationDenied(let msg): return "授权失败：\(msg)"
            case .timeout: return "授权等待超时，请重试"
            }
        }
    }
}

private final class CallbackStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private let listener: NWListener

    init(continuation: CheckedContinuation<String, Error>, listener: NWListener) {
        self.continuation = continuation
        self.listener = listener
    }

    func finish(with result: Result<String, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()

        guard let cont else { return }
        listener.cancel()
        cont.resume(with: result)
    }
}

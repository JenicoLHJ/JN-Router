import Foundation
import Network
import CryptoKit

public struct AuthConfigResponse: Equatable, Sendable {
    public var jnqjClientID: String
    public var jnqjEnabled: Bool
    public var emailEnabled: Bool
    public var emailFrom: String?
    public var website: String?
}

public final class AuthService: @unchecked Sendable {
    public let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL = URL(string: JNVersion.website)!) {
        self.baseURL = baseURL
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    private func endpoint(_ path: String) -> URL {
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        return URL(string: base + "/" + path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))!
    }

    private func requestJSON(path: String, method: String = "GET", body: [String: Any]? = nil, bearer: String? = nil) async throws -> [String: Any] {
        var request = URLRequest(url: endpoint(path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("JN-Router/\(JNVersion.current) (macOS)", forHTTPHeaderField: "User-Agent")
        if let bearer, !bearer.isEmpty { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw JNError.network("无法连接认证服务，请检查网络后重试。（\(error.localizedDescription)）")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let object = JSONUtil.object(from: data) else {
            throw JNError.network("认证服务返回了无法解析的响应（HTTP \(status)）")
        }
        let ok = JSONUtil.boolValue(object["ok"]) ?? (200...299).contains(status)
        if !ok {
            let message = object["message"] as? String ?? object["error"] as? String ?? "认证失败（HTTP \(status)）"
            throw JNError.authentication(message)
        }
        return object
    }

    public func fetchConfiguration() async throws -> AuthConfigResponse {
        let object = try await requestJSON(path: "api/auth/config.php")
        let data = object["data"] as? [String: Any] ?? object
        return AuthConfigResponse(
            jnqjClientID: data["jnqj_client_id"] as? String ?? "",
            jnqjEnabled: JSONUtil.boolValue(data["jnqj_enabled"]) ?? false,
            emailEnabled: JSONUtil.boolValue(data["email_enabled"]) ?? true,
            emailFrom: data["email_from"] as? String,
            website: data["website"] as? String
        )
    }

    public func requestEmailCode(email: String) async throws -> String {
        let object = try await requestJSON(path: "api/auth/send-code.php", method: "POST", body: ["email": email.trimmed.lowercased()])
        return object["message"] as? String ?? "验证码已发送，请查收邮箱。"
    }

    public func verifyEmailCode(email: String, code: String, deviceID: String) async throws -> AuthSession {
        let object = try await requestJSON(path: "api/auth/verify-code.php", method: "POST", body: [
            "email": email.trimmed.lowercased(), "code": code.trimmed, "device_id": deviceID
        ])
        return try parseSession(object)
    }

    public func exchangeJNQJCode(code: String, codeVerifier: String, redirectURI: String, deviceID: String) async throws -> AuthSession {
        let object = try await requestJSON(path: "api/auth/jnqj/exchange.php", method: "POST", body: [
            "code": code, "code_verifier": codeVerifier, "redirect_uri": redirectURI, "device_id": deviceID
        ])
        return try parseSession(object)
    }

    public func fetchMe(token: String) async throws -> AuthSession {
        let object = try await requestJSON(path: "api/auth/me.php", bearer: token)
        return try parseSession(object, fallbackToken: token)
    }

    public func logout(token: String) async {
        _ = try? await requestJSON(path: "api/auth/logout.php", method: "POST", body: [:], bearer: token)
    }

    private func parseSession(_ object: [String: Any], fallbackToken: String? = nil) throws -> AuthSession {
        let data = object["data"] as? [String: Any] ?? object
        guard let token = (data["token"] as? String) ?? fallbackToken, !token.isEmpty,
              let userObject = data["user"] as? [String: Any] else {
            throw JNError.authentication("认证服务未返回有效的登录会话")
        }
        let user = AuthUser(
            id: JSONUtil.stringValue(userObject["id"]) ?? "",
            email: userObject["email"] as? String,
            displayName: (userObject["display_name"] as? String)?.trimmed.isEmpty == false ? (userObject["display_name"] as! String) : (userObject["email"] as? String ?? "金牛用户"),
            avatarURL: userObject["avatar_url"] as? String,
            provider: userObject["provider"] as? String ?? "email",
            verified: JSONUtil.boolValue(userObject["verified"]) ?? false
        )
        let expiresAt = parseDate(data["expires_at"]) ?? Date().addingTimeInterval(30 * 86400)
        let now = Date()
        return AuthSession(token: token, user: user, issuedAt: now, expiresAt: expiresAt, lastValidatedAt: now, deviceID: data["device_id"] as? String ?? "")
    }

    private func parseDate(_ value: Any?) -> Date? {
        if let number = JSONUtil.doubleValue(value) {
            return Date(timeIntervalSince1970: number > 10_000_000_000 ? number / 1000 : number)
        }
        guard let string = value as? String else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: string) { return date }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: string)
    }
}

// MARK: - JNQJ ID OAuth with PKCE and loopback callback

public final class JNQJOAuthFlow: @unchecked Sendable {
    public let callbackPort: Int
    public let redirectURI: String
    public let authorizationEndpoint = "https://id.jnqj.net/oauth/authorize"
    public let scope = "basic profile"
    private let lock = NSLock()
    private var listener: NWListener?
    private var stateValue = ""
    private var codeVerifierValue = ""
    private var clientIDValue = ""
    private var pendingContinuation: CheckedContinuation<(String, String), Error>?
    private var receivedResult: Result<(String, String), Error>?
    private var cancelled = false

    public init(callbackPort: Int = JNVersion.oauthCallbackPort) {
        self.callbackPort = callbackPort
        self.redirectURI = "http://127.0.0.1:\(callbackPort)/callback"
    }

    public func prepare(clientID: String) throws -> URL {
        guard !clientID.trimmed.isEmpty else { throw JNError.authentication("金牛 ID 登录尚未配置，请联系管理员。") }
        guard let port = NWEndpoint.Port(rawValue: UInt16(callbackPort)) else { throw JNError.invalidConfiguration("回调端口无效") }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw JNError.invalidConfiguration("金牛 ID 登录回调端口 \(callbackPort) 不可用：\(error.localizedDescription)")
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleCallback(connection)
        }
        let semaphore = DispatchSemaphore(value: 0)
        let box = OAuthStartBox()
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: box.finish(error: nil); semaphore.signal()
            case .failed(let error): box.finish(error: error.localizedDescription); semaphore.signal()
            case .cancelled: box.finish(error: "监听器已取消"); semaphore.signal()
            default: break
            }
        }
        listener.start(queue: DispatchQueue(label: "net.jnqj.router.oauth"))
        _ = semaphore.wait(timeout: .now() + 5)
        if let error = box.error {
            listener.cancel()
            throw JNError.invalidConfiguration("无法启动金牛 ID 登录回调监听：\(error)")
        }
        let state = CryptoUtil.randomHex(bytes: 24)
        let verifier = CryptoUtil.randomToken(bytes: 48)
        let challenge = CryptoUtil.sha256Base64URL(verifier)
        lock.lock()
        self.listener = listener
        self.stateValue = state
        self.codeVerifierValue = verifier
        self.clientIDValue = clientID
        self.cancelled = false
        self.receivedResult = nil
        lock.unlock()

        var components = URLComponents(string: authorizationEndpoint)!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let url = components.url else { throw JNError.authentication("无法生成金牛 ID 授权地址") }
        return url
    }

    public var verifier: String {
        lock.lock(); defer { lock.unlock() }
        return codeVerifierValue
    }

    public func waitForCallback(timeoutSeconds: TimeInterval = 300) async throws -> (code: String, state: String) {
        let waitTask = Task { try await self.waitOnce() }
        let timeoutTask = Task {
            try await Task.sleep(nanoseconds: UInt64(max(1, timeoutSeconds) * 1_000_000_000))
            self.failPending(JNError.timeout("金牛 ID 登录超时，请重新发起登录。"))
        }
        defer {
            timeoutTask.cancel()
        }
        do {
            let result = try await waitTask.value
            return result
        } catch {
            cancel()
            throw error
        }
    }

    private func waitOnce() async throws -> (code: String, state: String) {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(String, String), Error>) in
            lock.lock()
            if let result = receivedResult {
                lock.unlock()
                continuation.resume(with: result)
                return
            }
            if cancelled {
                lock.unlock()
                continuation.resume(throwing: JNError.authentication("登录已取消"))
                return
            }
            pendingContinuation = continuation
            lock.unlock()
        }
    }

    private func failPending(_ error: Error) {
        lock.lock()
        if let continuation = pendingContinuation {
            pendingContinuation = nil
            lock.unlock()
            continuation.resume(throwing: error)
        } else {
            receivedResult = .failure(error)
            lock.unlock()
        }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let current = listener
        listener = nil
        let continuation = pendingContinuation
        pendingContinuation = nil
        lock.unlock()
        current?.cancel()
        continuation?.resume(throwing: JNError.authentication("登录已取消"))
    }

    private func complete(code: String, state: String) {
        lock.lock()
        let expectedState = stateValue
        let continuation = pendingContinuation
        pendingContinuation = nil
        let current = listener
        listener = nil
        lock.unlock()
        current?.cancel()
        if state != expectedState {
            let error = JNError.authentication("金牛 ID 登录状态校验失败，请重新登录。")
            if let continuation { continuation.resume(throwing: error) } else {
                lock.lock(); receivedResult = .failure(error); lock.unlock()
            }
            return
        }
        let result: Result<(String, String), Error> = .success((code, state))
        if let continuation { continuation.resume(with: result) } else {
            lock.lock(); receivedResult = result; lock.unlock()
        }
    }

    private func handleCallback(_ connection: NWConnection) {
        connection.start(queue: DispatchQueue(label: "net.jnqj.router.oauth.connection"))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            guard let data, let text = String(data: data, encoding: .utf8), let firstLine = text.components(separatedBy: "\r\n").first else {
                self.sendCallbackPage(connection, title: "登录失败", message: "未能读取金牛 ID 回调请求。", success: false)
                return
            }
            let parts = firstLine.split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.count >= 2, let components = URLComponents(string: "http://127.0.0.1:\(self.callbackPort)" + parts[1]) else {
                self.sendCallbackPage(connection, title: "登录失败", message: "回调地址格式无效。", success: false)
                return
            }
            if components.path != "/callback" {
                self.sendCallbackPage(connection, title: "未找到页面", message: "这是 JN-Router 的本地登录回调地址。", success: false)
                return
            }
            let items = components.queryItems ?? []
            let code = items.first(where: { $0.name == "code" })?.value
            let state = items.first(where: { $0.name == "state" })?.value ?? ""
            let error = items.first(where: { $0.name == "error" })?.value
            let errorDescription = items.first(where: { $0.name == "error_description" })?.value
            if let code, !code.isEmpty {
                self.sendCallbackPage(connection, title: "授权成功", message: "金牛 ID 已确认身份，请返回 JN-Router 完成登录。", success: true)
                self.complete(code: code, state: state)
            } else {
                let message = errorDescription ?? error ?? "未收到授权码，请返回 JN-Router 重试。"
                self.sendCallbackPage(connection, title: "授权未完成", message: message, success: false)
                self.failPending(JNError.authentication("金牛 ID 登录未完成：\(message)"))
            }
        }
    }

    private func sendCallbackPage(_ connection: NWConnection, title: String, message: String, success: Bool) {
        let accent = success ? "#D27352" : "#B4533C"
        let html = """
        <!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(title) · JN-Router</title><style>
        body{margin:0;background:#FAF9F6;color:#171614;font-family:-apple-system,BlinkMacSystemFont,"PingFang SC",sans-serif;display:flex;align-items:center;justify-content:center;min-height:100vh}
        .card{max-width:440px;margin:24px;padding:48px 44px;background:#FFFDF9;border:1px solid #E7E2D8;border-radius:20px;box-shadow:0 24px 60px -36px rgba(35,28,18,.35)}
        .mark{width:44px;height:44px;border-radius:50%;background:\(accent);display:flex;align-items:center;justify-content:center;color:#fff;font-size:22px;margin-bottom:26px}
        h1{font-family:Georgia,"Songti SC",serif;font-weight:500;font-size:30px;letter-spacing:-.02em;margin:0 0 12px}
        p{color:#5E5A52;line-height:1.75;margin:0 0 26px;font-size:15px}
        small{color:#989287;font-size:12px;letter-spacing:.04em}
        </style></head><body><div class="card"><div class="mark">\(success ? "✓" : "!")</div><h1>\(title)</h1><p>\(message)</p><small>JN-ROUTER · 本地隐私网关</small></div></body></html>
        """
        let body = Data(html.utf8)
        var response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        let head = Data(response.utf8)
        response = ""
        connection.send(content: head, completion: .contentProcessed { _ in
            connection.send(content: body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
        })
    }
}

private final class OAuthStartBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _error: String?

    func finish(error: String?) {
        lock.lock(); _error = error; lock.unlock()
    }

    var error: String? {
        lock.lock(); defer { lock.unlock() }
        return _error
    }
}

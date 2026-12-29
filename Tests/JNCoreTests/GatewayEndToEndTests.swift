import Foundation
import Network
import Darwin
import JNCore

// MARK: - Local mock upstream HTTP server

private final class MockUpstream: @unchecked Sendable {
    struct Request {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data

        var bodyText: String { String(data: body, encoding: .utf8) ?? "" }
        var json: [String: Any]? { JSONUtil.object(from: body) }
    }

    struct Response {
        var status: Int = 200
        var headers: [String: String] = ["Content-Type": "application/json; charset=utf-8"]
        var body: Data

        static func json(_ object: [String: Any], status: Int = 200) -> Response {
            Response(status: status, headers: ["Content-Type": "application/json; charset=utf-8"], body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "mock.upstream.\(UUID().uuidString)", qos: .userInitiated, attributes: .concurrent)
    private let handler: (Request) -> Response
    private let lock = NSLock()
    private var _requests: [Request] = []
    private(set) var port: Int = 0

    init(port: Int = testFreePort(), handler: @escaping (Request) -> Response) throws {
        self.handler = handler
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: UInt16(port))!)
        self.listener = try NWListener(using: parameters)
        self.listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
    }

    func start() throws {
        let semaphore = DispatchSemaphore(value: 0)
        let box = StartBox()
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                box.port = Int(self?.listener.port?.rawValue ?? 0)
                semaphore.signal()
            case .failed(let error):
                box.error = error.localizedDescription
                semaphore.signal()
            case .cancelled:
                if box.port == 0 { box.error = "Mock listener cancelled" }
                semaphore.signal()
            default:
                break
            }
        }
        listener.start(queue: queue)
        _ = semaphore.wait(timeout: .now() + 6)
        if let error = box.error {
            listener.cancel()
            throw NSError(domain: "MockUpstream", code: 1, userInfo: [NSLocalizedDescriptionKey: error])
        }
        guard box.port > 0 else {
            listener.cancel()
            throw NSError(domain: "MockUpstream", code: 2, userInfo: [NSLocalizedDescriptionKey: "Mock upstream did not bind a port"])
        }
        port = box.port
    }

    func stop() {
        listener.cancel()
    }

    var requests: [Request] {
        lock.lock(); defer { lock.unlock() }
        return _requests
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        Task {
            do {
                guard let request = try await readRequest(from: connection) else {
                    connection.cancel()
                    return
                }
                lock.lock()
                _requests.append(request)
                lock.unlock()
                let response = handler(request)
                var head = "HTTP/1.1 \(response.status) OK\r\n"
                var headers = response.headers
                headers["Content-Length"] = String(response.body.count)
                headers["Connection"] = "close"
                for (key, value) in headers { head += "\(key): \(value)\r\n" }
                head += "\r\n"
                var payload = Data(head.utf8)
                payload.append(response.body)
                await sendFinal(payload, on: connection)
            } catch {
                connection.cancel()
            }
        }
    }

    private func sendFinal(_ data: Data, on connection: NWConnection) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                continuation.resume()
            })
        }
        connection.cancel()
    }

    private func receiveChunk(_ connection: NWConnection) async throws -> Data? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    private func readRequest(from connection: NWConnection) async throws -> Request? {
        var buffer = Data()
        let delimiter = Data([13, 10, 13, 10])
        while buffer.range(of: delimiter) == nil {
            guard let chunk = try await receiveChunk(connection) else { return nil }
            buffer.append(chunk)
        }
        guard let range = buffer.range(of: delimiter) else { return nil }
        let headerText = String(data: buffer.subdata(in: buffer.startIndex..<range.lowerBound), encoding: .utf8) ?? ""
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        var body = Data(buffer[range.upperBound...])
        if let length = Int(headers["content-length"] ?? ""), length > 0 {
            while body.count < length {
                guard let chunk = try await receiveChunk(connection) else { break }
                if chunk.isEmpty { continue }
                body.append(chunk)
            }
            if body.count > length { body = body.prefix(length) }
        }
        return Request(method: parts[0].uppercased(), path: parts[1], headers: headers, body: body)
    }
}

private final class StartBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _port = 0
    private var _error: String?
    var port: Int {
        get { lock.lock(); defer { lock.unlock() }; return _port }
        set { lock.lock(); _port = newValue; lock.unlock() }
    }
    var error: String? {
        get { lock.lock(); defer { lock.unlock() }; return _error }
        set { lock.lock(); _error = newValue; lock.unlock() }
    }
}

private func testFreePort() -> Int {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    precondition(fd >= 0, "socket failed")
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    let bindResult = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    precondition(bindResult == 0, "bind failed")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let nameResult = withUnsafeMutablePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
    }
    precondition(nameResult == 0, "getsockname failed")
    return Int(UInt16(bigEndian: addr.sin_port))
}

// MARK: - End-to-end tests

final class GatewayEndToEndTests: XCTestCase {
    private struct HTTPResult {
        let status: Int
        let headers: [String: String]
        let body: Data
        var text: String { String(data: body, encoding: .utf8) ?? "" }
        var json: [String: Any]? { JSONUtil.object(from: body) }
    }

    private func makeDatabase() throws -> (Database, URL) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("jnrouter-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let db = try Database(path: dir.appendingPathComponent("e2e.sqlite").path)
        return (db, dir)
    }

    private func makeToken() -> (secret: String, record: AccessTokenRecord) {
        let generated = AccessTokenFactory.generate(name: "E2E")
        return (generated.secret, generated.record)
    }

    private func startGateway(config: AppConfig, keys: [UUID: String], db: Database) throws -> (GatewayHTTPServer, GatewayEngine, Int) {
        let engine = GatewayEngine(config: config, apiKeys: keys, database: db)
        var lastError: Error?
        for _ in 0..<8 {
            let server = GatewayHTTPServer(engine: engine)
            do {
                try server.start(port: testFreePort())
                return (server, engine, server.boundPort)
            } catch {
                lastError = error
                server.stop()
            }
        }
        throw lastError ?? NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unable to bind gateway"])
    }

    private func request(
        _ url: String,
        method: String = "GET",
        headers: [String: String] = [:],
        json: [String: Any]? = nil
    ) async throws -> HTTPResult {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = method
        request.timeoutInterval = 20
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        var responseHeaders: [String: String] = [:]
        for (key, value) in http?.allHeaderFields ?? [:] {
            if let k = key as? String { responseHeaders[k.lowercased()] = String(describing: value) }
        }
        return HTTPResult(status: http?.statusCode ?? 0, headers: responseHeaders, body: data)
    }

    private func waitForLogs(_ db: Database, count: Int, timeout: TimeInterval = 4) async throws -> [RequestLogRecord] {
        let deadline = Date().addingTimeInterval(timeout)
        var logs: [RequestLogRecord] = []
        while Date() < deadline {
            logs = try db.logs(limit: 50)
            if logs.count >= count { return logs }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        return logs
    }

    private func chatResponse(_ content: String, model: String = "gpt-4.1") -> [String: Any] {
        [
            "id": "chatcmpl-mock",
            "object": "chat.completion",
            "created": 1700000000,
            "model": model,
            "choices": [[
                "index": 0,
                "message": ["role": "assistant", "content": content],
                "finish_reason": "stop"
            ]],
            "usage": ["prompt_tokens": 12, "completion_tokens": 5, "total_tokens": 17]
        ]
    }

    private func baseConfig(token: AccessTokenRecord) -> AppConfig {
        var config = AppConfig()
        config.tokens = [token]
        config.gateway.maxRetries = 0
        config.privacy.enabled = false
        return config
    }

    func testHealthAuthModelsAndPassthroughKeyReplacement() async throws {
        let mock = try MockUpstream { _ in .json(self.chatResponse("Hello from mock")) }
        try mock.start()
        defer { mock.stop() }

        let (db, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (tokenSecret, tokenRecord) = makeToken()
        var config = baseConfig(token: tokenRecord)
        let provider = Provider(name: "Mock OpenAI", template: .custom, protocolType: .openAIChat, baseURL: "http://127.0.0.1:\(mock.port)/v1", models: ["gpt-4.1"])
        config.providers = [provider]
        let keys = [provider.id: "upstream-secret-key"]
        let (server, _, port) = try startGateway(config: config, keys: keys, db: db)
        defer { server.stop() }
        let base = "http://127.0.0.1:\(port)"

        let health = try await request(base + "/health")
        XCTAssertEqual(health.status, 200)
        XCTAssertEqual(health.json?["service"] as? String, "JN-Router")
        XCTAssertEqual(health.json?["version"] as? String, JNVersion.current)

        let unauthorized = try await request(base + "/v1/models")
        XCTAssertEqual(unauthorized.status, 401)
        let unauthorizedError = unauthorized.json?["error"] as? [String: Any]
        XCTAssertTrue((unauthorizedError?["message"] as? String ?? "").contains("缺少访问令牌"))

        let models = try await request(base + "/v1/models", headers: ["Authorization": "Bearer \(tokenSecret)"])
        XCTAssertEqual(models.status, 200)
        let modelIDs = (models.json?["data"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? []
        XCTAssertTrue(modelIDs.contains("gpt-4.1"))

        let reply = try await request(
            base + "/v1/chat/completions",
            method: "POST",
            headers: ["Authorization": "Bearer \(tokenSecret)", "x-custom-client": "should-not-leak"],
            json: [
                "model": "gpt-4.1",
                "stream": false,
                "messages": [["role": "user", "content": "Hello"]]
            ]
        )
        XCTAssertEqual(reply.status, 200)
        let choices = reply.json?["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        XCTAssertEqual(message?["content"] as? String, "Hello from mock")

        XCTAssertEqual(mock.requests.count, 1)
        let upstream = try XCTUnwrap(mock.requests.first)
        XCTAssertEqual(upstream.path, "/v1/chat/completions")
        XCTAssertEqual(upstream.headers["authorization"], "Bearer upstream-secret-key")
        XCTAssertNil(upstream.headers["x-custom-client"])
        for (key, value) in upstream.headers {
            XCTAssertFalse(key.lowercased().contains("jn-router"), "Unexpected brand header: \(key)")
            XCTAssertFalse(value.contains(tokenSecret), "Caller token leaked to upstream")
            XCTAssertFalse(value.contains("JN-Router"), "Brand identity leaked to upstream header \(key)")
        }
        XCTAssertFalse(upstream.bodyText.contains(tokenSecret))
        XCTAssertFalse(upstream.bodyText.contains("upstream-secret-key"))
        XCTAssertEqual(upstream.json?["model"] as? String, "gpt-4.1")

        let logs = try await waitForLogs(db, count: 1)
        let log = try XCTUnwrap(logs.first)
        XCTAssertTrue(log.success)
        XCTAssertEqual(log.providerName, "Mock OpenAI")
        XCTAssertEqual(log.statusCode, 200)
        XCTAssertEqual(log.inputTokens, 12)
        XCTAssertEqual(log.outputTokens, 5)
        XCTAssertEqual(log.totalTokens, 17)
        XCTAssertEqual(log.tokenPrefix, tokenRecord.prefix)
        XCTAssertEqual(log.attempts.count, 1)
        XCTAssertEqual(log.endpoint, "/v1/chat/completions")
    }

    func testRoutingFallbackAndFailureWhenFallbackDisabled() async throws {
        let failing = try MockUpstream { _ in .json(["error": ["message": "upstream down", "type": "server_error"]], status: 500) }
        let backup = try MockUpstream { _ in .json(self.chatResponse("from backup")) }
        try failing.start(); defer { failing.stop() }
        try backup.start(); defer { backup.stop() }

        let (db, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (tokenSecret, tokenRecord) = makeToken()
        var config = baseConfig(token: tokenRecord)
        let p1 = Provider(name: "Primary", template: .custom, protocolType: .openAIChat, baseURL: "http://127.0.0.1:\(failing.port)/v1", models: ["gpt-4.1"])
        let p2 = Provider(name: "Backup", template: .custom, protocolType: .openAIChat, baseURL: "http://127.0.0.1:\(backup.port)/v1", models: ["gpt-4.1"])
        config.providers = [p1, p2]
        config.routingRules = [RoutingRule(sourceModel: "auto-*", targetModel: "gpt-4.1")]
        config.gateway.fallbackEnabled = true
        config.gateway.maxRetries = 0
        let keys = [p1.id: "key-one", p2.id: "key-two"]
        let (server, engine, port) = try startGateway(config: config, keys: keys, db: db)
        defer { server.stop() }
        let base = "http://127.0.0.1:\(port)"
        let headers = ["Authorization": "Bearer \(tokenSecret)"]

        let first = try await request(base + "/v1/chat/completions", method: "POST", headers: headers, json: [
            "model": "auto-model", "stream": false, "messages": [["role": "user", "content": "hi"]]
        ])
        XCTAssertEqual(first.status, 200)
        let choices = first.json?["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        XCTAssertEqual(message?["content"] as? String, "from backup")
        XCTAssertEqual(failing.requests.count, 1)
        XCTAssertEqual(backup.requests.count, 1)
        XCTAssertEqual(backup.requests.first?.json?["model"] as? String, "gpt-4.1")

        let logsAfterFallback = try await waitForLogs(db, count: 1)
        let log = try XCTUnwrap(logsAfterFallback.first)
        XCTAssertTrue(log.success)
        XCTAssertEqual(log.providerName, "Backup")
        XCTAssertEqual(log.requestedModel, "auto-model")
        XCTAssertEqual(log.routedModel, "gpt-4.1")
        XCTAssertEqual(log.attempts.count, 2)
        XCTAssertEqual(log.attempts.first?.statusCode, 500)
        XCTAssertEqual(log.attempts.last?.providerName, "Backup")

        config.gateway.fallbackEnabled = false
        engine.update(config: config, apiKeys: keys)
        let second = try await request(base + "/v1/chat/completions", method: "POST", headers: headers, json: [
            "model": "auto-model", "stream": false, "messages": [["role": "user", "content": "hi again"]]
        ])
        XCTAssertEqual(second.status, 500)
        XCTAssertNotNil(second.json?["error"])
        XCTAssertEqual(failing.requests.count, 2)
        XCTAssertEqual(backup.requests.count, 1)
        let logsAfterFailure = try await waitForLogs(db, count: 2)
        XCTAssertEqual(logsAfterFailure.count, 2)
        let failedLog = try XCTUnwrap(logsAfterFailure.first)
        XCTAssertFalse(failedLog.success)
        XCTAssertEqual(failedLog.statusCode, 500)
        XCTAssertNil(failedLog.providerName)
    }

    func testPrivacyRedactionRestoreNonStreamAndLogPreview() async throws {
        let mock = try MockUpstream { request in
            let body = request.bodyText
            let regex = try! NSRegularExpression(pattern: #"\[\[JNR_EMAIL_\d+\]\]"#)
            let ns = body as NSString
            let placeholder = regex.firstMatch(in: body, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) } ?? "MISSING"
            return .json(self.chatResponse("Echo: \(placeholder)"))
        }
        try mock.start(); defer { mock.stop() }

        let (db, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (tokenSecret, tokenRecord) = makeToken()
        var config = baseConfig(token: tokenRecord)
        config.privacy = PrivacySettings(enabled: true, mode: .redact, categories: [.email, .secrets], restorePlaceholders: true)
        config.gateway.captureBodies = true
        let provider = Provider(name: "Privacy Mock", template: .custom, protocolType: .openAIChat, baseURL: "http://127.0.0.1:\(mock.port)/v1", models: ["gpt-4.1"])
        config.providers = [provider]
        let (server, _, port) = try startGateway(config: config, keys: [provider.id: "up-key"], db: db)
        defer { server.stop() }

        let secretText = "sk-proj-demo1234567890abcdefghijklmnop"
        let reply = try await request("http://127.0.0.1:\(port)/v1/chat/completions", method: "POST", headers: ["Authorization": "Bearer \(tokenSecret)"], json: [
            "model": "gpt-4.1", "stream": false,
            "messages": [["role": "user", "content": "Contact alice@example.com with \(secretText)"]]
        ])
        XCTAssertEqual(reply.status, 200)
        let choices = reply.json?["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        XCTAssertEqual(message?["content"] as? String, "Echo: alice@example.com")

        let upstream = try XCTUnwrap(mock.requests.first)
        XCTAssertFalse(upstream.bodyText.contains("alice@example.com"))
        XCTAssertFalse(upstream.bodyText.contains(secretText))
        XCTAssertTrue(upstream.bodyText.contains("[[JNR_EMAIL_1]]"))
        XCTAssertTrue(upstream.bodyText.contains("[[JNR_SECRET_1]]"))

        let logs = try await waitForLogs(db, count: 1)
        let log = try XCTUnwrap(logs.first)
        XCTAssertEqual(log.privacyAction, .redacted)
        XCTAssertEqual(Set(log.privacyHits.map { $0.category }), Set([.email, .secrets]))
        XCTAssertFalse((log.requestPreview ?? "").contains("alice@example.com"))
        XCTAssertFalse((log.requestPreview ?? "").contains(secretText))
        XCTAssertTrue((log.requestPreview ?? "").contains("[[JNR_EMAIL_1]]"))
    }

    func testPrivacyBlockModeUsesAnthropicErrorEnvelope() async throws {
        let mock = try MockUpstream { _ in .json(self.chatResponse("should not be called")) }
        try mock.start(); defer { mock.stop() }

        let (db, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (tokenSecret, tokenRecord) = makeToken()
        var config = baseConfig(token: tokenRecord)
        config.privacy = PrivacySettings(enabled: true, mode: .block, categories: [.email])
        let provider = Provider(name: "Blocked Mock", template: .custom, protocolType: .openAIChat, baseURL: "http://127.0.0.1:\(mock.port)/v1", models: ["*"])
        config.providers = [provider]
        let (server, _, port) = try startGateway(config: config, keys: [provider.id: "up-key"], db: db)
        defer { server.stop() }

        let reply = try await request("http://127.0.0.1:\(port)/v1/messages", method: "POST", headers: ["Authorization": "Bearer \(tokenSecret)"], json: [
            "model": "claude-sonnet-4-5", "max_tokens": 64,
            "messages": [["role": "user", "content": "My email is alice@example.com"]]
        ])
        XCTAssertEqual(reply.status, 451)
        XCTAssertEqual(reply.json?["type"] as? String, "error")
        let error = try XCTUnwrap(reply.json?["error"] as? [String: Any])
        XCTAssertTrue((error["message"] as? String ?? "").contains("拦截"))
        XCTAssertTrue(mock.requests.isEmpty)

        let logs = try await waitForLogs(db, count: 1)
        let log = try XCTUnwrap(logs.first)
        XCTAssertEqual(log.statusCode, 451)
        XCTAssertFalse(log.success)
        XCTAssertEqual(log.privacyAction, .blocked)
        XCTAssertTrue(log.privacyHits.contains { $0.category == .email })
        XCTAssertEqual(log.clientProtocol, .anthropic)
    }

    func testAnthropicClientToOpenAIChatTranslationEndToEnd() async throws {
        let mock = try MockUpstream { _ in .json(self.chatResponse("Hi there")) }
        try mock.start(); defer { mock.stop() }

        let (db, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (tokenSecret, tokenRecord) = makeToken()
        var config = baseConfig(token: tokenRecord)
        let provider = Provider(name: "Translated Mock", template: .custom, protocolType: .openAIChat, baseURL: "http://127.0.0.1:\(mock.port)/v1", models: ["gpt-4.1"])
        config.providers = [provider]
        let (server, _, port) = try startGateway(config: config, keys: [provider.id: "up-key"], db: db)
        defer { server.stop() }

        let reply = try await request("http://127.0.0.1:\(port)/v1/messages", method: "POST", headers: ["Authorization": "Bearer \(tokenSecret)"], json: [
            "model": "gpt-4.1",
            "max_tokens": 128,
            "system": "Be friendly",
            "messages": [["role": "user", "content": "Hello"]],
            "stream": false
        ])
        XCTAssertEqual(reply.status, 200)
        let json = try XCTUnwrap(reply.json)
        XCTAssertEqual(json["type"] as? String, "message")
        XCTAssertEqual(json["role"] as? String, "assistant")
        XCTAssertEqual(json["model"] as? String, "gpt-4.1")
        let content = try XCTUnwrap(json["content"] as? [[String: Any]])
        XCTAssertEqual(content.first?["type"] as? String, "text")
        XCTAssertEqual(content.first?["text"] as? String, "Hi there")
        let usage = try XCTUnwrap(json["usage"] as? [String: Any])
        XCTAssertEqual(usage["input_tokens"] as? Int, 12)
        XCTAssertEqual(usage["output_tokens"] as? Int, 5)

        let upstream = try XCTUnwrap(mock.requests.first)
        XCTAssertEqual(upstream.path, "/v1/chat/completions")
        XCTAssertEqual(upstream.headers["authorization"], "Bearer up-key")
        XCTAssertFalse(upstream.bodyText.contains(tokenSecret))
        for (key, value) in upstream.headers {
            XCTAssertFalse(key.lowercased().contains("jn-router"))
            XCTAssertFalse(value.contains("JN-Router"))
        }
        let sent = try XCTUnwrap(upstream.json)
        XCTAssertEqual(sent["model"] as? String, "gpt-4.1")
        let messages = try XCTUnwrap(sent["messages"] as? [[String: Any]])
        XCTAssertTrue(messages.contains { ($0["role"] as? String) == "system" && ($0["content"] as? String) == "Be friendly" })
        XCTAssertTrue(messages.contains { ($0["role"] as? String) == "user" && ($0["content"] as? String) == "Hello" })

        let logs = try await waitForLogs(db, count: 1)
        let log = try XCTUnwrap(logs.first)
        XCTAssertTrue(log.success)
        XCTAssertEqual(log.clientProtocol, .anthropic)
        XCTAssertEqual(log.upstreamProtocol, .openAIChat)
        XCTAssertEqual(log.endpoint, "/v1/messages")
        XCTAssertEqual(log.inputTokens, 12)
        XCTAssertEqual(log.outputTokens, 5)
    }

    func testStreamingPassthroughRestoresSplitPlaceholder() async throws {
        let mock = try MockUpstream { request in
            let body = request.bodyText
            let regex = try! NSRegularExpression(pattern: #"\[\[JNR_EMAIL_\d+\]\]"#)
            let ns = body as NSString
            let placeholder = regex.firstMatch(in: body, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) } ?? "[[JNR_MISSING]]"
            let splitIndex = placeholder.index(placeholder.startIndex, offsetBy: placeholder.count / 2)
            let firstHalf = String(placeholder[..<splitIndex])
            let secondHalf = String(placeholder[splitIndex...])
            func chunk(_ delta: [String: Any], finish: Any? = nil, usage: [String: Any]? = nil) -> String {
                var object: [String: Any] = [
                    "id": "chatcmpl-stream",
                    "object": "chat.completion.chunk",
                    "created": 1700000000,
                    "model": "gpt-4.1",
                    "choices": [["index": 0, "delta": delta, "finish_reason": finish ?? NSNull()]]
                ]
                if let usage { object["usage"] = usage }
                let data = try! JSONSerialization.data(withJSONObject: object)
                return "data: " + (String(data: data, encoding: .utf8) ?? "{}") + "\n\n"
            }
            var sse = ""
            sse += chunk(["role": "assistant", "content": "Reach me at \(firstHalf)"])
            sse += chunk(["content": "\(secondHalf) today."])
            sse += chunk([:], finish: "stop")
            sse += chunk([:], usage: ["prompt_tokens": 8, "completion_tokens": 4, "total_tokens": 12])
            sse += "data: [DONE]\n\n"
            return MockUpstream.Response(status: 200, headers: ["Content-Type": "text/event-stream; charset=utf-8"], body: Data(sse.utf8))
        }
        try mock.start(); defer { mock.stop() }

        let (db, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (tokenSecret, tokenRecord) = makeToken()
        var config = baseConfig(token: tokenRecord)
        config.privacy = PrivacySettings(enabled: true, mode: .redact, categories: [.email], restorePlaceholders: true)
        let provider = Provider(name: "Stream Mock", template: .custom, protocolType: .openAIChat, baseURL: "http://127.0.0.1:\(mock.port)/v1", models: ["gpt-4.1"])
        config.providers = [provider]
        let (server, _, port) = try startGateway(config: config, keys: [provider.id: "stream-up-key"], db: db)
        defer { server.stop() }

        let reply = try await request("http://127.0.0.1:\(port)/v1/chat/completions", method: "POST", headers: ["Authorization": "Bearer \(tokenSecret)"], json: [
            "model": "gpt-4.1", "stream": true,
            "messages": [["role": "user", "content": "Reach me at alice@example.com today."]]
        ])
        XCTAssertEqual(reply.status, 200)
        XCTAssertTrue((reply.headers["content-type"] ?? "").contains("text/event-stream"))
        XCTAssertTrue(reply.text.contains("alice@example.com"))
        XCTAssertTrue(reply.text.contains("today."))
        XCTAssertTrue(reply.text.contains("[DONE]"))
        XCTAssertFalse(reply.text.contains("[[JNR_EMAIL"))

        let upstream = try XCTUnwrap(mock.requests.first)
        XCTAssertFalse(upstream.bodyText.contains("alice@example.com"))
        XCTAssertTrue(upstream.bodyText.contains("[[JNR_EMAIL_1]]"))
        XCTAssertEqual(upstream.headers["authorization"], "Bearer stream-up-key")

        let logs = try await waitForLogs(db, count: 1)
        let log = try XCTUnwrap(logs.first)
        XCTAssertTrue(log.streamed)
        XCTAssertTrue(log.success)
        XCTAssertEqual(log.privacyAction, .redacted)
        XCTAssertEqual(log.inputTokens, 8)
        XCTAssertEqual(log.outputTokens, 4)
        XCTAssertEqual(log.totalTokens, 12)
        XCTAssertEqual(log.attempts.count, 1)
    }

    func testNoProviderAndMethodErrors() async throws {
        let (db, dir) = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (tokenSecret, tokenRecord) = makeToken()
        var config = baseConfig(token: tokenRecord)
        let provider = Provider(name: "Only GPT", template: .custom, protocolType: .openAIChat, baseURL: "http://127.0.0.1:9/v1", models: ["gpt-4.1"])
        config.providers = [provider]
        let (server, _, port) = try startGateway(config: config, keys: [provider.id: "unused"], db: db)
        defer { server.stop() }
        let base = "http://127.0.0.1:\(port)"
        let headers = ["Authorization": "Bearer \(tokenSecret)"]

        let missing = try await request(base + "/v1/chat/completions", method: "POST", headers: headers, json: [
            "model": "not-supported", "stream": false, "messages": [["role": "user", "content": "hello"]]
        ])
        XCTAssertEqual(missing.status, 503)
        let error = try XCTUnwrap(missing.json?["error"] as? [String: Any])
        XCTAssertEqual(error["code"] as? String, "no_provider")
        XCTAssertTrue((error["message"] as? String ?? "").contains("没有可用的 API 提供商"))

        let wrongMethod = try await request(base + "/v1/chat/completions")
        XCTAssertEqual(wrongMethod.status, 405)

        let unknown = try await request(base + "/v1/unknown", method: "POST", headers: headers, json: ["model": "gpt-4.1"])
        XCTAssertEqual(unknown.status, 404)

        let logs = try await waitForLogs(db, count: 1)
        let log = try XCTUnwrap(logs.first)
        XCTAssertEqual(log.statusCode, 503)
        XCTAssertFalse(log.success)
        XCTAssertTrue(log.errorMessage?.contains("没有可用的 API 提供商") ?? false)
    }
}

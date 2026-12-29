import Foundation

public final class GatewayEngine: @unchecked Sendable {
    private let database: Database
    private let privacy = PrivacyEngine()
    private let lock = NSLock()
    private var config: AppConfig
    private var apiKeys: [UUID: String]
    private let session: URLSession
    private let startedAt = Date()
    private var sessionBindings: [String: (providerID: UUID, expiresAt: Date)] = [:]

    /// Called after a request log has been written. Always invoked on the main queue.
    public var onActivity: (() -> Void)?

    public init(config: AppConfig, apiKeys: [UUID: String], database: Database) {
        self.config = config
        self.apiKeys = apiKeys
        self.database = database
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 600
        sessionConfig.timeoutIntervalForResource = 3600
        sessionConfig.requestCachePolicy = .reloadIgnoringLocalCacheData
        sessionConfig.urlCache = nil
        sessionConfig.httpCookieStorage = nil
        sessionConfig.httpShouldSetCookies = false
        self.session = URLSession(configuration: sessionConfig)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func update(config: AppConfig, apiKeys: [UUID: String]) {
        lock.lock()
        self.config = config
        self.apiKeys = apiKeys
        lock.unlock()
    }

    public func currentConfig() -> AppConfig {
        lock.lock(); defer { lock.unlock() }
        return config
    }

    private func snapshot() -> (config: AppConfig, keys: [UUID: String]) {
        lock.lock(); defer { lock.unlock() }
        return (config, apiKeys)
    }

    // MARK: - Entry point

    public func handle(_ request: GatewayRequest, writer: HTTPConnectionWriter) async {
        if request.method == "OPTIONS" {
            await writer.respond(status: 204, headers: [
                "Access-Control-Allow-Origin": "*",
                "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
                "Access-Control-Allow-Headers": "Authorization, Content-Type, x-api-key, x-goog-api-key, anthropic-version, anthropic-beta, openai-beta, x-jn-session, x-session-id, x-conversation-id",
                "Access-Control-Max-Age": "86400"
            ], body: Data())
            return
        }
        if request.path == "/health" || request.path == "/" {
            let body: [String: Any] = [
                "status": "ok",
                "service": "JN-Router",
                "version": JNVersion.current,
                "gateway": "http://127.0.0.1:\(snapshot().config.gateway.port)/v1",
                "uptime_seconds": Int(Date().timeIntervalSince(startedAt)),
                "authenticated": false
            ]
            await writer.respondJSON(status: 200, object: body)
            return
        }
        if request.path == "/v1/models" && request.method == "GET" {
            await handleModels(request, writer: writer)
            return
        }
        if request.method != "POST" {
            await respondError(writer, client: .openAIChat, status: 405, message: "仅支持 POST 请求")
            return
        }
        if let endpoint = parseModelEndpoint(path: request.path) {
            await handleModelRequest(request, endpoint: endpoint, writer: writer)
            return
        }
        await respondError(writer, client: .openAIChat, status: 404, message: "未知的接口路径：\(request.path)")
    }

    // MARK: - Endpoint parsing

    private struct ModelEndpoint {
        let clientProtocol: UpstreamProtocol
        let endpoint: String
        let geminiModel: String?
        let geminiStream: Bool
    }

    private func parseModelEndpoint(path: String) -> ModelEndpoint? {
        switch path {
        case "/v1/chat/completions": return ModelEndpoint(clientProtocol: .openAIChat, endpoint: path, geminiModel: nil, geminiStream: false)
        case "/v1/responses": return ModelEndpoint(clientProtocol: .openAIResponses, endpoint: path, geminiModel: nil, geminiStream: false)
        case "/v1/messages": return ModelEndpoint(clientProtocol: .anthropic, endpoint: path, geminiModel: nil, geminiStream: false)
        default: break
        }
        let prefixes = ["/v1beta/models/", "/v1/models/"]
        for prefix in prefixes where path.hasPrefix(prefix) {
            let rest = String(path.dropFirst(prefix.count))
            let suffixGenerate = ":generateContent"
            let suffixStream = ":streamGenerateContent"
            if rest.hasSuffix(suffixStream) {
                let model = String(rest.dropLast(suffixStream.count))
                if !model.isEmpty { return ModelEndpoint(clientProtocol: .gemini, endpoint: path, geminiModel: model, geminiStream: true) }
            } else if rest.hasSuffix(suffixGenerate) {
                let model = String(rest.dropLast(suffixGenerate.count))
                if !model.isEmpty { return ModelEndpoint(clientProtocol: .gemini, endpoint: path, geminiModel: model, geminiStream: false) }
            }
        }
        return nil
    }

    // MARK: - Authentication

    private func extractToken(from request: GatewayRequest, client: UpstreamProtocol) -> String? {
        if let bearer = request.bearerToken, !bearer.isEmpty { return bearer }
        if let key = request.header("x-api-key"), !key.isEmpty { return key }
        if let key = request.header("x-goog-api-key"), !key.isEmpty { return key }
        if let key = request.query["key"], !key.isEmpty { return key }
        return nil
    }

    private func authenticate(_ request: GatewayRequest, client: UpstreamProtocol, config: AppConfig) -> Result<AccessTokenRecord, AuthFailure> {
        guard let secret = extractToken(from: request, client: client) else {
            return .failure(AuthFailure(status: 401, message: "缺少访问令牌。请在 JN-Router 的「访问令牌」中创建令牌，并在客户端使用 Authorization: Bearer <token>。"))
        }
        guard let record = AccessTokenFactory.validate(secret: secret, tokens: config.tokens) else {
            return .failure(AuthFailure(status: 401, message: "访问令牌无效、已撤销或已过期。"))
        }
        return .success(record)
    }

    private struct AuthFailure: Error {
        let status: Int
        let message: String
    }

    private func respondError(_ writer: HTTPConnectionWriter, client: UpstreamProtocol, status: Int, message: String, code: String? = nil) async {
        let body = ResponseTranslator.errorBody(protocolType: client, status: status, message: message, code: code)
        await writer.respond(status: status, headers: ["Content-Type": "application/json; charset=utf-8"], body: body)
    }

    // MARK: - Models

    private func handleModels(_ request: GatewayRequest, writer: HTTPConnectionWriter) async {
        let snap = snapshot()
        if case .failure(let failure) = authenticate(request, client: .openAIChat, config: snap.config) {
            await respondError(writer, client: .openAIChat, status: failure.status, message: failure.message)
            return
        }
        var models: [String: String] = [:]
        for provider in snap.config.providers where provider.enabled {
            for pattern in provider.models where pattern != "*" {
                models[pattern] = provider.name
            }
        }
        for rule in snap.config.routingRules where rule.enabled {
            models[rule.sourceModel] = models[rule.sourceModel] ?? "JN-Router 路由"
        }
        let created = Int(startedAt.timeIntervalSince1970)
        let data: [[String: Any]] = models.keys.sorted().map { id in
            ["id": id, "object": "model", "created": created, "owned_by": models[id] ?? "jn-router"]
        }
        await writer.respondJSON(status: 200, object: ["object": "list", "data": data])
    }

    // MARK: - Model requests

    private func handleModelRequest(_ request: GatewayRequest, endpoint: ModelEndpoint, writer: HTTPConnectionWriter) async {
        let started = Date()
        let snap = snapshot()
        let config = snap.config
        let tokenResult = authenticate(request, client: endpoint.clientProtocol, config: config)
        guard case .success(let token) = tokenResult else {
            if case .failure(let failure) = tokenResult {
                await respondError(writer, client: endpoint.clientProtocol, status: failure.status, message: failure.message)
            }
            return
        }
        let requestID = "req_" + CryptoUtil.randomHex(bytes: 8)
        guard var object = JSONUtil.object(from: request.body) else {
            await respondError(writer, client: endpoint.clientProtocol, status: 400, message: "请求体必须是合法的 JSON 对象")
            return
        }
        let stream: Bool
        if endpoint.clientProtocol == .gemini {
            stream = endpoint.geminiStream || (JSONUtil.boolValue(object["stream"]) ?? false)
        } else {
            stream = JSONUtil.boolValue(object["stream"]) ?? false
        }
        let requestedModel: String
        if let geminiModel = endpoint.geminiModel {
            requestedModel = geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            requestedModel = (object["model"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !requestedModel.isEmpty else {
            await respondError(writer, client: endpoint.clientProtocol, status: 400, message: "请求中缺少 model 字段")
            return
        }
        let routedModel = resolveRoute(model: requestedModel, rules: config.routingRules)
        let sessionKey = extractSessionKey(request: request, object: object)
        let capture = config.gateway.captureBodies

        // Local privacy scan & transform
        var mapping: [String: String] = [:]
        let privacyResult = privacy.processJSON(object, settings: config.privacy, mapping: &mapping)
        var privacyAction: PrivacyLogAction = .none
        let hits = privacy.redactionSummary(findings: privacyResult.findings)
        if !hits.isEmpty {
            switch config.privacy.mode {
            case .alert: privacyAction = .alert
            case .redact: privacyAction = .redacted
            case .block: privacyAction = .blocked
            }
        }
        if privacyResult.blocked {
            let summary = hits.map { $0.ruleName }.uniqued().joined(separator: "、")
            let message = "请求包含受保护的敏感内容（\(summary)），已被 JN-Router 本地隐私策略拦截，未发送到上游。"
            let log = RequestLogRecord(
                requestID: requestID, endpoint: endpoint.endpoint, clientProtocol: endpoint.clientProtocol,
                requestedModel: requestedModel, routedModel: routedModel, statusCode: 451, success: false,
                latencyMs: Int(Date().timeIntervalSince(started) * 1000), privacyAction: .blocked, privacyHits: hits,
                errorMessage: message, streamed: stream, tokenName: token.name, tokenPrefix: token.prefix, sessionKey: sessionKey,
                requestPreview: capture ? safePreview(object: object, settings: config.privacy) : nil
            )
            try? database.insert(log)
            notifyActivity()
            await respondError(writer, client: endpoint.clientProtocol, status: 451, message: message, code: "privacy_blocked")
            return
        }
        if config.privacy.mode == .redact {
            object = privacyResult.object as? [String: Any] ?? object
        }
        guard let processedData = JSONUtil.data(from: object) else {
            await respondError(writer, client: endpoint.clientProtocol, status: 400, message: "无法序列化请求体")
            return
        }
        let requestPreview = capture ? JSONUtil.prettyString(from: processedData, limit: 4000) : nil
        let restoreEnabled = config.privacy.enabled && config.privacy.restorePlaceholders && !mapping.isEmpty
        let tokenForLog = token

        // Resolve candidates
        var candidates = config.providers.enumerated().filter { _, provider in
            provider.enabled && provider.supports(model: routedModel) && RequestTranslator.canTranslate(client: endpoint.clientProtocol, to: provider.protocolType)
        }.sorted { lhs, rhs in
            let lExact = lhs.element.protocolType == endpoint.clientProtocol
            let rExact = rhs.element.protocolType == endpoint.clientProtocol
            if lExact != rExact { return lExact && !rExact }
            return lhs.offset < rhs.offset
        }.map { $0.element }
        if config.gateway.fallbackEnabled == false { candidates = Array(candidates.prefix(1)) }
        if let sessionKey, config.gateway.stickySessions, let bound = sessionBinding(for: sessionKey), let index = candidates.firstIndex(where: { $0.id == bound }) {
            let provider = candidates.remove(at: index)
            candidates.insert(provider, at: 0)
        }
        if candidates.isEmpty {
            let message = "没有可用的 API 提供商支持模型「\(routedModel)」，且协议兼容 \(endpoint.clientProtocol.displayName)。请检查提供商是否启用、模型列表是否包含该模型，以及协议转换是否受支持。"
            let log = RequestLogRecord(
                requestID: requestID, endpoint: endpoint.endpoint, clientProtocol: endpoint.clientProtocol,
                requestedModel: requestedModel, routedModel: routedModel, statusCode: 503, success: false,
                latencyMs: Int(Date().timeIntervalSince(started) * 1000), privacyAction: privacyAction, privacyHits: hits,
                errorMessage: message, streamed: stream, tokenName: tokenForLog.name, tokenPrefix: tokenForLog.prefix,
                sessionKey: sessionKey, requestPreview: requestPreview
            )
            try? database.insert(log)
            notifyActivity()
            await respondError(writer, client: endpoint.clientProtocol, status: 503, message: message, code: "no_provider")
            return
        }

        var canonicalBase: CanonicalRequest?
        if candidates.contains(where: { $0.protocolType != endpoint.clientProtocol }) {
            do {
                canonicalBase = try RequestTranslator.parseClientRequest(protocolType: endpoint.clientProtocol, data: processedData)
            } catch {
                await respondError(writer, client: endpoint.clientProtocol, status: 400, message: "无法解析请求以进行协议转换：\(error.localizedDescription)")
                return
            }
        }

        var attempts: [AttemptRecord] = []
        var lastFailure: (status: Int, message: String) = (502, "上游请求失败")
        var attemptCounter = 0
        let extraRetries = max(0, config.gateway.maxRetries)

        providerLoop: for provider in candidates {
            let apiKey = snap.keys[provider.id] ?? ""
            for retry in 0...extraRetries {
                attemptCounter += 1
                let attemptStarted = Date()
                do {
                    if provider.protocolType == endpoint.clientProtocol, let passthrough = try buildPassthroughRequest(
                        object: object, originalHeaders: request.headers, client: endpoint.clientProtocol, provider: provider,
                        apiKey: apiKey, model: routedModel, stream: stream, endpointPath: endpoint.endpoint, sessionKey: sessionKey
                    ) {
                        if stream {
                            let outcome = try await performPassthroughStream(
                                request: passthrough, client: endpoint.clientProtocol, provider: provider, requestedModel: requestedModel,
                                mapping: mapping, restoreEnabled: restoreEnabled, writer: writer, capture: capture, requestID: requestID, started: started
                            )
                            attempts.append(AttemptRecord(providerName: provider.name, protocolType: provider.protocolType, model: routedModel, statusCode: 200, latencyMs: Int(Date().timeIntervalSince(attemptStarted) * 1000), attemptIndex: attemptCounter))
                            bindSession(sessionKey, providerID: provider.id, enabled: config.gateway.stickySessions)
                            finishLog(requestID: requestID, endpoint: endpoint.endpoint, client: endpoint.clientProtocol, requestedModel: requestedModel, routedModel: routedModel, provider: provider, statusCode: outcome.status, success: outcome.success, started: started, usage: outcome.usage, privacyAction: privacyAction, hits: hits, error: outcome.error, attempts: attempts, streamed: true, token: tokenForLog, sessionKey: sessionKey, requestPreview: requestPreview, responsePreview: outcome.preview)
                            return
                        } else {
                            let (data, response) = try await session.data(for: passthrough)
                            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                            guard (200...299).contains(status) else {
                                throw JNError.upstream(status: status, message: ResponseTranslator.extractErrorMessage(protocolType: endpoint.clientProtocol, data: data), body: String(data: data, encoding: .utf8))
                            }
                            let usage = ResponseTranslator.extractUsage(protocolType: endpoint.clientProtocol, fromData: data) ?? CanonicalUsage()
                            let previewData = data
                            var clientData = data
                            if restoreEnabled, let responseObject = JSONUtil.object(from: data) {
                                let restored = privacy.restoreJSON(responseObject, mapping: mapping)
                                clientData = JSONUtil.data(from: restored) ?? data
                            }
                            let preview = capture ? JSONUtil.prettyString(from: previewData, limit: 4000) : nil
                            await writer.respond(status: status, headers: ["Content-Type": "application/json; charset=utf-8"], body: clientData)
                            attempts.append(AttemptRecord(providerName: provider.name, protocolType: provider.protocolType, model: routedModel, statusCode: status, latencyMs: Int(Date().timeIntervalSince(attemptStarted) * 1000), attemptIndex: attemptCounter))
                            bindSession(sessionKey, providerID: provider.id, enabled: config.gateway.stickySessions)
                            finishLog(requestID: requestID, endpoint: endpoint.endpoint, client: endpoint.clientProtocol, requestedModel: requestedModel, routedModel: routedModel, provider: provider, statusCode: status, success: true, started: started, usage: usage, privacyAction: privacyAction, hits: hits, error: nil, attempts: attempts, streamed: false, token: tokenForLog, sessionKey: sessionKey, requestPreview: requestPreview, responsePreview: preview)
                            return
                        }
                    } else {
                        // Cross-protocol translation
                        guard var canonical = canonicalBase else { throw JNError.badRequest("缺少协议转换上下文") }
                        canonical.model = routedModel
                        canonical.stream = stream
                        let urlRequest = try RequestTranslator.buildUpstreamRequest(
                            canonical: canonical, provider: provider, apiKey: apiKey, model: routedModel, stream: stream,
                            streamIncludeUsage: provider.template == .openai
                        )
                        if stream {
                            let outcome = try await performTranslatedStream(
                                request: urlRequest, client: endpoint.clientProtocol, upstream: provider.protocolType, requestedModel: requestedModel,
                                provider: provider, mapping: mapping, restoreEnabled: restoreEnabled, writer: writer, capture: capture, requestID: requestID, started: started
                            )
                            attempts.append(AttemptRecord(providerName: provider.name, protocolType: provider.protocolType, model: routedModel, statusCode: 200, latencyMs: Int(Date().timeIntervalSince(attemptStarted) * 1000), attemptIndex: attemptCounter))
                            bindSession(sessionKey, providerID: provider.id, enabled: config.gateway.stickySessions)
                            finishLog(requestID: requestID, endpoint: endpoint.endpoint, client: endpoint.clientProtocol, requestedModel: requestedModel, routedModel: routedModel, provider: provider, statusCode: outcome.status, success: outcome.success, started: started, usage: outcome.usage, privacyAction: privacyAction, hits: hits, error: outcome.error, attempts: attempts, streamed: true, token: tokenForLog, sessionKey: sessionKey, requestPreview: requestPreview, responsePreview: outcome.preview)
                            return
                        } else {
                            let (data, response) = try await session.data(for: urlRequest)
                            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                            guard (200...299).contains(status) else {
                                throw JNError.upstream(status: status, message: ResponseTranslator.extractErrorMessage(protocolType: provider.protocolType, data: data), body: String(data: data, encoding: .utf8))
                            }
                            let canonicalResponse = try ResponseTranslator.parseUpstreamResponse(protocolType: provider.protocolType, data: data, fallbackModel: routedModel)
                            var clientJSONData = try ResponseTranslator.renderClientResponse(protocolType: endpoint.clientProtocol, response: canonicalResponse, requestedModel: requestedModel)
                            let redactedPreview = capture ? JSONUtil.prettyString(from: clientJSONData, limit: 4000) : nil
                            if restoreEnabled, let responseObject = JSONUtil.object(from: clientJSONData) {
                                let restored = privacy.restoreJSON(responseObject, mapping: mapping)
                                clientJSONData = JSONUtil.data(from: restored) ?? clientJSONData
                            }
                            await writer.respond(status: 200, headers: ["Content-Type": "application/json; charset=utf-8"], body: clientJSONData)
                            attempts.append(AttemptRecord(providerName: provider.name, protocolType: provider.protocolType, model: routedModel, statusCode: status, latencyMs: Int(Date().timeIntervalSince(attemptStarted) * 1000), attemptIndex: attemptCounter))
                            bindSession(sessionKey, providerID: provider.id, enabled: config.gateway.stickySessions)
                            finishLog(requestID: requestID, endpoint: endpoint.endpoint, client: endpoint.clientProtocol, requestedModel: requestedModel, routedModel: routedModel, provider: provider, statusCode: 200, success: true, started: started, usage: canonicalResponse.usage, privacyAction: privacyAction, hits: hits, error: nil, attempts: attempts, streamed: false, token: tokenForLog, sessionKey: sessionKey, requestPreview: requestPreview, responsePreview: redactedPreview)
                            return
                        }
                    }
                } catch let streamError as StreamCommittedError {
                    attempts.append(AttemptRecord(providerName: provider.name, protocolType: provider.protocolType, model: routedModel, statusCode: 200, error: streamError.message, latencyMs: Int(Date().timeIntervalSince(attemptStarted) * 1000), attemptIndex: attemptCounter))
                    finishLog(requestID: requestID, endpoint: endpoint.endpoint, client: endpoint.clientProtocol, requestedModel: requestedModel, routedModel: routedModel, provider: provider, statusCode: streamError.status, success: false, started: started, usage: streamError.usage, privacyAction: privacyAction, hits: hits, error: streamError.message, attempts: attempts, streamed: true, token: tokenForLog, sessionKey: sessionKey, requestPreview: requestPreview, responsePreview: streamError.preview)
                    return
                } catch {
                    let failure = classify(error)
                    attempts.append(AttemptRecord(providerName: provider.name, protocolType: provider.protocolType, model: routedModel, statusCode: failure.upstreamStatus, error: failure.message, latencyMs: Int(Date().timeIntervalSince(attemptStarted) * 1000), attemptIndex: attemptCounter))
                    lastFailure = (failure.clientStatus, failure.message)
                    if failure.retryable && retry < extraRetries {
                        continue
                    }
                    continue providerLoop
                }
            }
        }

        let message = "所有上游提供商均请求失败（最近一次：\(lastFailure.message)）"
        await respondError(writer, client: endpoint.clientProtocol, status: lastFailure.status, message: message, code: "upstream_failed")
        finishLog(requestID: requestID, endpoint: endpoint.endpoint, client: endpoint.clientProtocol, requestedModel: requestedModel, routedModel: routedModel, provider: nil, statusCode: lastFailure.status, success: false, started: started, usage: CanonicalUsage(), privacyAction: privacyAction, hits: hits, error: message, attempts: attempts, streamed: stream, token: tokenForLog, sessionKey: sessionKey, requestPreview: requestPreview, responsePreview: nil)
    }

    // MARK: - Request building (pass-through)

    private func responsesURL(baseURL: String) -> URL? {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if base.hasSuffix("/responses") { return URL(string: base) }
        if base.hasSuffix("/v1") { return URL(string: base + "/responses") }
        return URL(string: base + "/v1/responses")
    }

    private func buildPassthroughRequest(
        object: [String: Any], originalHeaders: [String: String], client: UpstreamProtocol, provider: Provider,
        apiKey: String, model: String, stream: Bool, endpointPath: String, sessionKey: String?
    ) throws -> URLRequest? {
        let url: URL?
        switch client {
        case .openAIChat: url = RequestTranslator.chatCompletionsURL(baseURL: provider.normalizedBaseURL)
        case .openAIResponses: url = responsesURL(baseURL: provider.normalizedBaseURL)
        case .anthropic: url = RequestTranslator.anthropicMessagesURL(baseURL: provider.normalizedBaseURL)
        case .gemini: url = RequestTranslator.geminiURL(baseURL: provider.normalizedBaseURL, model: model, stream: stream)
        }
        guard let url else { throw JNError.invalidConfiguration("提供商的 Base URL 无效") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = TimeInterval(max(provider.timeoutSeconds, 10))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(stream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        for (key, value) in provider.extraHeaders where !key.isEmpty { request.setValue(value, forHTTPHeaderField: key) }
        var body = object
        if client != .gemini {
            body["model"] = model
        }
        switch client {
        case .openAIChat, .openAIResponses:
            if !apiKey.isEmpty { request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization") }
            if let beta = originalHeaders["openai-beta"] { request.setValue(beta, forHTTPHeaderField: "OpenAI-Beta") }
        case .anthropic:
            if !apiKey.isEmpty { request.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
            request.setValue(originalHeaders["anthropic-version"] ?? "2023-06-01", forHTTPHeaderField: "anthropic-version")
            if let beta = originalHeaders["anthropic-beta"] { request.setValue(beta, forHTTPHeaderField: "anthropic-beta") }
        case .gemini:
            if !apiKey.isEmpty { request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key") }
        }
        request.httpBody = try JSONUtil.data(from: body)
        return request
    }

    // MARK: - Streaming execution

    private struct StreamOutcome {
        let status: Int
        let success: Bool
        let usage: CanonicalUsage
        let error: String?
        let preview: String?
    }

    private struct StreamCommittedError: Error {
        let status: Int
        let message: String
        let usage: CanonicalUsage
        let preview: String?
    }

    private func collectErrorBody(_ bytes: URLSession.AsyncBytes) async -> Data {
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count >= 65536 { break }
            }
        } catch { /* ignore */ }
        return data
    }

    private func performPassthroughStream(
        request: URLRequest, client: UpstreamProtocol, provider: Provider, requestedModel: String,
        mapping: [String: String], restoreEnabled: Bool, writer: HTTPConnectionWriter, capture: Bool, requestID: String, started: Date
    ) async throws -> StreamOutcome {
        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let errorData = await collectErrorBody(bytes)
            let message = ResponseTranslator.extractErrorMessage(protocolType: client, data: errorData)
            throw JNError.upstream(status: status, message: message, body: nil)
        }
        await writer.beginStream(status: 200, headers: [
            "Content-Type": "text/event-stream; charset=utf-8",
            "Cache-Control": "no-cache, no-transform",
            "X-Accel-Buffering": "no"
        ])
        let restorer = privacy.makeStreamRestorer(mapping: mapping, enabled: restoreEnabled)
        let rewriter = SSETextRestorer(client: client, restorer: restorer)
        var usage = UsageAccumulator()
        var preview = ""
        var streamError: String?
        do {
            for try await line in bytes.lines {
                if rewriter.isActive {
                    for outLine in rewriter.process(line) { await writer.write(outLine + "\n") }
                } else {
                    await writer.write(line + "\n")
                }
                if line.hasPrefix("data:") {
                    let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    if payload != "[DONE]", !payload.isEmpty, let object = JSONUtil.object(from: Data(payload.utf8)) {
                        usage.merge(ResponseTranslator.extractUsage(protocolType: client, fromObject: object))
                        if object["error"] != nil, (object["type"] as? String == "error" || object["choices"] == nil && object["candidates"] == nil) {
                            streamError = ResponseTranslator.extractErrorMessage(protocolType: client, data: Data(payload.utf8))
                        }
                    }
                    if capture && preview.count < 4000 { preview += payload.prefix(4000 - preview.count) + "\n" }
                }
            }
            for outLine in rewriter.finish() { await writer.write(outLine + "\n") }
            await writer.finish()
        } catch {
            for outLine in rewriter.finish() { await writer.write(outLine + "\n") }
            await writer.finish()
            throw StreamCommittedError(status: 200, message: "上游流式响应中断：\(error.localizedDescription)", usage: usage.canonical, preview: capture ? String(preview.prefix(4000)) : nil)
        }
        return StreamOutcome(status: 200, success: streamError == nil, usage: usage.canonical, error: streamError, preview: capture ? String(preview.prefix(4000)) : nil)
    }

    private func performTranslatedStream(
        request: URLRequest, client: UpstreamProtocol, upstream: UpstreamProtocol, requestedModel: String,
        provider: Provider, mapping: [String: String], restoreEnabled: Bool, writer: HTTPConnectionWriter, capture: Bool, requestID: String, started: Date
    ) async throws -> StreamOutcome {
        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let errorData = await collectErrorBody(bytes)
            let message = ResponseTranslator.extractErrorMessage(protocolType: upstream, data: errorData)
            throw JNError.upstream(status: status, message: message, body: nil)
        }
        await writer.beginStream(status: 200, headers: [
            "Content-Type": "text/event-stream; charset=utf-8",
            "Cache-Control": "no-cache, no-transform",
            "X-Accel-Buffering": "no"
        ])
        let parser = CanonicalStreamParser(protocolType: upstream)
        let renderer = CanonicalStreamRenderer(clientProtocol: client, requestedModel: requestedModel)
        let restorer = privacy.makeStreamRestorer(mapping: mapping, enabled: restoreEnabled)
        var usage = UsageAccumulator()
        var preview = ""
        var sawSSE = false
        var rawJSONBuffer = ""
        var currentEvent: String?
        var dataLines: [String] = []

        func emitFrames(_ frames: [String]) async {
            for frame in frames where !frame.isEmpty { await writer.write(frame) }
        }

        func emitEvents(_ events: [CanonicalStreamEvent]) async {
            for event in events {
                switch event {
                case .textDelta(let text):
                    let outgoing = restorer.feed(text)
                    if !outgoing.isEmpty { await emitFrames(renderer.consume(.textDelta(outgoing))) }
                case .finish(let reason):
                    let tail = restorer.finish()
                    if !tail.isEmpty { await emitFrames(renderer.consume(.textDelta(tail))) }
                    await emitFrames(renderer.consume(.finish(reason: reason)))
                default:
                    await emitFrames(renderer.consume(event))
                }
            }
        }

        do {
            for try await line in bytes.lines {
                if line.isEmpty {
                    if !dataLines.isEmpty {
                        let payload = dataLines.joined(separator: "\n")
                        dataLines.removeAll()
                        let event = currentEvent
                        currentEvent = nil
                        if payload == "[DONE]" { continue }
                        sawSSE = true
                        if capture && preview.count < 4000 { preview += payload.prefix(4000 - preview.count) + "\n" }
                        let events = try parser.consume(eventType: event, data: payload)
                        for event in events {
                            if case .usage(let input, let output) = event { usage.merge(CanonicalUsage(inputTokens: input, outputTokens: output)) }
                        }
                        await emitEvents(events)
                    }
                    continue
                }
                if line.hasPrefix("event:") {
                    currentEvent = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("data:") {
                    dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                } else if line.hasPrefix(":") {
                    continue
                } else if !sawSSE {
                    rawJSONBuffer += line
                }
            }
            if !dataLines.isEmpty {
                let payload = dataLines.joined(separator: "\n")
                if payload != "[DONE]" {
                    sawSSE = true
                    let events = try parser.consume(eventType: currentEvent, data: payload)
                    for event in events {
                        if case .usage(let input, let output) = event { usage.merge(CanonicalUsage(inputTokens: input, outputTokens: output)) }
                    }
                    await emitEvents(events)
                }
            }
            if !sawSSE, let object = JSONUtil.object(from: Data(rawJSONBuffer.utf8)) {
                // Upstream ignored stream=true and returned a regular JSON response.
                let canonical = try ResponseTranslator.parseUpstreamResponse(protocolType: upstream, data: Data(rawJSONBuffer.utf8), fallbackModel: "")
                var fallbackEvents: [CanonicalStreamEvent] = [.start(id: canonical.id, model: canonical.model)]
                if !canonical.text.isEmpty { fallbackEvents.append(.textDelta(canonical.text)) }
                for call in canonical.toolCalls {
                    fallbackEvents.append(.toolCallDelta(id: call.id, name: call.name, argumentsDelta: call.argumentsJSON))
                }
                fallbackEvents.append(.usage(input: canonical.usage.inputTokens, output: canonical.usage.outputTokens))
                fallbackEvents.append(.finish(reason: canonical.finishReason))
                await emitEvents(fallbackEvents)
                usage.merge(canonical.usage)
                _ = object
            }
            let parserTail = parser.finish()
            for event in parserTail {
                if case .usage(let input, let output) = event { usage.merge(CanonicalUsage(inputTokens: input, outputTokens: output)) }
            }
            await emitEvents(parserTail)
            let remaining = restorer.finish()
            if !remaining.isEmpty { await emitFrames(renderer.consume(.textDelta(remaining))) }
            await emitFrames(renderer.finish())
            await writer.finish()
            return StreamOutcome(status: 200, success: true, usage: usage.canonical, error: nil, preview: capture ? String(preview.prefix(4000)) : nil)
        } catch {
            let tail = restorer.finish()
            if !tail.isEmpty { await emitFrames(renderer.consume(.textDelta(tail))) }
            await emitFrames(streamErrorFrames(client: client, message: "上游流式响应中断：\(error.localizedDescription)"))
            await writer.finish()
            throw StreamCommittedError(status: 200, message: "上游流式响应中断：\(error.localizedDescription)", usage: usage.canonical, preview: capture ? String(preview.prefix(4000)) : nil)
        }
    }

    private func streamErrorFrames(client: UpstreamProtocol, message: String) -> [String] {
        switch client {
        case .anthropic:
            let payload = JSONUtil.string(from: ["type": "error", "error": ["type": "api_error", "message": message]]) ?? "{}"
            return ["event: error\ndata: \(payload)\n\n"]
        case .gemini:
            let payload = JSONUtil.string(from: ["error": ["code": 502, "message": message, "status": "UNAVAILABLE"]]) ?? "{}"
            return ["data: \(payload)\n\n"]
        case .openAIResponses:
            let payload = JSONUtil.string(from: ["type": "error", "code": "server_error", "message": message, "param": NSNull()]) ?? "{}"
            return ["event: error\ndata: \(payload)\n\n"]
        case .openAIChat:
            let payload = JSONUtil.string(from: ["error": ["message": message, "type": "api_error"]]) ?? "{}"
            return ["data: \(payload)\n\n", "data: [DONE]\n\n"]
        }
    }

    // MARK: - Failure classification

    private func classify(_ error: Error) -> (upstreamStatus: Int, clientStatus: Int, message: String, retryable: Bool) {
        if let e = error as? JNError {
            switch e {
            case .upstream(let status, let message, _):
                let retryable = [408, 409, 425, 429, 500, 502, 503, 504, 529].contains(status)
                let clientStatus = (status == 401 || status == 403) ? 502 : status
                return (status, clientStatus, message, retryable)
            case .invalidConfiguration(let message), .badRequest(let message):
                return (0, 400, message, false)
            case .network(let message), .timeout(let message):
                return (0, 502, message, true)
            case .notFound(let message):
                return (404, 404, message, false)
            case .privacyBlocked(let message):
                return (451, 451, message, false)
            default:
                return (0, 502, e.localizedDescription, true)
            }
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return (0, 504, "上游请求超时", true)
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .networkConnectionLost, .notConnectedToInternet, .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
                return (0, 502, "无法连接上游：\(urlError.localizedDescription)", true)
            default:
                return (0, 502, "上游网络错误：\(urlError.localizedDescription)", true)
            }
        }
        return (0, 502, error.localizedDescription, true)
    }

    // MARK: - Routing, sessions, logs

    private func resolveRoute(model: String, rules: [RoutingRule]) -> String {
        for rule in rules where rule.enabled {
            let source = rule.sourceModel.trimmed
            let target = rule.targetModel.trimmed
            guard !source.isEmpty, !target.isEmpty else { continue }
            if ModelPattern.matches(model, pattern: source) { return target }
        }
        return model
    }

    private func extractSessionKey(request: GatewayRequest, object: [String: Any]) -> String? {
        for name in ["x-jn-session", "x-session-id", "x-conversation-id"] {
            if let value = request.header(name)?.trimmed, !value.isEmpty { return String(value.prefix(128)) }
        }
        if let metadata = object["metadata"] as? [String: Any], let value = metadata["session_id"] as? String, !value.trimmed.isEmpty {
            return String(value.trimmed.prefix(128))
        }
        if let value = object["session_id"] as? String, !value.trimmed.isEmpty {
            return String(value.trimmed.prefix(128))
        }
        return nil
    }

    private func sessionBinding(for key: String) -> UUID? {
        lock.lock(); defer { lock.unlock() }
        guard let binding = sessionBindings[key] else { return nil }
        if binding.expiresAt < Date() {
            sessionBindings.removeValue(forKey: key)
            return nil
        }
        return binding.providerID
    }

    private func bindSession(_ key: String?, providerID: UUID, enabled: Bool) {
        guard enabled, let key else { return }
        lock.lock()
        sessionBindings[key] = (providerID, Date().addingTimeInterval(3600))
        if sessionBindings.count > 500 {
            let now = Date()
            sessionBindings = sessionBindings.filter { $0.value.expiresAt > now }
        }
        lock.unlock()
    }

    private func safePreview(object: [String: Any], settings: PrivacySettings) -> String? {
        var redactSettings = settings
        redactSettings.enabled = true
        redactSettings.mode = .redact
        var mapping: [String: String] = [:]
        let result = privacy.processJSON(object, settings: redactSettings, mapping: &mapping)
        guard let data = JSONUtil.data(from: result.object) else { return nil }
        return JSONUtil.prettyString(from: data, limit: 4000)
    }

    private func finishLog(
        requestID: String, endpoint: String, client: UpstreamProtocol, requestedModel: String, routedModel: String,
        provider: Provider?, statusCode: Int, success: Bool, started: Date, usage: CanonicalUsage,
        privacyAction: PrivacyLogAction, hits: [PrivacyLogHit], error: String?, attempts: [AttemptRecord],
        streamed: Bool, token: AccessTokenRecord, sessionKey: String?, requestPreview: String?, responsePreview: String?
    ) {
        let latency = Int(Date().timeIntervalSince(started) * 1000)
        let cost = provider?.estimatedCost(inputTokens: usage.inputTokens, outputTokens: usage.outputTokens) ?? 0
        let record = RequestLogRecord(
            requestID: requestID, endpoint: endpoint, clientProtocol: client, requestedModel: requestedModel, routedModel: routedModel,
            providerID: provider?.id, providerName: provider?.name, upstreamProtocol: provider?.protocolType,
            statusCode: statusCode, success: success, latencyMs: latency, inputTokens: usage.inputTokens,
            outputTokens: usage.outputTokens, totalTokens: usage.totalTokens, costUSD: cost,
            privacyAction: privacyAction, privacyHits: hits, errorMessage: error, attempts: attempts,
            streamed: streamed, tokenName: token.name, tokenPrefix: token.prefix, sessionKey: sessionKey,
            requestPreview: requestPreview, responsePreview: responsePreview
        )
        try? database.insert(record)
        notifyActivity()
    }

    private func notifyActivity() {
        let callback = onActivity
        DispatchQueue.main.async { callback?() }
    }
}

private extension Array where Element == String {
    func uniqued() -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in self where seen.insert(item).inserted { result.append(item) }
        return result
    }
}

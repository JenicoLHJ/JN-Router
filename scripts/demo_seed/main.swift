import Foundation

// Deterministic pseudo random generator for reproducible demo data.
struct RNG {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
    mutating func int(_ lower: Int, _ upper: Int) -> Int {
        let span = UInt64(max(1, upper - lower + 1))
        return lower + Int(next() % span)
    }
    mutating func chance(_ percent: Int) -> Bool { int(1, 100) <= percent }
}

func fixedUUID(_ value: String) -> UUID { UUID(uuidString: value)! }

let anthropicID = fixedUUID("11111111-1111-4111-8111-111111111111")
let openAIID = fixedUUID("22222222-2222-4222-8222-222222222222")
let deepSeekID = fixedUUID("33333333-3333-4333-8333-333333333333")
let geminiID = fixedUUID("44444444-4444-4444-8444-444444444444")
let openRouterID = fixedUUID("55555555-5555-4555-8555-555555555555")

func demoProvider(
    id: UUID,
    template: ProviderTemplate,
    name: String? = nil,
    models: [String]? = nil,
    input: Double? = nil,
    output: Double? = nil,
    enabled: Bool = true
) -> Provider {
    var provider = Provider.make(from: template)
    provider.id = id
    if let name { provider.name = name }
    if let models { provider.models = models }
    if let input { provider.inputCostPerMillion = input }
    if let output { provider.outputCostPerMillion = output }
    provider.enabled = enabled
    provider.createdAt = Date().addingTimeInterval(-42 * 86400)
    return provider
}

let anthropicProvider = demoProvider(
    id: anthropicID, template: .anthropic, name: "Anthropic",
    models: ["claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-1"]
)
let openAIProvider = demoProvider(
    id: openAIID, template: .openai, name: "OpenAI",
    models: ["gpt-4.1", "gpt-4.1-mini", "o4-mini"]
)
let deepSeekProvider = demoProvider(
    id: deepSeekID, template: .deepseek, name: "DeepSeek",
    models: ["deepseek-chat", "deepseek-reasoner"]
)
let geminiProvider = demoProvider(
    id: geminiID, template: .gemini, name: "Google Gemini",
    models: ["gemini-2.5-pro", "gemini-2.5-flash"]
)
let openRouterProvider = demoProvider(
    id: openRouterID, template: .openrouter, name: "OpenRouter",
    models: ["*"], input: 0.9, output: 2.7
)

let demoProviders = [anthropicProvider, openAIProvider, deepSeekProvider, geminiProvider, openRouterProvider]

let cursorToken = (name: "Cursor · 主力开发", prefix: "jnr_7f3a9c21")
let claudeCodeToken = (name: "Claude Code · CLI", prefix: "jnr_c19b4e07")
let legacyToken = (name: "CI 自动化（旧）", prefix: "jnr_4d02a8f6")

func hitEmail() -> PrivacyLogHit { PrivacyLogHit(category: .email, placeholder: "[[JNR_EMAIL_1]]", ruleName: "邮箱地址") }
func hitSecrets() -> PrivacyLogHit { PrivacyLogHit(category: .secrets, placeholder: "[[JNR_SECRET_1]]", ruleName: "密钥与令牌") }
func hitPhone() -> PrivacyLogHit { PrivacyLogHit(category: .phone, placeholder: "[[JNR_PHONE_1]]", ruleName: "手机号码") }
func hitCustom() -> PrivacyLogHit { PrivacyLogHit(category: .custom, placeholder: "[[JNR_CUSTOM_1]]", ruleName: "内部工单编号") }

func plainRequest(_ index: Int) -> String {
    switch index % 6 {
    case 0: return "请审阅这段支付回调代码，重点检查幂等性与签名校验。"
    case 1: return "把这次发布清单整理成表格，并标注负责人和回滚窗口。"
    case 2: return "分析日志里的慢查询，给出索引优化建议。"
    case 3: return "对比本地 LRU 与 SQLite 两种缓存策略的取舍。"
    case 4: return "重构这个 TypeScript 模块，并补充类型定义。"
    default: return "用三点总结本周的产品改动，并写一段发布公告。"
    }
}

func plainResponse(_ index: Int) -> String {
    switch index % 8 {
    case 0: return "已检查回调处理逻辑：建议先验证签名，再用 event_id 唯一索引保证幂等，重试采用指数退避。"
    case 1: return "整理完成：共 6 项发布步骤，已将负责人、审批与回滚窗口列入表格。"
    case 2: return "定位到 3 条慢查询，均缺少组合索引；建议按 created_at 与 tenant_id 建立联合索引。"
    case 3: return "已归纳为三点：提升首屏速度、简化配置流程、增加导出能力。"
    case 4: return "已将敏感配置移入环境变量，并补充了类型定义与单元测试示例。"
    case 5: return "对比完成：本地 LRU 适合热配置，SQLite 适合审计记录，两者可以组合使用。"
    case 6: return "已生成变更说明：新增连接池参数，旧版配置仍可自动迁移。"
    default: return "已整理为三条要点，并附上一段可直接发布的中文公告草稿。"
    }
}

func makeRedactedRequest(_ hits: [PrivacyLogHit]) -> String {
    let placeholders = hits.map { $0.placeholder }.joined(separator: " 与 ")
    return "请审阅这份代码与发布说明：涉及的敏感字段包括 \(placeholders)，重点检查幂等性、签名校验与错误处理。"
}

func makeLog(scenario: Int, timestamp: Date, seq: Int, rng: inout RNG) -> RequestLogRecord {
    let kind = scenario % 16
    var provider: Provider?
    var client: UpstreamProtocol = .openAIChat
    var upstream: UpstreamProtocol? = .openAIChat
    var requested = "gpt-4.1-mini"
    var routed = "gpt-4.1-mini"
    var endpoint = "/v1/chat/completions"
    var streamed = false
    var inputTokens = 0
    var outputTokens = 0
    var latencyMs = 0
    var privacyAction: PrivacyLogAction = .none
    var privacyHits: [PrivacyLogHit] = []
    var attempts: [AttemptRecord] = []
    var statusCode = 200
    var success = true
    var errorMessage: String?
    var token = cursorToken
    var sessionKey: String?
    var requestPreviewOverride: String?
    var responsePreviewOverride: String?

    switch kind {
    case 0:
        provider = anthropicProvider
        client = .anthropic
        upstream = .anthropic
        endpoint = "/v1/messages"
        requested = rng.chance(60) ? "claude-3-5-sonnet" : "claude-sonnet-4-5"
        routed = "claude-sonnet-4-5"
        streamed = true
        inputTokens = rng.int(3800, 7800)
        outputTokens = rng.int(700, 1500)
        latencyMs = rng.int(1500, 2600)
        privacyAction = .redacted
        privacyHits = [hitEmail(), hitCustom()]
        sessionKey = "sess_a91c4e"
    case 1:
        provider = openAIProvider
        client = .openAIResponses
        upstream = .openAIChat
        endpoint = "/v1/responses"
        requested = rng.chance(55) ? "gpt-4o" : "gpt-4.1"
        routed = "gpt-4.1"
        streamed = rng.chance(45)
        inputTokens = rng.int(2600, 5600)
        outputTokens = rng.int(480, 1100)
        latencyMs = rng.int(1700, 3200)
        privacyAction = .redacted
        privacyHits = [hitEmail(), hitSecrets()]
        sessionKey = "sess_a91c4e"
    case 2:
        provider = openRouterProvider
        client = .openAIChat
        upstream = .openAIChat
        endpoint = "/v1/chat/completions"
        requested = "gpt-4o"
        routed = "gpt-4.1"
        streamed = true
        inputTokens = rng.int(3000, 6800)
        outputTokens = rng.int(620, 1300)
        latencyMs = 2640
        attempts = [
            AttemptRecord(providerName: "OpenAI", protocolType: .openAIChat, model: "gpt-4.1", statusCode: 429, error: "上游返回 429：Rate limit reached for gpt-4.1 (tokens per min)", latencyMs: 760, attemptIndex: 0),
            AttemptRecord(providerName: "OpenRouter", protocolType: .openAIChat, model: "gpt-4.1", statusCode: 200, error: nil, latencyMs: 1880, attemptIndex: 1)
        ]
        privacyAction = .redacted
        privacyHits = [hitEmail(), hitCustom()]
        sessionKey = "sess_a91c4e"
    case 3:
        client = .openAIChat
        upstream = nil
        endpoint = "/v1/chat/completions"
        requested = "deepseek-v3"
        routed = "deepseek-chat"
        streamed = false
        latencyMs = 4
        statusCode = 451
        success = false
        privacyAction = .blocked
        privacyHits = [hitPhone()]
        errorMessage = "检测到敏感内容，已阻止请求发送到上游：手机号码"
        token = claudeCodeToken
        requestPreviewOverride = "这条消息里包含手机号 [[JNR_PHONE_1]]，请帮我把敏感信息替换后再发送。"
        responsePreviewOverride = nil
    case 4:
        provider = deepSeekProvider
        client = .anthropic
        upstream = .openAIChat
        endpoint = "/v1/messages"
        requested = rng.chance(65) ? "deepseek-v3" : "deepseek-chat"
        routed = "deepseek-chat"
        streamed = true
        inputTokens = rng.int(4200, 8600)
        outputTokens = rng.int(700, 1600)
        latencyMs = rng.int(1400, 2400)
        privacyAction = .redacted
        privacyHits = [hitSecrets()]
        token = claudeCodeToken
        sessionKey = "sess_d2b87f"
    case 5:
        provider = geminiProvider
        client = .gemini
        upstream = .gemini
        endpoint = "/v1beta/models/gemini-2.5-pro:streamGenerateContent"
        requested = rng.chance(55) ? "gemini-1.5-pro" : "gemini-2.5-pro"
        routed = "gemini-2.5-pro"
        streamed = true
        inputTokens = rng.int(3100, 6400)
        outputTokens = rng.int(620, 1250)
        latencyMs = rng.int(1800, 3000)
        privacyAction = .redacted
        privacyHits = [hitEmail(), hitPhone()]
        sessionKey = "sess_a91c4e"
    case 6:
        provider = openAIProvider
        client = .openAIChat
        upstream = .openAIChat
        endpoint = "/v1/chat/completions"
        requested = "gpt-4o"
        routed = "gpt-4.1"
        streamed = true
        inputTokens = rng.int(2200, 4800)
        outputTokens = rng.int(440, 980)
        latencyMs = rng.int(1100, 2100)
        privacyAction = .redacted
        privacyHits = [hitCustom()]
        sessionKey = "sess_a91c4e"
    case 7:
        provider = anthropicProvider
        client = .anthropic
        upstream = .anthropic
        endpoint = "/v1/messages"
        requested = "claude-opus-4-1"
        routed = "claude-opus-4-1"
        streamed = false
        inputTokens = rng.int(6200, 11000)
        outputTokens = rng.int(1200, 2400)
        latencyMs = rng.int(3200, 5200)
        token = claudeCodeToken
    case 8:
        provider = deepSeekProvider
        client = .openAIChat
        upstream = .openAIChat
        endpoint = "/v1/chat/completions"
        requested = "deepseek-reasoner"
        routed = "deepseek-reasoner"
        streamed = false
        latencyMs = 2084
        statusCode = 502
        success = false
        attempts = [
            AttemptRecord(providerName: "DeepSeek", protocolType: .openAIChat, model: "deepseek-reasoner", statusCode: 502, error: "上游返回 502：DeepSeek 服务暂时不可用", latencyMs: 904, attemptIndex: 0),
            AttemptRecord(providerName: "DeepSeek", protocolType: .openAIChat, model: "deepseek-reasoner", statusCode: 502, error: "上游返回 502：DeepSeek 服务暂时不可用", latencyMs: 1180, attemptIndex: 1)
        ]
        errorMessage = "上游返回 502：DeepSeek 服务暂时不可用"
        token = claudeCodeToken
    case 9:
        provider = anthropicProvider
        client = .anthropic
        upstream = .anthropic
        endpoint = "/v1/messages"
        requested = "claude-haiku-4-5"
        routed = "claude-haiku-4-5"
        streamed = true
        inputTokens = rng.int(1200, 3200)
        outputTokens = rng.int(280, 720)
        latencyMs = rng.int(620, 1200)
        privacyAction = .redacted
        privacyHits = [hitEmail()]
        sessionKey = "sess_a91c4e"
    case 10:
        provider = geminiProvider
        client = .openAIChat
        upstream = .gemini
        endpoint = "/v1/chat/completions"
        requested = "gemini-2.5-flash"
        routed = "gemini-2.5-flash"
        streamed = true
        inputTokens = rng.int(1800, 4200)
        outputTokens = rng.int(420, 960)
        latencyMs = rng.int(840, 1600)
        privacyAction = .redacted
        privacyHits = [hitPhone()]
        sessionKey = "sess_a91c4e"
    case 11:
        provider = openAIProvider
        client = .openAIChat
        upstream = .openAIChat
        endpoint = "/v1/chat/completions"
        requested = "gpt-4.1-mini"
        routed = "gpt-4.1-mini"
        streamed = false
        inputTokens = rng.int(900, 2600)
        outputTokens = rng.int(200, 620)
        latencyMs = rng.int(520, 1100)
        if seq % 17 == 0 { token = legacyToken }
    case 12:
        provider = deepSeekProvider
        client = .anthropic
        upstream = .openAIChat
        endpoint = "/v1/messages"
        requested = "deepseek-reasoner"
        routed = "deepseek-reasoner"
        streamed = true
        inputTokens = rng.int(3200, 6800)
        outputTokens = rng.int(1400, 2800)
        latencyMs = rng.int(2400, 4200)
        token = claudeCodeToken
        sessionKey = "sess_d2b87f"
    case 13:
        provider = openRouterProvider
        client = .anthropic
        upstream = .openAIChat
        endpoint = "/v1/messages"
        requested = "claude-sonnet-4-5"
        routed = "claude-sonnet-4-5"
        streamed = true
        inputTokens = rng.int(4000, 7600)
        outputTokens = rng.int(760, 1600)
        latencyMs = 2480
        attempts = [
            AttemptRecord(providerName: "Anthropic", protocolType: .anthropic, model: "claude-sonnet-4-5", statusCode: 529, error: "上游返回 529：overloaded_error", latencyMs: 640, attemptIndex: 0),
            AttemptRecord(providerName: "OpenRouter", protocolType: .openAIChat, model: "claude-sonnet-4-5", statusCode: 200, error: nil, latencyMs: 1840, attemptIndex: 1)
        ]
        privacyAction = .redacted
        privacyHits = [hitEmail(), hitCustom()]
        token = claudeCodeToken
        sessionKey = "sess_d2b87f"
    case 14:
        client = .gemini
        upstream = nil
        endpoint = "/v1beta/models/gemini-2.5-flash:generateContent"
        requested = "gemini-2.5-flash"
        routed = "gemini-2.5-flash"
        streamed = false
        latencyMs = 5
        statusCode = 451
        success = false
        privacyAction = .blocked
        privacyHits = [hitSecrets()]
        errorMessage = "检测到敏感内容，已阻止请求发送到上游：密钥与令牌"
        requestPreviewOverride = "部署脚本里包含密钥 [[JNR_SECRET_1]]，请帮我检查并改为环境变量。"
        responsePreviewOverride = nil
    default:
        provider = geminiProvider
        client = .gemini
        upstream = .gemini
        endpoint = "/v1beta/models/gemini-2.5-pro:generateContent"
        requested = "gemini-2.5-pro"
        routed = "gemini-2.5-pro"
        streamed = false
        latencyMs = 1260
        statusCode = 503
        success = false
        attempts = [
            AttemptRecord(providerName: "Google Gemini", protocolType: .gemini, model: "gemini-2.5-pro", statusCode: 503, error: "上游返回 503：Gemini 服务繁忙，请稍后重试", latencyMs: 1260, attemptIndex: 0)
        ]
        errorMessage = "上游返回 503：Gemini 服务繁忙，请稍后重试"
    }

    if success && attempts.isEmpty {
        let upstreamName = provider?.name ?? "上游"
        attempts = [
            AttemptRecord(
                providerName: upstreamName,
                protocolType: upstream ?? .openAIChat,
                model: routed,
                statusCode: 200,
                error: nil,
                latencyMs: latencyMs,
                attemptIndex: 0
            )
        ]
    }

    let totalTokens = success ? inputTokens + outputTokens : 0
    let cost = success ? (provider?.estimatedCost(inputTokens: inputTokens, outputTokens: outputTokens) ?? 0) : 0

    let requestPreview: String?
    let responsePreview: String?
    if let requestPreviewOverride {
        requestPreview = requestPreviewOverride
        responsePreview = responsePreviewOverride
    } else if privacyAction == .blocked {
        requestPreview = nil
        responsePreview = nil
    } else if privacyAction == .redacted {
        requestPreview = makeRedactedRequest(privacyHits)
        responsePreview = plainResponse(seq)
    } else if success {
        requestPreview = plainRequest(seq)
        responsePreview = plainResponse(seq)
    } else {
        requestPreview = plainRequest(seq)
        responsePreview = nil
    }

    let requestID = String(format: "req_%016llx", UInt64(seq + 1) &* 0x9E3779B97F4A7C15)
    let logID = UUID(uuidString: String(format: "%08x-0000-4000-8000-%012x", seq + 1, seq + 1))!

    return RequestLogRecord(
        id: logID,
        timestamp: timestamp,
        requestID: requestID,
        endpoint: endpoint,
        clientProtocol: client,
        requestedModel: requested,
        routedModel: routed,
        providerID: provider?.id,
        providerName: provider?.name,
        upstreamProtocol: upstream,
        statusCode: statusCode,
        success: success,
        latencyMs: latencyMs,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        totalTokens: totalTokens,
        costUSD: cost,
        privacyAction: privacyAction,
        privacyHits: privacyHits,
        errorMessage: errorMessage,
        attempts: attempts,
        streamed: streamed,
        tokenName: token.name,
        tokenPrefix: token.prefix,
        sessionKey: sessionKey,
        requestPreview: requestPreview,
        responsePreview: responsePreview
    )
}

func runSeed() throws {
    let env = ProcessInfo.processInfo.environment
    let home = env["JN_ROUTER_HOME"] ?? NSTemporaryDirectory() + "/jn-router-seed"
    let paths = JNPaths(baseDirectory: URL(fileURLWithPath: home, isDirectory: true))
    try paths.prepare()
    let fm = FileManager.default
    for suffix in ["", "-wal", "-shm"] {
        try? fm.removeItem(atPath: paths.databaseFile.path + suffix)
    }

    let now = Date()
    let todayStart = Calendar.current.startOfDay(for: now)

    let tokens = [
        AccessTokenRecord(
            id: fixedUUID("A1111111-1111-4111-8111-111111111111"),
            name: cursorToken.name,
            prefix: cursorToken.prefix,
            hashHex: String(repeating: "a1", count: 32),
            createdAt: now.addingTimeInterval(-22 * 86400),
            lastUsedAt: now.addingTimeInterval(-420),
            expiresAt: nil,
            revokedAt: nil,
            requestCount: 0
        ),
        AccessTokenRecord(
            id: fixedUUID("A2222222-2222-4222-8222-222222222222"),
            name: claudeCodeToken.name,
            prefix: claudeCodeToken.prefix,
            hashHex: String(repeating: "b2", count: 32),
            createdAt: now.addingTimeInterval(-11 * 86400),
            lastUsedAt: now.addingTimeInterval(-1800),
            expiresAt: now.addingTimeInterval(45 * 86400),
            revokedAt: nil,
            requestCount: 0
        ),
        AccessTokenRecord(
            id: fixedUUID("A3333333-3333-4333-8333-333333333333"),
            name: legacyToken.name,
            prefix: legacyToken.prefix,
            hashHex: String(repeating: "c3", count: 32),
            createdAt: now.addingTimeInterval(-64 * 86400),
            lastUsedAt: now.addingTimeInterval(-5 * 86400),
            expiresAt: nil,
            revokedAt: now.addingTimeInterval(-4 * 86400),
            requestCount: 0
        )
    ]

    let rules = [
        RoutingRule(id: fixedUUID("B1111111-1111-4111-8111-111111111111"), sourceModel: "claude-3-5-sonnet", targetModel: "claude-sonnet-4-5", enabled: true),
        RoutingRule(id: fixedUUID("B2222222-2222-4222-8222-222222222222"), sourceModel: "gpt-4o", targetModel: "gpt-4.1", enabled: true),
        RoutingRule(id: fixedUUID("B3333333-3333-4333-8333-333333333333"), sourceModel: "deepseek-v3", targetModel: "deepseek-chat", enabled: true),
        RoutingRule(id: fixedUUID("B4444444-4444-4444-8444-444444444444"), sourceModel: "gemini-1.5-pro", targetModel: "gemini-2.5-pro", enabled: true)
    ]

    var privacy = PrivacySettings()
    privacy.enabled = true
    privacy.mode = .redact
    privacy.categories = Set(PrivacyCategory.allCases)
    privacy.customRules = [
        CustomPrivacyRule(id: fixedUUID("C1111111-1111-4111-8111-111111111111"), name: "内部工单编号", pattern: "TICKET-\\d{6}", enabled: true),
        CustomPrivacyRule(id: fixedUUID("C2222222-2222-4222-8222-222222222222"), name: "项目代号", pattern: "PROJ-[A-Z]{2,6}-\\d{2,4}", enabled: true)
    ]
    privacy.restorePlaceholders = true
    privacy.whitelist = ["jnqj.net"]

    let gateway = GatewaySettings(
        port: 8317,
        fallbackEnabled: true,
        maxRetries: 1,
        stickySessions: true,
        maxBodyMiB: 32,
        autoStartGateway: true,
        launchAtLogin: false,
        closeToMenuBar: true,
        captureBodies: true,
        autoUpdate: true,
        autoInstallUpdate: true,
        checkUpdatesOnLaunch: true,
        updateIntervalHours: 6,
        logRetentionDays: 30,
        appearance: "light"
    )

    let config = AppConfig(
        schemaVersion: 1,
        providers: demoProviders,
        routingRules: rules,
        privacy: privacy,
        gateway: gateway,
        tokens: tokens,
        auth: AuthConfiguration(
            serviceBaseURL: "https://router.jnqj.net",
            jnqjClientID: "jnr_demo_client",
            jnqjEnabled: true,
            emailEnabled: true
        ),
        lastUpdateCheck: now.addingTimeInterval(-1500)
    )

    let store = ConfigStore(paths: paths)
    try store.save(config)

    let database = try Database(path: paths.databaseFile.path)
    var rng = RNG(state: 0x4A4E5F2D20251229)
    let dayCounts = [15, 13, 16, 11, 14, 12, 9]
    let offsets = [0, 5, 9, 3, 11, 7, 13]
    var seq = 0
    for dayOffset in 0..<dayCounts.count {
        let count = dayCounts[dayOffset]
        for index in 0..<count {
            var scenario = (index + offsets[dayOffset]) % 16
            if dayOffset > 0 {
                // Keep historical days mostly healthy; sprinkle a couple of realistic edge cases.
                switch scenario {
                case 3: scenario = 6
                case 8: scenario = 7
                case 14: scenario = 2
                case 15: scenario = 11
                default: break
                }
            }
            if dayOffset == 0 && index == 14 { scenario = 6 }
            if dayOffset == 2 && index == 5 { scenario = 8 }
            if dayOffset == 4 && index == 2 { scenario = 3 }
            let timestamp: Date
            if dayOffset == 0 {
                let minutesAgo = index * 17 + 4 + rng.int(0, 9)
                timestamp = now.addingTimeInterval(-Double(minutesAgo) * 60)
            } else {
                let dayStart = todayStart.addingTimeInterval(-Double(dayOffset) * 86400)
                let secondsBack = index * 47 * 60 + 5 * 60 + rng.int(0, 50) * 60
                timestamp = dayStart.addingTimeInterval(23 * 3600 - Double(secondsBack))
            }
            let log = makeLog(scenario: scenario, timestamp: timestamp, seq: seq, rng: &rng)
            try database.insert(log)
            seq += 1
        }
    }

    // Keep token action timestamps consistent with the dashboard.
    _ = try? database.tokenUsage()

    print("Seeded \(seq) request logs, \(demoProviders.count) providers and \(tokens.count) tokens at \(paths.baseDirectory.path)")
}

do {
    try runSeed()
} catch {
    FileHandle.standardError.write(Data("demo_seed failed: \(error)\n".utf8))
    exit(1)
}

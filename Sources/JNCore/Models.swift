import Foundation

// MARK: - Version

public enum JNVersion {
    public static let current = "1.0.1"
    public static let build = "101"
    public static let appName = "JN-Router"
    public static let bundleIdentifier = "net.jnqj.router"
    public static let website = "https://router.jnqj.net"
    public static let githubRepository = "JenicoLHJ/JN-Router"
    public static let defaultGatewayPort = 8317
    public static let oauthCallbackPort = 10008
}

// MARK: - Providers

public enum UpstreamProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case openAIChat = "openai_chat"
    case openAIResponses = "openai_responses"
    case anthropic = "anthropic"
    case gemini = "gemini"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAIChat: return "OpenAI Chat Completions"
        case .openAIResponses: return "OpenAI Responses"
        case .anthropic: return "Anthropic Messages"
        case .gemini: return "Google Gemini"
        }
    }

    public var shortName: String {
        switch self {
        case .openAIChat: return "Chat"
        case .openAIResponses: return "Responses"
        case .anthropic: return "Messages"
        case .gemini: return "Gemini"
        }
    }

    public var defaultVersionHeader: String? {
        self == .anthropic ? "2023-06-01" : nil
    }
}

public enum ProviderTemplate: String, Codable, CaseIterable, Identifiable, Sendable {
    case openai
    case anthropic
    case gemini
    case deepseek
    case qwen
    case moonshot
    case zhipu
    case minimax
    case openrouter
    case ollama
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .gemini: return "Google Gemini"
        case .deepseek: return "DeepSeek"
        case .qwen: return "通义千问"
        case .moonshot: return "Kimi / Moonshot"
        case .zhipu: return "智谱 GLM"
        case .minimax: return "MiniMax"
        case .openrouter: return "OpenRouter"
        case .ollama: return "Ollama（本地）"
        case .custom: return "自定义提供商"
        }
    }

    public var defaultProtocol: UpstreamProtocol {
        switch self {
        case .anthropic: return .anthropic
        case .gemini: return .gemini
        default: return .openAIChat
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .deepseek: return "https://api.deepseek.com/v1"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .moonshot: return "https://api.moonshot.cn/v1"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .minimax: return "https://api.minimaxi.com/v1"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .ollama: return "http://127.0.0.1:11434/v1"
        case .custom: return ""
        }
    }

    public var defaultModels: [String] {
        switch self {
        case .openai: return ["gpt-4.1", "gpt-4.1-mini", "o4-mini"]
        case .anthropic: return ["claude-sonnet-4-5", "claude-haiku-4-5", "claude-opus-4-1"]
        case .gemini: return ["gemini-2.5-pro", "gemini-2.5-flash"]
        case .deepseek: return ["deepseek-chat", "deepseek-reasoner"]
        case .qwen: return ["qwen3-coder-plus", "qwen-plus", "qwen-turbo"]
        case .moonshot: return ["kimi-k2-0905-preview", "moonshot-v1-8k"]
        case .zhipu: return ["glm-4.5", "glm-4.5-air"]
        case .minimax: return ["MiniMax-M2", "MiniMax-Text-01"]
        case .openrouter: return ["*"]
        case .ollama: return ["*"]
        case .custom: return ["*"]
        }
    }

    public var requiresAPIKey: Bool {
        switch self {
        case .ollama, .custom: return false
        default: return true
        }
    }

    public var keyPlaceholder: String {
        switch self {
        case .openai: return "sk-..."
        case .anthropic: return "sk-ant-..."
        case .gemini: return "AIza..."
        case .deepseek: return "sk-..."
        case .openrouter: return "sk-or-v1-..."
        case .ollama: return "本地 Ollama 无需密钥"
        default: return "粘贴 API Key"
        }
    }

    public var hint: String {
        switch self {
        case .anthropic: return "原生 Messages 协议，也可与 OpenAI 客户端互相转换。"
        case .gemini: return "原生 Gemini 协议，支持 /v1beta 端点。"
        case .ollama: return "默认连接本机 11434 端口，不需要 API Key。"
        case .openrouter: return "模型使用通配符 * 时，将原样转发客户端请求的模型名。"
        case .custom: return "任何 OpenAI 兼容网关，Base URL 请包含 /v1 等版本前缀。"
        default: return "填写开放平台密钥，仅保存在本机钥匙串中。"
        }
    }

    public var defaultPricing: (input: Double, output: Double) {
        switch self {
        case .openai: return (2.0, 8.0)
        case .anthropic: return (3.0, 15.0)
        case .gemini: return (1.25, 10.0)
        case .deepseek: return (0.28, 0.42)
        case .qwen: return (0.5, 2.0)
        case .moonshot: return (0.6, 2.5)
        case .zhipu: return (0.5, 2.0)
        case .minimax: return (0.3, 1.2)
        case .openrouter: return (0.0, 0.0)
        case .ollama, .custom: return (0.0, 0.0)
        }
    }
}

public struct Provider: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var template: ProviderTemplate
    public var protocolType: UpstreamProtocol
    public var baseURL: String
    public var models: [String]
    public var enabled: Bool
    public var timeoutSeconds: Int
    public var inputCostPerMillion: Double
    public var outputCostPerMillion: Double
    public var extraHeaders: [String: String]
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        template: ProviderTemplate = .custom,
        protocolType: UpstreamProtocol = .openAIChat,
        baseURL: String,
        models: [String] = ["*"],
        enabled: Bool = true,
        timeoutSeconds: Int = 120,
        inputCostPerMillion: Double = 0,
        outputCostPerMillion: Double = 0,
        extraHeaders: [String: String] = [:],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.template = template
        self.protocolType = protocolType
        self.baseURL = baseURL
        self.models = models
        self.enabled = enabled
        self.timeoutSeconds = timeoutSeconds
        self.inputCostPerMillion = inputCostPerMillion
        self.outputCostPerMillion = outputCostPerMillion
        self.extraHeaders = extraHeaders
        self.createdAt = createdAt
    }

    public static func make(from template: ProviderTemplate) -> Provider {
        let pricing = template.defaultPricing
        return Provider(
            name: template == .custom ? "" : template.displayName,
            template: template,
            protocolType: template.defaultProtocol,
            baseURL: template.defaultBaseURL,
            models: template.defaultModels,
            inputCostPerMillion: pricing.input,
            outputCostPerMillion: pricing.output
        )
    }

    public var apiKeyAccount: String { "provider.\(id.uuidString)" }

    public var normalizedBaseURL: String {
        var value = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    public func supports(model: String) -> Bool {
        if models.isEmpty { return false }
        for pattern in models {
            if ModelPattern.matches(model, pattern: pattern) { return true }
        }
        return false
    }

    public func estimatedCost(inputTokens: Int, outputTokens: Int) -> Double {
        (Double(inputTokens) * inputCostPerMillion + Double(outputTokens) * outputCostPerMillion) / 1_000_000.0
    }
}

public struct RoutingRule: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var sourceModel: String
    public var targetModel: String
    public var enabled: Bool

    public init(id: UUID = UUID(), sourceModel: String, targetModel: String, enabled: Bool = true) {
        self.id = id
        self.sourceModel = sourceModel
        self.targetModel = targetModel
        self.enabled = enabled
    }
}

// MARK: - Privacy

public enum PrivacyCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case secrets
    case privateKey
    case email
    case phone
    case idCard
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .secrets: return "密钥与令牌"
        case .privateKey: return "私钥与证书"
        case .email: return "邮箱地址"
        case .phone: return "手机号码"
        case .idCard: return "身份证号"
        case .custom: return "自定义规则"
        }
    }

    public var detail: String {
        switch self {
        case .secrets: return "OpenAI、Anthropic、GitHub、AWS、Google 等常见密钥格式"
        case .privateKey: return "PEM 私钥块，避免凭证进入模型上下文"
        case .email: return "标准邮箱地址，可配置域名白名单"
        case .phone: return "中国大陆 11 位手机号码"
        case .idCard: return "18 位居民身份证号码（含校验位验证）"
        case .custom: return "使用自定义正则表达式匹配团队内部敏感字段"
        }
    }

    public var placeholderTag: String {
        switch self {
        case .secrets: return "SECRET"
        case .privateKey: return "PRIVATE_KEY"
        case .email: return "EMAIL"
        case .phone: return "PHONE"
        case .idCard: return "ID_CARD"
        case .custom: return "CUSTOM"
        }
    }

    public var symbolName: String {
        switch self {
        case .secrets: return "key.horizontal"
        case .privateKey: return "lock.doc"
        case .email: return "envelope"
        case .phone: return "iphone"
        case .idCard: return "person.text.rectangle"
        case .custom: return "text.badge.checkmark"
        }
    }
}

public enum PrivacyMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case alert
    case block
    case redact

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .alert: return "提醒"
        case .block: return "拦截"
        case .redact: return "脱敏"
        }
    }

    public var detail: String {
        switch self {
        case .alert: return "照常发送请求，仅在调用记录中标记风险。"
        case .block: return "检测到敏感内容时直接拒绝请求，不发送给上游。"
        case .redact: return "将敏感内容替换为占位符，并在响应中自动还原。"
        }
    }

    public var symbolName: String {
        switch self {
        case .alert: return "bell.badge"
        case .block: return "hand.raised"
        case .redact: return "eye.slash"
        }
    }
}

public struct CustomPrivacyRule: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var pattern: String
    public var enabled: Bool

    public init(id: UUID = UUID(), name: String, pattern: String, enabled: Bool = true) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.enabled = enabled
    }
}

public struct PrivacySettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var mode: PrivacyMode
    public var categories: Set<PrivacyCategory>
    public var customRules: [CustomPrivacyRule]
    public var restorePlaceholders: Bool
    public var whitelist: [String]

    public init(
        enabled: Bool = true,
        mode: PrivacyMode = .redact,
        categories: Set<PrivacyCategory> = Set(PrivacyCategory.allCases),
        customRules: [CustomPrivacyRule] = [],
        restorePlaceholders: Bool = true,
        whitelist: [String] = []
    ) {
        self.enabled = enabled
        self.mode = mode
        self.categories = categories
        self.customRules = customRules
        self.restorePlaceholders = restorePlaceholders
        self.whitelist = whitelist
    }
}

// MARK: - Gateway settings

public struct GatewaySettings: Codable, Equatable, Sendable {
    public var port: Int
    public var fallbackEnabled: Bool
    public var maxRetries: Int
    public var stickySessions: Bool
    public var maxBodyMiB: Int
    public var autoStartGateway: Bool
    public var launchAtLogin: Bool
    public var closeToMenuBar: Bool
    public var captureBodies: Bool
    public var autoUpdate: Bool
    public var autoInstallUpdate: Bool
    public var checkUpdatesOnLaunch: Bool
    public var updateIntervalHours: Int
    public var updateIntervalSeconds: Int?
    public var logRetentionDays: Int
    public var appearance: String

    public init(
        port: Int = JNVersion.defaultGatewayPort,
        fallbackEnabled: Bool = true,
        maxRetries: Int = 1,
        stickySessions: Bool = true,
        maxBodyMiB: Int = 32,
        autoStartGateway: Bool = true,
        launchAtLogin: Bool = false,
        closeToMenuBar: Bool = true,
        captureBodies: Bool = false,
        autoUpdate: Bool = true,
        autoInstallUpdate: Bool = true,
        checkUpdatesOnLaunch: Bool = true,
        updateIntervalHours: Int = 6,
        updateIntervalSeconds: Int? = 60,
        logRetentionDays: Int = 30,
        appearance: String = "light"
    ) {
        self.port = port
        self.fallbackEnabled = fallbackEnabled
        self.maxRetries = maxRetries
        self.stickySessions = stickySessions
        self.maxBodyMiB = maxBodyMiB
        self.autoStartGateway = autoStartGateway
        self.launchAtLogin = launchAtLogin
        self.closeToMenuBar = closeToMenuBar
        self.captureBodies = captureBodies
        self.autoUpdate = autoUpdate
        self.autoInstallUpdate = autoInstallUpdate
        self.checkUpdatesOnLaunch = checkUpdatesOnLaunch
        self.updateIntervalHours = updateIntervalHours
        self.updateIntervalSeconds = updateIntervalSeconds
        self.logRetentionDays = logRetentionDays
        self.appearance = appearance
    }

    /// OTA 心跳间隔（秒）。产品规格默认 60 秒；旧配置缺少该字段时同样回落到 60 秒心跳。
    public var updateHeartbeatSeconds: Int {
        guard let seconds = updateIntervalSeconds else { return 60 }
        return max(10, seconds)
    }
}

// MARK: - Access tokens

public struct AccessTokenRecord: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var prefix: String
    public var hashHex: String
    public var createdAt: Date
    public var lastUsedAt: Date?
    public var expiresAt: Date?
    public var revokedAt: Date?
    public var requestCount: Int

    public init(
        id: UUID = UUID(),
        name: String,
        prefix: String,
        hashHex: String,
        createdAt: Date = Date(),
        lastUsedAt: Date? = nil,
        expiresAt: Date? = nil,
        revokedAt: Date? = nil,
        requestCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.prefix = prefix
        self.hashHex = hashHex
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.expiresAt = expiresAt
        self.revokedAt = revokedAt
        self.requestCount = requestCount
    }

    public var isActive: Bool {
        if revokedAt != nil { return false }
        if let expiresAt, expiresAt < Date() { return false }
        return true
    }

    public var displayPrefix: String { prefix + "••••••••" }
}

// MARK: - Request logs

public struct AttemptRecord: Codable, Equatable, Sendable {
    public var providerName: String
    public var protocolType: UpstreamProtocol
    public var model: String
    public var statusCode: Int?
    public var error: String?
    public var latencyMs: Int
    public var attemptIndex: Int

    public init(providerName: String, protocolType: UpstreamProtocol, model: String, statusCode: Int? = nil, error: String? = nil, latencyMs: Int, attemptIndex: Int) {
        self.providerName = providerName
        self.protocolType = protocolType
        self.model = model
        self.statusCode = statusCode
        self.error = error
        self.latencyMs = latencyMs
        self.attemptIndex = attemptIndex
    }
}

public enum PrivacyLogAction: String, Codable, Sendable {
    case none
    case alert
    case blocked
    case redacted
}

public struct PrivacyLogHit: Codable, Equatable, Hashable, Sendable {
    public var category: PrivacyCategory
    public var placeholder: String
    public var ruleName: String

    public init(category: PrivacyCategory, placeholder: String, ruleName: String) {
        self.category = category
        self.placeholder = placeholder
        self.ruleName = ruleName
    }
}

public struct RequestLogRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var timestamp: Date
    public var requestID: String
    public var endpoint: String
    public var clientProtocol: UpstreamProtocol
    public var requestedModel: String
    public var routedModel: String
    public var providerID: UUID?
    public var providerName: String?
    public var upstreamProtocol: UpstreamProtocol?
    public var statusCode: Int
    public var success: Bool
    public var latencyMs: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var totalTokens: Int
    public var costUSD: Double
    public var privacyAction: PrivacyLogAction
    public var privacyHits: [PrivacyLogHit]
    public var errorMessage: String?
    public var attempts: [AttemptRecord]
    public var streamed: Bool
    public var tokenName: String?
    public var tokenPrefix: String?
    public var sessionKey: String?
    public var requestPreview: String?
    public var responsePreview: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        requestID: String,
        endpoint: String,
        clientProtocol: UpstreamProtocol,
        requestedModel: String,
        routedModel: String,
        providerID: UUID? = nil,
        providerName: String? = nil,
        upstreamProtocol: UpstreamProtocol? = nil,
        statusCode: Int,
        success: Bool,
        latencyMs: Int,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        totalTokens: Int = 0,
        costUSD: Double = 0,
        privacyAction: PrivacyLogAction = .none,
        privacyHits: [PrivacyLogHit] = [],
        errorMessage: String? = nil,
        attempts: [AttemptRecord] = [],
        streamed: Bool = false,
        tokenName: String? = nil,
        tokenPrefix: String? = nil,
        sessionKey: String? = nil,
        requestPreview: String? = nil,
        responsePreview: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.requestID = requestID
        self.endpoint = endpoint
        self.clientProtocol = clientProtocol
        self.requestedModel = requestedModel
        self.routedModel = routedModel
        self.providerID = providerID
        self.providerName = providerName
        self.upstreamProtocol = upstreamProtocol
        self.statusCode = statusCode
        self.success = success
        self.latencyMs = latencyMs
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.costUSD = costUSD
        self.privacyAction = privacyAction
        self.privacyHits = privacyHits
        self.errorMessage = errorMessage
        self.attempts = attempts
        self.streamed = streamed
        self.tokenName = tokenName
        self.tokenPrefix = tokenPrefix
        self.sessionKey = sessionKey
        self.requestPreview = requestPreview
        self.responsePreview = responsePreview
    }
}

public struct DashboardStats: Codable, Equatable, Sendable {
    public var totalRequests: Int
    public var todayRequests: Int
    public var successRate: Double
    public var totalTokens: Int
    public var todayTokens: Int
    public var totalCost: Double
    public var todayCost: Double
    public var avgLatencyMs: Int
    public var daily: [DailyStat]

    public init(totalRequests: Int = 0, todayRequests: Int = 0, successRate: Double = 0, totalTokens: Int = 0, todayTokens: Int = 0, totalCost: Double = 0, todayCost: Double = 0, avgLatencyMs: Int = 0, daily: [DailyStat] = []) {
        self.totalRequests = totalRequests
        self.todayRequests = todayRequests
        self.successRate = successRate
        self.totalTokens = totalTokens
        self.todayTokens = todayTokens
        self.totalCost = totalCost
        self.todayCost = todayCost
        self.avgLatencyMs = avgLatencyMs
        self.daily = daily
    }
}

public struct DailyStat: Codable, Equatable, Identifiable, Sendable {
    public var day: String
    public var requests: Int
    public var tokens: Int
    public var cost: Double
    public var id: String { day }

    public init(day: String, requests: Int, tokens: Int, cost: Double) {
        self.day = day
        self.requests = requests
        self.tokens = tokens
        self.cost = cost
    }
}

public struct ProviderUsage: Codable, Equatable, Identifiable, Sendable {
    public var providerID: UUID?
    public var providerName: String
    public var requests: Int
    public var tokens: Int
    public var cost: Double
    public var successRate: Double
    public var avgLatencyMs: Int
    public var id: String { providerName }

    public init(providerID: UUID?, providerName: String, requests: Int, tokens: Int, cost: Double, successRate: Double, avgLatencyMs: Int) {
        self.providerID = providerID
        self.providerName = providerName
        self.requests = requests
        self.tokens = tokens
        self.cost = cost
        self.successRate = successRate
        self.avgLatencyMs = avgLatencyMs
    }
}

// MARK: - Auth & app config

public struct AuthConfiguration: Codable, Equatable, Sendable {
    public var serviceBaseURL: String
    public var jnqjClientID: String
    public var jnqjEnabled: Bool
    public var emailEnabled: Bool

    public init(serviceBaseURL: String = JNVersion.website, jnqjClientID: String = "", jnqjEnabled: Bool = false, emailEnabled: Bool = true) {
        self.serviceBaseURL = serviceBaseURL
        self.jnqjClientID = jnqjClientID
        self.jnqjEnabled = jnqjEnabled
        self.emailEnabled = emailEnabled
    }
}

public struct AuthUser: Codable, Equatable, Sendable {
    public var id: String
    public var email: String?
    public var displayName: String
    public var avatarURL: String?
    public var provider: String
    public var verified: Bool

    public init(id: String, email: String?, displayName: String, avatarURL: String? = nil, provider: String, verified: Bool = false) {
        self.id = id
        self.email = email
        self.displayName = displayName
        self.avatarURL = avatarURL
        self.provider = provider
        self.verified = verified
    }
}

public struct AuthSession: Codable, Equatable, Sendable {
    public var token: String
    public var user: AuthUser
    public var issuedAt: Date
    public var expiresAt: Date
    public var lastValidatedAt: Date
    public var deviceID: String

    public init(token: String, user: AuthUser, issuedAt: Date = Date(), expiresAt: Date, lastValidatedAt: Date = Date(), deviceID: String) {
        self.token = token
        self.user = user
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
        self.lastValidatedAt = lastValidatedAt
        self.deviceID = deviceID
    }

    public var isValid: Bool { expiresAt > Date() }
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var providers: [Provider]
    public var routingRules: [RoutingRule]
    public var privacy: PrivacySettings
    public var gateway: GatewaySettings
    public var tokens: [AccessTokenRecord]
    public var auth: AuthConfiguration
    public var lastUpdateCheck: Date?

    public init(
        schemaVersion: Int = 1,
        providers: [Provider] = [],
        routingRules: [RoutingRule] = [],
        privacy: PrivacySettings = PrivacySettings(),
        gateway: GatewaySettings = GatewaySettings(),
        tokens: [AccessTokenRecord] = [],
        auth: AuthConfiguration = AuthConfiguration(),
        lastUpdateCheck: Date? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.providers = providers
        self.routingRules = routingRules
        self.privacy = privacy
        self.gateway = gateway
        self.tokens = tokens
        self.auth = auth
        self.lastUpdateCheck = lastUpdateCheck
    }
}

// MARK: - OTA

public struct OTAFile: Codable, Equatable, Sendable {
    public var url: String
    public var sha256: String
    public var size: Int

    public init(url: String, sha256: String, size: Int) {
        self.url = url
        self.sha256 = sha256
        self.size = size
    }
}

public struct OTAManifest: Codable, Equatable, Sendable {
    public var version: String
    public var build: String
    public var publishedAt: String
    public var minimumSystemVersion: String
    public var notes: String
    public var releaseURL: String
    public var zip: OTAFile
    public var dmg: OTAFile?

    public init(version: String, build: String, publishedAt: String, minimumSystemVersion: String = "13.4", notes: String, releaseURL: String, zip: OTAFile, dmg: OTAFile? = nil) {
        self.version = version
        self.build = build
        self.publishedAt = publishedAt
        self.minimumSystemVersion = minimumSystemVersion
        self.notes = notes
        self.releaseURL = releaseURL
        self.zip = zip
        self.dmg = dmg
    }
}

public enum OTAState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(OTAManifest)
    case downloading(progress: Double, version: String)
    case verifying(version: String)
    case readyToInstall(OTAManifest, fileURL: URL)
    case installing(version: String)
    case failed(String)
}

public struct UpdateCheckResult: Equatable, Sendable {
    public var manifest: OTAManifest?
    public var currentVersion: String
    public var releaseURL: String?

    public var hasUpdate: Bool {
        guard let manifest else { return false }
        return Semver.compare(manifest.version, JNVersion.current) > 0
    }
}

// MARK: - Errors

public enum JNError: LocalizedError, Sendable {
    case invalidConfiguration(String)
    case network(String)
    case upstream(status: Int, message: String, body: String?)
    case privacyBlocked(String)
    case authentication(String)
    case notFound(String)
    case badRequest(String)
    case timeout(String)
    case update(String)
    case keychain(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let m): return m
        case .network(let m): return m
        case .upstream(let status, let message, _): return "上游返回 \(status)：\(message)"
        case .privacyBlocked(let m): return m
        case .authentication(let m): return m
        case .notFound(let m): return m
        case .badRequest(let m): return m
        case .timeout(let m): return m
        case .update(let m): return m
        case .keychain(let m): return m
        }
    }
}

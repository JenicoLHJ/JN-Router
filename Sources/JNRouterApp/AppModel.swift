import Foundation
import SwiftUI
import AppKit
import Combine
import ServiceManagement
import JNCore

enum NavSection: String, CaseIterable, Identifiable {
    case overview
    case requests
    case providers
    case routing
    case privacy
    case tokens
    case updates
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .requests: return "请求记录"
        case .providers: return "API 提供商"
        case .routing: return "模型路由"
        case .privacy: return "隐私保护"
        case .tokens: return "访问令牌"
        case .updates: return "更新与发布"
        case .settings: return "设置"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .requests: return "list.bullet.rectangle"
        case .providers: return "server.rack"
        case .routing: return "arrow.triangle.branch"
        case .privacy: return "lock.shield"
        case .tokens: return "key.horizontal"
        case .updates: return "arrow.down.circle"
        case .settings: return "gearshape"
        }
    }

    var group: String {
        switch self {
        case .overview, .requests: return "工作台"
        case .providers, .routing, .privacy, .tokens: return "网关配置"
        case .updates, .settings: return "系统"
        }
    }
}

enum ToastStyle: Equatable {
    case success, info, error
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let style: ToastStyle
}

struct ProviderTestResult: Equatable {
    let success: Bool
    let message: String
    let models: [String]
}

@MainActor
final class AppModel: ObservableObject {
    // Persisted state
    @Published var config: AppConfig
    @Published var logs: [RequestLogRecord] = []
    @Published var stats = DashboardStats()
    @Published var providerUsage: [ProviderUsage] = []
    @Published var tokenStats: [String: TokenUsageStat] = [:]
    @Published var apiKeys: [UUID: String] = [:]

    // Session & auth
    @Published var session: AuthSession?
    @Published var isRestoringSession = true
    @Published var authBusy = false
    @Published var authError: String?
    @Published var authNotice: String?
    @Published var jnqjWaiting = false
    @Published var emailCodeMessage: String?

    // Gateway
    @Published var gatewayRunning = false
    @Published var gatewayPort: Int
    @Published var gatewayError: String?

    // Navigation & UI
    @Published var navigation: NavSection = .overview
    @Published var toast: ToastMessage?
    @Published var otaState: OTAState = .idle
    @Published var showOnboarding = false

    let paths: JNPaths
    let isScreenshotMode: Bool
    private let configStore: ConfigStore
    private let secrets: SecretStore
    private let database: Database
    let engine: GatewayEngine
    let server: GatewayHTTPServer
    let authService: AuthService
    let updateService: UpdateService
    private let deviceID: String
    private var oauthFlow: JNQJOAuthFlow?
    private var backgroundTasks: [Task<Void, Never>] = []
    private var toastTask: Task<Void, Never>?
    private var updateTimerTask: Task<Void, Never>?
    private var didBootstrap = false
    private var installedUpdateApp: URL?

    init() {
        let env = ProcessInfo.processInfo.environment
        self.isScreenshotMode = env["JN_ROUTER_SCREENSHOT"] == "1"
        if let customHome = env["JN_ROUTER_HOME"], !customHome.isEmpty {
            self.paths = JNPaths(baseDirectory: URL(fileURLWithPath: customHome, isDirectory: true))
        } else {
            self.paths = .standard()
        }
        try? paths.prepare()
        let store = ConfigStore(paths: paths)
        self.configStore = store
        var loaded = (try? store.load()) ?? AppConfig()
        if let portOverride = env["JN_ROUTER_PORT"], let port = Int(portOverride), (1024...65535).contains(port) {
            loaded.gateway.port = port
        }
        self.config = loaded
        self.gatewayPort = loaded.gateway.port

        if isScreenshotMode {
            let memory = MemorySecretStore()
            if let path = env["JN_ROUTER_SCREENSHOT_SECRETS"],
               let data = FileManager.default.contents(atPath: path),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                for (account, raw) in object {
                    if let value = raw as? String { try? memory.set(value, for: account) }
                }
            }
            self.secrets = memory
        } else {
            let keychainService = env["JN_ROUTER_KEYCHAIN_SERVICE"] ?? "net.jnqj.router"
            self.secrets = KeychainStore(service: keychainService)
        }

        let db: Database
        do {
            db = try Database(path: paths.databaseFile.path)
        } catch {
            db = try! Database(path: ":memory:")
        }
        self.database = db

        var keys: [UUID: String] = [:]
        for provider in loaded.providers {
            keys[provider.id] = (try? self.secrets.get(provider.apiKeyAccount)) ?? ""
        }
        self.apiKeys = keys
        self.engine = GatewayEngine(config: loaded, apiKeys: keys, database: db)
        self.server = GatewayHTTPServer(engine: engine)
        let authBase = env["JN_ROUTER_AUTH_BASE"].flatMap { URL(string: $0) } ?? URL(string: JNVersion.website)!
        self.authService = AuthService(baseURL: authBase)
        self.updateService = UpdateService()

        if let savedDevice = (try? self.secrets.get("auth.deviceID")), !savedDevice.isEmpty {
            self.deviceID = savedDevice
        } else {
            let generated = UUID().uuidString
            try? self.secrets.set(generated, for: "auth.deviceID")
            self.deviceID = generated
        }

        self.engine.onActivity = { [weak self] in
            self?.refreshData()
        }
        if isScreenshotMode, let section = env["JN_ROUTER_SCREENSHOT_SECTION"], let target = NavSection(rawValue: section) {
            self.navigation = target
        }
        if isScreenshotMode, let checked = loaded.lastUpdateCheck {
            self.otaState = .upToDate(checkedAt: checked)
        }
    }

    // MARK: - Bootstrap & session

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        applyAppearance()
        await restoreSession()
        if session != nil {
            startGatewayIfNeeded()
            refreshData()
            scheduleUpdateTimer()
        }
    }

    private func restoreSession() async {
        isRestoringSession = true
        defer { isRestoringSession = false }
        guard let raw = try? secrets.get("auth.session"), let data = raw.data(using: .utf8),
              let cached = try? JNCoding.decoder().decode(AuthSession.self, from: data), cached.isValid else {
            try? secrets.delete("auth.session")
            session = nil
            return
        }
        do {
            var fresh = try await authService.fetchMe(token: cached.token)
            if fresh.deviceID.isEmpty { fresh.deviceID = cached.deviceID }
            saveSession(fresh, writeKeychain: true)
            session = fresh
        } catch let error as JNError {
            if case .authentication = error {
                session = nil
                try? secrets.delete("auth.session")
                authNotice = "登录会话已失效，请重新登录。"
            } else if cached.isValid {
                session = cached
            } else {
                session = nil
                authNotice = "登录会话已过期，请重新登录。"
            }
        } catch {
            if cached.isValid { session = cached } else { session = nil }
        }
    }

    private func saveSession(_ value: AuthSession, writeKeychain: Bool) {
        if writeKeychain {
            if let data = try? JNCoding.encoder().encode(value), let raw = String(data: data, encoding: .utf8) {
                try? secrets.set(raw, for: "auth.session")
            }
        }
        self.session = value
    }

    func requestEmailCode(email: String) async -> Bool {
        let trimmed = email.trimmed.lowercased()
        guard trimmed.contains("@"), trimmed.contains(".") else {
            authError = "请输入有效的邮箱地址。"
            return false
        }
        authBusy = true
        authError = nil
        emailCodeMessage = nil
        defer { authBusy = false }
        do {
            let message = try await authService.requestEmailCode(email: trimmed)
            emailCodeMessage = message
            return true
        } catch {
            authError = error.localizedDescription
            return false
        }
    }

    func loginWithEmail(email: String, code: String) async -> Bool {
        let trimmedEmail = email.trimmed.lowercased()
        let trimmedCode = code.trimmed
        guard trimmedEmail.contains("@"), trimmedCode.count == 6 else {
            authError = trimmedCode.count != 6 ? "请输入 6 位邮箱验证码。" : "请输入有效的邮箱地址。"
            return false
        }
        authBusy = true
        authError = nil
        defer { authBusy = false }
        do {
            let newSession = try await authService.verifyEmailCode(email: trimmedEmail, code: trimmedCode, deviceID: deviceID)
            finishLogin(newSession)
            return true
        } catch {
            authError = error.localizedDescription
            return false
        }
    }

    func startJNQJLogin() async {
        guard !authBusy else { return }
        authBusy = true
        authError = nil
        emailCodeMessage = nil
        jnqjWaiting = true
        defer {
            authBusy = false
            jnqjWaiting = false
            oauthFlow = nil
        }
        do {
            let remoteConfig = try await authService.fetchConfiguration()
            guard remoteConfig.jnqjEnabled else {
                throw JNError.authentication("金牛 ID 登录尚未在认证服务中启用。")
            }
            guard !remoteConfig.jnqjClientID.isEmpty else {
                throw JNError.authentication("金牛 ID 登录尚未配置 Client ID。")
            }
            let flow = JNQJOAuthFlow()
            oauthFlow = flow
            let authorizeURL = try flow.prepare(clientID: remoteConfig.jnqjClientID)
            NSWorkspace.shared.open(authorizeURL)
            let callback = try await flow.waitForCallback(timeoutSeconds: 300)
            let newSession = try await authService.exchangeJNQJCode(
                code: callback.code, codeVerifier: flow.verifier, redirectURI: flow.redirectURI, deviceID: deviceID
            )
            var patched = newSession
            if patched.deviceID.isEmpty { patched.deviceID = deviceID }
            finishLogin(patched)
        } catch {
            authError = error.localizedDescription
        }
    }

    func cancelJNQJLogin() {
        oauthFlow?.cancel()
        oauthFlow = nil
        jnqjWaiting = false
        authBusy = false
    }

    private func finishLogin(_ newSession: AuthSession) {
        saveSession(newSession, writeKeychain: true)
        authNotice = nil
        authError = nil
        emailCodeMessage = nil
        startGatewayIfNeeded()
        refreshData()
        scheduleUpdateTimer()
    }

    func signOut() {
        let token = session?.token
        server.stop()
        gatewayRunning = false
        session = nil
        authError = nil
        authNotice = nil
        otaState = .idle
        updateTimerTask?.cancel()
        try? secrets.delete("auth.session")
        navigation = .overview
        if let token {
            Task { await authService.logout(token: token) }
        }
    }

    // MARK: - Gateway lifecycle

    var apiBaseURL: String {
        "http://127.0.0.1:\(gatewayRunning ? gatewayPort : config.gateway.port)/v1"
    }

    func startGatewayIfNeeded() {
        guard session != nil else { return }
        if config.gateway.autoStartGateway && !gatewayRunning {
            startGateway()
        }
    }

    func startGateway() {
        guard session != nil else {
            gatewayError = "请先登录后再启动网关。"
            return
        }
        engine.update(config: config, apiKeys: apiKeys)
        var lastError: String?
        let basePort = config.gateway.port
        for offset in 0..<12 {
            let candidate = basePort + offset
            guard candidate <= 65535 else { break }
            do {
                try server.start(port: candidate)
                gatewayRunning = true
                gatewayPort = server.boundPort
                gatewayError = nil
                if offset > 0 {
                    showToast("端口 \(basePort) 不可用，网关已改用 \(gatewayPort)", style: .info)
                }
                return
            } catch {
                lastError = error.localizedDescription
            }
        }
        gatewayRunning = false
        gatewayError = lastError ?? "网关启动失败"
        showToast(gatewayError ?? "网关启动失败", style: .error)
    }

    func stopGateway() {
        server.stop()
        gatewayRunning = false
    }

    func restartGateway() {
        server.stop()
        gatewayRunning = false
        startGateway()
    }

    func setGatewayPort(_ port: Int) -> Bool {
        guard (1024...65535).contains(port) else {
            showToast("端口需在 1024 - 65535 之间", style: .error)
            return false
        }
        config.gateway.port = port
        persistConfig()
        if gatewayRunning {
            restartGateway()
            if gatewayRunning && gatewayPort != port {
                showToast("已保存端口，但 \(port) 被占用", style: .error)
            } else {
                showToast("网关已在端口 \(gatewayPort) 重新启动")
            }
        }
        return true
    }

    // MARK: - Config persistence & refresh

    func persistConfig(silent: Bool = false) {
        do {
            try configStore.save(config)
            engine.update(config: config, apiKeys: apiKeys)
        } catch {
            if !silent { showToast("保存配置失败：\(error.localizedDescription)", style: .error) }
        }
    }

    func refreshData() {
        logs = (try? database.logs(limit: 400)) ?? []
        stats = (try? database.stats(days: 7)) ?? DashboardStats()
        providerUsage = (try? database.providerUsage(days: 30)) ?? []
        tokenStats = (try? database.tokenUsage()) ?? [:]
    }

    func clearLogs() {
        try? database.clearLogs()
        refreshData()
        showToast("请求记录已清空")
    }

    func pruneOldLogs() {
        try? database.pruneLogs(olderThanDays: config.gateway.logRetentionDays)
        refreshData()
    }

    // MARK: - Providers

    func apiKey(for provider: Provider) -> String {
        if let cached = apiKeys[provider.id] { return cached }
        let value = (try? secrets.get(provider.apiKeyAccount)) ?? ""
        apiKeys[provider.id] = value
        return value
    }

    func addProvider(_ provider: Provider, apiKey: String) {
        var newProvider = provider
        newProvider.baseURL = provider.normalizedBaseURL
        newProvider.models = provider.models.map { $0.trimmed }.filter { !$0.isEmpty }
        try? secrets.set(apiKey, for: newProvider.apiKeyAccount)
        apiKeys[newProvider.id] = apiKey
        config.providers.append(newProvider)
        persistConfig()
        showToast("已添加 \(newProvider.name)")
    }

    func updateProvider(_ provider: Provider, apiKey: String?) {
        var updated = provider
        updated.baseURL = provider.normalizedBaseURL
        updated.models = provider.models.map { $0.trimmed }.filter { !$0.isEmpty }
        if let apiKey {
            try? secrets.set(apiKey, for: updated.apiKeyAccount)
            apiKeys[updated.id] = apiKey
        }
        if let index = config.providers.firstIndex(where: { $0.id == updated.id }) {
            config.providers[index] = updated
        } else {
            config.providers.append(updated)
        }
        persistConfig()
        showToast("已保存 \(updated.name)")
    }

    func deleteProvider(_ provider: Provider) {
        try? secrets.delete(provider.apiKeyAccount)
        apiKeys.removeValue(forKey: provider.id)
        config.providers.removeAll { $0.id == provider.id }
        persistConfig()
        refreshData()
        showToast("已删除 \(provider.name)", style: .info)
    }

    func toggleProvider(_ provider: Provider, enabled: Bool) {
        guard let index = config.providers.firstIndex(where: { $0.id == provider.id }) else { return }
        config.providers[index].enabled = enabled
        persistConfig()
    }

    func moveProvider(_ provider: Provider, offset: Int) {
        guard let index = config.providers.firstIndex(where: { $0.id == provider.id }) else { return }
        let newIndex = index + offset
        guard config.providers.indices.contains(newIndex) else { return }
        config.providers.swapAt(index, newIndex)
        persistConfig()
    }

    func testProvider(_ provider: Provider, apiKey: String) async -> ProviderTestResult {
        let base = provider.normalizedBaseURL
        guard !base.isEmpty, let baseURL = URL(string: base) else {
            return ProviderTestResult(success: false, message: "Base URL 无效。", models: [])
        }
        var url: URL
        var request: URLRequest
        switch provider.protocolType {
        case .openAIChat, .openAIResponses:
            let modelsURL: URL
            if base.hasSuffix("/models") { modelsURL = baseURL }
            else if base.hasSuffix("/chat/completions") { modelsURL = URL(string: String(base.dropLast("/chat/completions".count)) + "/models") ?? baseURL }
            else if base.hasSuffix("/responses") { modelsURL = URL(string: String(base.dropLast("/responses".count)) + "/models") ?? baseURL }
            else { modelsURL = URL(string: base + "/models") ?? baseURL }
            url = modelsURL
            request = URLRequest(url: url)
            request.httpMethod = "GET"
            if !apiKey.isEmpty { request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization") }
        case .anthropic:
            let modelsURL: URL
            if base.hasSuffix("/v1") { modelsURL = URL(string: base + "/models") ?? baseURL }
            else if base.hasSuffix("/messages") { modelsURL = URL(string: String(base.dropLast("/messages".count)) + "/models") ?? baseURL }
            else if base.hasSuffix("/models") { modelsURL = baseURL }
            else { modelsURL = URL(string: base + "/v1/models") ?? baseURL }
            url = modelsURL
            request = URLRequest(url: url)
            request.httpMethod = "GET"
            if !apiKey.isEmpty { request.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini:
            let modelsURL: URL
            if base.hasSuffix("/models") { modelsURL = baseURL } else { modelsURL = URL(string: base + "/models") ?? baseURL }
            url = modelsURL
            request = URLRequest(url: url)
            request.httpMethod = "GET"
            if !apiKey.isEmpty { request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key") }
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 18
        for (key, value) in provider.extraHeaders where !key.isEmpty { request.setValue(value, forHTTPHeaderField: key) }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config)
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(status) else {
                let message = ResponseTranslator.extractErrorMessage(protocolType: provider.protocolType == .gemini ? .gemini : .openAIChat, data: data)
                return ProviderTestResult(success: false, message: "连接失败（HTTP \(status)）：\(message)", models: [])
            }
            guard let object = JSONUtil.object(from: data) else {
                return ProviderTestResult(success: false, message: "服务返回了无法解析的响应。", models: [])
            }
            var found: [String] = []
            if provider.protocolType == .gemini {
                for item in JSONUtil.array(object["models"]) {
                    if let name = item["name"] as? String {
                        found.append(name.hasPrefix("models/") ? String(name.dropFirst("models/".count)) : name)
                    }
                }
            } else {
                for item in JSONUtil.array(object["data"]) {
                    if let id = item["id"] as? String, !id.isEmpty { found.append(id) }
                }
            }
            let unique = Array(Set(found)).sorted()
            let message = unique.isEmpty ? "连接成功，但服务未返回模型列表。" : "连接成功，发现 \(unique.count) 个模型。"
            return ProviderTestResult(success: true, message: message, models: unique)
        } catch {
            return ProviderTestResult(success: false, message: "连接失败：\(error.localizedDescription)", models: [])
        }
    }

    // MARK: - Routing helpers

    func addRoutingRule(source: String, target: String) {
        let source = source.trimmed, target = target.trimmed
        guard !source.isEmpty, !target.isEmpty else {
            showToast("请填写请求模型名与目标模型名", style: .error)
            return
        }
        config.routingRules.append(RoutingRule(sourceModel: source, targetModel: target))
        persistConfig()
    }

    func deleteRoutingRule(_ id: UUID) {
        config.routingRules.removeAll { $0.id == id }
        persistConfig()
    }

    func resolvedModel(for model: String) -> String {
        let trimmed = model.trimmed
        guard !trimmed.isEmpty else { return "" }
        for rule in config.routingRules where rule.enabled {
            if ModelPattern.matches(trimmed, pattern: rule.sourceModel.trimmed) { return rule.targetModel.trimmed }
        }
        return trimmed
    }

    func supportingProviders(for model: String) -> [Provider] {
        let trimmed = model.trimmed
        guard !trimmed.isEmpty else { return [] }
        return config.providers.filter { $0.enabled && $0.supports(model: trimmed) }
    }

    // MARK: - Tokens

    func createToken(name: String, expiresAt: Date?) -> GeneratedAccessToken? {
        let trimmed = name.trimmed
        guard !trimmed.isEmpty else {
            showToast("请输入令牌名称", style: .error)
            return nil
        }
        let generated = AccessTokenFactory.generate(name: trimmed, expiresAt: expiresAt)
        config.tokens.insert(generated.record, at: 0)
        persistConfig()
        showToast("已创建访问令牌「\(trimmed)」")
        return generated
    }

    func revokeToken(_ token: AccessTokenRecord) {
        guard let index = config.tokens.firstIndex(where: { $0.id == token.id }) else { return }
        config.tokens[index].revokedAt = Date()
        persistConfig()
        showToast("已撤销「\(token.name)」", style: .info)
    }

    func deleteToken(_ token: AccessTokenRecord) {
        config.tokens.removeAll { $0.id == token.id }
        persistConfig()
        showToast("已删除访问令牌记录", style: .info)
    }

    // MARK: - Appearance & settings

    var preferredColorScheme: ColorScheme? {
        switch config.gateway.appearance {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }

    func applyAppearance() {
        switch config.gateway.appearance {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: NSApp.appearance = nil
        }
    }

    func setAppearance(_ value: String) {
        config.gateway.appearance = value
        persistConfig()
        applyAppearance()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        if isScreenshotMode {
            config.gateway.launchAtLogin = enabled
            persistConfig()
            return
        }
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            }
            config.gateway.launchAtLogin = SMAppService.mainApp.status == .enabled
            persistConfig()
        } catch {
            config.gateway.launchAtLogin = SMAppService.mainApp.status == .enabled
            persistConfig(silent: true)
            showToast("无法修改登录时启动：\(error.localizedDescription)", style: .error)
        }
    }

    func syncLaunchAtLoginStatus() {
        let enabled = SMAppService.mainApp.status == .enabled
        if config.gateway.launchAtLogin != enabled {
            config.gateway.launchAtLogin = enabled
            persistConfig(silent: true)
        }
    }

    // MARK: - Updates (GitHub Releases OTA)

    func scheduleUpdateTimer() {
        updateTimerTask?.cancel()
        guard !isScreenshotMode else { return }
        updateTimerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.config.gateway.autoUpdate, self.config.gateway.checkUpdatesOnLaunch {
                await self.checkForUpdates()
            }
            // 心跳监听 GitHub 版本更新状态：默认每 60 秒一次；
            // 连续失败时指数退避（上限 10 分钟），成功后恢复基础间隔。
            var consecutiveFailures = 0
            while !Task.isCancelled {
                let base = max(10, self.config.gateway.updateHeartbeatSeconds)
                let delay = consecutiveFailures == 0
                    ? base
                    : min(600, base * Int(pow(2.0, Double(min(consecutiveFailures, 6)))))
                try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
                guard !Task.isCancelled else { return }
                if self.config.gateway.autoUpdate {
                    await self.checkForUpdates()
                    if case .failed = self.otaState {
                        consecutiveFailures += 1
                    } else {
                        consecutiveFailures = 0
                    }
                }
            }
        }
    }

    func checkForUpdates(userInitiated: Bool = false) async {
        switch otaState {
        case .checking, .downloading, .verifying, .installing:
            return
        default:
            break
        }
        otaState = .checking
        do {
            let result = try await updateService.fetchLatest()
            config.lastUpdateCheck = Date()
            persistConfig(silent: true)
            guard let manifest = result.manifest, result.hasUpdate else {
                otaState = .upToDate(checkedAt: Date())
                if userInitiated { showToast("当前已是最新版本 v\(JNVersion.current)") }
                return
            }
            otaState = .available(manifest)
            if config.gateway.autoUpdate {
                await downloadAndPrepareUpdate(manifest)
            }
        } catch {
            otaState = .failed(error.localizedDescription)
            if userInitiated { showToast(error.localizedDescription, style: .error) }
        }
    }

    func downloadAndPrepareUpdate(_ manifest: OTAManifest) async {
        guard let url = URL(string: manifest.zip.url) else {
            otaState = .failed("OTA 清单中的下载地址无效。")
            return
        }
        otaState = .downloading(progress: 0, version: manifest.version)
        do {
            let zipURL = try await updateService.download(
                zipURL: url, expectedSHA256: manifest.zip.sha256, expectedSize: manifest.zip.size
            ) { [weak self] progress in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .downloading(_, let version) = self.otaState {
                        self.otaState = .downloading(progress: progress, version: version)
                    }
                }
            }
            otaState = .verifying(version: manifest.version)
            let newApp = try updateService.unpackAndValidate(zipURL: zipURL, manifest: manifest)
            installedUpdateApp = newApp
            if config.gateway.autoInstallUpdate {
                await installUpdate(manifest: manifest, newApp: newApp)
            } else {
                otaState = .readyToInstall(manifest, fileURL: newApp)
                showToast("更新 v\(manifest.version) 已下载并通过校验")
            }
        } catch {
            otaState = .failed(error.localizedDescription)
            showToast("更新失败：\(error.localizedDescription)", style: .error)
        }
    }

    func installPreparedUpdate() {
        guard case .readyToInstall(let manifest, let newApp) = otaState else { return }
        Task { await installUpdate(manifest: manifest, newApp: newApp) }
    }

    private func installUpdate(manifest: OTAManifest, newApp: URL) async {
        otaState = .installing(version: manifest.version)
        // Let in-flight requests finish (up to 90 seconds) before replacing the app.
        var waited = 0
        while server.activeConnections > 0 && waited < 180 {
            try? await Task.sleep(nanoseconds: 500_000_000)
            waited += 1
        }
        do {
            server.stop()
            gatewayRunning = false
            try updateService.installAndRelaunch(newApp: newApp)
            showToast("正在重启并升级到 v\(manifest.version)")
            try? await Task.sleep(nanoseconds: 900_000_000)
            NSApp.terminate(nil)
        } catch {
            otaState = .failed(error.localizedDescription)
            showToast("自动安装失败：\(error.localizedDescription)", style: .error)
        }
    }

    func openExternal(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Toast & misc

    func showToast(_ text: String, style: ToastStyle = .success) {
        let message = ToastMessage(text: text, style: style)
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            if self?.toast?.id == message.id { self?.toast = nil }
        }
    }

    func copyToClipboard(_ text: String, label: String = "已复制") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast(label)
    }

    func providerUsage(for provider: Provider) -> ProviderUsage? {
        providerUsage.first { $0.providerID == provider.id || $0.providerName == provider.name }
    }
}

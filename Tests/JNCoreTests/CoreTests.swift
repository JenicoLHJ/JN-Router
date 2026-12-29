import Foundation
import JNCore

final class CoreTests: XCTestCase {
    func testSemverAndModelPatterns() {
        XCTAssertEqual(Semver.compare("1.2.3", "1.2.3"), 0)
        XCTAssertEqual(Semver.compare("1.10.0", "1.9.9"), 1)
        XCTAssertEqual(Semver.compare("2.0.0", "2.0.1"), -1)
        XCTAssertTrue(ModelPattern.matches("gpt-4.1", pattern: "gpt-*"))
        XCTAssertTrue(ModelPattern.matches("claude-sonnet-4-5", pattern: "*"))
        XCTAssertFalse(ModelPattern.matches("claude-sonnet-4-5", pattern: "gpt-*"))
        XCTAssertTrue(ModelPattern.matches("deepseek-chat", pattern: "deepseek-chat"))
        XCTAssertFalse(ModelPattern.matches("deepseek-chatter", pattern: "deepseek-chat"))
    }

    func testCompactNumberFormatting() {
        XCTAssertEqual(JNFormat.compactNumber(0), "0")
        XCTAssertEqual(JNFormat.compactNumber(999), "999")
        XCTAssertEqual(JNFormat.compactNumber(9_999), "9999")
        XCTAssertEqual(JNFormat.compactNumber(10_000), "10.0K")
        XCTAssertEqual(JNFormat.compactNumber(382_500), "382.5K")
        XCTAssertEqual(JNFormat.compactNumber(1_260_000), "1.3M")
    }

    func testAccessTokens() {
        let generated = AccessTokenFactory.generate(name: "  Claude Code  ", expiresAt: Date().addingTimeInterval(3600))
        XCTAssertTrue(generated.secret.hasPrefix("jnr_"))
        XCTAssertEqual(generated.record.name, "Claude Code")
        XCTAssertEqual(generated.record.prefix, String(generated.secret.prefix(12)))
        XCTAssertNotEqual(generated.record.hashHex, generated.secret)
        XCTAssertNotNil(AccessTokenFactory.validate(secret: generated.secret, tokens: [generated.record]))
        XCTAssertNil(AccessTokenFactory.validate(secret: generated.secret + "x", tokens: [generated.record]))

        var expired = generated.record
        expired.expiresAt = Date().addingTimeInterval(-10)
        XCTAssertNil(AccessTokenFactory.validate(secret: generated.secret, tokens: [expired]))

        var revoked = generated.record
        revoked.revokedAt = Date()
        XCTAssertNil(AccessTokenFactory.validate(secret: generated.secret, tokens: [revoked]))
    }

    func testPrivacyRedactionRestoreAndWhitelist() {
        let engine = PrivacyEngine()
        let raw = "key=sk-proj-demo1234567890abcdefghijklmnop mail=alice@example.com tel=13800138000"
        let settings = PrivacySettings(enabled: true, mode: .redact, categories: [.secrets, .email, .phone], whitelist: [])
        var mapping: [String: String] = [:]
        let result = engine.scan(raw, settings: settings, mapping: &mapping)

        XCTAssertEqual(result.findings.count, 3)
        XCTAssertFalse(result.redacted.contains("sk-proj-demo"))
        XCTAssertFalse(result.redacted.contains("alice@example.com"))
        XCTAssertFalse(result.redacted.contains("13800138000"))
        XCTAssertTrue(result.redacted.contains("[[JNR_SECRET_1]]"))
        XCTAssertTrue(result.redacted.contains("[[JNR_EMAIL_1]]"))
        XCTAssertTrue(result.redacted.contains("[[JNR_PHONE_1]]"))
        XCTAssertEqual(engine.restore(result.redacted, mapping: mapping), raw)

        var whitelisted = settings
        whitelisted.whitelist = ["example.com"]
        var mapping2: [String: String] = [:]
        let kept = engine.scan(raw, settings: whitelisted, mapping: &mapping2)
        XCTAssertTrue(kept.redacted.contains("alice@example.com"))
        XCTAssertFalse(kept.findings.contains { $0.category == .email })
        XCTAssertEqual(kept.findings.count, 2)
    }

    func testPrivacyJSONModesAndCustomRules() {
        let engine = PrivacyEngine()
        let object: [String: Any] = [
            "model": "gpt-4.1",
            "messages": [["role": "user", "content": "TICKET-123456 and mail alice@example.com"]]
        ]
        var blockSettings = PrivacySettings(enabled: true, mode: .block, categories: [.email])
        var mapping: [String: String] = [:]
        let blocked = engine.processJSON(object, settings: blockSettings, mapping: &mapping)
        XCTAssertTrue(blocked.blocked)
        XCTAssertEqual(blocked.findings.count, 1)
        let blockedObject = blocked.object as? [String: Any]
        XCTAssertNotNil(blockedObject?["messages"])

        blockSettings.mode = .alert
        var mapping2: [String: String] = [:]
        let alerted = engine.processJSON(object, settings: blockSettings, mapping: &mapping2)
        XCTAssertFalse(alerted.blocked)
        XCTAssertEqual(alerted.findings.count, 1)
        let alertMessages = (alerted.object as? [String: Any])?["messages"] as? [[String: Any]]
        XCTAssertEqual(alertMessages?.first?["content"] as? String, "TICKET-123456 and mail alice@example.com")
        XCTAssertEqual((alerted.object as? [String: Any])?["model"] as? String, "gpt-4.1")

        let redactSettings = PrivacySettings(
            enabled: true,
            mode: .redact,
            categories: [.custom, .email],
            customRules: [CustomPrivacyRule(name: "工单号", pattern: #"TICKET-\d{6}"#)]
        )
        var mapping3: [String: String] = [:]
        let redacted = engine.processJSON(object, settings: redactSettings, mapping: &mapping3)
        let content = (((redacted.object as? [String: Any])?["messages"] as? [[String: Any]])?.first?["content"] as? String) ?? ""
        XCTAssertTrue(content.contains("[[JNR_CUSTOM_1]]"))
        XCTAssertTrue(content.contains("[[JNR_EMAIL_1]]"))
        XCTAssertFalse(content.contains("TICKET-123456"))
        XCTAssertFalse(content.contains("alice@example.com"))
        XCTAssertEqual(engine.restore(content, mapping: mapping3), "TICKET-123456 and mail alice@example.com")
    }

    func testStreamRestorerAcrossChunks() {
        let restorer = PlaceholderStreamRestorer(mapping: ["[[JNR_EMAIL_1]]": "alice@example.com"])
        var output = ""
        output += restorer.feed("Hello [[JNR_EMA")
        output += restorer.feed("IL_1]] and [[JNR_EMAIL_1]] done")
        output += restorer.finish()
        XCTAssertEqual(output, "Hello alice@example.com and alice@example.com done")
    }

    func testStreamRestorerDoesNotSplitPlaceholderAtCut() {
        let restorer = PlaceholderStreamRestorer(mapping: ["[[JNR_EMAIL_1]]": "alice@example.com"])
        let prefix = String(repeating: "a", count: 40)
        let suffix = String(repeating: "b", count: 40)
        // The first feed pushes the emit cursor into the middle of the placeholder.
        var output = restorer.feed(prefix + "[[JNR_EMAIL_1]]" + suffix)
        output += restorer.feed(" and [[JNR_EMAIL_1]]!")
        output += restorer.finish()
        XCTAssertEqual(output, prefix + "alice@example.com" + suffix + " and alice@example.com!")
        XCTAssertFalse(output.contains("[[JNR_"))
    }

    func testConfigStoreRoundTripAndCorruptBackup() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("jnrouter-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let paths = JNPaths(baseDirectory: dir)
        let store = ConfigStore(paths: paths)
        var config = AppConfig()
        config.gateway.port = 9123
        config.gateway.appearance = "dark"
        config.providers = [Provider.make(from: .deepseek)]
        config.privacy.whitelist = ["jnqj.net"]
        try store.save(config)

        let loaded = try ConfigStore(paths: paths).load()
        XCTAssertEqual(loaded, config)

        let attrs = try FileManager.default.attributesOfItem(atPath: paths.configFile.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        try Data("not-json".utf8).write(to: paths.configFile)
        let corrupted = try ConfigStore(paths: paths).load()
        XCTAssertEqual(corrupted.gateway.port, JNVersion.defaultGatewayPort)
        let backups = try FileManager.default.contentsOfDirectory(atPath: paths.backupsDirectory.path)
        XCTAssertTrue(backups.contains { $0.hasPrefix("config-corrupt-") })
    }

    func testDatabaseLogsStatsAndRetention() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("jnrouter-db-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(path: dir.appendingPathComponent("test.sqlite").path)

        let providerID = UUID()
        let newLog = RequestLogRecord(
            timestamp: Date(), requestID: "req_new", endpoint: "/v1/chat/completions", clientProtocol: .openAIChat,
            requestedModel: "gpt-4.1", routedModel: "gpt-4.1", providerID: providerID, providerName: "Mock",
            upstreamProtocol: .openAIChat, statusCode: 200, success: true, latencyMs: 120,
            inputTokens: 100, outputTokens: 50, totalTokens: 150, costUSD: 0.001,
            privacyAction: .redacted, privacyHits: [PrivacyLogHit(category: .email, placeholder: "[[JNR_EMAIL_1]]", ruleName: "电子邮箱地址")],
            attempts: [AttemptRecord(providerName: "Mock", protocolType: .openAIChat, model: "gpt-4.1", statusCode: 200, error: nil, latencyMs: 120, attemptIndex: 1)],
            streamed: false, tokenName: "Test", tokenPrefix: "jnr_testpref"
        )
        let oldLog = RequestLogRecord(
            timestamp: Date().addingTimeInterval(-10 * 86400), requestID: "req_old", endpoint: "/v1/messages", clientProtocol: .anthropic,
            requestedModel: "claude-sonnet-4-5", routedModel: "claude-sonnet-4-5", providerID: providerID, providerName: "Mock",
            upstreamProtocol: .anthropic, statusCode: 500, success: false, latencyMs: 800,
            inputTokens: 0, outputTokens: 0, totalTokens: 0, errorMessage: "boom",
            attempts: [], streamed: true, tokenName: "Test", tokenPrefix: "jnr_testpref"
        )
        try db.insert(newLog)
        try db.insert(oldLog)

        let logs = try db.logs(limit: 10)
        XCTAssertEqual(logs.count, 2)
        XCTAssertEqual(logs.first?.requestID, "req_new")
        XCTAssertEqual(logs.first?.privacyHits.count, 1)
        XCTAssertEqual(logs.first?.attempts.count, 1)

        let stats = try db.stats(days: 7)
        XCTAssertEqual(stats.totalRequests, 2)
        XCTAssertEqual(stats.todayRequests, 1)
        XCTAssertEqual(stats.successRate, 0.5, accuracy: 0.0001)
        XCTAssertEqual(stats.totalTokens, 150)
        XCTAssertEqual(stats.todayTokens, 150)
        XCTAssertEqual(stats.daily.count, 7)

        let usage = try db.providerUsage(days: 30)
        XCTAssertEqual(usage.count, 1)
        XCTAssertEqual(usage.first?.requests, 2)
        XCTAssertEqual(usage.first?.successRate ?? 0, 0.5, accuracy: 0.0001)

        let tokenUsage = try db.tokenUsage()
        XCTAssertEqual(tokenUsage["jnr_testpref"]?.count, 2)
        XCTAssertNotNil(tokenUsage["jnr_testpref"]?.lastUsedAt)

        try db.pruneLogs(olderThanDays: 7)
        XCTAssertEqual(try db.logs(limit: 10).map(\.requestID), ["req_new"])
        try db.clearLogs()
        XCTAssertTrue(try db.logs(limit: 10).isEmpty)
    }
}

import Foundation

public struct PrivacyFinding: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let category: PrivacyCategory
    public let ruleName: String
    public let range: NSRange
    public let value: String
    public let placeholder: String

    public init(id: UUID = UUID(), category: PrivacyCategory, ruleName: String, range: NSRange, value: String, placeholder: String) {
        self.id = id
        self.category = category
        self.ruleName = ruleName
        self.range = range
        self.value = value
        self.placeholder = placeholder
    }
}

public struct PrivacyScanResult: Equatable, Sendable {
    public var original: String
    public var redacted: String
    public var findings: [PrivacyFinding]
    public var mapping: [String: String]

    public init(original: String, redacted: String, findings: [PrivacyFinding], mapping: [String: String]) {
        self.original = original
        self.redacted = redacted
        self.findings = findings
        self.mapping = mapping
    }
}

public struct PrivacyJSONResult: Sendable {
    public var object: Any
    public var findings: [PrivacyFinding]
    public var mapping: [String: String]
    public var blocked: Bool
}

public final class PrivacyEngine {
    public init() {}

    private struct Detector {
        let category: PrivacyCategory
        let name: String
        let pattern: String
        let options: NSRegularExpression.Options
        let validator: ((String) -> Bool)?
    }

    private static let builtInDetectors: [Detector] = [
        Detector(category: .privateKey, name: "PEM 私钥块", pattern: "-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\\s\\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----", options: [], validator: nil),
        Detector(category: .secrets, name: "OpenAI / Anthropic 密钥", pattern: "\\bsk-(?:proj-|ant-)?[A-Za-z0-9_-]{20,}\\b", options: [], validator: nil),
        Detector(category: .secrets, name: "GitHub 令牌", pattern: "\\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}\\b", options: [], validator: nil),
        Detector(category: .secrets, name: "GitHub 细粒度令牌", pattern: "\\bgithub_pat_[A-Za-z0-9_]{30,}\\b", options: [], validator: nil),
        Detector(category: .secrets, name: "AWS Access Key", pattern: "\\b(?:AKIA|ASIA)[0-9A-Z]{16}\\b", options: [], validator: nil),
        Detector(category: .secrets, name: "Google API Key", pattern: "\\bAIza[0-9A-Za-z_-]{35}\\b", options: [], validator: nil),
        Detector(category: .secrets, name: "Slack 令牌", pattern: "\\bxox[baprs]-[A-Za-z0-9-]{10,}\\b", options: [], validator: nil),
        Detector(category: .secrets, name: "Stripe Live Key", pattern: "\\bsk_live_[0-9A-Za-z]{16,}\\b", options: [], validator: nil),
        Detector(category: .secrets, name: "Bearer 凭证", pattern: "(?i)\\bBearer\\s+[A-Za-z0-9._~+/-]{20,}=*", options: [], validator: nil),
        Detector(category: .phone, name: "中国大陆手机号", pattern: "(?<!\\d)1[3-9]\\d{9}(?!\\d)", options: [], validator: nil),
        Detector(category: .idCard, name: "居民身份证号", pattern: "(?<!\\d)[1-9]\\d{5}(?:18|19|20)\\d{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12]\\d|3[01])\\d{3}[0-9Xx](?!\\d)", options: [], validator: validateChineseID),
        Detector(category: .email, name: "电子邮箱地址", pattern: "\\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}\\b", options: [.caseInsensitive], validator: nil)
    ]

    // MARK: Scan & redact

    public func scan(_ text: String, settings: PrivacySettings, mapping: inout [String: String]) -> PrivacyScanResult {
        guard settings.enabled, !text.isEmpty else {
            return PrivacyScanResult(original: text, redacted: text, findings: [], mapping: mapping)
        }
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        var candidates: [(category: PrivacyCategory, rule: String, range: NSRange, value: String)] = []

        for detector in Self.builtInDetectors where settings.categories.contains(detector.category) {
            guard let regex = try? NSRegularExpression(pattern: detector.pattern, options: detector.options) else { continue }
            for match in regex.matches(in: text, options: [], range: fullRange) {
                guard match.range.length > 0, match.range.location != NSNotFound else { continue }
                let value = ns.substring(with: match.range)
                if let validator = detector.validator, !validator(value) { continue }
                if isWhitelisted(value, category: detector.category, whitelist: settings.whitelist) { continue }
                candidates.append((detector.category, detector.name, match.range, value))
            }
        }

        if settings.categories.contains(.custom) {
            for rule in settings.customRules where rule.enabled {
                let trimmed = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let regex = try? NSRegularExpression(pattern: trimmed, options: []) else { continue }
                for match in regex.matches(in: text, options: [], range: fullRange) {
                    guard match.range.length > 0, match.range.location != NSNotFound else { continue }
                    let value = ns.substring(with: match.range)
                    if isWhitelisted(value, category: .custom, whitelist: settings.whitelist) { continue }
                    candidates.append((.custom, rule.name.isEmpty ? "自定义规则" : rule.name, match.range, value))
                }
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.range.location != rhs.range.location { return lhs.range.location < rhs.range.location }
            return lhs.range.length > rhs.range.length
        }

        var accepted: [(category: PrivacyCategory, rule: String, range: NSRange, value: String)] = []
        var cursor = 0
        for candidate in candidates {
            if candidate.range.location < cursor { continue }
            accepted.append(candidate)
            cursor = candidate.range.location + candidate.range.length
        }

        var findings: [PrivacyFinding] = []
        var output = ""
        var lastLocation = 0
        for item in accepted {
            if item.range.location > lastLocation {
                output += ns.substring(with: NSRange(location: lastLocation, length: item.range.location - lastLocation))
            }
            let placeholder = placeholderFor(value: item.value, category: item.category, mapping: &mapping)
            output += placeholder
            findings.append(PrivacyFinding(category: item.category, ruleName: item.rule, range: item.range, value: item.value, placeholder: placeholder))
            lastLocation = item.range.location + item.range.length
        }
        if lastLocation < ns.length {
            output += ns.substring(with: NSRange(location: lastLocation, length: ns.length - lastLocation))
        }
        return PrivacyScanResult(original: text, redacted: output, findings: findings, mapping: mapping)
    }

    private func placeholderFor(value: String, category: PrivacyCategory, mapping: inout [String: String]) -> String {
        let tag = category.placeholderTag
        if let existing = mapping.first(where: { $0.value == value && $0.key.hasPrefix("[[JNR_\(tag)_") })?.key {
            return existing
        }
        var index = 1
        while mapping["[[JNR_\(tag)_\(index)]]"] != nil { index += 1 }
        let placeholder = "[[JNR_\(tag)_\(index)]]"
        mapping[placeholder] = value
        return placeholder
    }

    private func isWhitelisted(_ value: String, category: PrivacyCategory, whitelist: [String]) -> Bool {
        let entries = whitelist.map { $0.trimmed }.filter { !$0.isEmpty }
        guard !entries.isEmpty else { return false }
        let lowered = value.lowercased()
        for entry in entries {
            let item = entry.lowercased()
            if category == .email {
                if item.hasPrefix("@") {
                    if lowered.hasSuffix(item) { return true }
                } else if item.contains("@") {
                    if lowered == item { return true }
                } else if let domain = lowered.split(separator: "@").last, String(domain) == item {
                    return true
                }
            }
            if lowered == item { return true }
        }
        return false
    }

    private static func validateChineseID(_ value: String) -> Bool {
        let chars = Array(value.uppercased())
        guard chars.count == 18 else { return false }
        let weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]
        let checks = ["1", "0", "X", "9", "8", "7", "6", "5", "4", "3", "2"]
        var sum = 0
        for index in 0..<17 {
            guard let digit = Int(String(chars[index])) else { return false }
            sum += digit * weights[index]
        }
        return checks[sum % 11] == String(chars[17])
    }

    // MARK: JSON traversal

    public func processJSON(_ object: Any, settings: PrivacySettings, mapping: inout [String: String]) -> PrivacyJSONResult {
        guard settings.enabled else {
            return PrivacyJSONResult(object: object, findings: [], mapping: mapping, blocked: false)
        }
        var findings: [PrivacyFinding] = []
        let redacting = settings.mode == .redact
        let transformed = transformJSON(object, settings: settings, mapping: &mapping, findings: &findings, redacting: redacting, key: nil)
        return PrivacyJSONResult(object: transformed, findings: findings, mapping: mapping, blocked: settings.mode == .block && !findings.isEmpty)
    }

    private static let structuralKeys: Set<String> = ["model", "role", "type", "object", "tool_call_id", "tool_use_id", "id", "finish_reason", "stop_reason", "index"]

    private func transformJSON(_ value: Any, settings: PrivacySettings, mapping: inout [String: String], findings: inout [PrivacyFinding], redacting: Bool, key: String?) -> Any {
        if let string = value as? String {
            if let key, Self.structuralKeys.contains(key) { return string }
            let result = scan(string, settings: settings, mapping: &mapping)
            if !result.findings.isEmpty {
                findings.append(contentsOf: result.findings)
                return redacting ? result.redacted : string
            }
            return string
        }
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (childKey, childValue) in dictionary {
                result[childKey] = transformJSON(childValue, settings: settings, mapping: &mapping, findings: &findings, redacting: redacting, key: childKey)
            }
            return result
        }
        if let array = value as? [Any] {
            return array.map { transformJSON($0, settings: settings, mapping: &mapping, findings: &findings, redacting: redacting, key: key) }
        }
        return value
    }

    // MARK: Restore

    public func restore(_ text: String, mapping: [String: String]) -> String {
        guard !mapping.isEmpty, text.contains("[[JNR_") else { return text }
        var output = text
        for key in mapping.keys.sorted(by: { $0.count > $1.count }) {
            if let value = mapping[key] {
                output = output.replacingOccurrences(of: key, with: value)
            }
        }
        return output
    }

    public func restoreJSON(_ value: Any, mapping: [String: String]) -> Any {
        guard !mapping.isEmpty else { return value }
        if let string = value as? String { return restore(string, mapping: mapping) }
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, child) in dictionary { result[key] = restoreJSON(child, mapping: mapping) }
            return result
        }
        if let array = value as? [Any] { return array.map { restoreJSON($0, mapping: mapping) } }
        return value
    }

    public func makeStreamRestorer(mapping: [String: String], enabled: Bool) -> PlaceholderStreamRestorer {
        PlaceholderStreamRestorer(mapping: enabled ? mapping : [:])
    }

    public func redactionSummary(findings: [PrivacyFinding]) -> [PrivacyLogHit] {
        var seen = Set<String>()
        var result: [PrivacyLogHit] = []
        for finding in findings {
            let key = finding.category.rawValue + "|" + finding.placeholder + "|" + finding.ruleName
            if seen.insert(key).inserted {
                result.append(PrivacyLogHit(category: finding.category, placeholder: finding.placeholder, ruleName: finding.ruleName))
            }
        }
        return result
    }
}

/// Streaming placeholder restorer that safely handles placeholders split across SSE chunks.
public final class PlaceholderStreamRestorer {
    private let mapping: [String: String]
    private var buffer: String = ""
    private let maxPlaceholderLength: Int

    public init(mapping: [String: String]) {
        self.mapping = mapping
        self.maxPlaceholderLength = mapping.keys.map(\.count).max() ?? 0
    }

    public var isActive: Bool { !mapping.isEmpty }

    /// Replaces any complete placeholders found in a finished text fragment.
    public func restoreCompleted(_ text: String) -> String {
        restore(text)
    }

    public func feed(_ chunk: String) -> String {
        guard isActive else { return chunk }
        buffer += chunk
        let ns = buffer as NSString
        let hold = max(48, maxPlaceholderLength * 2 + 4)
        guard ns.length > hold else { return "" }
        var cut = ns.length - hold
        // Do not cut in the middle of a UTF-16 surrogate pair.
        if cut > 0 {
            let unit = ns.character(at: cut - 1)
            if unit >= 0xD800 && unit <= 0xDBFF { cut -= 1 }
        }
        // If an unterminated placeholder starts before the cut, hold from its start.
        if let start = lastUnterminatedStart(in: ns, before: cut) {
            cut = min(cut, start)
        }
        guard cut > 0 else { return "" }
        let prefix = ns.substring(to: cut)
        buffer = ns.substring(from: cut)
        return restore(prefix)
    }

    public func finish() -> String {
        guard isActive else { return "" }
        let output = restore(buffer)
        buffer = ""
        return output
    }

    private func lastUnterminatedStart(in ns: NSString, before cut: Int) -> Int? {
        let opens = "[["
        let closes = "]]"
        var searchEnd = cut
        while searchEnd > 0 {
            let range = ns.range(of: opens, options: [.backwards], range: NSRange(location: 0, length: searchEnd))
            if range.location == NSNotFound { return nil }
            let tailStart = range.location + range.length
            if tailStart >= cut { return range.location }
            // Only look for the closing marker inside the part we are about to emit.
            // A placeholder whose second half lies beyond `cut` must be held back whole.
            let tailRange = NSRange(location: tailStart, length: cut - tailStart)
            let close = ns.range(of: closes, options: [], range: tailRange)
            if close.location == NSNotFound { return range.location }
            // This placeholder is closed; continue looking before it.
            searchEnd = range.location
        }
        return nil
    }

    private func restore(_ text: String) -> String {
        guard !mapping.isEmpty, text.contains("[[JNR_") else { return text }
        var output = text
        for key in mapping.keys.sorted(by: { $0.count > $1.count }) {
            if let value = mapping[key] { output = output.replacingOccurrences(of: key, with: value) }
        }
        return output
    }
}

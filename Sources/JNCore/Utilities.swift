import Foundation
import CryptoKit

// MARK: - JSON coding

public enum JNCoding {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        // Dates are stored as the exact bit pattern of the reference interval so that
        // config round-trips compare equal even at sub-microsecond precision.
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode("ref:" + String(date.timeIntervalSinceReferenceDate.bitPattern, radix: 16))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: value > 10_000_000_000 ? value / 1000.0 : value)
            }
            let raw = try container.decode(String.self)
            if raw.hasPrefix("ref:"), let bits = UInt64(raw.dropFirst(4), radix: 16) {
                return Date(timeIntervalSinceReferenceDate: Double(bitPattern: bits))
            }
            let withFraction = ISO8601DateFormatter()
            withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = withFraction.date(from: raw) { return date }
            let basic = ISO8601DateFormatter()
            basic.formatOptions = [.withInternetDateTime]
            if let date = basic.date(from: raw) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "无法解析日期：\(raw)")
        }
        return decoder
    }

    public static func prettyString<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value), let string = String(data: data, encoding: .utf8) else { return "" }
        return string
    }
}

// MARK: - Crypto helpers

public enum CryptoUtil {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ string: String) -> String {
        sha256Hex(Data(string.utf8))
    }

    public static func sha256Base64URL(_ string: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(string.utf8))))
    }

    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func randomBytes(_ count: Int) -> Data {
        var data = Data(count: count)
        if count > 0 {
            _ = data.withUnsafeMutableBytes { buffer in
                SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
            }
        }
        return data
    }

    public static func randomToken(bytes: Int = 32) -> String {
        base64URL(randomBytes(bytes))
    }

    public static func randomHex(bytes: Int) -> String {
        randomBytes(bytes).map { String(format: "%02x", $0) }.joined()
    }

    public static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8), b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for index in a.indices { diff |= a[index] ^ b[index] }
        return diff == 0
    }
}

// MARK: - Token generation

public struct GeneratedAccessToken: Sendable {
    public let record: AccessTokenRecord
    public let secret: String
}

public enum AccessTokenFactory {
    public static func generate(name: String, expiresAt: Date? = nil) -> GeneratedAccessToken {
        let raw = "jnr_" + CryptoUtil.randomToken(bytes: 24)
        let prefix = String(raw.prefix(12))
        let record = AccessTokenRecord(name: name.trimmingCharacters(in: .whitespacesAndNewlines), prefix: prefix, hashHex: CryptoUtil.sha256Hex(raw), expiresAt: expiresAt)
        return GeneratedAccessToken(record: record, secret: raw)
    }

    public static func validate(secret: String, tokens: [AccessTokenRecord]) -> AccessTokenRecord? {
        let hash = CryptoUtil.sha256Hex(secret)
        return tokens.first { $0.isActive && $0.hashHex == hash }
    }
}

// MARK: - Model glob matching

public enum ModelPattern {
    public static func matches(_ model: String, pattern: String) -> Bool {
        let pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return false }
        if pattern == "*" { return true }
        if !pattern.contains("*") { return model == pattern }
        let escaped = NSRegularExpression.escapedPattern(for: pattern).replacingOccurrences(of: "\\*", with: ".*")
        let regex = "^" + escaped + "$"
        return model.range(of: regex, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

// MARK: - Semver

public enum Semver {
    public static func compare(_ lhs: String, _ rhs: String) -> Int {
        let a = parse(lhs), b = parse(rhs)
        for index in 0..<3 {
            if a[index] != b[index] { return a[index] > b[index] ? 1 : -1 }
        }
        return 0
    }

    private static func parse(_ value: String) -> [Int] {
        let cleaned = value.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            .split(separator: "-").first.map(String.init) ?? "0"
        let parts = cleaned.split(separator: ".").map { Int($0) ?? 0 }
        return [parts.count > 0 ? parts[0] : 0, parts.count > 1 ? parts[1] : 0, parts.count > 2 ? parts[2] : 0]
    }
}

// MARK: - JSON dictionary helpers

public enum JSONUtil {
    public static func object(from data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    public static func array(_ value: Any?) -> [[String: Any]] {
        (value as? [[String: Any]]) ?? []
    }

    public static func data(from object: Any, pretty: Bool = false) -> Data? {
        guard JSONSerialization.isValidJSONObject(object) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [])
    }

    public static func string(from object: Any) -> String? {
        guard let data = data(from: object), let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }

    public static func prettyString(from data: Data, limit: Int? = nil) -> String? {
        guard let object = object(from: data) else {
            guard let raw = String(data: data, encoding: .utf8) else { return nil }
            return limit.map { String(raw.prefix($0)) } ?? raw
        }
        guard let pretty = JSONUtil.data(from: object, pretty: true), let string = String(data: pretty, encoding: .utf8) else { return nil }
        guard let limit else { return string }
        return String(string.prefix(limit))
    }

    public static func stringValue(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    public static func intValue(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }

    public static func doubleValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    public static func boolValue(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        if let s = value as? String { return ["true", "1", "yes"].contains(s.lowercased()) }
        return nil
    }
}

// MARK: - Formatting

public enum JNFormat {
    public static func currency(_ value: Double) -> String {
        if value == 0 { return "$0.00" }
        if value < 0.01 { return String(format: "$%.4f", value) }
        return String(format: "$%.2f", value)
    }

    public static func compactNumber(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000) }
        if value >= 10_000 { return String(format: "%.1fK", Double(value) / 1_000) }
        return String(value)
    }

    public static func latency(_ ms: Int) -> String {
        if ms >= 1000 { return String(format: "%.1fs", Double(ms) / 1000) }
        return "\(ms) ms"
    }

    public static func relative(_ date: Date, now: Date = Date()) -> String {
        let delta = now.timeIntervalSince(date)
        if delta < 10 { return "刚刚" }
        if delta < 60 { return "\(Int(delta)) 秒前" }
        if delta < 3600 { return "\(Int(delta / 60)) 分钟前" }
        if delta < 86400 { return "\(Int(delta / 3600)) 小时前" }
        return absolute(date)
    }

    public static func absolute(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    public static func full(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    public static func iso8601(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    public static func greeting(for date: Date = Date()) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<11: return "早上好"
        case 11..<14: return "中午好"
        case 14..<18: return "下午好"
        default: return "晚上好"
        }
    }

    public static func dateHeader(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M 月 d 日 · EEEE"
        return formatter.string(from: date)
    }
}

extension String {
    public var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

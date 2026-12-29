import Foundation
import Security

// MARK: - Secret store

public protocol SecretStore: AnyObject {
    func set(_ value: String, for account: String) throws
    func get(_ account: String) throws -> String?
    func delete(_ account: String) throws
}

public final class KeychainStore: SecretStore {
    public let service: String

    public init(service: String = "net.jnqj.router") {
        self.service = service
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    public func set(_ value: String, for account: String) throws {
        let data = Data(value.utf8)
        let query = baseQuery(account: account)
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecSuccess {
            let attributes: [String: Any] = [kSecValueData as String: data]
            let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
            guard updateStatus == errSecSuccess else {
                throw JNError.keychain("无法更新钥匙串项目（\(updateStatus)）")
            }
        } else if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw JNError.keychain("无法写入钥匙串（\(addStatus)）")
            }
        } else {
            throw JNError.keychain("无法读取钥匙串（\(status)）")
        }
    }

    public func get(_ account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw JNError.keychain("无法读取钥匙串（\(status)）")
        }
        return String(data: data, encoding: .utf8)
    }

    public func delete(_ account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw JNError.keychain("无法删除钥匙串项目（\(status)）")
        }
    }
}

public final class MemorySecretStore: SecretStore {
    private var values: [String: String] = [:]
    private let lock = NSLock()

    public init() {}

    public func set(_ value: String, for account: String) throws {
        lock.lock(); defer { lock.unlock() }
        values[account] = value
    }

    public func get(_ account: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[account]
    }

    public func delete(_ account: String) throws {
        lock.lock(); defer { lock.unlock() }
        values.removeValue(forKey: account)
    }
}

// MARK: - App directories & config store

public struct JNPaths: Sendable {
    public let baseDirectory: URL
    public var configFile: URL { baseDirectory.appendingPathComponent("config.json") }
    public var databaseFile: URL { baseDirectory.appendingPathComponent("jnrouter.sqlite") }
    public var updatesDirectory: URL { baseDirectory.appendingPathComponent("updates", isDirectory: true) }
    public var backupsDirectory: URL { baseDirectory.appendingPathComponent("backups", isDirectory: true) }

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    public static func standard() -> JNPaths {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return JNPaths(baseDirectory: appSupport.appendingPathComponent("JN-Router", isDirectory: true))
    }

    public func prepare() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: updatesDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}

public final class ConfigStore {
    public let paths: JNPaths
    private let lock = NSLock()
    private var cached: AppConfig

    public init(paths: JNPaths = .standard()) {
        self.paths = paths
        self.cached = AppConfig()
        self.cached = (try? load()) ?? AppConfig()
    }

    public func current() -> AppConfig {
        lock.lock(); defer { lock.unlock() }
        return cached
    }

    public func load() throws -> AppConfig {
        try paths.prepare()
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.configFile.path) else {
            let config = AppConfig()
            cached = config
            return config
        }
        let data = try Data(contentsOf: paths.configFile)
        do {
            let config = try JNCoding.decoder().decode(AppConfig.self, from: data)
            lock.lock(); cached = config; lock.unlock()
            return config
        } catch {
            let backup = paths.backupsDirectory.appendingPathComponent("config-corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? fm.copyItem(at: paths.configFile, to: backup)
            let fallback = AppConfig()
            lock.lock(); cached = fallback; lock.unlock()
            return fallback
        }
    }

    public func save(_ config: AppConfig) throws {
        try paths.prepare()
        let data = try JNCoding.encoder().encode(config)
        let url = paths.configFile
        try data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        lock.lock(); cached = config; lock.unlock()
    }
}

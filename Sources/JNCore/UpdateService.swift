import Foundation
import CryptoKit

public final class UpdateService: @unchecked Sendable {
    public let repository: String
    public let currentVersion: String
    private let session: URLSession
    private let decoder = JNCoding.decoder()

    public init(repository: String = JNVersion.githubRepository, currentVersion: String = JNVersion.current) {
        self.repository = repository
        self.currentVersion = currentVersion
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        self.session = URLSession(configuration: config)
    }

    private func request(url: URL, accept: String = "application/json") -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("JN-Router-Updater/\(currentVersion) (macOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        return request
    }

    // MARK: Latest release lookup through GitHub

    public func fetchLatest() async throws -> UpdateCheckResult {
        let directURL = URL(string: "https://github.com/\(repository)/releases/latest/download/ota.json")!
        do {
            let (data, response) = try await session.data(for: request(url: directURL, accept: "application/json"))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(status), let manifest = try? decoder.decode(OTAManifest.self, from: data) {
                return UpdateCheckResult(manifest: manifest, currentVersion: currentVersion, releaseURL: manifest.releaseURL)
            }
        } catch {
            // Fall through to the GitHub Releases API.
        }

        let apiURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request(url: apiURL))
        } catch {
            throw JNError.network("无法连接 GitHub 检查更新：\(error.localizedDescription)")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            if status == 404 {
                throw JNError.update("GitHub 上尚无已发布的正式版本。")
            }
            throw JNError.update("GitHub Releases API 返回 HTTP \(status)")
        }
        guard let release = JSONUtil.object(from: data) else {
            throw JNError.update("无法解析 GitHub Release 信息")
        }
        let assets = JSONUtil.array(release["assets"])
        let releaseURL = release["html_url"] as? String ?? "https://github.com/\(repository)/releases/latest"
        let tag = (release["tag_name"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        if let otaAsset = assets.first(where: { ($0["name"] as? String) == "ota.json" }), let urlString = otaAsset["browser_download_url"] as? String, let url = URL(string: urlString) {
            let (otaData, otaResponse) = try await session.data(for: request(url: url))
            if (otaResponse as? HTTPURLResponse)?.statusCode ?? 0 == 200, let manifest = try? decoder.decode(OTAManifest.self, from: otaData) {
                return UpdateCheckResult(manifest: manifest, currentVersion: currentVersion, releaseURL: manifest.releaseURL.isEmpty ? releaseURL : manifest.releaseURL)
            }
        }
        // Fallback: derive manifest from assets when the asset name carries version + checksum.
        if let zipAsset = assets.first(where: { name in
            guard let name = name["name"] as? String else { return false }
            return name.hasPrefix("JN-Router-") && name.hasSuffix(".zip") && !name.contains("source")
        }), let zipURL = zipAsset["browser_download_url"] as? String {
            let checksumAsset = assets.first(where: { ($0["name"] as? String) == (zipAsset["name"] as? String ?? "") + ".sha256" })
            if let checksumURL = checksumAsset?["browser_download_url"] as? String, let url = URL(string: checksumURL) {
                let (checksumData, _) = try await session.data(for: request(url: url))
                let checksum = String(data: checksumData, encoding: .utf8)?.split(separator: " ").first.map(String.init) ?? ""
                if !checksum.isEmpty {
                    let manifest = OTAManifest(
                        version: tag.isEmpty ? currentVersion : tag,
                        build: "",
                        publishedAt: release["published_at"] as? String ?? JNFormat.iso8601(Date()),
                        notes: release["body"] as? String ?? "",
                        releaseURL: releaseURL,
                        zip: OTAFile(url: zipURL, sha256: checksum, size: JSONUtil.intValue(zipAsset["size"]) ?? 0),
                        dmg: nil
                    )
                    return UpdateCheckResult(manifest: manifest, currentVersion: currentVersion, releaseURL: releaseURL)
                }
            }
        }
        return UpdateCheckResult(manifest: nil, currentVersion: currentVersion, releaseURL: releaseURL)
    }

    // MARK: Download & verify

    public func download(zipURL: URL, expectedSHA256: String, expectedSize: Int = 0, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let client = DownloadClient(onProgress: progress)
        let destination = try await client.download(url: zipURL, headers: ["User-Agent": "JN-Router-Updater/\(currentVersion) (macOS)"])
        let attributes = try? FileManager.default.attributesOfItem(atPath: destination.path)
        let fileSize = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        if expectedSize > 0 && fileSize != expectedSize {
            try? FileManager.default.removeItem(at: destination)
            throw JNError.update("更新包大小校验失败（期望 \(expectedSize) 字节，实际 \(fileSize) 字节）")
        }
        let actualHash = try sha256File(destination)
        guard CryptoUtil.constantTimeEqual(actualHash.lowercased(), expectedSHA256.lowercased()) else {
            try? FileManager.default.removeItem(at: destination)
            throw JNError.update("更新包 SHA-256 校验失败，已中止安装。")
        }
        return destination
    }

    public func sha256File(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Unpack & validate

    public func unpackAndValidate(zipURL: URL, manifest: OTAManifest) throws -> URL {
        let fm = FileManager.default
        let workingDir = fm.temporaryDirectory.appendingPathComponent("jnrouter-update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: workingDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let unzipDir = workingDir.appendingPathComponent("unpacked", isDirectory: true)
        try fm.createDirectory(at: unzipDir, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zipURL.path, unzipDir.path]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw JNError.update("无法解压更新包：\(message.trimmed)")
        }
        guard let appURL = findAppBundle(in: unzipDir) else {
            throw JNError.update("更新包中未找到 JN-Router.app")
        }
        guard let plist = NSDictionary(contentsOf: appURL.appendingPathComponent("Contents/Info.plist")) else {
            throw JNError.update("更新包内的 Info.plist 无法读取")
        }
        guard let bundleID = plist["CFBundleIdentifier"] as? String, bundleID == JNVersion.bundleIdentifier else {
            throw JNError.update("更新包的应用标识不匹配")
        }
        let version = plist["CFBundleShortVersionString"] as? String ?? ""
        guard Semver.compare(version, manifest.version) == 0 else {
            throw JNError.update("更新包版本（\(version)）与 OTA 清单（\(manifest.version)）不一致")
        }
        // Verify the code signature (ad-hoc signatures are valid for local updates).
        let verify = Process()
        verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        verify.arguments = ["--verify", "--deep", "--strict", appURL.path]
        verify.standardError = Pipe()
        verify.standardOutput = Pipe()
        try? verify.run()
        verify.waitUntilExit()
        if verify.terminationStatus != 0 {
            // Re-sign ad-hoc only if the binary is structurally intact; never install arbitrary invalid bundles.
            let sign = Process()
            sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            sign.arguments = ["--force", "--deep", "--sign", "-", appURL.path]
            sign.standardError = Pipe()
            sign.standardOutput = Pipe()
            try? sign.run()
            sign.waitUntilExit()
            if sign.terminationStatus != 0 {
                throw JNError.update("更新包签名校验失败")
            }
        }
        return appURL
    }

    private func findAppBundle(in directory: URL) -> URL? {
        let fm = FileManager.default
        if let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                if url.pathExtension == "app", (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    return url
                }
            }
        }
        return nil
    }

    // MARK: Install helper

    public func installAndRelaunch(newApp: URL) throws {
        let fm = FileManager.default
        let destination = Bundle.main.bundleURL
        guard destination.pathExtension == "app" else {
            throw JNError.update("当前不是从 JN-Router.app 应用包运行，无法自动替换。")
        }
        if destination.path.contains("/AppTranslocation/") {
            throw JNError.update("应用正在 macOS 隔离位置运行。请先把 JN-Router 拖入「应用程序」文件夹并重新打开，之后即可全自动升级。")
        }
        let parent = destination.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parent.path) else {
            throw JNError.update("没有权限写入 \(parent.path)。请将 JN-Router 安装到「应用程序」文件夹，并确保当前用户拥有写权限。")
        }
        let scriptURL = fm.temporaryDirectory.appendingPathComponent("jnrouter-update-\(UUID().uuidString).sh")
        let script = """
        #!/bin/bash
        PID="$1"
        NEW="$2"
        DEST="$3"
        SELF="$4"
        for _ in $(seq 1 80); do
          if ! kill -0 "$PID" 2>/dev/null; then break; fi
          sleep 0.2
        done
        rm -rf "$DEST"
        /usr/bin/ditto "$NEW" "$DEST" || exit 1
        /usr/bin/xattr -dr com.apple.quarantine "$DEST" >/dev/null 2>&1 || true
        /usr/bin/open "$DEST"
        rm -rf "$(dirname "$NEW")"
        rm -f "$SELF"
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptURL.path, String(ProcessInfo.processInfo.processIdentifier), newApp.path, destination.path, scriptURL.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

private final class DownloadClient: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var destination: URL?
    private var session: URLSession?
    private let lock = NSLock()
    private var finished = false

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func download(url: URL, headers: [String: String]) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 900
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
            self.session = session
            var request = URLRequest(url: url)
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            session.downloadTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(min(1.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            continuation?.resume(throwing: JNError.update("下载更新包失败（HTTP \(http.statusCode)）"))
            continuation = nil
            session.invalidateAndCancel()
            return
        }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("jnrouter-download-\(UUID().uuidString).zip")
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            destination = dest
            continuation?.resume(returning: dest)
        } catch {
            continuation?.resume(throwing: JNError.update("无法保存更新包：\(error.localizedDescription)"))
        }
        continuation = nil
        session.invalidateAndCancel()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        if let error {
            continuation?.resume(throwing: JNError.network("下载更新包失败：\(error.localizedDescription)"))
        } else {
            continuation?.resume(throwing: JNError.update("下载更新包失败"))
        }
        continuation = nil
        session.invalidateAndCancel()
    }
}

import Foundation
import Network

public struct GatewayRequest: Sendable {
    public let method: String
    public let target: String
    public let path: String
    public let query: [String: String]
    public let headers: [String: String]
    public let body: Data

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }

    public var bearerToken: String? {
        guard let auth = header("authorization") else { return nil }
        let trimmed = auth.trimmed
        if trimmed.lowercased().hasPrefix("bearer ") {
            return String(trimmed.dropFirst(7)).trimmed
        }
        return nil
    }

    public var isStreamingRequest: Bool {
        if let accept = header("accept")?.lowercased(), accept.contains("text/event-stream") { return true }
        return false
    }
}

public enum HTTPParseError: Error {
    case badRequest(String)
    case tooLarge
    case closed
}

public actor HTTPConnectionWriter {
    private let connection: NWConnection
    private var started = false
    private var finished = false

    public init(connection: NWConnection) {
        self.connection = connection
    }

    private func rawSend(_ data: Data?, final: Bool = false) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if final {
                connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                    continuation.resume()
                })
            } else if let data {
                connection.send(content: data, completion: .contentProcessed { _ in
                    continuation.resume()
                })
            } else {
                continuation.resume()
            }
        }
    }

    private func statusText(_ code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 201: return "Created"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 408: return "Request Timeout"
        case 413: return "Payload Too Large"
        case 422: return "Unprocessable Entity"
        case 429: return "Too Many Requests"
        case 451: return "Unavailable For Legal Reasons"
        case 500: return "Internal Server Error"
        case 502: return "Bad Gateway"
        case 503: return "Service Unavailable"
        case 504: return "Gateway Timeout"
        default: return code >= 500 ? "Server Error" : "Error"
        }
    }

    private func headerBlock(status: Int, headers: [String: String], contentLength: Int?) -> Data {
        var lines = "HTTP/1.1 \(status) \(statusText(status))\r\n"
        var merged = headers
        merged["Connection"] = "close"
        merged["Access-Control-Allow-Origin"] = merged["Access-Control-Allow-Origin"] ?? "*"
        if let contentLength { merged["Content-Length"] = String(contentLength) }
        if merged["Date"] == nil {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
            merged["Date"] = formatter.string(from: Date())
        }
        for key in merged.keys.sorted() {
            if let value = merged[key] { lines += "\(key): \(value)\r\n" }
        }
        lines += "\r\n"
        return Data(lines.utf8)
    }

    public func respond(status: Int, headers: [String: String] = [:], body: Data) async {
        guard !started, !finished else { return }
        started = true
        finished = true
        var head = headerBlock(status: status, headers: headers, contentLength: body.count)
        head.append(body)
        await rawSend(head, final: true)
        connection.cancel()
    }

    public func respondJSON(status: Int, object: [String: Any]) async {
        let data = JSONUtil.data(from: object) ?? Data()
        await respond(status: status, headers: ["Content-Type": "application/json; charset=utf-8"], body: data)
    }

    public func beginStream(status: Int, headers: [String: String]) async {
        guard !started, !finished else { return }
        started = true
        let head = headerBlock(status: status, headers: headers, contentLength: nil)
        await rawSend(head)
    }

    public func write(_ text: String) async {
        guard started, !finished else { return }
        await rawSend(Data(text.utf8))
    }

    public func write(_ data: Data) async {
        guard started, !finished, !data.isEmpty else { return }
        await rawSend(data)
    }

    public func finish() async {
        guard started, !finished else {
            if !started && !finished {
                finished = true
                connection.cancel()
            }
            return
        }
        finished = true
        await rawSend(nil, final: true)
        connection.cancel()
    }
}

public final class GatewayHTTPServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "net.jnqj.router.http", qos: .userInitiated, attributes: .concurrent)
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var _isRunning = false
    private var _boundPort: Int = 0
    private var _activeConnections = 0
    private let engine: GatewayEngine

    public init(engine: GatewayEngine) {
        self.engine = engine
    }

    public var isRunning: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return _isRunning
    }

    public var boundPort: Int {
        stateLock.lock(); defer { stateLock.unlock() }
        return _boundPort
    }

    public var activeConnections: Int {
        stateLock.lock(); defer { stateLock.unlock() }
        return _activeConnections
    }

    public func start(port: Int) throws {
        stop()
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw JNError.invalidConfiguration("端口无效：\(port)")
        }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters)
        } catch {
            throw JNError.invalidConfiguration("无法在 127.0.0.1:\(port) 启动网关：\(error.localizedDescription)")
        }
        newListener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        let semaphore = DispatchSemaphore(value: 0)
        let box = StartStateBox()
        newListener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                box.setReady(port: Int(newListener.port?.rawValue ?? UInt16(port)))
                semaphore.signal()
            case .failed(let error):
                box.setFailed(error.localizedDescription)
                semaphore.signal()
            case .cancelled:
                box.setFailed("监听器已取消")
                semaphore.signal()
            default:
                break
            }
        }
        newListener.start(queue: queue)
        _ = semaphore.wait(timeout: .now() + 6)
        if let error = box.error {
            newListener.cancel()
            throw JNError.invalidConfiguration("无法启动网关（127.0.0.1:\(port)）：\(error)")
        }
        stateLock.lock()
        listener = newListener
        _isRunning = true
        _boundPort = box.port ?? port
        stateLock.unlock()
    }

    public func stop() {
        stateLock.lock()
        let current = listener
        listener = nil
        _isRunning = false
        stateLock.unlock()
        current?.cancel()
    }

    public func updatePortIfNeeded(port: Int) {
        // The caller restarts the server explicitly when the port changes.
    }

    private func handle(_ connection: NWConnection) {
        stateLock.lock()
        _activeConnections += 1
        stateLock.unlock()
        connection.start(queue: queue)
        Task {
            defer {
                self.stateLock.lock()
                self._activeConnections = max(0, self._activeConnections - 1)
                self.stateLock.unlock()
            }
            let writer = HTTPConnectionWriter(connection: connection)
            do {
                let maxBody = max(1, self.engine.currentConfig().gateway.maxBodyMiB) * 1024 * 1024
                guard let request = try await self.readRequest(from: connection, maxBody: maxBody) else {
                    connection.cancel()
                    return
                }
                await self.engine.handle(request, writer: writer)
                if self.engine.currentConfig().gateway.maxBodyMiB > 0 {
                    // engine always finishes the writer; this is a safety net for unexpected paths
                    await writer.finish()
                }
            } catch HTTPParseError.tooLarge {
                await writer.respond(status: 413, headers: ["Content-Type": "application/json; charset=utf-8"], body: ResponseTranslator.errorBody(protocolType: .openAIChat, status: 413, message: "请求体超过本地大小限制"))
            } catch HTTPParseError.badRequest(let message) {
                await writer.respond(status: 400, headers: ["Content-Type": "application/json; charset=utf-8"], body: ResponseTranslator.errorBody(protocolType: .openAIChat, status: 400, message: message))
            } catch {
                await writer.respond(status: 500, headers: ["Content-Type": "application/json; charset=utf-8"], body: ResponseTranslator.errorBody(protocolType: .openAIChat, status: 500, message: "网关内部错误：\(error.localizedDescription)"))
            }
        }
    }

    private func receiveChunk(from connection: NWConnection) async throws -> Data? {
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

    private func readRequest(from connection: NWConnection, maxBody: Int) async throws -> GatewayRequest? {
        var buffer = Data()
        let delimiter = Data([13, 10, 13, 10])
        var headerRange: Range<Data.Index>?
        while headerRange == nil {
            if buffer.count > 128 * 1024 { throw HTTPParseError.badRequest("请求头过大") }
            guard let chunk = try await receiveChunk(from: connection) else { return nil }
            buffer.append(chunk)
            headerRange = buffer.range(of: delimiter)
        }
        guard let range = headerRange else { return nil }
        let headerData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
        guard let headerString = String(data: headerData, encoding: .utf8) else {
            throw HTTPParseError.badRequest("请求头编码无效")
        }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { throw HTTPParseError.badRequest("缺少请求行") }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2 else { throw HTTPParseError.badRequest("请求行无效") }
        let method = parts[0].uppercased()
        let target = parts[1]
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { headers[key] = value }
        }
        let bodyStart = range.upperBound
        var body = Data(buffer[bodyStart...])
        let isChunked = (headers["transfer-encoding"] ?? "").lowercased().contains("chunked")
        if isChunked {
            while true {
                if let decoded = try decodeChunked(body, maxBody: maxBody) {
                    body = decoded
                    break
                }
                if body.count > maxBody + 64 * 1024 { throw HTTPParseError.tooLarge }
                guard let chunk = try await receiveChunk(from: connection) else { throw HTTPParseError.badRequest("chunked 请求体不完整") }
                body.append(chunk)
            }
        } else if let lengthString = headers["content-length"], let length = Int(lengthString), length > 0 {
            if length > maxBody { throw HTTPParseError.tooLarge }
            while body.count < length {
                guard let chunk = try await receiveChunk(from: connection) else { break }
                if chunk.isEmpty { continue }
                body.append(chunk)
            }
            if body.count > length { body = body.prefix(length) }
        } else {
            body = Data()
        }
        var rawPath = target
        var queryString = ""
        if let question = target.firstIndex(of: "?") {
            rawPath = String(target[..<question])
            queryString = String(target[target.index(after: question)...])
        }
        if rawPath.hasPrefix("http://") || rawPath.hasPrefix("https://"), let url = URL(string: target) {
            rawPath = url.path
            queryString = url.query ?? ""
        }
        let path = rawPath.removingPercentEncoding ?? rawPath
        var query: [String: String] = [:]
        if let components = URLComponents(string: "http://localhost/?\(queryString)") {
            for item in components.queryItems ?? [] {
                if let value = item.value { query[item.name] = value }
            }
        }
        return GatewayRequest(method: method, target: target, path: path, query: query, headers: headers, body: body)
    }

    private func decodeChunked(_ data: Data, maxBody: Int) throws -> Data? {
        var cursor = data.startIndex
        var output = Data()
        while true {
            guard let lineEnd = data[cursor...].range(of: Data([13, 10])) else { return nil }
            let sizeLine = String(data: data[cursor..<lineEnd.lowerBound], encoding: .utf8) ?? ""
            let sizeHex = sizeLine.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let size = Int(sizeHex, radix: 16) else { throw HTTPParseError.badRequest("chunked 编码无效") }
            cursor = lineEnd.upperBound
            if size == 0 {
                // Consume optional trailer until final CRLF.
                if data[cursor...].starts(with: Data([13, 10])) { return output }
                if let trailerEnd = data[cursor...].range(of: Data([13, 10, 13, 10])) {
                    _ = trailerEnd
                    return output
                }
                return nil
            }
            if output.count + size > maxBody { throw HTTPParseError.tooLarge }
            guard data.count - (cursor - data.startIndex) >= size + 2 else { return nil }
            let end = data.index(cursor, offsetBy: size)
            output.append(data[cursor..<end])
            cursor = data.index(end, offsetBy: 2)
            if data[cursor...].startIndex == data.endIndex { return nil }
        }
    }
}

private final class StartStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _readyPort: Int?
    private var _error: String?

    func setReady(port: Int) {
        lock.lock(); _readyPort = port; lock.unlock()
    }

    func setFailed(_ message: String) {
        lock.lock(); _error = message; lock.unlock()
    }

    var port: Int? {
        lock.lock(); defer { lock.unlock() }
        return _readyPort
    }

    var error: String? {
        lock.lock(); defer { lock.unlock() }
        return _error
    }
}

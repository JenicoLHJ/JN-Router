import Foundation

public enum ResponseTranslator {
    // MARK: Parse upstream non-stream responses

    public static func parseUpstreamResponse(protocolType: UpstreamProtocol, data: Data, fallbackModel: String) throws -> CanonicalResponse {
        guard let object = JSONUtil.object(from: data) else {
            throw JNError.upstream(status: 502, message: "上游返回了无法解析的响应", body: String(data: data, encoding: .utf8))
        }
        switch protocolType {
        case .openAIChat: return try parseChatResponse(object, fallbackModel: fallbackModel)
        case .anthropic: return try parseAnthropicResponse(object, fallbackModel: fallbackModel)
        case .gemini: return try parseGeminiResponse(object, fallbackModel: fallbackModel)
        case .openAIResponses: return try parseResponsesResponse(object, fallbackModel: fallbackModel)
        }
    }

    private static func parseChatResponse(_ object: [String: Any], fallbackModel: String) throws -> CanonicalResponse {
        if let error = object["error"] as? [String: Any] {
            throw JNError.upstream(status: 502, message: error["message"] as? String ?? "上游返回错误", body: nil)
        }
        let choices = JSONUtil.array(object["choices"])
        let first = choices.first ?? [:]
        let message = first["message"] as? [String: Any] ?? [:]
        var text = ""
        if let s = message["content"] as? String { text = s }
        else if let parts = message["content"] as? [[String: Any]] {
            text = parts.compactMap { $0["text"] as? String }.joined()
        }
        let thinking = message["reasoning_content"] as? String ?? message["reasoning"] as? String ?? ""
        var calls: [CanonicalToolCall] = []
        for raw in JSONUtil.array(message["tool_calls"]) {
            let function = raw["function"] as? [String: Any] ?? [:]
            let id = raw["id"] as? String ?? "call_" + UUID().uuidString.prefix(8)
            let name = function["name"] as? String ?? ""
            let args = function["arguments"] as? String ?? "{}"
            if !name.isEmpty { calls.append(CanonicalToolCall(id: id, name: name, argumentsJSON: args)) }
        }
        let usageObject = object["usage"] as? [String: Any] ?? [:]
        let usage = CanonicalUsage(inputTokens: JSONUtil.intValue(usageObject["prompt_tokens"]) ?? 0, outputTokens: JSONUtil.intValue(usageObject["completion_tokens"]) ?? 0)
        return CanonicalResponse(
            id: object["id"] as? String ?? "chatcmpl-" + UUID().uuidString.prefix(12),
            model: object["model"] as? String ?? fallbackModel,
            text: text,
            thinking: thinking,
            toolCalls: calls,
            finishReason: FinishReason.fromOpenAI(first["finish_reason"] as? String),
            usage: usage
        )
    }

    private static func parseAnthropicResponse(_ object: [String: Any], fallbackModel: String) throws -> CanonicalResponse {
        if object["type"] as? String == "error", let error = object["error"] as? [String: Any] {
            throw JNError.upstream(status: 502, message: error["message"] as? String ?? "Anthropic 返回错误", body: nil)
        }
        var texts: [String] = []
        var thinking: [String] = []
        var calls: [CanonicalToolCall] = []
        for block in JSONUtil.array(object["content"]) {
            switch block["type"] as? String ?? "" {
            case "text": if let t = block["text"] as? String { texts.append(t) }
            case "thinking": if let t = block["thinking"] as? String { thinking.append(t) }
            case "tool_use":
                let id = block["id"] as? String ?? "call_" + UUID().uuidString.prefix(8)
                let name = block["name"] as? String ?? ""
                let args = JSONUtil.string(from: block["input"] ?? [String: Any]()) ?? "{}"
                calls.append(CanonicalToolCall(id: id, name: name, argumentsJSON: args))
            default: break
            }
        }
        let usageObject = object["usage"] as? [String: Any] ?? [:]
        let usage = CanonicalUsage(inputTokens: JSONUtil.intValue(usageObject["input_tokens"]) ?? 0, outputTokens: JSONUtil.intValue(usageObject["output_tokens"]) ?? 0)
        return CanonicalResponse(
            id: object["id"] as? String ?? "msg_" + UUID().uuidString.prefix(12),
            model: object["model"] as? String ?? fallbackModel,
            text: texts.joined(),
            thinking: thinking.joined(),
            toolCalls: calls,
            finishReason: FinishReason.fromAnthropic(object["stop_reason"] as? String),
            usage: usage
        )
    }

    private static func parseGeminiResponse(_ object: [String: Any], fallbackModel: String) throws -> CanonicalResponse {
        if let error = object["error"] as? [String: Any] {
            throw JNError.upstream(status: 502, message: error["message"] as? String ?? "Gemini 返回错误", body: nil)
        }
        let candidate = JSONUtil.array(object["candidates"]).first ?? [:]
        let content = candidate["content"] as? [String: Any] ?? [:]
        var texts: [String] = []
        var calls: [CanonicalToolCall] = []
        for part in JSONUtil.array(content["parts"]) {
            if let text = part["text"] as? String, !(JSONUtil.boolValue(part["thought"]) ?? false) { texts.append(text) }
            if let call = part["functionCall"] as? [String: Any] ?? part["function_call"] as? [String: Any] {
                let name = call["name"] as? String ?? ""
                let args = JSONUtil.string(from: call["args"] ?? [String: Any]()) ?? "{}"
                calls.append(CanonicalToolCall(id: "call_" + UUID().uuidString.prefix(8), name: name, argumentsJSON: args))
            }
        }
        let usageObject = object["usageMetadata"] as? [String: Any] ?? [:]
        let usage = CanonicalUsage(inputTokens: JSONUtil.intValue(usageObject["promptTokenCount"]) ?? 0, outputTokens: JSONUtil.intValue(usageObject["candidatesTokenCount"]) ?? 0)
        var finish = FinishReason.fromGemini(candidate["finishReason"] as? String)
        if finish == "stop" && !calls.isEmpty { finish = "tool_calls" }
        return CanonicalResponse(
            id: object["responseId"] as? String ?? "resp_" + UUID().uuidString.prefix(12),
            model: object["modelVersion"] as? String ?? fallbackModel,
            text: texts.joined(),
            toolCalls: calls,
            finishReason: finish,
            usage: usage
        )
    }

    private static func parseResponsesResponse(_ object: [String: Any], fallbackModel: String) throws -> CanonicalResponse {
        if let error = object["error"] as? [String: Any] {
            throw JNError.upstream(status: 502, message: error["message"] as? String ?? "Responses 返回错误", body: nil)
        }
        var texts: [String] = []
        var calls: [CanonicalToolCall] = []
        for item in JSONUtil.array(object["output"]) {
            switch item["type"] as? String ?? "" {
            case "message":
                for part in JSONUtil.array(item["content"]) {
                    if let text = part["text"] as? String { texts.append(text) }
                }
            case "function_call":
                calls.append(CanonicalToolCall(id: item["call_id"] as? String ?? item["id"] as? String ?? "call", name: item["name"] as? String ?? "", argumentsJSON: item["arguments"] as? String ?? "{}"))
            default: break
            }
        }
        let usageObject = object["usage"] as? [String: Any] ?? [:]
        let usage = CanonicalUsage(inputTokens: JSONUtil.intValue(usageObject["input_tokens"]) ?? 0, outputTokens: JSONUtil.intValue(usageObject["output_tokens"]) ?? 0)
        return CanonicalResponse(
            id: object["id"] as? String ?? "resp_" + UUID().uuidString.prefix(12),
            model: object["model"] as? String ?? fallbackModel,
            text: texts.joined(),
            toolCalls: calls,
            finishReason: calls.isEmpty ? "stop" : "tool_calls",
            usage: usage
        )
    }

    // MARK: Render client non-stream responses

    public static func renderClientResponse(protocolType: UpstreamProtocol, response: CanonicalResponse, requestedModel: String) throws -> Data {
        let object: [String: Any]
        switch protocolType {
        case .openAIChat: object = renderChat(response, model: requestedModel)
        case .anthropic: object = renderAnthropic(response, model: requestedModel)
        case .gemini: object = renderGemini(response, model: requestedModel)
        case .openAIResponses: object = renderResponses(response, model: requestedModel)
        }
        guard let data = JSONUtil.data(from: object) else { throw JNError.badRequest("无法编码响应") }
        return data
    }

    private static func renderChat(_ response: CanonicalResponse, model: String) -> [String: Any] {
        var message: [String: Any] = ["role": "assistant"]
        if !response.toolCalls.isEmpty {
            message["content"] = response.text.isEmpty ? NSNull() : response.text
            message["tool_calls"] = response.toolCalls.map { call -> [String: Any] in
                ["id": call.id, "type": "function", "function": ["name": call.name, "arguments": call.argumentsJSON]]
            }
        } else {
            message["content"] = response.text
        }
        if !response.thinking.isEmpty { message["reasoning_content"] = response.thinking }
        return [
            "id": response.id.hasPrefix("chatcmpl-") ? response.id : "chatcmpl-" + response.id.replacingOccurrences(of: " ", with: ""),
            "object": "chat.completion",
            "created": Int(Date().timeIntervalSince1970),
            "model": model,
            "choices": [[
                "index": 0,
                "message": message,
                "finish_reason": FinishReason.toOpenAI(response.finishReason)
            ]],
            "usage": [
                "prompt_tokens": response.usage.inputTokens,
                "completion_tokens": response.usage.outputTokens,
                "total_tokens": response.usage.totalTokens
            ]
        ]
    }

    private static func renderAnthropic(_ response: CanonicalResponse, model: String) -> [String: Any] {
        var content: [[String: Any]] = []
        for call in response.toolCalls {
            var input: Any = [String: Any]()
            if let data = call.argumentsJSON.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) { input = object }
            content.append(["type": "tool_use", "id": call.id, "name": call.name, "input": input])
        }
        if !response.text.isEmpty || content.isEmpty {
            content.insert(["type": "text", "text": response.text], at: 0)
        }
        var stopReason = FinishReason.toAnthropic(response.finishReason)
        if !response.toolCalls.isEmpty { stopReason = "tool_use" }
        return [
            "id": response.id.hasPrefix("msg_") ? response.id : "msg_" + response.id.replacingOccurrences(of: " ", with: ""),
            "type": "message",
            "role": "assistant",
            "model": model,
            "content": content,
            "stop_reason": stopReason,
            "stop_sequence": NSNull(),
            "usage": ["input_tokens": response.usage.inputTokens, "output_tokens": response.usage.outputTokens]
        ]
    }

    private static func renderGemini(_ response: CanonicalResponse, model: String) -> [String: Any] {
        var parts: [[String: Any]] = []
        if !response.text.isEmpty || response.toolCalls.isEmpty { parts.append(["text": response.text]) }
        for call in response.toolCalls {
            parts.append(["functionCall": ["name": call.name, "args": call.argumentsObject]])
        }
        var finish = FinishReason.toGemini(response.finishReason)
        if !response.toolCalls.isEmpty { finish = "STOP" }
        return [
            "candidates": [[
                "content": ["role": "model", "parts": parts],
                "finishReason": finish,
                "index": 0
            ]],
            "usageMetadata": [
                "promptTokenCount": response.usage.inputTokens,
                "candidatesTokenCount": response.usage.outputTokens,
                "totalTokenCount": response.usage.totalTokens
            ],
            "modelVersion": model,
            "responseId": response.id
        ]
    }

    private static func renderResponses(_ response: CanonicalResponse, model: String) -> [String: Any] {
        var output: [[String: Any]] = []
        let messageID = "msg_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20)
        if !response.text.isEmpty || response.toolCalls.isEmpty {
            output.append([
                "id": messageID,
                "type": "message",
                "status": "completed",
                "role": "assistant",
                "content": [["type": "output_text", "text": response.text, "annotations": []]]
            ])
        }
        for (index, call) in response.toolCalls.enumerated() {
            output.append([
                "id": "fc_" + UUID().uuidString.prefix(16),
                "type": "function_call",
                "status": "completed",
                "call_id": call.id,
                "name": call.name,
                "arguments": call.argumentsJSON,
                "index": index
            ])
        }
        return [
            "id": response.id.hasPrefix("resp_") ? response.id : "resp_" + UUID().uuidString.replacingOccurrences(of: "-", with: ""),
            "object": "response",
            "created_at": Int(Date().timeIntervalSince1970),
            "status": "completed",
            "model": model,
            "output": output,
            "output_text": response.text,
            "usage": [
                "input_tokens": response.usage.inputTokens,
                "output_tokens": response.usage.outputTokens,
                "total_tokens": response.usage.totalTokens
            ],
            "error": NSNull(),
            "incomplete_details": NSNull()
        ]
    }

    // MARK: Error rendering

    public static func errorBody(protocolType: UpstreamProtocol, status: Int, message: String, code: String? = nil) -> Data {
        let type = errorType(status: status)
        let object: [String: Any]
        switch protocolType {
        case .anthropic:
            object = ["type": "error", "error": ["type": type, "message": message]]
        case .gemini:
            object = ["error": ["code": status, "message": message, "status": geminiStatus(status), "details": []]]
        default:
            var error: [String: Any] = ["message": message, "type": type]
            if let code { error["code"] = code }
            object = ["error": error]
        }
        return JSONUtil.data(from: object) ?? Data("{\"error\":{\"message\":\"error\"}}".utf8)
    }

    public static func errorType(status: Int) -> String {
        switch status {
        case 400: return "invalid_request_error"
        case 401: return "authentication_error"
        case 403: return "permission_error"
        case 404: return "not_found_error"
        case 429: return "rate_limit_error"
        case 451: return "privacy_blocked"
        case 503: return "overloaded_error"
        default: return status >= 500 ? "api_error" : "invalid_request_error"
        }
    }

    private static func geminiStatus(_ status: Int) -> String {
        switch status {
        case 400: return "INVALID_ARGUMENT"
        case 401: return "UNAUTHENTICATED"
        case 403: return "PERMISSION_DENIED"
        case 404: return "NOT_FOUND"
        case 429: return "RESOURCE_EXHAUSTED"
        case 451: return "FAILED_PRECONDITION"
        case 503, 502: return "UNAVAILABLE"
        case 504: return "DEADLINE_EXCEEDED"
        default: return status >= 500 ? "INTERNAL" : "UNKNOWN"
        }
    }

    public static func extractErrorMessage(protocolType: UpstreamProtocol, data: Data) -> String {
        guard let object = JSONUtil.object(from: data) else {
            let raw = String(data: data, encoding: .utf8)?.trimmed ?? ""
            return raw.isEmpty ? "上游请求失败" : String(raw.prefix(300))
        }
        if let error = object["error"] as? [String: Any] {
            return error["message"] as? String ?? JSONUtil.string(from: error) ?? "上游请求失败"
        }
        if let message = object["message"] as? String { return message }
        return JSONUtil.string(from: object)?.prefix(300).description ?? "上游请求失败"
    }

    // MARK: Usage extraction (for pass-through traffic)

    public static func extractUsage(protocolType: UpstreamProtocol, fromObject object: [String: Any]) -> CanonicalUsage? {
        switch protocolType {
        case .openAIChat, .openAIResponses:
            if let usage = object["usage"] as? [String: Any] {
                return CanonicalUsage(inputTokens: JSONUtil.intValue(usage["prompt_tokens"] ?? usage["input_tokens"]) ?? 0, outputTokens: JSONUtil.intValue(usage["completion_tokens"] ?? usage["output_tokens"]) ?? 0)
            }
            if let response = object["response"] as? [String: Any], let usage = response["usage"] as? [String: Any] {
                return CanonicalUsage(inputTokens: JSONUtil.intValue(usage["input_tokens"]) ?? 0, outputTokens: JSONUtil.intValue(usage["output_tokens"]) ?? 0)
            }
            return nil
        case .anthropic:
            if let message = object["message"] as? [String: Any], let usage = message["usage"] as? [String: Any] {
                return CanonicalUsage(inputTokens: JSONUtil.intValue(usage["input_tokens"]) ?? 0, outputTokens: JSONUtil.intValue(usage["output_tokens"]) ?? 0)
            }
            if let usage = object["usage"] as? [String: Any] {
                return CanonicalUsage(inputTokens: JSONUtil.intValue(usage["input_tokens"]) ?? 0, outputTokens: JSONUtil.intValue(usage["output_tokens"]) ?? 0)
            }
            return nil
        case .gemini:
            if let usage = object["usageMetadata"] as? [String: Any] ?? object["usage_metadata"] as? [String: Any] {
                return CanonicalUsage(inputTokens: JSONUtil.intValue(usage["promptTokenCount"] ?? usage["prompt_token_count"]) ?? 0, outputTokens: JSONUtil.intValue(usage["candidatesTokenCount"] ?? usage["candidates_token_count"]) ?? 0)
            }
            return nil
        }
    }

    public static func extractUsage(protocolType: UpstreamProtocol, fromData data: Data) -> CanonicalUsage? {
        guard let object = JSONUtil.object(from: data) else { return nil }
        return extractUsage(protocolType: protocolType, fromObject: object)
    }
}

public struct UsageAccumulator: Equatable, Sendable {
    public var input = 0
    public var output = 0

    public init() {}

    public mutating func merge(_ usage: CanonicalUsage?) {
        guard let usage else { return }
        input = max(input, usage.inputTokens)
        output = max(output, usage.outputTokens)
    }

    public var canonical: CanonicalUsage { CanonicalUsage(inputTokens: input, outputTokens: output) }
}

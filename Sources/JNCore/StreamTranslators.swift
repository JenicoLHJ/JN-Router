import Foundation

// MARK: - Upstream SSE -> canonical events

public final class CanonicalStreamParser {
    public let protocolType: UpstreamProtocol
    private var didStart = false
    private var didFinish = false

    // OpenAI Chat state
    private var chatToolIDs: [Int: String] = [:]
    private var chatToolNames: [Int: String] = [:]

    // Anthropic state
    private var anthropicBlocks: [Int: (type: String, id: String?, name: String?)] = [:]
    private var anthropicFinishEmitted = false

    // Gemini state
    private var geminiToolCounter = 0
    private var geminiHadToolCall = false

    public init(protocolType: UpstreamProtocol) {
        self.protocolType = protocolType
    }

    public func consume(eventType: String?, data: String) throws -> [CanonicalStreamEvent] {
        let trimmed = data.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed == "[DONE]" { return [] }
        guard let object = JSONUtil.object(from: Data(trimmed.utf8)) else { return [] }
        switch protocolType {
        case .openAIChat: return try consumeChat(object)
        case .anthropic: return try consumeAnthropic(object, eventType: eventType)
        case .gemini: return try consumeGemini(object)
        case .openAIResponses: return try consumeResponses(object, eventType: eventType)
        }
    }

    public func finish() -> [CanonicalStreamEvent] {
        var events: [CanonicalStreamEvent] = []
        if didStart == false && protocolType != .anthropic {
            events.append(.start(id: "chatcmpl-" + UUID().uuidString.prefix(12), model: ""))
            didStart = true
        }
        if !didFinish {
            didFinish = true
            if protocolType == .gemini && geminiHadToolCall {
                events.append(.finish(reason: "tool_calls"))
            } else if protocolType != .anthropic {
                events.append(.finish(reason: "stop"))
            } else if !anthropicFinishEmitted {
                events.append(.finish(reason: "stop"))
            }
        }
        return events
    }

    private func ensureStart(id: String, model: String) -> CanonicalStreamEvent? {
        if didStart { return nil }
        didStart = true
        return .start(id: id, model: model)
    }

    // MARK: Chat

    private func consumeChat(_ object: [String: Any]) throws -> [CanonicalStreamEvent] {
        if let error = object["error"] as? [String: Any] {
            throw JNError.upstream(status: 502, message: error["message"] as? String ?? "流式请求失败", body: nil)
        }
        var events: [CanonicalStreamEvent] = []
        if let start = ensureStart(id: object["id"] as? String ?? "chatcmpl-" + UUID().uuidString.prefix(12), model: object["model"] as? String ?? "") {
            events.append(start)
        }
        if let usage = ResponseTranslator.extractUsage(protocolType: .openAIChat, fromObject: object) {
            events.append(.usage(input: usage.inputTokens, output: usage.outputTokens))
        }
        guard let choice = JSONUtil.array(object["choices"]).first else { return events }
        let delta = choice["delta"] as? [String: Any] ?? [:]
        if let content = delta["content"] as? String, !content.isEmpty {
            events.append(.textDelta(content))
        } else if let parts = delta["content"] as? [[String: Any]] {
            let text = parts.compactMap { $0["text"] as? String }.joined()
            if !text.isEmpty { events.append(.textDelta(text)) }
        }
        if let reasoning = delta["reasoning_content"] as? String ?? delta["reasoning"] as? String, !reasoning.isEmpty {
            events.append(.thinkingDelta(reasoning))
        }
        for call in JSONUtil.array(delta["tool_calls"]) {
            let index = JSONUtil.intValue(call["index"]) ?? 0
            let function = call["function"] as? [String: Any] ?? [:]
            let id = call["id"] as? String ?? chatToolIDs[index] ?? "call_\(index)"
            let name = (function["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? chatToolNames[index] ?? ""
            let argsDelta = function["arguments"] as? String ?? ""
            let isNewID = chatToolIDs[index] == nil
            chatToolIDs[index] = id
            if !name.isEmpty { chatToolNames[index] = name }
            if isNewID || !argsDelta.isEmpty || !name.isEmpty {
                events.append(.toolCallDelta(id: id, name: name, argumentsDelta: argsDelta))
            }
        }
        if let rawFinish = choice["finish_reason"] as? String, !rawFinish.isEmpty {
            didFinish = true
            events.append(.finish(reason: FinishReason.fromOpenAI(rawFinish)))
        }
        return events
    }

    // MARK: Anthropic

    private func consumeAnthropic(_ object: [String: Any], eventType: String?) throws -> [CanonicalStreamEvent] {
        let type = object["type"] as? String ?? eventType ?? ""
        var events: [CanonicalStreamEvent] = []
        switch type {
        case "message_start":
            if let message = object["message"] as? [String: Any] {
                if let start = ensureStart(id: message["id"] as? String ?? "msg_" + UUID().uuidString.prefix(12), model: message["model"] as? String ?? "") {
                    events.append(start)
                }
                let usage = message["usage"] as? [String: Any] ?? [:]
                if let input = JSONUtil.intValue(usage["input_tokens"]) {
                    events.append(.usage(input: input, output: JSONUtil.intValue(usage["output_tokens"]) ?? 0))
                }
            }
        case "content_block_start":
            let index = JSONUtil.intValue(object["index"]) ?? 0
            let block = object["content_block"] as? [String: Any] ?? [:]
            let blockType = block["type"] as? String ?? "text"
            if blockType == "tool_use" {
                let id = block["id"] as? String ?? "call_\(index)"
                let name = block["name"] as? String ?? ""
                anthropicBlocks[index] = ("tool_use", id, name)
                events.append(.toolCallDelta(id: id, name: name, argumentsDelta: ""))
            } else {
                anthropicBlocks[index] = (blockType, nil, nil)
                if blockType == "text", let text = block["text"] as? String, !text.isEmpty {
                    events.append(.textDelta(text))
                }
            }
        case "content_block_delta":
            let index = JSONUtil.intValue(object["index"]) ?? 0
            let delta = object["delta"] as? [String: Any] ?? [:]
            switch delta["type"] as? String ?? "" {
            case "text_delta":
                if let text = delta["text"] as? String, !text.isEmpty { events.append(.textDelta(text)) }
            case "thinking_delta":
                if let text = delta["thinking"] as? String, !text.isEmpty { events.append(.thinkingDelta(text)) }
            case "input_json_delta":
                let info = anthropicBlocks[index]
                let partial = delta["partial_json"] as? String ?? ""
                if info?.id != nil, !partial.isEmpty {
                    events.append(.toolCallDelta(id: info?.id ?? "", name: info?.name ?? "", argumentsDelta: partial))
                }
            default: break
            }
        case "message_delta":
            let delta = object["delta"] as? [String: Any] ?? [:]
            if let usage = object["usage"] as? [String: Any] {
                events.append(.usage(input: JSONUtil.intValue(usage["input_tokens"]) ?? 0, output: JSONUtil.intValue(usage["output_tokens"]) ?? 0))
            }
            if let stop = delta["stop_reason"] as? String, !stop.isEmpty {
                anthropicFinishEmitted = true
                didFinish = true
                events.append(.finish(reason: FinishReason.fromAnthropic(stop)))
            }
        case "message_stop":
            if !anthropicFinishEmitted {
                anthropicFinishEmitted = true
                didFinish = true
                events.append(.finish(reason: "stop"))
            }
        case "error":
            let error = object["error"] as? [String: Any] ?? [:]
            throw JNError.upstream(status: 502, message: error["message"] as? String ?? "Anthropic 流式错误", body: nil)
        default:
            break
        }
        return events
    }

    // MARK: Gemini

    private func consumeGemini(_ object: [String: Any]) throws -> [CanonicalStreamEvent] {
        if let error = object["error"] as? [String: Any] {
            throw JNError.upstream(status: 502, message: error["message"] as? String ?? "Gemini 流式错误", body: nil)
        }
        var events: [CanonicalStreamEvent] = []
        if let start = ensureStart(id: object["responseId"] as? String ?? "resp_" + UUID().uuidString.prefix(12), model: object["modelVersion"] as? String ?? "") {
            events.append(start)
        }
        if let usage = ResponseTranslator.extractUsage(protocolType: .gemini, fromObject: object) {
            events.append(.usage(input: usage.inputTokens, output: usage.outputTokens))
        }
        guard let candidate = JSONUtil.array(object["candidates"]).first else { return events }
        let content = candidate["content"] as? [String: Any] ?? [:]
        for part in JSONUtil.array(content["parts"]) {
            if let text = part["text"] as? String, !text.isEmpty {
                if JSONUtil.boolValue(part["thought"]) == true { events.append(.thinkingDelta(text)) }
                else { events.append(.textDelta(text)) }
            }
            if let call = part["functionCall"] as? [String: Any] ?? part["function_call"] as? [String: Any] {
                geminiToolCounter += 1
                geminiHadToolCall = true
                let name = call["name"] as? String ?? ""
                let args = JSONUtil.string(from: call["args"] ?? [String: Any]()) ?? "{}"
                events.append(.toolCallDelta(id: "call_\(geminiToolCounter)", name: name, argumentsDelta: args))
            }
        }
        if let rawFinish = candidate["finishReason"] as? String, !rawFinish.isEmpty {
            didFinish = true
            var finish = FinishReason.fromGemini(rawFinish)
            if geminiHadToolCall { finish = "tool_calls" }
            events.append(.finish(reason: finish))
        }
        return events
    }

    // MARK: Responses (minimal SSE support)

    private func consumeResponses(_ object: [String: Any], eventType: String?) throws -> [CanonicalStreamEvent] {
        let type = object["type"] as? String ?? eventType ?? ""
        var events: [CanonicalStreamEvent] = []
        switch type {
        case "response.created", "response.in_progress":
            if let response = object["response"] as? [String: Any] {
                if let start = ensureStart(id: response["id"] as? String ?? "resp_" + UUID().uuidString.prefix(12), model: response["model"] as? String ?? "") {
                    events.append(start)
                }
            }
        case "response.output_text.delta":
            if let delta = object["delta"] as? String, !delta.isEmpty { events.append(.textDelta(delta)) }
        case "response.function_call_arguments.delta":
            let id = object["item_id"] as? String ?? "call"
            let delta = object["delta"] as? String ?? ""
            events.append(.toolCallDelta(id: id, name: "", argumentsDelta: delta))
        case "response.completed":
            if let response = object["response"] as? [String: Any] {
                if let usage = response["usage"] as? [String: Any] {
                    events.append(.usage(input: JSONUtil.intValue(usage["input_tokens"]) ?? 0, output: JSONUtil.intValue(usage["output_tokens"]) ?? 0))
                }
            }
            didFinish = true
            events.append(.finish(reason: "stop"))
        case "response.failed":
            let error = (object["response"] as? [String: Any])?["error"] as? [String: Any] ?? [:]
            throw JNError.upstream(status: 502, message: error["message"] as? String ?? "Responses 流式错误", body: nil)
        default: break
        }
        return events
    }
}

// MARK: - Canonical events -> client SSE

public final class CanonicalStreamRenderer {
    public let clientProtocol: UpstreamProtocol
    public let requestedModel: String
    private let createdAt = Int(Date().timeIntervalSince1970)

    private var didStart = false
    private var didFinalize = false
    private var messageID: String
    private var upstreamModel = ""
    private var usage = CanonicalUsage()
    private var finishReason = "stop"
    private var sentAnyOutput = false

    // Chat state
    private var chatToolIndex: [String: Int] = [:]
    private var chatNextToolIndex = 0
    private var chatFinishSent = false

    // Anthropic state
    private var anthropicMessageStarted = false
    private var anthropicCurrentBlock: (index: Int, type: String, id: String?)? = nil
    private var anthropicNextBlock = 0
    private var anthropicToolBlocks: [String: Int] = [:]
    private var anthropicFinalized = false

    // Gemini state
    private var geminiToolOrder: [String] = []
    private var geminiToolNames: [String: String] = [:]
    private var geminiToolArgs: [String: String] = [:]
    private var geminiFinishSent = false

    // Responses state
    private var responsesSequence = 0
    private var responsesText = ""
    private var responsesTextOpen = false
    private var responsesTextDone = false
    private var responsesMessageItemID = "msg_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20)
    private var responsesTools: [ResponsesToolState] = []
    private var responsesNextOutputIndex = 1
    private var responsesFinalized = false

    private struct ResponsesToolState {
        var itemID: String
        var callID: String
        var name: String
        var arguments: String
        var outputIndex: Int
    }

    public init(clientProtocol: UpstreamProtocol, requestedModel: String) {
        self.clientProtocol = clientProtocol
        self.requestedModel = requestedModel
        self.messageID = clientProtocol == .anthropic ? "msg_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20) : "chatcmpl-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20)
    }

    private func encode(_ object: [String: Any]) -> String {
        JSONUtil.string(from: object) ?? "{}"
    }

    private func sse(_ object: [String: Any], event: String? = nil) -> String {
        var frame = ""
        if let event { frame += "event: \(event)\n" }
        frame += "data: \(encode(object))\n\n"
        return frame
    }

    public func consume(_ event: CanonicalStreamEvent) -> [String] {
        switch event {
        case .start(let id, let model):
            if !didStart {
                didStart = true
                upstreamModel = model
                if clientProtocol == .openAIChat && id.contains("chatcmpl") { messageID = id }
                if clientProtocol == .anthropic && id.hasPrefix("msg_") { messageID = id }
            }
            switch clientProtocol {
            case .openAIChat: return startChat()
            case .anthropic: return startAnthropic()
            case .gemini: return []
            case .openAIResponses: return startResponses()
            }
        case .textDelta(let text):
            guard !text.isEmpty else { return [] }
            sentAnyOutput = true
            switch clientProtocol {
            case .openAIChat: return chatChunk(delta: ["content": text], finish: nil)
            case .anthropic: return anthropicText(text)
            case .gemini: return [sse(["candidates": [["content": ["role": "model", "parts": [["text": text]]], "index": 0]], "modelVersion": requestedModel])]
            case .openAIResponses: return responsesTextDelta(text)
            }
        case .thinkingDelta(let text):
            guard !text.isEmpty else { return [] }
            switch clientProtocol {
            case .openAIChat: return chatChunk(delta: ["reasoning_content": text], finish: nil)
            case .anthropic: return anthropicThinking(text)
            case .gemini: return [sse(["candidates": [["content": ["role": "model", "parts": [["text": text, "thought": true]]], "index": 0]], "modelVersion": requestedModel])]
            case .openAIResponses: return responsesTextDelta(text)
            }
        case .toolCallDelta(let id, let name, let argumentsDelta):
            sentAnyOutput = true
            switch clientProtocol {
            case .openAIChat: return chatToolDelta(id: id, name: name, argumentsDelta: argumentsDelta)
            case .anthropic: return anthropicToolDelta(id: id, name: name, argumentsDelta: argumentsDelta)
            case .gemini: return geminiToolDelta(id: id, name: name, argumentsDelta: argumentsDelta)
            case .openAIResponses: return responsesToolDelta(id: id, name: name, argumentsDelta: argumentsDelta)
            }
        case .usage(let input, let output):
            usage = CanonicalUsage(inputTokens: max(usage.inputTokens, input), outputTokens: max(usage.outputTokens, output))
            return []
        case .finish(let reason):
            finishReason = reason
            return finalize()
        }
    }

    public func finish() -> [String] {
        finalize()
    }

    private func finalize() -> [String] {
        guard !didFinalize else { return [] }
        didFinalize = true
        if !didStart && finishReason == "stop" && !sentAnyOutput {
            // No events at all: still emit a valid empty completion.
        }
        switch clientProtocol {
        case .openAIChat: return finalizeChat()
        case .anthropic: return finalizeAnthropic()
        case .gemini: return finalizeGemini()
        case .openAIResponses: return finalizeResponses()
        }
    }

    // MARK: Chat renderer

    private func startChat() -> [String] {
        guard !didFinalize else { return [] }
        return chatChunk(delta: ["role": "assistant", "content": ""], finish: nil)
    }

    private func chatChunk(delta: [String: Any], finish: String?) -> [String] {
        guard !chatFinishSent else { return [] }
        var finishValue: Any = NSNull()
        if let finish { finishValue = finish }
        let object: [String: Any] = [
            "id": messageID,
            "object": "chat.completion.chunk",
            "created": createdAt,
            "model": requestedModel,
            "choices": [[
                "index": 0,
                "delta": delta,
                "finish_reason": finishValue
            ]]
        ]
        return [sse(object)]
    }

    private func chatToolDelta(id: String, name: String, argumentsDelta: String) -> [String] {
        let index: Int
        let isNew: Bool
        if let existing = chatToolIndex[id] {
            index = existing; isNew = false
        } else {
            index = chatNextToolIndex
            chatNextToolIndex += 1
            chatToolIndex[id] = index
            isNew = true
        }
        var function: [String: Any] = ["arguments": argumentsDelta]
        if isNew || !chatToolNames[id, default: ""].isEmpty == false {
            if isNew { chatToolNames[id] = name }
            function["name"] = chatToolNames[id] ?? name
        }
        var call: [String: Any] = ["index": index, "function": function]
        if isNew { call["id"] = id; call["type"] = "function" }
        return chatChunk(delta: ["tool_calls": [call]], finish: nil)
    }

    private var chatToolNames: [String: String] = [:]

    private func finalizeChat() -> [String] {
        var frames: [String] = []
        var reason = FinishReason.toOpenAI(finishReason)
        if !chatToolIndex.isEmpty && finishReason == "stop" { reason = "tool_calls" }
        if !didStart && !sentAnyOutput {
            frames.append(contentsOf: chatChunk(delta: ["role": "assistant", "content": ""], finish: nil))
        }
        if let finishChunk = chatChunk(delta: [String: Any](), finish: reason).first { frames.append(finishChunk) }
        chatFinishSent = true
        if usage.totalTokens > 0 {
            frames.append(sse([
                "id": messageID, "object": "chat.completion.chunk", "created": createdAt, "model": requestedModel,
                "choices": [],
                "usage": ["prompt_tokens": usage.inputTokens, "completion_tokens": usage.outputTokens, "total_tokens": usage.totalTokens]
            ]))
        }
        frames.append("data: [DONE]\n\n")
        return frames
    }

    // MARK: Anthropic renderer

    private func startAnthropic() -> [String] {
        guard !anthropicMessageStarted, !anthropicFinalized else { return [] }
        anthropicMessageStarted = true
        return [sse([
            "type": "message_start",
            "message": [
                "id": messageID, "type": "message", "role": "assistant", "model": requestedModel,
                "content": [], "stop_reason": NSNull(), "stop_sequence": NSNull(),
                "usage": ["input_tokens": usage.inputTokens, "output_tokens": 0]
            ]
        ], event: "message_start")]
    }

    private func anthropicEnsureStarted() -> [String] {
        anthropicMessageStarted ? [] : startAnthropic()
    }

    private func anthropicCloseCurrentBlock() -> [String] {
        guard let current = anthropicCurrentBlock else { return [] }
        anthropicCurrentBlock = nil
        return [sse(["type": "content_block_stop", "index": current.index], event: "content_block_stop")]
    }

    private func anthropicText(_ text: String) -> [String] {
        var frames = anthropicEnsureStarted()
        if let current = anthropicCurrentBlock, current.type == "text" {
            frames.append(sse(["type": "content_block_delta", "index": current.index, "delta": ["type": "text_delta", "text": text]], event: "content_block_delta"))
            return frames
        }
        frames.append(contentsOf: anthropicCloseCurrentBlock())
        let index = anthropicNextBlock; anthropicNextBlock += 1
        anthropicCurrentBlock = (index, "text", nil)
        frames.append(sse(["type": "content_block_start", "index": index, "content_block": ["type": "text", "text": ""]], event: "content_block_start"))
        frames.append(sse(["type": "content_block_delta", "index": index, "delta": ["type": "text_delta", "text": text]], event: "content_block_delta"))
        return frames
    }

    private func anthropicThinking(_ text: String) -> [String] {
        var frames = anthropicEnsureStarted()
        if let current = anthropicCurrentBlock, current.type == "thinking" {
            frames.append(sse(["type": "content_block_delta", "index": current.index, "delta": ["type": "thinking_delta", "thinking": text]], event: "content_block_delta"))
            return frames
        }
        frames.append(contentsOf: anthropicCloseCurrentBlock())
        let index = anthropicNextBlock; anthropicNextBlock += 1
        anthropicCurrentBlock = (index, "thinking", nil)
        frames.append(sse(["type": "content_block_start", "index": index, "content_block": ["type": "thinking", "thinking": ""]], event: "content_block_start"))
        frames.append(sse(["type": "content_block_delta", "index": index, "delta": ["type": "thinking_delta", "thinking": text]], event: "content_block_delta"))
        return frames
    }

    private func anthropicToolDelta(id: String, name: String, argumentsDelta: String) -> [String] {
        var frames = anthropicEnsureStarted()
        if let blockIndex = anthropicToolBlocks[id] {
            if anthropicCurrentBlock?.index != blockIndex {
                frames.append(contentsOf: anthropicCloseCurrentBlock())
                anthropicCurrentBlock = (blockIndex, "tool_use", id)
            }
            if !argumentsDelta.isEmpty {
                frames.append(sse(["type": "content_block_delta", "index": blockIndex, "delta": ["type": "input_json_delta", "partial_json": argumentsDelta]], event: "content_block_delta"))
            }
            return frames
        }
        frames.append(contentsOf: anthropicCloseCurrentBlock())
        let index = anthropicNextBlock; anthropicNextBlock += 1
        anthropicToolBlocks[id] = index
        anthropicCurrentBlock = (index, "tool_use", id)
        frames.append(sse(["type": "content_block_start", "index": index, "content_block": ["type": "tool_use", "id": id, "name": name, "input": [String: Any]()]], event: "content_block_start"))
        if !argumentsDelta.isEmpty {
            frames.append(sse(["type": "content_block_delta", "index": index, "delta": ["type": "input_json_delta", "partial_json": argumentsDelta]], event: "content_block_delta"))
        }
        return frames
    }

    private func finalizeAnthropic() -> [String] {
        guard !anthropicFinalized else { return [] }
        anthropicFinalized = true
        var frames = anthropicEnsureStarted()
        frames.append(contentsOf: anthropicCloseCurrentBlock())
        var stop = FinishReason.toAnthropic(finishReason)
        if !anthropicToolBlocks.isEmpty { stop = "tool_use" }
        var delta: [String: Any] = ["stop_reason": stop, "stop_sequence": NSNull()]
        var usageObject: [String: Any] = ["output_tokens": usage.outputTokens]
        if usage.inputTokens > 0 { usageObject["input_tokens"] = usage.inputTokens }
        frames.append(sse(["type": "message_delta", "delta": delta, "usage": usageObject], event: "message_delta"))
        _ = delta
        frames.append(sse(["type": "message_stop"], event: "message_stop"))
        return frames
    }

    // MARK: Gemini renderer

    private func geminiToolDelta(id: String, name: String, argumentsDelta: String) -> [String] {
        if geminiToolNames[id] == nil {
            geminiToolOrder.append(id)
            geminiToolArgs[id] = ""
        }
        if !name.isEmpty { geminiToolNames[id] = name }
        geminiToolArgs[id, default: ""] += argumentsDelta
        return []
    }

    private func finalizeGemini() -> [String] {
        guard !geminiFinishSent else { return [] }
        geminiFinishSent = true
        var frames: [String] = []
        if !geminiToolOrder.isEmpty {
            let parts: [[String: Any]] = geminiToolOrder.map { id in
                var args: Any = [String: Any]()
                if let data = geminiToolArgs[id, default: "{}"].data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: data) { args = parsed }
                return ["functionCall": ["name": geminiToolNames[id] ?? "", "args": args]]
            }
            frames.append(sse(["candidates": [["content": ["role": "model", "parts": parts], "index": 0]], "modelVersion": requestedModel]))
        }
        if !sentAnyOutput && geminiToolOrder.isEmpty {
            frames.append(sse(["candidates": [["content": ["role": "model", "parts": [["text": ""]]], "finishReason": FinishReason.toGemini(finishReason), "index": 0]], "modelVersion": requestedModel]))
        } else {
            let finish = geminiToolOrder.isEmpty ? FinishReason.toGemini(finishReason) : "STOP"
            frames.append(sse(["candidates": [["content": ["role": "model", "parts": [String: Any]()], "finishReason": finish, "index": 0]], "modelVersion": requestedModel]))
        }
        if usage.totalTokens > 0 {
            frames.append(sse(["usageMetadata": ["promptTokenCount": usage.inputTokens, "candidatesTokenCount": usage.outputTokens, "totalTokenCount": usage.totalTokens], "modelVersion": requestedModel]))
        }
        return frames
    }

    // MARK: Responses renderer

    private func responsesEvent(_ type: String, _ payload: [String: Any]) -> String {
        var body = payload
        body["type"] = type
        body["sequence_number"] = responsesSequence
        responsesSequence += 1
        return sse(body, event: type)
    }

    private func responsesResponseObject(status: String, output: [[String: Any]]? = nil) -> [String: Any] {
        var response: [String: Any] = [
            "id": messageID.hasPrefix("resp_") ? messageID : "resp_" + UUID().uuidString.replacingOccurrences(of: "-", with: ""),
            "object": "response",
            "created_at": createdAt,
            "status": status,
            "model": requestedModel,
            "output": output ?? [],
            "error": NSNull(),
            "incomplete_details": NSNull()
        ]
        response["usage"] = [
            "input_tokens": usage.inputTokens,
            "output_tokens": usage.outputTokens,
            "total_tokens": usage.totalTokens
        ]
        return response
    }

    private func startResponses() -> [String] {
        guard !responsesFinalized, responsesSequence == 0 else { return [] }
        let response = responsesResponseObject(status: "in_progress")
        return [
            responsesEvent("response.created", ["response": response]),
            responsesEvent("response.in_progress", ["response": response])
        ]
    }

    private func responsesEnsureStarted() -> [String] {
        responsesSequence == 0 ? startResponses() : []
    }

    private func responsesTextDelta(_ delta: String) -> [String] {
        var frames = responsesEnsureStarted()
        if !responsesTextOpen {
            responsesTextOpen = true
            let item: [String: Any] = ["id": responsesMessageItemID, "type": "message", "status": "in_progress", "role": "assistant", "content": []]
            frames.append(responsesEvent("response.output_item.added", ["output_index": 0, "item": item]))
            frames.append(responsesEvent("response.content_part.added", ["item_id": responsesMessageItemID, "output_index": 0, "content_index": 0, "part": ["type": "output_text", "text": "", "annotations": []]]))
        }
        responsesText += delta
        frames.append(responsesEvent("response.output_text.delta", ["item_id": responsesMessageItemID, "output_index": 0, "content_index": 0, "delta": delta]))
        return frames
    }

    private func responsesToolDelta(id: String, name: String, argumentsDelta: String) -> [String] {
        var frames = responsesEnsureStarted()
        if let index = responsesTools.firstIndex(where: { $0.callID == id }) {
            responsesTools[index].arguments += argumentsDelta
            if !name.isEmpty && responsesTools[index].name.isEmpty { responsesTools[index].name = name }
            if !argumentsDelta.isEmpty {
                frames.append(responsesEvent("response.function_call_arguments.delta", ["item_id": responsesTools[index].itemID, "output_index": responsesTools[index].outputIndex, "delta": argumentsDelta]))
            }
            return frames
        }
        let outputIndex = responsesNextOutputIndex
        responsesNextOutputIndex += 1
        let itemID = "fc_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(20)
        let state = ResponsesToolState(itemID: itemID, callID: id, name: name, arguments: argumentsDelta, outputIndex: outputIndex)
        responsesTools.append(state)
        let item: [String: Any] = ["id": itemID, "type": "function_call", "status": "in_progress", "call_id": id, "name": name, "arguments": ""]
        frames.append(responsesEvent("response.output_item.added", ["output_index": outputIndex, "item": item]))
        if !argumentsDelta.isEmpty {
            frames.append(responsesEvent("response.function_call_arguments.delta", ["item_id": itemID, "output_index": outputIndex, "delta": argumentsDelta]))
        }
        return frames
    }

    private func finalizeResponses() -> [String] {
        guard !responsesFinalized else { return [] }
        responsesFinalized = true
        var frames = responsesEnsureStarted()
        var output: [[String: Any]] = []
        if responsesTextOpen {
            frames.append(responsesEvent("response.output_text.done", ["item_id": responsesMessageItemID, "output_index": 0, "content_index": 0, "text": responsesText]))
            let part: [String: Any] = ["type": "output_text", "text": responsesText, "annotations": []]
            frames.append(responsesEvent("response.content_part.done", ["item_id": responsesMessageItemID, "output_index": 0, "content_index": 0, "part": part]))
            let item: [String: Any] = ["id": responsesMessageItemID, "type": "message", "status": "completed", "role": "assistant", "content": [part]]
            frames.append(responsesEvent("response.output_item.done", ["output_index": 0, "item": item]))
            output.append(item)
        } else if responsesTools.isEmpty {
            // Ensure Responses clients always receive a message item.
            let part: [String: Any] = ["type": "output_text", "text": "", "annotations": []]
            let item: [String: Any] = ["id": responsesMessageItemID, "type": "message", "status": "completed", "role": "assistant", "content": [part]]
            frames.append(responsesEvent("response.output_item.added", ["output_index": 0, "item": ["id": responsesMessageItemID, "type": "message", "status": "in_progress", "role": "assistant", "content": []]]))
            frames.append(responsesEvent("response.output_item.done", ["output_index": 0, "item": item]))
            output.append(item)
        }
        for tool in responsesTools {
            frames.append(responsesEvent("response.function_call_arguments.done", ["item_id": tool.itemID, "output_index": tool.outputIndex, "arguments": tool.arguments]))
            let item: [String: Any] = ["id": tool.itemID, "type": "function_call", "status": "completed", "call_id": tool.callID, "name": tool.name, "arguments": tool.arguments]
            frames.append(responsesEvent("response.output_item.done", ["output_index": tool.outputIndex, "item": item]))
            output.append(item)
        }
        output.sort { lhs, rhs in
            let li = JSONUtil.intValue(lhs["index"]) ?? 0
            let ri = JSONUtil.intValue(rhs["index"]) ?? 0
            return li < ri
        }
        // Rebuild final output in output_index order (message first, then tools in insertion order).
        var orderedOutput: [[String: Any]] = []
        if let textItem = output.first(where: { ($0["type"] as? String) == "message" }) { orderedOutput.append(textItem) }
        for tool in responsesTools {
            orderedOutput.append(["id": tool.itemID, "type": "function_call", "status": "completed", "call_id": tool.callID, "name": tool.name, "arguments": tool.arguments])
        }
        let finalResponse = responsesResponseObject(status: "completed", output: orderedOutput)
        frames.append(responsesEvent("response.completed", ["response": finalResponse]))
        return frames
    }
}

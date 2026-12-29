import Foundation

/// Protocol-aware SSE rewriter used for pass-through streams.
///
/// Upstream models emit privacy placeholders token by token, so a placeholder such as
/// `[[JNR_EMAIL_1]]` regularly lands in two or more stream deltas. A raw byte-level
/// replacer cannot see it across JSON/SSE framing. This type extracts text deltas from
/// each SSE event, feeds them through `PlaceholderStreamRestorer`, writes the restored
/// text back into the event, and flushes any held-back tail before finish markers.
final class SSETextRestorer {
    private let client: UpstreamProtocol
    private let restorer: PlaceholderStreamRestorer

    // Chat state
    private var chatID = "chatcmpl-jnr"
    private var chatModel = ""
    private var chatCreated = Int(Date().timeIntervalSince1970)

    // Anthropic state
    private var anthropicTextBlockIndex: Int?

    // Gemini state
    private var geminiModel = ""

    // Responses state
    private var responsesItemID = ""
    private var responsesOutputIndex = 0
    private var responsesContentIndex = 0
    private var responsesSequence = 0

    init(client: UpstreamProtocol, restorer: PlaceholderStreamRestorer) {
        self.client = client
        self.restorer = restorer
    }

    var isActive: Bool { restorer.isActive }

    /// Process one upstream SSE line (without its trailing newline). Returns the lines
    /// (without trailing newlines) to write downstream, in order.
    func process(_ line: String) -> [String] {
        guard isActive else { return [line] }

        guard line.hasPrefix("data:") else {
            if let injected = flushBeforeEventLine(line) { return injected + [line] }
            return [line]
        }

        let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" {
            let tailLines = finish()
            if tailLines.isEmpty { return [line] }
            // finish() ends with an empty line so the synthetic frame closes before [DONE].
            return tailLines + [line]
        }
        guard let object = JSONUtil.object(from: Data(payload.utf8)) else { return [line] }
        switch client {
        case .openAIChat: return processChat(line: line, object: object)
        case .anthropic: return processAnthropic(line: line, object: object)
        case .gemini: return processGemini(line: line, object: object)
        case .openAIResponses: return processResponses(line: line, object: object)
        }
    }

    /// Flush any held-back text at the end of the upstream stream.
    func finish() -> [String] {
        guard isActive else { return [] }
        let tail = restorer.finish()
        guard !tail.isEmpty else { return [] }
        switch client {
        case .openAIChat:
            return [syntheticChatLine(text: tail), ""]
        case .anthropic:
            guard let index = anthropicTextBlockIndex else { return [] }
            return ["event: content_block_delta", "data: " + anthropicDeltaJSON(index: index, text: tail), ""]
        case .gemini:
            return ["data: " + geminiChunkJSON(text: tail), ""]
        case .openAIResponses:
            guard !responsesItemID.isEmpty else { return [] }
            return responsesDeltaLines(text: tail) + [""]
        }
    }

    // MARK: - Synthetic frames

    private func syntheticChatLine(text: String) -> String {
        let object: [String: Any] = [
            "id": chatID,
            "object": "chat.completion.chunk",
            "created": chatCreated,
            "model": chatModel,
            "choices": [[
                "index": 0,
                "delta": ["content": text],
                "finish_reason": NSNull()
            ]]
        ]
        return "data: " + (JSONUtil.string(from: object) ?? "{}")
    }

    private func anthropicDeltaJSON(index: Int, text: String) -> String {
        let object: [String: Any] = [
            "type": "content_block_delta",
            "index": index,
            "delta": ["type": "text_delta", "text": text]
        ]
        return JSONUtil.string(from: object) ?? "{}"
    }

    private func geminiChunkJSON(text: String) -> String {
        var object: [String: Any] = [
            "candidates": [[
                "content": ["role": "model", "parts": [["text": text]]],
                "index": 0
            ]]
        ]
        if !geminiModel.isEmpty { object["modelVersion"] = geminiModel }
        return JSONUtil.string(from: object) ?? "{}"
    }

    private func responsesDeltaLines(text: String) -> [String] {
        let payload: [String: Any] = [
            "type": "response.output_text.delta",
            "item_id": responsesItemID,
            "output_index": responsesOutputIndex,
            "content_index": responsesContentIndex,
            "delta": text,
            "sequence_number": responsesSequence
        ]
        responsesSequence += 1
        return ["event: response.output_text.delta", "data: " + (JSONUtil.string(from: payload) ?? "{}")]
    }

    /// Inject a synthetic text frame before event lines that close a message/block.
    private func flushBeforeEventLine(_ line: String) -> [String]? {
        guard line.hasPrefix("event:") else { return nil }
        let name = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
        switch client {
        case .anthropic:
            guard name == "content_block_stop", let index = anthropicTextBlockIndex else { return nil }
            let tail = restorer.finish()
            guard !tail.isEmpty else { return nil }
            return ["event: content_block_delta", "data: " + anthropicDeltaJSON(index: index, text: tail), ""]
        case .openAIResponses:
            guard ["response.output_text.done", "response.completed", "response.incomplete", "response.failed"].contains(name) else { return nil }
            let tail = restorer.finish()
            guard !tail.isEmpty, !responsesItemID.isEmpty else { return nil }
            return responsesDeltaLines(text: tail) + [""]
        default:
            return nil
        }
    }

    // MARK: - Chat

    private func processChat(line: String, object: [String: Any]) -> [String] {
        if let id = object["id"] as? String, !id.isEmpty { chatID = id }
        if let model = object["model"] as? String, !model.isEmpty { chatModel = model }
        if let created = JSONUtil.intValue(object["created"]) { chatCreated = created }
        guard var choices = object["choices"] as? [[String: Any]], !choices.isEmpty else { return [line] }

        var sawFinish = false
        for i in choices.indices {
            var choice = choices[i]
            var delta = choice["delta"] as? [String: Any] ?? [:]
            if let content = delta["content"] as? String {
                delta["content"] = restorer.feed(content)
            } else if let parts = delta["content"] as? [[String: Any]] {
                var newParts: [[String: Any]] = []
                var changed = false
                for var part in parts {
                    if let text = part["text"] as? String {
                        let forwarded = restorer.feed(text)
                        if forwarded != text { changed = true }
                        part["text"] = forwarded
                    }
                    newParts.append(part)
                }
                if changed { delta["content"] = newParts }
            }
            choice["delta"] = delta
            if let finish = choice["finish_reason"] as? String, !finish.isEmpty { sawFinish = true }
            choices[i] = choice
        }

        var newObject = object
        newObject["choices"] = choices
        let encoded = "data: " + (JSONUtil.string(from: newObject) ?? "{}")
        if sawFinish {
            let tail = restorer.finish()
            if !tail.isEmpty {
                return [syntheticChatLine(text: tail), "", encoded]
            }
        }
        return [encoded]
    }

    // MARK: - Anthropic

    private func processAnthropic(line: String, object: [String: Any]) -> [String] {
        let type = object["type"] as? String ?? ""
        switch type {
        case "content_block_start":
            let index = JSONUtil.intValue(object["index"]) ?? 0
            if let block = object["content_block"] as? [String: Any], (block["type"] as? String) == "text" {
                anthropicTextBlockIndex = index
            }
            return [line]
        case "content_block_delta":
            let index = JSONUtil.intValue(object["index"]) ?? 0
            guard var delta = object["delta"] as? [String: Any],
                  (delta["type"] as? String) == "text_delta",
                  let text = delta["text"] as? String else { return [line] }
            anthropicTextBlockIndex = index
            delta["text"] = restorer.feed(text)
            var newObject = object
            newObject["delta"] = delta
            return ["data: " + (JSONUtil.string(from: newObject) ?? "{}")]
        case "message_stop":
            let tail = restorer.finish()
            if !tail.isEmpty, let index = anthropicTextBlockIndex {
                return ["event: content_block_delta", "data: " + anthropicDeltaJSON(index: index, text: tail), "", line]
            }
            return [line]
        default:
            return [line]
        }
    }

    // MARK: - Gemini

    private func processGemini(line: String, object: [String: Any]) -> [String] {
        if let model = object["modelVersion"] as? String, !model.isEmpty { geminiModel = model }
        guard var candidates = object["candidates"] as? [[String: Any]], !candidates.isEmpty else { return [line] }

        var sawFinish = false
        for i in candidates.indices {
            var candidate = candidates[i]
            if let finish = candidate["finishReason"] as? String, !finish.isEmpty { sawFinish = true }
            if var content = candidate["content"] as? [String: Any], var parts = content["parts"] as? [[String: Any]] {
                for j in parts.indices {
                    if JSONUtil.boolValue(parts[j]["thought"]) == true { continue }
                    if let text = parts[j]["text"] as? String {
                        parts[j]["text"] = restorer.feed(text)
                    }
                }
                content["parts"] = parts
                candidate["content"] = content
            }
            candidates[i] = candidate
        }

        var newObject = object
        newObject["candidates"] = candidates
        let encoded = "data: " + (JSONUtil.string(from: newObject) ?? "{}")
        if sawFinish {
            let tail = restorer.finish()
            if !tail.isEmpty {
                return ["data: " + geminiChunkJSON(text: tail), "", encoded]
            }
        }
        return [encoded]
    }

    // MARK: - OpenAI Responses

    private func processResponses(line: String, object: [String: Any]) -> [String] {
        let type = object["type"] as? String ?? ""
        if let seq = JSONUtil.intValue(object["sequence_number"]) { responsesSequence = max(responsesSequence, seq + 1) }
        if let item = object["item_id"] as? String, !item.isEmpty { responsesItemID = item }
        if let idx = JSONUtil.intValue(object["output_index"]) { responsesOutputIndex = idx }
        if let idx = JSONUtil.intValue(object["content_index"]) { responsesContentIndex = idx }

        switch type {
        case "response.output_text.delta":
            var newObject = object
            if let delta = object["delta"] as? String {
                newObject["delta"] = restorer.feed(delta)
            }
            return ["data: " + (JSONUtil.string(from: newObject) ?? "{}")]
        case "response.output_text.done":
            var newObject = object
            if let text = object["text"] as? String {
                newObject["text"] = restorer.restoreCompleted(text)
            }
            return ["data: " + (JSONUtil.string(from: newObject) ?? "{}")]
        case "response.completed", "response.incomplete", "response.failed":
            let tail = restorer.finish()
            if !tail.isEmpty, !responsesItemID.isEmpty {
                return responsesDeltaLines(text: tail) + ["", line]
            }
            return [line]
        default:
            return [line]
        }
    }
}

import Foundation

public enum RequestTranslator {
    // MARK: Compatibility matrix

    /// Cross-protocol translation is supported into OpenAI Chat, Anthropic and Gemini.
    /// OpenAI Responses is supported as a pass-through target only.
    public static func canTranslate(client: UpstreamProtocol, to upstream: UpstreamProtocol) -> Bool {
        if client == upstream { return true }
        switch upstream {
        case .openAIChat: return true // Chat, Responses, Anthropic and Gemini can all target an OpenAI-compatible upstream
        case .anthropic, .gemini: return client == .openAIChat
        case .openAIResponses: return client == .openAIResponses
        }
    }

    // MARK: Parsing client requests

    public static func parseClientRequest(protocolType: UpstreamProtocol, data: Data) throws -> CanonicalRequest {
        guard let object = JSONUtil.object(from: data) else {
            throw JNError.badRequest("请求体必须是合法的 JSON 对象")
        }
        switch protocolType {
        case .openAIChat: return try parseOpenAIChat(object)
        case .openAIResponses: return try parseOpenAIResponses(object)
        case .anthropic: return try parseAnthropic(object)
        case .gemini: return try parseGemini(object)
        }
    }

    // MARK: OpenAI Chat client

    private static func parseOpenAIChat(_ object: [String: Any]) throws -> CanonicalRequest {
        var systemParts: [String] = []
        var messages: [CanonicalMessage] = []
        for raw in JSONUtil.array(object["messages"]) {
            let role = raw["role"] as? String ?? "user"
            let contentValue = raw["content"]
            let parsedParts = parseOpenAIContent(contentValue)
            switch role {
            case "system", "developer":
                if !parsedParts.text.isEmpty { systemParts.append(parsedParts.text) }
            case "assistant":
                var calls: [CanonicalToolCall] = []
                for toolCall in JSONUtil.array(raw["tool_calls"]) {
                    let function = toolCall["function"] as? [String: Any] ?? [:]
                    let id = toolCall["id"] as? String ?? "call_" + UUID().uuidString.prefix(8)
                    let name = function["name"] as? String ?? toolCall["name"] as? String ?? ""
                    let argumentsValue = function["arguments"]
                    let arguments: String
                    if let str = argumentsValue as? String { arguments = str }
                    else if let value = argumentsValue, let data = JSONUtil.data(from: value), let str = String(data: data, encoding: .utf8) { arguments = str }
                    else { arguments = "{}" }
                    if !name.isEmpty { calls.append(CanonicalToolCall(id: id, name: name, argumentsJSON: arguments)) }
                }
                // Legacy function_call support
                if calls.isEmpty, let legacy = raw["function_call"] as? [String: Any], let name = legacy["name"] as? String {
                    let args = legacy["arguments"] as? String ?? "{}"
                    calls.append(CanonicalToolCall(id: "call_" + UUID().uuidString.prefix(8), name: name, argumentsJSON: args))
                }
                messages.append(CanonicalMessage(role: "assistant", text: parsedParts.text, toolCalls: calls))
            case "tool", "function":
                let callID = raw["tool_call_id"] as? String ?? raw["name"] as? String ?? ""
                messages.append(CanonicalMessage(role: "tool", text: parsedParts.text, toolResult: CanonicalToolResult(callID: callID, content: parsedParts.text)))
            default:
                messages.append(CanonicalMessage(role: "user", text: parsedParts.text, images: parsedParts.images))
            }
        }
        var tools: [CanonicalTool] = []
        for rawTool in JSONUtil.array(object["tools"]) {
            let function = rawTool["function"] as? [String: Any] ?? rawTool
            guard let name = function["name"] as? String, !name.isEmpty else { continue }
            tools.append(CanonicalTool(name: name, description: function["description"] as? String ?? "", parameters: function["parameters"] ?? ["type": "object", "properties": [String: Any]()]))
        }
        var toolChoice: CanonicalToolChoice?
        if let choice = object["tool_choice"] as? String {
            switch choice {
            case "none": toolChoice = .none
            case "required": toolChoice = .required
            default: toolChoice = .auto
            }
        } else if let choice = object["tool_choice"] as? [String: Any] {
            if let function = choice["function"] as? [String: Any], let name = function["name"] as? String { toolChoice = .tool(name) }
            else if let name = choice["name"] as? String { toolChoice = .tool(name) }
        }
        let stop: [String]
        if let s = object["stop"] as? String { stop = [s] }
        else if let arr = object["stop"] as? [String] { stop = arr }
        else { stop = [] }
        return CanonicalRequest(
            model: object["model"] as? String ?? "",
            system: systemParts.joined(separator: "\n\n"),
            messages: messages,
            tools: tools,
            toolChoice: toolChoice,
            maxTokens: JSONUtil.intValue(object["max_completion_tokens"]) ?? JSONUtil.intValue(object["max_tokens"]),
            temperature: JSONUtil.doubleValue(object["temperature"]),
            topP: JSONUtil.doubleValue(object["top_p"]),
            stop: stop,
            stream: JSONUtil.boolValue(object["stream"]) ?? false
        )
    }

    private static func parseOpenAIContent(_ value: Any?) -> (text: String, images: [CanonicalImage]) {
        if let string = value as? String { return (string, []) }
        guard let parts = value as? [[String: Any]] else { return ("", []) }
        var texts: [String] = []
        var images: [CanonicalImage] = []
        for part in parts {
            let type = part["type"] as? String ?? ""
            switch type {
            case "text", "input_text", "output_text":
                if let text = part["text"] as? String { texts.append(text) }
            case "image_url":
                let imageValue = part["image_url"]
                let urlString = (imageValue as? [String: Any])?["url"] as? String ?? (imageValue as? String)
                if let urlString, let image = makeImage(fromURLString: urlString) { images.append(image) }
            case "input_image":
                if let urlString = part["image_url"] as? String ?? part["url"] as? String, let image = makeImage(fromURLString: urlString) { images.append(image) }
            default:
                if let text = part["text"] as? String { texts.append(text) }
            }
        }
        return (texts.joined(separator: "\n"), images)
    }

    public static func makeImage(fromURLString urlString: String) -> CanonicalImage? {
        if urlString.hasPrefix("data:"), let comma = urlString.firstIndex(of: ",") {
            let header = String(urlString[urlString.index(urlString.startIndex, offsetBy: 5)..<comma])
            let mime = header.split(separator: ";").first.map(String.init) ?? "image/png"
            let data = String(urlString[urlString.index(after: comma)...])
            return CanonicalImage(mimeType: mime, base64: data)
        }
        if urlString.hasPrefix("http://") || urlString.hasPrefix("https://") {
            return CanonicalImage(mimeType: "image/*", url: urlString)
        }
        return nil
    }

    // MARK: Anthropic Messages client

    private static func parseAnthropic(_ object: [String: Any]) throws -> CanonicalRequest {
        var system = ""
        if let s = object["system"] as? String { system = s }
        else if let blocks = object["system"] as? [[String: Any]] {
            system = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n\n")
        }
        var messages: [CanonicalMessage] = []
        for raw in JSONUtil.array(object["messages"]) {
            let role = raw["role"] as? String ?? "user"
            if let string = raw["content"] as? String {
                messages.append(CanonicalMessage(role: role, text: string))
                continue
            }
            let blocks = raw["content"] as? [[String: Any]] ?? []
            if role == "assistant" {
                var texts: [String] = []
                var calls: [CanonicalToolCall] = []
                for block in blocks {
                    switch block["type"] as? String ?? "" {
                    case "text": if let t = block["text"] as? String { texts.append(t) }
                    case "tool_use":
                        let id = block["id"] as? String ?? "call_" + UUID().uuidString.prefix(8)
                        let name = block["name"] as? String ?? ""
                        let args = JSONUtil.string(from: block["input"] ?? [String: Any]()) ?? "{}"
                        calls.append(CanonicalToolCall(id: id, name: name, argumentsJSON: args))
                    default: break
                    }
                }
                messages.append(CanonicalMessage(role: "assistant", text: texts.joined(), toolCalls: calls))
            } else {
                var texts: [String] = []
                var images: [CanonicalImage] = []
                var pendingResults: [CanonicalToolResult] = []
                for block in blocks {
                    switch block["type"] as? String ?? "" {
                    case "text": if let t = block["text"] as? String { texts.append(t) }
                    case "image":
                        if let source = block["source"] as? [String: Any] {
                            if source["type"] as? String == "base64", let data = source["data"] as? String {
                                images.append(CanonicalImage(mimeType: source["media_type"] as? String ?? "image/png", base64: data))
                            } else if source["type"] as? String == "url", let url = source["url"] as? String {
                                images.append(CanonicalImage(mimeType: "image/*", url: url))
                            }
                        }
                    case "tool_result":
                        let callID = block["tool_use_id"] as? String ?? ""
                        let resultText = contentToPlainText(block["content"])
                        pendingResults.append(CanonicalToolResult(callID: callID, content: resultText, isError: JSONUtil.boolValue(block["is_error"]) ?? false))
                    default: break
                    }
                }
                if !pendingResults.isEmpty {
                    for (index, result) in pendingResults.enumerated() {
                        var message = CanonicalMessage(role: "tool", text: result.content, toolResult: result)
                        if index == 0 { message.text = texts.joined(separator: "\n") + (texts.isEmpty ? "" : "\n") + result.content }
                        messages.append(message)
                    }
                    if !texts.isEmpty || !images.isEmpty {
                        messages.append(CanonicalMessage(role: "user", text: texts.joined(separator: "\n"), images: images))
                    }
                } else {
                    messages.append(CanonicalMessage(role: "user", text: texts.joined(separator: "\n"), images: images))
                }
            }
        }
        var tools: [CanonicalTool] = []
        for rawTool in JSONUtil.array(object["tools"]) {
            guard let name = rawTool["name"] as? String, !name.isEmpty else { continue }
            tools.append(CanonicalTool(name: name, description: rawTool["description"] as? String ?? "", parameters: rawTool["input_schema"] ?? ["type": "object", "properties": [String: Any]()]))
        }
        var toolChoice: CanonicalToolChoice?
        if let choice = object["tool_choice"] as? [String: Any], let type = choice["type"] as? String {
            switch type {
            case "any": toolChoice = .required
            case "none": toolChoice = CanonicalToolChoice.none
            case "tool": toolChoice = .tool(choice["name"] as? String ?? "")
            default: toolChoice = .auto
            }
        }
        return CanonicalRequest(
            model: object["model"] as? String ?? "",
            system: system,
            messages: messages,
            tools: tools,
            toolChoice: toolChoice,
            maxTokens: JSONUtil.intValue(object["max_tokens"]),
            temperature: JSONUtil.doubleValue(object["temperature"]),
            topP: JSONUtil.doubleValue(object["top_p"]),
            stop: (object["stop_sequences"] as? [String]) ?? [],
            stream: JSONUtil.boolValue(object["stream"]) ?? false
        )
    }

    private static func contentToPlainText(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let blocks = value as? [[String: Any]] {
            return blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        if let value, let s = JSONUtil.string(from: value) { return s }
        return ""
    }

    // MARK: OpenAI Responses client

    private static func parseOpenAIResponses(_ object: [String: Any]) throws -> CanonicalRequest {
        var systemParts: [String] = []
        if let instructions = object["instructions"] as? String, !instructions.isEmpty { systemParts.append(instructions) }
        var messages: [CanonicalMessage] = []
        if let inputString = object["input"] as? String {
            messages.append(CanonicalMessage(role: "user", text: inputString))
        } else if let items = object["input"] as? [[String: Any]] {
            for item in items {
                let type = item["type"] as? String ?? ""
                if type == "function_call" {
                    let callID = item["call_id"] as? String ?? item["id"] as? String ?? "call_" + UUID().uuidString.prefix(8)
                    let name = item["name"] as? String ?? ""
                    let args: String
                    if let s = item["arguments"] as? String { args = s }
                    else if let a = item["arguments"], let s = JSONUtil.string(from: a) { args = s }
                    else { args = "{}" }
                    messages.append(CanonicalMessage(role: "assistant", toolCalls: [CanonicalToolCall(id: callID, name: name, argumentsJSON: args)]))
                } else if type == "function_call_output" {
                    let callID = item["call_id"] as? String ?? ""
                    let output = contentToPlainText(item["output"])
                    messages.append(CanonicalMessage(role: "tool", text: output, toolResult: CanonicalToolResult(callID: callID, content: output)))
                } else {
                    let role = item["role"] as? String ?? "user"
                    let parsed = parseOpenAIContent(item["content"])
                    switch role {
                    case "system", "developer":
                        if !parsed.text.isEmpty { systemParts.append(parsed.text) }
                    case "assistant":
                        messages.append(CanonicalMessage(role: "assistant", text: parsed.text, images: parsed.images))
                    default:
                        messages.append(CanonicalMessage(role: "user", text: parsed.text, images: parsed.images))
                    }
                }
            }
        }
        var tools: [CanonicalTool] = []
        for rawTool in JSONUtil.array(object["tools"]) {
            let function = rawTool["function"] as? [String: Any] ?? rawTool
            let type = rawTool["type"] as? String ?? "function"
            guard type == "function" || rawTool["function"] != nil, let name = function["name"] as? String, !name.isEmpty else { continue }
            tools.append(CanonicalTool(name: name, description: function["description"] as? String ?? "", parameters: function["parameters"] ?? ["type": "object", "properties": [String: Any]()]))
        }
        var toolChoice: CanonicalToolChoice?
        if let choice = object["tool_choice"] as? String {
            switch choice {
            case "none": toolChoice = .none
            case "required": toolChoice = .required
            default: toolChoice = .auto
            }
        } else if let choice = object["tool_choice"] as? [String: Any] {
            if let name = choice["name"] as? String { toolChoice = .tool(name) }
            else if let function = choice["function"] as? [String: Any], let name = function["name"] as? String { toolChoice = .tool(name) }
        }
        return CanonicalRequest(
            model: object["model"] as? String ?? "",
            system: systemParts.joined(separator: "\n\n"),
            messages: messages,
            tools: tools,
            toolChoice: toolChoice,
            maxTokens: JSONUtil.intValue(object["max_output_tokens"]) ?? JSONUtil.intValue(object["max_tokens"]),
            temperature: JSONUtil.doubleValue(object["temperature"]),
            topP: JSONUtil.doubleValue(object["top_p"]),
            stop: [],
            stream: JSONUtil.boolValue(object["stream"]) ?? false
        )
    }

    // MARK: Gemini client

    private static func parseGemini(_ object: [String: Any]) throws -> CanonicalRequest {
        var system = ""
        if let s = object["systemInstruction"] as? String ?? object["system_instruction"] as? String { system = s }
        else if let instruction = object["systemInstruction"] as? [String: Any] ?? object["system_instruction"] as? [String: Any] {
            system = geminiPartsToText(JSONUtil.array(instruction["parts"]))
        } else if let instruction = object["systemInstruction"] as? [[String: Any]] ?? object["system_instruction"] as? [[String: Any]] {
            system = instruction.flatMap { geminiPartsToText(JSONUtil.array($0["parts"])).split(separator: "\n").map(String.init) }.joined(separator: "\n")
        }
        var messages: [CanonicalMessage] = []
        var callNameToID: [String: String] = [:]
        for raw in JSONUtil.array(object["contents"]) {
            let rawRole = raw["role"] as? String ?? "user"
            let parts = JSONUtil.array(raw["parts"])
            var texts: [String] = []
            var images: [CanonicalImage] = []
            var toolCalls: [CanonicalToolCall] = []
            var toolResults: [CanonicalToolResult] = []
            for part in parts {
                if let text = part["text"] as? String { texts.append(text) }
                if let inline = part["inlineData"] as? [String: Any] ?? part["inline_data"] as? [String: Any], let data = inline["data"] as? String {
                    images.append(CanonicalImage(mimeType: inline["mimeType"] as? String ?? inline["mime_type"] as? String ?? "image/png", base64: data))
                }
                if let file = part["fileData"] as? [String: Any] ?? part["file_data"] as? [String: Any], let uri = file["fileUri"] as? String ?? file["file_uri"] as? String {
                    images.append(CanonicalImage(mimeType: file["mimeType"] as? String ?? file["mime_type"] as? String ?? "image/*", url: uri))
                }
                if let call = part["functionCall"] as? [String: Any] ?? part["function_call"] as? [String: Any] {
                    let name = call["name"] as? String ?? ""
                    let id = "call_" + UUID().uuidString.prefix(8)
                    callNameToID[name] = id
                    let args = JSONUtil.string(from: call["args"] ?? [String: Any]()) ?? "{}"
                    toolCalls.append(CanonicalToolCall(id: id, name: name, argumentsJSON: args))
                }
                if let response = part["functionResponse"] as? [String: Any] ?? part["function_response"] as? [String: Any] {
                    let name = response["name"] as? String ?? ""
                    let content = JSONUtil.string(from: response["response"] ?? [:]) ?? "{}"
                    toolResults.append(CanonicalToolResult(callID: callNameToID[name] ?? name, content: content))
                }
            }
            if !toolResults.isEmpty {
                for result in toolResults {
                    messages.append(CanonicalMessage(role: "tool", text: result.content, toolResult: result))
                }
                if !texts.isEmpty || !images.isEmpty { messages.append(CanonicalMessage(role: "user", text: texts.joined(separator: "\n"), images: images)) }
            } else if rawRole == "model" || rawRole == "assistant" {
                messages.append(CanonicalMessage(role: "assistant", text: texts.joined(separator: "\n"), toolCalls: toolCalls))
            } else if rawRole == "function" || rawRole == "tool" {
                messages.append(CanonicalMessage(role: "tool", text: texts.joined(separator: "\n")))
            } else {
                messages.append(CanonicalMessage(role: "user", text: texts.joined(separator: "\n"), images: images))
            }
        }
        var tools: [CanonicalTool] = []
        for rawTool in JSONUtil.array(object["tools"]) {
            let declarations = JSONUtil.array(rawTool["functionDeclarations"] ?? rawTool["function_declarations"])
            for decl in declarations {
                guard let name = decl["name"] as? String, !name.isEmpty else { continue }
                var parameters = decl["parameters"] ?? decl["parametersJsonSchema"] ?? ["type": "object", "properties": [String: Any]()]
                parameters = sanitizeGeminiSchema(parameters)
                tools.append(CanonicalTool(name: name, description: decl["description"] as? String ?? "", parameters: parameters))
            }
        }
        var toolChoice: CanonicalToolChoice?
        if let config = object["toolConfig"] as? [String: Any] ?? object["tool_config"] as? [String: Any],
           let calling = config["functionCallingConfig"] as? [String: Any] ?? config["function_calling_config"] as? [String: Any],
           let mode = calling["mode"] as? String {
            switch mode.uppercased() {
            case "NONE": toolChoice = CanonicalToolChoice.none
            case "ANY": toolChoice = .required
            default: toolChoice = .auto
            }
        }
        let generation = object["generationConfig"] as? [String: Any] ?? object["generation_config"] as? [String: Any] ?? [:]
        return CanonicalRequest(
            model: "",
            system: system,
            messages: messages,
            tools: tools,
            toolChoice: toolChoice,
            maxTokens: JSONUtil.intValue(generation["maxOutputTokens"] ?? generation["max_output_tokens"]),
            temperature: JSONUtil.doubleValue(generation["temperature"]),
            topP: JSONUtil.doubleValue(generation["topP"] ?? generation["top_p"]),
            stop: (generation["stopSequences"] as? [String]) ?? (generation["stop_sequences"] as? [String]) ?? [],
            stream: false
        )
    }

    private static func geminiPartsToText(_ parts: [[String: Any]]) -> String {
        parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    private static func sanitizeGeminiSchema(_ value: Any) -> Any {
        // Gemini's OpenAPI subset rejects JSON Schema keywords such as additionalProperties / $schema.
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, child) in dictionary {
                if ["$schema", "additionalProperties", "default", "title"].contains(key) { continue }
                result[key] = sanitizeGeminiSchema(child)
            }
            return result
        }
        if let array = value as? [Any] { return array.map { sanitizeGeminiSchema($0) } }
        return value
    }

    // MARK: Upstream request builders

    public static func buildUpstreamRequest(canonical: CanonicalRequest, provider: Provider, apiKey: String, model: String, stream: Bool, streamIncludeUsage: Bool = false) throws -> URLRequest {
        switch provider.protocolType {
        case .openAIChat:
            return try buildChatUpstream(canonical: canonical, provider: provider, apiKey: apiKey, model: model, stream: stream, includeUsage: streamIncludeUsage)
        case .anthropic:
            return try buildAnthropicUpstream(canonical: canonical, provider: provider, apiKey: apiKey, model: model, stream: stream)
        case .gemini:
            return try buildGeminiUpstream(canonical: canonical, provider: provider, apiKey: apiKey, model: model, stream: stream)
        case .openAIResponses:
            throw JNError.badRequest("当前版本仅支持 OpenAI Responses 协议原样透传，请在提供商配置中选择 Responses 协议并使用 Responses 客户端。")
        }
    }

    public static func chatCompletionsURL(baseURL: String) -> URL? {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if base.hasSuffix("/chat/completions") { return URL(string: base) }
        return URL(string: base + "/chat/completions")
    }

    public static func anthropicMessagesURL(baseURL: String) -> URL? {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if base.hasSuffix("/messages") { return URL(string: base) }
        if base.hasSuffix("/v1") { return URL(string: base + "/messages") }
        return URL(string: base + "/v1/messages")
    }

    public static func geminiURL(baseURL: String, model: String, stream: Bool) -> URL? {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let encoded = model.addingPercentEncoding(withAllowedCharacters: allowed) ?? model
        let action = stream ? "streamGenerateContent?alt=sse" : "generateContent"
        if base.contains(":generateContent") || base.contains(":streamGenerateContent") { return URL(string: base) }
        return URL(string: base + "/models/" + encoded + ":" + action)
    }

    private static func applyCommonHeaders(_ request: inout URLRequest, provider: Provider) {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = TimeInterval(max(provider.timeoutSeconds, 10))
        for (key, value) in provider.extraHeaders where !key.isEmpty {
            request.setValue(value, forHTTPHeaderField: key)
        }
    }

    private static func buildChatUpstream(canonical: CanonicalRequest, provider: Provider, apiKey: String, model: String, stream: Bool, includeUsage: Bool) throws -> URLRequest {
        guard let url = chatCompletionsURL(baseURL: provider.normalizedBaseURL) else {
            throw JNError.invalidConfiguration("提供商的 Base URL 无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        applyCommonHeaders(&request, provider: provider)
        if !apiKey.isEmpty { request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization") }

        var messages: [[String: Any]] = []
        if !canonical.system.isEmpty { messages.append(["role": "system", "content": canonical.system]) }
        for message in canonical.messages {
            switch message.role {
            case "system":
                if !message.text.isEmpty { messages.append(["role": "system", "content": message.text]) }
            case "assistant":
                var dict: [String: Any] = ["role": "assistant"]
                if message.images.isEmpty {
                    dict["content"] = message.text.isEmpty && !message.toolCalls.isEmpty ? NSNull() : message.text
                } else {
                    dict["content"] = chatContentParts(text: message.text, images: message.images)
                }
                if !message.toolCalls.isEmpty {
                    dict["tool_calls"] = message.toolCalls.map { call -> [String: Any] in
                        ["id": call.id, "type": "function", "function": ["name": call.name, "arguments": call.argumentsJSON]]
                    }
                }
                messages.append(dict)
            case "tool":
                let callID = message.toolResult?.callID ?? ""
                messages.append(["role": "tool", "tool_call_id": callID, "content": message.toolResult?.content ?? message.text])
            default:
                if message.images.isEmpty {
                    messages.append(["role": "user", "content": message.text])
                } else {
                    messages.append(["role": "user", "content": chatContentParts(text: message.text, images: message.images)])
                }
            }
        }
        var body: [String: Any] = ["model": model, "messages": messages, "stream": stream]
        if provider.template == .openai {
            if let maxTokens = canonical.maxTokens { body["max_completion_tokens"] = maxTokens }
        } else if let maxTokens = canonical.maxTokens {
            body["max_tokens"] = maxTokens
        }
        if let temperature = canonical.temperature { body["temperature"] = temperature }
        if let topP = canonical.topP { body["top_p"] = topP }
        if !canonical.stop.isEmpty { body["stop"] = canonical.stop }
        if !canonical.tools.isEmpty {
            body["tools"] = canonical.tools.map { tool -> [String: Any] in
                ["type": "function", "function": ["name": tool.name, "description": tool.description, "parameters": tool.parameters]]
            }
            switch canonical.toolChoice {
            case .some(.auto): body["tool_choice"] = "auto"
            case .some(.none): body["tool_choice"] = "none"
            case .some(.required): body["tool_choice"] = "required"
            case .some(.tool(let name)): body["tool_choice"] = ["type": "function", "function": ["name": name]]
            case .none: break
            }
        }
        if stream && includeUsage { body["stream_options"] = ["include_usage": true] }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func chatContentParts(text: String, images: [CanonicalImage]) -> [[String: Any]] {
        var parts: [[String: Any]] = []
        if !text.isEmpty { parts.append(["type": "text", "text": text]) }
        for image in images {
            if let base64 = image.base64 {
                parts.append(["type": "image_url", "image_url": ["url": "data:\(image.mimeType);base64,\(base64)"]])
            } else if let url = image.url {
                parts.append(["type": "image_url", "image_url": ["url": url]])
            }
        }
        return parts
    }

    private static func buildAnthropicUpstream(canonical: CanonicalRequest, provider: Provider, apiKey: String, model: String, stream: Bool) throws -> URLRequest {
        guard let url = anthropicMessagesURL(baseURL: provider.normalizedBaseURL) else {
            throw JNError.invalidConfiguration("提供商的 Base URL 无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        applyCommonHeaders(&request, provider: provider)
        if !apiKey.isEmpty { request.setValue(apiKey, forHTTPHeaderField: "x-api-key") }
        if request.value(forHTTPHeaderField: "anthropic-version") == nil {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }

        var anthropicMessages: [[String: Any]] = []
        func appendMessage(role: String, blocks: [[String: Any]]) {
            guard !blocks.isEmpty else { return }
            if let last = anthropicMessages.last, (last["role"] as? String) == role, let existing = last["content"] as? [[String: Any]] {
                anthropicMessages[anthropicMessages.count - 1]["content"] = existing + blocks
            } else {
                anthropicMessages.append(["role": role, "content": blocks])
            }
        }
        if !canonical.system.isEmpty {
            // system is sent separately; nothing to append here
        }
        for message in canonical.messages {
            switch message.role {
            case "system":
                continue
            case "assistant":
                var blocks: [[String: Any]] = []
                if !message.text.isEmpty { blocks.append(["type": "text", "text": message.text]) }
                for call in message.toolCalls {
                    var input: Any = [String: Any]()
                    if let data = call.argumentsJSON.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) { input = object }
                    blocks.append(["type": "tool_use", "id": call.id, "name": call.name, "input": input])
                }
                appendMessage(role: "assistant", blocks: blocks)
            case "tool":
                if let result = message.toolResult {
                    let block: [String: Any] = ["type": "tool_result", "tool_use_id": result.callID, "content": result.content, "is_error": result.isError]
                    appendMessage(role: "user", blocks: [block])
                } else {
                    appendMessage(role: "user", blocks: [["type": "text", "text": message.text]])
                }
            default:
                var blocks: [[String: Any]] = []
                for image in message.images {
                    if let base64 = image.base64 {
                        blocks.append(["type": "image", "source": ["type": "base64", "media_type": image.mimeType, "data": base64]])
                    } else if let url = image.url {
                        blocks.append(["type": "image", "source": ["type": "url", "url": url]])
                    }
                }
                if !message.text.isEmpty || blocks.isEmpty { blocks.append(["type": "text", "text": message.text]) }
                appendMessage(role: "user", blocks: blocks)
            }
        }
        var body: [String: Any] = ["model": model, "messages": anthropicMessages, "max_tokens": canonical.maxTokens ?? 4096, "stream": stream]
        if !canonical.system.isEmpty { body["system"] = canonical.system }
        if let temperature = canonical.temperature { body["temperature"] = min(max(temperature, 0), 1) }
        if let topP = canonical.topP { body["top_p"] = min(max(topP, 0), 1) }
        if !canonical.stop.isEmpty { body["stop_sequences"] = canonical.stop }
        if !canonical.tools.isEmpty {
            body["tools"] = canonical.tools.map { tool -> [String: Any] in
                ["name": tool.name, "description": tool.description, "input_schema": tool.parameters]
            }
            switch canonical.toolChoice {
            case .some(.auto): body["tool_choice"] = ["type": "auto"]
            case .some(.none): body["tool_choice"] = ["type": "none"]
            case .some(.required): body["tool_choice"] = ["type": "any"]
            case .some(.tool(let name)): body["tool_choice"] = ["type": "tool", "name": name]
            case .none: break
            }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func buildGeminiUpstream(canonical: CanonicalRequest, provider: Provider, apiKey: String, model: String, stream: Bool) throws -> URLRequest {
        guard let url = geminiURL(baseURL: provider.normalizedBaseURL, model: model, stream: stream) else {
            throw JNError.invalidConfiguration("提供商的 Base URL 无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        applyCommonHeaders(&request, provider: provider)
        if !apiKey.isEmpty { request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key") }

        func appendContent(role: String, parts: [[String: Any]]) {
            guard !parts.isEmpty else { return }
            if let last = contents.last, (last["role"] as? String) == role, let existing = last["parts"] as? [[String: Any]] {
                contents[contents.count - 1]["parts"] = existing + parts
            } else {
                contents.append(["role": role, "parts": parts])
            }
        }
        var contents: [[String: Any]] = []
        for message in canonical.messages {
            switch message.role {
            case "system":
                continue
            case "assistant":
                var parts: [[String: Any]] = []
                if !message.text.isEmpty { parts.append(["text": message.text]) }
                for call in message.toolCalls {
                    parts.append(["functionCall": ["name": call.name, "args": call.argumentsObject]])
                }
                appendContent(role: "model", parts: parts)
            case "tool":
                if let result = message.toolResult {
                    let name = toolNameForCall(result.callID, messages: canonical.messages)
                    var responseObject: Any = ["result": result.content]
                    if let data = result.content.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) { responseObject = object }
                    appendContent(role: "user", parts: [["functionResponse": ["name": name, "response": responseObject]]])
                } else {
                    appendContent(role: "user", parts: [["text": message.text]])
                }
            default:
                var parts: [[String: Any]] = []
                if !message.text.isEmpty { parts.append(["text": message.text]) }
                for image in message.images {
                    if let base64 = image.base64 {
                        parts.append(["inlineData": ["mimeType": image.mimeType, "data": base64]])
                    } else if let url = image.url {
                        parts.append(["fileData": ["mimeType": image.mimeType, "fileUri": url]])
                    }
                }
                appendContent(role: "user", parts: parts)
            }
        }
        var body: [String: Any] = ["contents": contents]
        if !canonical.system.isEmpty { body["systemInstruction"] = ["parts": [["text": canonical.system]]] }
        if !canonical.tools.isEmpty {
            let declarations = canonical.tools.map { tool -> [String: Any] in
                ["name": tool.name, "description": tool.description, "parameters": sanitizeGeminiSchema(tool.parameters)]
            }
            body["tools"] = [["functionDeclarations": declarations]]
            var config: [String: Any] = [:]
            switch canonical.toolChoice {
            case .some(.auto): config["mode"] = "AUTO"
            case .some(.none): config["mode"] = "NONE"
            case .some(.required): config["mode"] = "ANY"
            case .some(.tool(let name)): config["mode"] = "ANY"; config["allowedFunctionNames"] = [name]
            case .none: break
            }
            if !config.isEmpty { body["toolConfig"] = ["functionCallingConfig": config] }
        }
        var generation: [String: Any] = [:]
        if let maxTokens = canonical.maxTokens { generation["maxOutputTokens"] = maxTokens }
        if let temperature = canonical.temperature { generation["temperature"] = temperature }
        if let topP = canonical.topP { generation["topP"] = topP }
        if !canonical.stop.isEmpty { generation["stopSequences"] = canonical.stop }
        if !generation.isEmpty { body["generationConfig"] = generation }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func toolNameForCall(_ callID: String, messages: [CanonicalMessage]) -> String {
        for message in messages {
            for call in message.toolCalls where call.id == callID { return call.name }
        }
        return callID
    }
}

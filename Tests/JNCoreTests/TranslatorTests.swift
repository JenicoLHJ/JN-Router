import Foundation
import JNCore

final class TranslatorTests: XCTestCase {
    func testCompatibilityMatrix() {
        XCTAssertTrue(RequestTranslator.canTranslate(client: .anthropic, to: .anthropic))
        XCTAssertTrue(RequestTranslator.canTranslate(client: .anthropic, to: .openAIChat))
        XCTAssertFalse(RequestTranslator.canTranslate(client: .anthropic, to: .gemini))
        XCTAssertTrue(RequestTranslator.canTranslate(client: .openAIResponses, to: .openAIChat))
        XCTAssertTrue(RequestTranslator.canTranslate(client: .openAIResponses, to: .openAIResponses))
        XCTAssertFalse(RequestTranslator.canTranslate(client: .openAIChat, to: .openAIResponses))
        XCTAssertTrue(RequestTranslator.canTranslate(client: .openAIChat, to: .anthropic))
        XCTAssertTrue(RequestTranslator.canTranslate(client: .openAIChat, to: .gemini))
        XCTAssertFalse(RequestTranslator.canTranslate(client: .gemini, to: .anthropic))
        XCTAssertFalse(RequestTranslator.canTranslate(client: .gemini, to: .openAIResponses))
    }

    func testAnthropicClientToOpenAIChatUpstream() throws {
        let body: [String: Any] = [
            "model": "claude-sonnet-4-5",
            "max_tokens": 256,
            "system": "Be concise",
            "temperature": 0.2,
            "messages": [["role": "user", "content": "Hello"]],
            "stream": false
        ]
        let canonical = try RequestTranslator.parseClientRequest(protocolType: .anthropic, data: try JSONSerialization.data(withJSONObject: body))
        XCTAssertEqual(canonical.system, "Be concise")
        XCTAssertEqual(canonical.messages.count, 1)
        XCTAssertEqual(canonical.messages.first?.text, "Hello")
        XCTAssertEqual(canonical.maxTokens, 256)

        let provider = Provider(name: "Mock", template: .custom, protocolType: .openAIChat, baseURL: "http://127.0.0.1:9999/v1", models: ["*"])
        let request = try RequestTranslator.buildUpstreamRequest(canonical: canonical, provider: provider, apiKey: "upstream-key", model: "gpt-4.1", stream: false)
        XCTAssertEqual(request.url?.path, "/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer upstream-key")
        for key in (request.allHTTPHeaderFields ?? [:]).keys {
            XCTAssertFalse(key.lowercased().contains("jn-router"))
            XCTAssertFalse(key.lowercased().contains("jn_router"))
        }
        let sent = try XCTUnwrap(JSONUtil.object(from: try XCTUnwrap(request.httpBody)))
        XCTAssertEqual(sent["model"] as? String, "gpt-4.1")
        XCTAssertEqual(sent["stream"] as? Bool, false)
        XCTAssertEqual(sent["max_tokens"] as? Int, 256)
        XCTAssertEqual(sent["temperature"] as? Double, 0.2)
        let messages = try XCTUnwrap(sent["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0]["role"] as? String, "system")
        XCTAssertEqual(messages[0]["content"] as? String, "Be concise")
        XCTAssertEqual(messages[1]["role"] as? String, "user")
        XCTAssertEqual(messages[1]["content"] as? String, "Hello")
    }

    func testOpenAIChatClientToAnthropicUpstream() throws {
        let body: [String: Any] = [
            "model": "claude-sonnet-4-5",
            "messages": [
                ["role": "system", "content": "You are a router test."],
                ["role": "user", "content": "Hello Claude"]
            ],
            "max_tokens": 128,
            "stream": false
        ]
        let canonical = try RequestTranslator.parseClientRequest(protocolType: .openAIChat, data: try JSONSerialization.data(withJSONObject: body))
        let provider = Provider(name: "Anthropic Mock", template: .custom, protocolType: .anthropic, baseURL: "https://api.anthropic.com", models: ["claude-*"])
        let request = try RequestTranslator.buildUpstreamRequest(canonical: canonical, provider: provider, apiKey: "sk-ant-upstream-key", model: "claude-sonnet-4-5", stream: false)
        XCTAssertEqual(request.url?.path, "/v1/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "sk-ant-upstream-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        for key in (request.allHTTPHeaderFields ?? [:]).keys {
            XCTAssertFalse(key.lowercased().contains("jn-router"))
        }
        let sent = try XCTUnwrap(JSONUtil.object(from: try XCTUnwrap(request.httpBody)))
        XCTAssertEqual(sent["model"] as? String, "claude-sonnet-4-5")
        XCTAssertEqual(sent["system"] as? String, "You are a router test.")
        XCTAssertEqual(sent["max_tokens"] as? Int, 128)
        let messages = try XCTUnwrap(sent["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages[0]["role"] as? String, "user")
        let blocks = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
        XCTAssertEqual(blocks.first?["type"] as? String, "text")
        XCTAssertEqual(blocks.first?["text"] as? String, "Hello Claude")
    }

    func testResponseParsingAndRenderingAcrossProtocols() throws {
        let chatJSON: [String: Any] = [
            "id": "chatcmpl-1",
            "object": "chat.completion",
            "created": 1700000000,
            "model": "gpt-4.1",
            "choices": [[
                "index": 0,
                "message": ["role": "assistant", "content": "Hello there"],
                "finish_reason": "stop"
            ]],
            "usage": ["prompt_tokens": 12, "completion_tokens": 5, "total_tokens": 17]
        ]
        let chatData = try JSONSerialization.data(withJSONObject: chatJSON)
        let canonical = try ResponseTranslator.parseUpstreamResponse(protocolType: .openAIChat, data: chatData, fallbackModel: "gpt-4.1")
        XCTAssertEqual(canonical.text, "Hello there")
        XCTAssertEqual(canonical.usage.inputTokens, 12)
        XCTAssertEqual(canonical.usage.outputTokens, 5)
        XCTAssertEqual(canonical.finishReason, "stop")

        let anthropicData = try ResponseTranslator.renderClientResponse(protocolType: .anthropic, response: canonical, requestedModel: "claude-sonnet-4-5")
        let anthropic = try XCTUnwrap(JSONUtil.object(from: anthropicData))
        XCTAssertEqual(anthropic["type"] as? String, "message")
        XCTAssertEqual(anthropic["role"] as? String, "assistant")
        XCTAssertEqual(anthropic["model"] as? String, "claude-sonnet-4-5")
        let content = try XCTUnwrap(anthropic["content"] as? [[String: Any]])
        XCTAssertEqual(content.first?["type"] as? String, "text")
        XCTAssertEqual(content.first?["text"] as? String, "Hello there")
        let usage = try XCTUnwrap(anthropic["usage"] as? [String: Any])
        XCTAssertEqual(usage["input_tokens"] as? Int, 12)
        XCTAssertEqual(usage["output_tokens"] as? Int, 5)

        let geminiData = try ResponseTranslator.renderClientResponse(protocolType: .gemini, response: canonical, requestedModel: "gemini-2.5-flash")
        let gemini = try XCTUnwrap(JSONUtil.object(from: geminiData))
        let candidates = try XCTUnwrap(gemini["candidates"] as? [[String: Any]])
        let parts = try XCTUnwrap((candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]])
        XCTAssertEqual(parts.first?["text"] as? String, "Hello there")

        let openaiData = try ResponseTranslator.renderClientResponse(protocolType: .openAIChat, response: canonical, requestedModel: "gpt-4.1")
        let openai = try XCTUnwrap(JSONUtil.object(from: openaiData))
        let choices = try XCTUnwrap(openai["choices"] as? [[String: Any]])
        let message = try XCTUnwrap(choices.first?["message"] as? [String: Any])
        XCTAssertEqual(message["content"] as? String, "Hello there")
    }

    func testErrorEnvelopeFormats() throws {
        let openai = try XCTUnwrap(JSONUtil.object(from: ResponseTranslator.errorBody(protocolType: .openAIChat, status: 401, message: "No token", code: "unauthorized")))
        let openaiError = try XCTUnwrap(openai["error"] as? [String: Any])
        XCTAssertEqual(openaiError["message"] as? String, "No token")
        XCTAssertEqual(openaiError["code"] as? String, "unauthorized")

        let anthropic = try XCTUnwrap(JSONUtil.object(from: ResponseTranslator.errorBody(protocolType: .anthropic, status: 401, message: "No token")))
        XCTAssertEqual(anthropic["type"] as? String, "error")
        let anthropicError = try XCTUnwrap(anthropic["error"] as? [String: Any])
        XCTAssertEqual(anthropicError["message"] as? String, "No token")

        let gemini = try XCTUnwrap(JSONUtil.object(from: ResponseTranslator.errorBody(protocolType: .gemini, status: 429, message: "Slow down")))
        let geminiError = try XCTUnwrap(gemini["error"] as? [String: Any])
        XCTAssertEqual(geminiError["code"] as? Int, 429)
        XCTAssertEqual(geminiError["message"] as? String, "Slow down")
    }

    func testStreamParserAndRenderers() throws {
        let parser = CanonicalStreamParser(protocolType: .openAIChat)
        var events: [CanonicalStreamEvent] = []
        let chunks = [
            #"{"id":"chatcmpl-s","object":"chat.completion.chunk","created":1700000000,"model":"gpt-4.1","choices":[{"index":0,"delta":{"role":"assistant","content":"Hel"},"finish_reason":null}]}"#,
            #"{"id":"chatcmpl-s","object":"chat.completion.chunk","created":1700000000,"model":"gpt-4.1","choices":[{"index":0,"delta":{"content":"lo"},"finish_reason":null}]}"#,
            #"{"id":"chatcmpl-s","object":"chat.completion.chunk","created":1700000000,"model":"gpt-4.1","choices":[{"index":0,"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":3,"completion_tokens":2,"total_tokens":5}}"#,
            "[DONE]"
        ]
        for chunk in chunks {
            events.append(contentsOf: try parser.consume(eventType: nil, data: chunk))
        }
        events.append(contentsOf: parser.finish())
        let text = events.compactMap { event -> String? in
            if case .textDelta(let value) = event { return value }
            return nil
        }.joined()
        XCTAssertEqual(text, "Hello")
        XCTAssertTrue(events.contains { if case .usage = $0 { return true } else { return false } })

        let anthropicRenderer = CanonicalStreamRenderer(clientProtocol: .anthropic, requestedModel: "claude-sonnet-4-5")
        var anthropicOut = events.flatMap { anthropicRenderer.consume($0) }.joined()
        anthropicOut += anthropicRenderer.finish().joined()
        XCTAssertTrue(anthropicOut.contains("event: message_start"))
        XCTAssertTrue(anthropicOut.contains("event: content_block_delta"))
        XCTAssertTrue(anthropicOut.contains("Hel"))
        XCTAssertTrue(anthropicOut.contains("lo"))
        XCTAssertTrue(anthropicOut.contains("event: message_stop"))

        let chatRenderer = CanonicalStreamRenderer(clientProtocol: .openAIChat, requestedModel: "gpt-4.1")
        var chatOut = events.flatMap { chatRenderer.consume($0) }.joined()
        chatOut += chatRenderer.finish().joined()
        XCTAssertTrue(chatOut.contains("data:"))
        XCTAssertTrue(chatOut.contains("[DONE]"))
        XCTAssertTrue(chatOut.contains("Hel"))
        XCTAssertTrue(chatOut.contains("lo"))

        let geminiRenderer = CanonicalStreamRenderer(clientProtocol: .gemini, requestedModel: "gemini-2.5-flash")
        var geminiOut = events.flatMap { geminiRenderer.consume($0) }.joined()
        geminiOut += geminiRenderer.finish().joined()
        XCTAssertTrue(geminiOut.contains("candidates"))
        XCTAssertTrue(geminiOut.contains("Hel"))
    }
}

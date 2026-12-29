import Foundation

public enum CanonicalToolChoice: Equatable, Sendable {
    case auto
    case none
    case required
    case tool(String)
}

public struct CanonicalImage: Equatable, Sendable {
    public var mimeType: String
    public var base64: String?
    public var url: String?

    public init(mimeType: String, base64: String? = nil, url: String? = nil) {
        self.mimeType = mimeType
        self.base64 = base64
        self.url = url
    }
}

public struct CanonicalToolCall: Equatable, Sendable {
    public var id: String
    public var name: String
    public var argumentsJSON: String

    public init(id: String, name: String, argumentsJSON: String) {
        self.id = id
        self.name = name
        self.argumentsJSON = argumentsJSON
    }

    public var argumentsObject: Any {
        if let data = argumentsJSON.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) { return object }
        return [String: Any]()
    }
}

public struct CanonicalToolResult: Equatable, Sendable {
    public var callID: String
    public var content: String
    public var isError: Bool

    public init(callID: String, content: String, isError: Bool = false) {
        self.callID = callID
        self.content = content
        self.isError = isError
    }
}

public struct CanonicalMessage: Equatable, Sendable {
    /// One of: system, user, assistant, tool
    public var role: String
    public var text: String
    public var images: [CanonicalImage]
    public var toolCalls: [CanonicalToolCall]
    public var toolResult: CanonicalToolResult?

    public init(role: String, text: String = "", images: [CanonicalImage] = [], toolCalls: [CanonicalToolCall] = [], toolResult: CanonicalToolResult? = nil) {
        self.role = role
        self.text = text
        self.images = images
        self.toolCalls = toolCalls
        self.toolResult = toolResult
    }
}

public struct CanonicalTool: Equatable, Sendable {
    public var name: String
    public var description: String
    public var parameters: Any

    public init(name: String, description: String, parameters: Any) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }

    public static func == (lhs: CanonicalTool, rhs: CanonicalTool) -> Bool {
        lhs.name == rhs.name && lhs.description == rhs.description && JSONUtil.string(from: lhs.parameters) == JSONUtil.string(from: rhs.parameters)
    }
}

public struct CanonicalRequest: Equatable, Sendable {
    public var model: String
    public var system: String
    public var messages: [CanonicalMessage]
    public var tools: [CanonicalTool]
    public var toolChoice: CanonicalToolChoice?
    public var maxTokens: Int?
    public var temperature: Double?
    public var topP: Double?
    public var stop: [String]
    public var stream: Bool

    public init(model: String = "", system: String = "", messages: [CanonicalMessage] = [], tools: [CanonicalTool] = [], toolChoice: CanonicalToolChoice? = nil, maxTokens: Int? = nil, temperature: Double? = nil, topP: Double? = nil, stop: [String] = [], stream: Bool = false) {
        self.model = model
        self.system = system
        self.messages = messages
        self.tools = tools
        self.toolChoice = toolChoice
        self.maxTokens = maxTokens
        self.temperature = temperature
        self.topP = topP
        self.stop = stop
        self.stream = stream
    }
}

public struct CanonicalUsage: Equatable, Sendable {
    public var inputTokens: Int
    public var outputTokens: Int

    public init(inputTokens: Int = 0, outputTokens: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }

    public var totalTokens: Int { inputTokens + outputTokens }
}

public struct CanonicalResponse: Equatable, Sendable {
    public var id: String
    public var model: String
    public var text: String
    public var thinking: String
    public var toolCalls: [CanonicalToolCall]
    public var finishReason: String
    public var usage: CanonicalUsage

    public init(id: String, model: String, text: String = "", thinking: String = "", toolCalls: [CanonicalToolCall] = [], finishReason: String = "stop", usage: CanonicalUsage = CanonicalUsage()) {
        self.id = id
        self.model = model
        self.text = text
        self.thinking = thinking
        self.toolCalls = toolCalls
        self.finishReason = finishReason
        self.usage = usage
    }
}

public enum CanonicalStreamEvent: Equatable, Sendable {
    case start(id: String, model: String)
    case textDelta(String)
    case thinkingDelta(String)
    case toolCallDelta(id: String, name: String, argumentsDelta: String)
    case usage(input: Int, output: Int)
    case finish(reason: String)
}

public enum FinishReason {
    public static func fromOpenAI(_ raw: String?) -> String {
        switch raw ?? "stop" {
        case "length": return "length"
        case "tool_calls", "function_call": return "tool_calls"
        case "content_filter": return "content_filter"
        default: return "stop"
        }
    }

    public static func toOpenAI(_ canonical: String) -> String {
        switch canonical {
        case "length": return "length"
        case "tool_calls": return "tool_calls"
        case "content_filter": return "content_filter"
        default: return "stop"
        }
    }

    public static func toAnthropic(_ canonical: String) -> String {
        switch canonical {
        case "length": return "max_tokens"
        case "tool_calls": return "tool_use"
        case "content_filter": return "refusal"
        default: return "end_turn"
        }
    }

    public static func fromAnthropic(_ raw: String?) -> String {
        switch raw ?? "end_turn" {
        case "max_tokens": return "length"
        case "tool_use": return "tool_calls"
        case "refusal": return "content_filter"
        default: return "stop"
        }
    }

    public static func toGemini(_ canonical: String) -> String {
        switch canonical {
        case "length": return "MAX_TOKENS"
        case "content_filter": return "SAFETY"
        case "tool_calls": return "STOP"
        default: return "STOP"
        }
    }

    public static func fromGemini(_ raw: String?) -> String {
        switch raw ?? "STOP" {
        case "MAX_TOKENS": return "length"
        case "SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT": return "content_filter"
        default: return "stop"
        }
    }
}

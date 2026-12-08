//
//  OpenAICompatibleChatClient.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation, CustomOCRModel, EndpointProtocolKind, AIProviderOAuthService, OpenAIResponsesOAuthAdapter, OCRKeychainStoring, URLSessionProtocol, ChatCompletionMessage, and RemoteOCRError
 * [OUTPUT]: provides OpenAICompatibleChatClient (unified OpenAI Chat Completions, OpenAI Responses OAuth SSE, and Anthropic Messages transport, OpenCode Go session header, Magpie bearer token, and environment API key fallback)
 * [POS]: shared LLM/VLM HTTP transport in Services/Networking; consumed by RemoteOCRProvider, RemoteTranslationProvider, AnnotateAgentEndpointProbe, AgentEndpointProvider, and preset connection testing
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

struct OpenAICompatibleChatClient {
  nonisolated static let anthropicVersion = "2023-06-01"
  nonisolated static let anthropicDefaultMaxTokens = 4096
  nonisolated static let openCodeSessionDefaultsKey = "ai.openCodeSessionID"

  let model: CustomOCRModel
  let keychainStore: OCRKeychainStoring
  let session: URLSessionProtocol
  let timeout: TimeInterval
  let defaults: UserDefaults
  let environment: [String: String]

  init(
    model: CustomOCRModel,
    keychainStore: OCRKeychainStoring = OCRKeychainStore(),
    session: URLSessionProtocol = URLSession.shared,
    timeout: TimeInterval = 60,
    defaults: UserDefaults = .standard,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) {
    self.model = model
    self.keychainStore = keychainStore
    self.session = session
    self.timeout = timeout
    self.defaults = defaults
    self.environment = environment
  }

  func complete(messages: [ChatCompletionMessage]) async throws -> String {
    switch model.effectiveProtocolKind {
    case .openAICompatible:
      let body = try JSONEncoder().encode(ChatCompletionRequest(
        model: model.modelIdentifier,
        messages: messages
      ))
      let data = try await send(jsonBody: body)
      guard let chatResponse = try? JSONDecoder().decode(ChatCompletionResponse.self, from: data),
            let content = chatResponse.choices.first?.message.content else {
        throw RemoteOCRError.invalidResponse
      }
      return content.text

    case .anthropicMessages:
      let body = try Self.makeAnthropicRequestData(
        modelIdentifier: model.modelIdentifier,
        messages: messages
      )
      let data = try await performHTTPPost(jsonBody: body)
      if let text = Self.parseAnthropicText(from: data) {
        return text
      }
      if let chatResponse = try? JSONDecoder().decode(ChatCompletionResponse.self, from: data),
         let content = chatResponse.choices.first?.message.content {
        return content.text
      }
      throw RemoteOCRError.invalidResponse
    }
  }

  func send(jsonBody: Data) async throws -> Data {
    if let explicitKey = keychainStore.readKey(for: model.id),
       AIProviderOAuthService.isEncodedCredentials(explicitKey) {
      return try await OpenAIResponsesOAuthAdapter.sendChatCompletionsBody(
        jsonBody,
        storedCredentials: explicitKey,
        model: model,
        keychainStore: keychainStore,
        session: session,
        timeout: timeout
      )
    }
    if model.effectiveProtocolKind == .anthropicMessages,
       let root = (try? JSONSerialization.jsonObject(with: jsonBody)) as? [String: Any],
       root["max_tokens"] == nil {
      let adaptedRequest = try Self.convertOpenAIObjectToAnthropicData(root, fallbackModel: model.modelIdentifier)
      let rawResponse = try await performHTTPPost(jsonBody: adaptedRequest)
      return Self.convertAnthropicResponseToOpenAIData(rawResponse) ?? rawResponse
    }
    return try await performHTTPPost(jsonBody: jsonBody)
  }

  private func performHTTPPost(jsonBody: Data) async throws -> Data {
    let protocolKind = model.effectiveProtocolKind
    guard let endpoint = Self.endpointURL(forBaseURL: model.baseURL, protocolKind: protocolKind) else {
      throw RemoteOCRError.invalidBaseURL
    }

    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.timeoutInterval = timeout
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")

    Self.applyAuthenticationAndVendorHeaders(
      to: &request,
      baseURL: model.baseURL,
      protocolKind: protocolKind,
      explicitKey: keychainStore.readKey(for: model.id),
      environment: environment,
      defaults: defaults
    )
    request.httpBody = jsonBody

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch let error as URLError {
      throw RemoteOCRError.unreachable(error)
    }

    guard let httpResponse = response as? HTTPURLResponse else {
      throw RemoteOCRError.invalidResponse
    }
    switch httpResponse.statusCode {
    case 200...299:
      return data
    case 401, 403:
      throw RemoteOCRError.unauthorized
    default:
      throw RemoteOCRError.httpStatus(httpResponse.statusCode, Self.bodySnippet(from: data))
    }
  }

  // MARK: - URL & Header Normalization

  nonisolated static func endpointURL(
    forBaseURL baseURL: String,
    protocolKind: EndpointProtocolKind? = nil
  ) -> URL? {
    var normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    while normalized.hasSuffix("/") { normalized.removeLast() }
    guard !normalized.isEmpty else { return nil }

    let resolvedKind = protocolKind ?? EndpointProtocolKind.inferred(fromBaseURL: normalized)
    switch resolvedKind {
    case .anthropicMessages:
      if normalized.hasSuffix("/messages") {
        return URL(string: normalized)
      }
      if normalized.hasSuffix("/v1") {
        return URL(string: normalized + "/messages")
      }
      return URL(string: normalized + "/v1/messages")

    case .openAICompatible:
      if normalized.hasSuffix("/chat/completions") || normalized.hasSuffix("/responses") {
        return URL(string: normalized)
      }
      if normalized.lowercased().contains("chatgpt.com/backend-api/codex") {
        return URL(string: normalized + "/responses")
      }
      if hasVersionedAPISuffix(normalized) || isPerplexityRoot(normalized) {
        return URL(string: normalized + "/chat/completions")
      }
      return URL(string: normalized + "/v1/chat/completions")
    }
  }

  nonisolated static func hasVersionedAPISuffix(_ normalizedURL: String) -> Bool {
    let lower = normalizedURL.lowercased()
    return lower.hasSuffix("/v1")
      || lower.hasSuffix("/v2")
      || lower.hasSuffix("/v3")
      || lower.hasSuffix("/v4")
      || lower.hasSuffix("/openai")
  }

  nonisolated private static func isPerplexityRoot(_ normalizedURL: String) -> Bool {
    guard let url = URL(string: normalizedURL),
          let host = url.host?.lowercased(),
          host.contains("api.perplexity.ai") else {
      return false
    }
    return url.path.isEmpty || url.path == "/"
  }

  nonisolated static func applyAuthenticationAndVendorHeaders(
    to request: inout URLRequest,
    baseURL: String,
    protocolKind: EndpointProtocolKind,
    explicitKey: String?,
    environment: [String: String] = ProcessInfo.processInfo.environment,
    defaults: UserDefaults = .standard
  ) {
    let resolvedKey = resolvedAPIKey(
      baseURL: baseURL,
      explicitKey: explicitKey,
      environment: environment
    )

    switch protocolKind {
    case .anthropicMessages:
      request.setValue(anthropicVersion, forHTTPHeaderField: "anthropic-version")
      if let resolvedKey, !resolvedKey.isEmpty {
        request.setValue(resolvedKey, forHTTPHeaderField: "x-api-key")
      }
    case .openAICompatible:
      if let resolvedKey, !resolvedKey.isEmpty {
        request.setValue("Bearer \(resolvedKey)", forHTTPHeaderField: "Authorization")
      }
    }

    if isOpenCodeEndpoint(baseURL) {
      request.setValue(openCodeSessionID(defaults: defaults), forHTTPHeaderField: "x-opencode-session")
    }
  }

  nonisolated static func resolvedAPIKey(
    baseURL: String,
    explicitKey: String?,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> String? {
    if let trimmed = explicitKey?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
      return trimmed
    }
    if let envKey = environmentAPIKey(forBaseURL: baseURL, environment: environment) {
      return envKey
    }
    if isMagpieLocalGateway(baseURL) {
      return "magpie"
    }
    return nil
  }

  nonisolated static func environmentAPIKey(
    forBaseURL baseURL: String,
    environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> String? {
    let lower = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let host = URL(string: lower)?.host ?? lower

    let candidateVars: [String]
    if host.contains("api.openai.com") {
      candidateVars = ["OPENAI_API_KEY"]
    } else if host.contains("api.anthropic.com") {
      candidateVars = ["ANTHROPIC_API_KEY"]
    } else if host.contains("api.deepseek.com") {
      candidateVars = ["DEEPSEEK_API_KEY"]
    } else if host.contains("openrouter.ai") {
      candidateVars = ["OPENROUTER_API_KEY"]
    } else if host.contains("siliconflow.cn") {
      candidateVars = ["SILICONFLOW_API_KEY"]
    } else if host.contains("tokendance.space") {
      candidateVars = ["TOKENDANCE_API_KEY"]
    } else if host.contains("generativelanguage.googleapis.com") {
      candidateVars = ["GEMINI_API_KEY"]
    } else if host.contains("api.groq.com") {
      candidateVars = ["GROQ_API_KEY"]
    } else if host.contains("moonshot.cn") || host.contains("kimi.com") {
      candidateVars = ["MOONSHOT_API_KEY"]
    } else if host.contains("bigmodel.cn") || host.contains("api.z.ai") {
      candidateVars = ["ZHIPU_API_KEY"]
    } else if host.contains("aliyuncs.com") {
      candidateVars = ["DASHSCOPE_API_KEY"]
    } else if host.contains("volces.com") {
      candidateVars = ["ARK_API_KEY"]
    } else if host.contains("api.x.ai") {
      candidateVars = ["XAI_API_KEY"]
    } else if host.contains("api.mistral.ai") {
      candidateVars = ["MISTRAL_API_KEY"]
    } else {
      candidateVars = []
    }

    for name in candidateVars {
      if let value = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
        return value
      }
    }
    return nil
  }

  nonisolated static func isMagpieLocalGateway(_ baseURL: String) -> Bool {
    let lower = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let url = URL(string: lower), let host = url.host {
      return (host == "127.0.0.1" || host == "localhost") && url.port == 3425
    }
    return lower.contains("127.0.0.1:3425") || lower.contains("localhost:3425")
  }

  nonisolated static func isOpenCodeEndpoint(_ baseURL: String) -> Bool {
    baseURL.lowercased().contains("opencode.ai")
  }

  nonisolated static func openCodeSessionID(defaults: UserDefaults = .standard) -> String {
    if let existing = defaults.string(forKey: openCodeSessionDefaultsKey)?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !existing.isEmpty {
      return existing
    }
    let created = UUID().uuidString.lowercased()
    defaults.set(created, forKey: openCodeSessionDefaultsKey)
    return created
  }

  // MARK: - Anthropic Messages Wire Translation

  nonisolated static func makeAnthropicRequestData(
    modelIdentifier: String,
    messages: [ChatCompletionMessage]
  ) throws -> Data {
    var systemParts: [String] = []
    var anthropicMessages: [[String: Any]] = []

    for message in messages {
      if message.role == "system" {
        switch message.content {
        case .text(let str):
          if !str.isEmpty { systemParts.append(str) }
        case .parts(let parts):
          for part in parts {
            if case .text(let str) = part, !str.isEmpty {
              systemParts.append(str)
            }
          }
        }
        continue
      }

      let role = message.role == "assistant" ? "assistant" : "user"
      var blocks: [[String: Any]] = []
      switch message.content {
      case .text(let str):
        blocks.append(["type": "text", "text": str])
      case .parts(let parts):
        for part in parts {
          switch part {
          case .text(let str):
            blocks.append(["type": "text", "text": str])
          case .imageURL(let urlString):
            if let imageBlock = anthropicImageBlock(fromDataURL: urlString) {
              blocks.append(imageBlock)
            }
          }
        }
      }
      if !blocks.isEmpty {
        anthropicMessages.append([
          "role": role,
          "content": blocks,
        ])
      }
    }

    if anthropicMessages.isEmpty {
      anthropicMessages.append([
        "role": "user",
        "content": [["type": "text", "text": systemParts.joined(separator: "\n\n")]],
      ])
      systemParts.removeAll()
    }

    var payload: [String: Any] = [
      "model": modelIdentifier,
      "max_tokens": anthropicDefaultMaxTokens,
      "messages": anthropicMessages,
    ]
    let joinedSystem = systemParts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    if !joinedSystem.isEmpty {
      payload["system"] = joinedSystem
    }
    return try JSONSerialization.data(withJSONObject: payload)
  }

  nonisolated static func anthropicImageBlock(fromDataURL urlString: String) -> [String: Any]? {
    guard urlString.hasPrefix("data:"),
          let commaIndex = urlString.firstIndex(of: ",") else {
      return nil
    }
    let header = String(urlString[urlString.index(urlString.startIndex, offsetBy: 5) ..< commaIndex])
    let base64Data = String(urlString[urlString.index(after: commaIndex)...])
    guard !base64Data.isEmpty else { return nil }
    let mediaType = header.split(separator: ";").first.map(String.init) ?? "image/jpeg"
    return [
      "type": "image",
      "source": [
        "type": "base64",
        "media_type": mediaType,
        "data": base64Data,
      ],
    ]
  }

  nonisolated static func parseAnthropicText(from data: Data) -> String? {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let content = root["content"] as? [[String: Any]] else {
      return nil
    }
    var texts: [String] = []
    for block in content {
      let type = block["type"] as? String
      if (type == nil || type == "text"), let text = block["text"] as? String {
        texts.append(text)
      }
    }
    return texts.joined()
  }

  nonisolated private static func convertOpenAIObjectToAnthropicData(
    _ root: [String: Any],
    fallbackModel: String
  ) throws -> Data {
    let modelName = (root["model"] as? String) ?? fallbackModel
    let rawMessages = (root["messages"] as? [[String: Any]]) ?? []
    var systemParts: [String] = []
    var outMessages: [[String: Any]] = []

    for msg in rawMessages {
      let role = (msg["role"] as? String) ?? "user"
      if role == "system" {
        if let str = msg["content"] as? String, !str.isEmpty {
          systemParts.append(str)
        }
        continue
      }
      if role == "tool" {
        let toolUseID = (msg["tool_call_id"] as? String) ?? "call_1"
        let contentText = (msg["content"] as? String) ?? ""
        outMessages.append([
          "role": "user",
          "content": [[
            "type": "tool_result",
            "tool_use_id": toolUseID,
            "content": contentText,
          ]],
        ])
        continue
      }

      var blocks: [[String: Any]] = []
      if let str = msg["content"] as? String, !str.isEmpty {
        blocks.append(["type": "text", "text": str])
      } else if let parts = msg["content"] as? [[String: Any]] {
        for part in parts {
          let pType = part["type"] as? String
          if pType == "text", let t = part["text"] as? String {
            blocks.append(["type": "text", "text": t])
          } else if pType == "image_url",
                    let imgObj = part["image_url"] as? [String: Any],
                    let urlStr = imgObj["url"] as? String,
                    let block = anthropicImageBlock(fromDataURL: urlStr) {
            blocks.append(block)
          }
        }
      }

      if let toolCalls = msg["tool_calls"] as? [[String: Any]] {
        for (idx, tc) in toolCalls.enumerated() {
          guard let fn = tc["function"] as? [String: Any],
                let name = fn["name"] as? String else { continue }
          let id = (tc["id"] as? String) ?? "call_\(idx + 1)"
          let inputObj: Any = {
            if let argsStr = fn["arguments"] as? String,
               let parsed = try? JSONSerialization.jsonObject(with: Data(argsStr.utf8)) {
              return parsed
            }
            return [String: Any]()
          }()
          blocks.append([
            "type": "tool_use",
            "id": id,
            "name": name,
            "input": inputObj,
          ])
        }
      }

      if !blocks.isEmpty {
        outMessages.append([
          "role": role == "assistant" ? "assistant" : "user",
          "content": blocks,
        ])
      }
    }

    var payload: [String: Any] = [
      "model": modelName,
      "max_tokens": anthropicDefaultMaxTokens,
      "messages": outMessages,
    ]
    let joinedSystem = systemParts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    if !joinedSystem.isEmpty {
      payload["system"] = joinedSystem
    }
    if let temperature = root["temperature"] as? Double {
      payload["temperature"] = temperature
    }
    if let openAITools = root["tools"] as? [[String: Any]], !openAITools.isEmpty {
      let anthropicTools: [[String: Any]] = openAITools.compactMap { item in
        guard let fn = item["function"] as? [String: Any],
              let name = fn["name"] as? String else { return nil }
        return [
          "name": name,
          "description": (fn["description"] as? String) ?? "",
          "input_schema": fn["parameters"] ?? ["type": "object", "properties": [String: Any]()],
        ]
      }
      if !anthropicTools.isEmpty {
        payload["tools"] = anthropicTools
      }
    }
    return try JSONSerialization.data(withJSONObject: payload)
  }

  nonisolated private static func convertAnthropicResponseToOpenAIData(_ data: Data) -> Data? {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          root["choices"] == nil,
          let content = root["content"] as? [[String: Any]] else {
      return nil
    }
    var texts: [String] = []
    var toolCalls: [[String: Any]] = []
    for (idx, block) in content.enumerated() {
      let bType = block["type"] as? String
      if bType == "text", let t = block["text"] as? String {
        texts.append(t)
      } else if bType == "tool_use", let name = block["name"] as? String {
        let id = (block["id"] as? String) ?? "call_\(idx + 1)"
        let input = block["input"] ?? [String: Any]()
        let argsString: String = {
          guard JSONSerialization.isValidJSONObject(input),
                let d = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]) else {
            return "{}"
          }
          return String(decoding: d, as: UTF8.self)
        }()
        toolCalls.append([
          "id": id,
          "type": "function",
          "function": [
            "name": name,
            "arguments": argsString,
          ],
        ])
      }
    }
    var message: [String: Any] = [
      "role": "assistant",
      "content": texts.joined(),
    ]
    if !toolCalls.isEmpty {
      message["tool_calls"] = toolCalls
    }
    let openAIWrapper: [String: Any] = [
      "choices": [["message": message]],
    ]
    return try? JSONSerialization.data(withJSONObject: openAIWrapper)
  }

  nonisolated private static func bodySnippet(from data: Data, limit: Int = 200) -> String {
    String(data: data.prefix(limit), encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }
}

/**
 * [INPUT]: depends on Foundation, AIProviderOAuthService, OAuthAccountCredentials, OAuthTokenRefreshCoordinator, CustomOCRModel, OCRKeychainStoring, URLSessionProtocol, and RemoteOCRError
 * [OUTPUT]: provides OpenAIResponsesOAuthAdapter (OAuth-authenticated model discovery, OpenAI Chat Completions <-> Responses SSE wire translation with text, vision input_image, and function_call tool round-trips)
 * [POS]: Responses SSE transport adapter in Services/Networking for Codex and ChatGPT account sign-in credentials ("oauth:<base64>"); keeps OpenAICompatibleChatClient compact and transparent to all OCR, Translation, and Agent callers
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

enum OpenAIResponsesOAuthAdapter {
  nonisolated struct ParsedStreamOutput: Equatable, Sendable {
    struct ToolCall: Equatable, Sendable {
      let id: String
      let name: String
      let arguments: String
    }

    let text: String
    let toolCalls: [ToolCall]
    let sawValidEvent: Bool

    init(text: String, toolCalls: [ToolCall], sawValidEvent: Bool = true) {
      self.text = text
      self.toolCalls = toolCalls
      self.sawValidEvent = sawValidEvent
    }
  }

  nonisolated enum StreamParseError: Error, Equatable, Sendable {
    case streamFailed(String?)
  }


  nonisolated static func discoverModels(
    storedCredentials: String,
    baseURL: String,
    modelID: UUID? = nil,
    providerName: String = "OpenAI",
    keychainStore: OCRKeychainStoring? = nil,
    session: URLSessionProtocol = URLSession.shared,
    timeout: TimeInterval = 20
  ) async throws -> [String] {
    let credentials = try await OAuthTokenRefreshCoordinator.shared.freshCredentials(
      stored: storedCredentials,
      modelID: modelID,
      providerName: providerName,
      keychainStore: keychainStore,
      session: session
    )
    guard let url = modelsEndpointURL(forBaseURL: baseURL, kind: credentials.kind) else {
      throw URLError(.badURL)
    }

    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.timeoutInterval = timeout
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    applyAccountHeaders(to: &request, credentials: credentials)

    let (data, response) = try await session.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    if status == 401 || status == 403 {
      throw AIProviderOAuthError.sessionExpired(providerName)
    }
    guard (200...299).contains(status),
          let models = parseDiscoveredModelIDs(from: data) else {
      throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status)"])
    }
    return models
  }

  nonisolated static func parseDiscoveredModelIDs(from data: Data) -> [String]? {
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let rows = (root["models"] as? [[String: Any]]) ?? (root["data"] as? [[String: Any]]) else {
      return nil
    }
    var seen = Set<String>()
    var result: [String] = []
    for row in rows {
      if let visibility = (row["visibility"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
         !visibility.isEmpty,
         visibility != "list" {
        continue
      }
      let candidate = (row["slug"] as? String)
        ?? (row["id"] as? String)
        ?? (row["model"] as? String)
        ?? (row["name"] as? String)
      guard let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty else {
        continue
      }
      if seen.insert(trimmed).inserted {
        result.append(trimmed)
      }
    }
    return result
  }


  nonisolated static func sendChatCompletionsBody(
    _ openAIChatBody: Data,
    storedCredentials: String,
    model: CustomOCRModel,
    keychainStore: OCRKeychainStoring,
    session: URLSessionProtocol,
    timeout: TimeInterval
  ) async throws -> Data {
    let credentials: OAuthAccountCredentials
    do {
      credentials = try await OAuthTokenRefreshCoordinator.shared.freshCredentials(
        stored: storedCredentials,
        modelID: model.id,
        providerName: model.name,
        keychainStore: keychainStore,
        session: session
      )
    } catch {
      throw RemoteOCRError.unauthorized
    }

    guard let endpoint = responsesEndpointURL(forBaseURL: model.baseURL, kind: credentials.kind) else {
      throw RemoteOCRError.invalidBaseURL
    }
    let responsesPayload = try convertOpenAIChatBodyToResponsesData(
      openAIChatBody,
      fallbackModel: model.modelIdentifier
    )

    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.timeoutInterval = max(timeout, 60)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    applyAccountHeaders(to: &request, credentials: credentials)
    request.httpBody = responsesPayload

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
      break
    case 401, 403:
      throw RemoteOCRError.unauthorized
    default:
      let snippet = String(data: data.prefix(200), encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      throw RemoteOCRError.httpStatus(httpResponse.statusCode, snippet)
    }

    let bodyText = String(decoding: data, as: UTF8.self)
    switch parseResponsesStream(bodyText) {
    case .success(let parsed):
      // 合法的空完成（例如测试连接传入空白图）必须放行，由 OCR/翻译调用方按业务决定是否允许空文本。
      if !parsed.sawValidEvent && parsed.text.isEmpty && parsed.toolCalls.isEmpty {
        throw RemoteOCRError.invalidResponse
      }
      return try encodeAsOpenAIChatResponseData(parsed)
    case .failure(.streamFailed(let message)):
      throw RemoteOCRError.httpStatus(httpResponse.statusCode, message ?? "Responses stream error")
    }
  }


  nonisolated static func applyAccountHeaders(
    to request: inout URLRequest,
    credentials: OAuthAccountCredentials
  ) {
    request.setValue("Bearer \(credentials.access)", forHTTPHeaderField: "Authorization")
    guard credentials.kind == .codex else { return }
    request.setValue("codex_cli_rs", forHTTPHeaderField: "originator")
    request.setValue(AIProviderOAuthService.codexClientVersion, forHTTPHeaderField: "version")
    request.setValue("responses=experimental", forHTTPHeaderField: "OpenAI-Beta")
    if let accountID = credentials.accountID, !accountID.isEmpty {
      request.setValue(accountID, forHTTPHeaderField: "chatgpt-account-id")
    }
  }

  nonisolated static func modelsEndpointURL(
    forBaseURL baseURL: String,
    kind: OAuthAccountKind
  ) -> URL? {
    let base = normalizedRootBase(baseURL, kind: kind)
    switch kind {
    case .codex:
      return URL(string: "\(base)/models?client_version=\(AIProviderOAuthService.codexClientVersion)")
    case .chatgpt:
      return URL(string: "\(base)/models")
    }
  }

  nonisolated static func responsesEndpointURL(
    forBaseURL baseURL: String,
    kind: OAuthAccountKind
  ) -> URL? {
    var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    while trimmed.hasSuffix("/") { trimmed.removeLast() }
    if trimmed.hasSuffix("/responses") {
      return URL(string: trimmed)
    }
    let base = normalizedRootBase(trimmed, kind: kind)
    return URL(string: "\(base)/responses")
  }

  private nonisolated static func normalizedRootBase(
    _ baseURL: String,
    kind: OAuthAccountKind
  ) -> String {
    var normalized = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    while normalized.hasSuffix("/") { normalized.removeLast() }
    for suffix in ["/responses", "/chat/completions", "/models"] where normalized.hasSuffix(suffix) {
      normalized = String(normalized.dropLast(suffix.count))
    }
    if normalized.isEmpty {
      return kind == .codex ? AIProviderOAuthService.codexBaseURL : AIProviderOAuthService.chatGPTBaseURL
    }
    if kind == .chatgpt, !OpenAICompatibleChatClient.hasVersionedAPISuffix(normalized) {
      normalized += "/v1"
    }
    return normalized
  }

  nonisolated static func convertOpenAIChatBodyToResponsesData(
    _ chatBody: Data,
    fallbackModel: String
  ) throws -> Data {
    guard let root = (try? JSONSerialization.jsonObject(with: chatBody)) as? [String: Any] else {
      throw RemoteOCRError.invalidResponse
    }
    let modelName = ((root["model"] as? String) ?? fallbackModel)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let rawMessages = (root["messages"] as? [[String: Any]]) ?? []

    var systemInstructions: [String] = []
    var inputItems: [[String: Any]] = []

    for msg in rawMessages {
      let role = (msg["role"] as? String) ?? "user"
      if role == "system" || role == "developer" {
        let sysText = extractPlainText(from: msg["content"])
        if !sysText.isEmpty { systemInstructions.append(sysText) }
        continue
      }

      if role == "tool" {
        let callID = (msg["tool_call_id"] as? String) ?? "call_1"
        let outputText = extractPlainText(from: msg["content"])
        inputItems.append([
          "type": "function_call_output",
          "call_id": callID,
          "output": outputText,
        ])
        continue
      }

      let isAssistant = role == "assistant"
      let textPartType = isAssistant ? "output_text" : "input_text"
      var contentBlocks: [[String: Any]] = []

      if let str = msg["content"] as? String, !str.isEmpty {
        contentBlocks.append(["type": textPartType, "text": str])
      } else if let parts = msg["content"] as? [[String: Any]] {
        for part in parts {
          let pType = part["type"] as? String
          if pType == "text", let text = part["text"] as? String, !text.isEmpty {
            contentBlocks.append(["type": textPartType, "text": text])
          } else if pType == "image_url", !isAssistant {
            if let imgDict = part["image_url"] as? [String: Any],
               let urlStr = imgDict["url"] as? String, !urlStr.isEmpty {
              let detail = (imgDict["detail"] as? String) ?? "auto"
              contentBlocks.append(["type": "input_image", "image_url": urlStr, "detail": detail])
            } else if let urlStr = part["image_url"] as? String, !urlStr.isEmpty {
              contentBlocks.append(["type": "input_image", "image_url": urlStr, "detail": "auto"])
            }
          }
        }
      }

      if !contentBlocks.isEmpty {
        inputItems.append([
          "type": "message",
          "role": isAssistant ? "assistant" : "user",
          "content": contentBlocks,
        ])
      }

      if isAssistant, let toolCalls = msg["tool_calls"] as? [[String: Any]] {
        for (idx, tc) in toolCalls.enumerated() {
          guard let fn = tc["function"] as? [String: Any],
                let name = fn["name"] as? String else { continue }
          let callID = (tc["id"] as? String) ?? "call_\(idx + 1)"
          let argsStr: String = {
            if let raw = fn["arguments"] as? String { return raw }
            if let obj = fn["arguments"], JSONSerialization.isValidJSONObject(obj),
               let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) {
              return String(decoding: d, as: UTF8.self)
            }
            return "{}"
          }()
          inputItems.append([
            "type": "function_call",
            "call_id": callID,
            "name": name,
            "arguments": argsStr,
          ])
        }
      }
    }

    var instructions = systemInstructions.joined(separator: "\n\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if inputItems.isEmpty {
      inputItems.append([
        "type": "message",
        "role": "user",
        "content": [["type": "input_text", "text": instructions]],
      ])
      instructions = ""
    }
    // Codex Responses 端点要求非空 instructions（与 qiaomu-clipper 始终传入 system 提示词一致）
    if instructions.isEmpty {
      instructions = "You are a helpful assistant."
    }

    var payload: [String: Any] = [
      "model": modelName,
      "instructions": instructions,
      "input": inputItems,
      "store": false,
      "stream": true,
    ]

    if let openAITools = root["tools"] as? [[String: Any]], !openAITools.isEmpty {
      let responsesTools: [[String: Any]] = openAITools.compactMap { tool in
        if let fn = tool["function"] as? [String: Any],
           let name = fn["name"] as? String {
          return [
            "type": "function",
            "name": name,
            "description": (fn["description"] as? String) ?? "",
            "parameters": fn["parameters"] ?? ["type": "object", "properties": [String: Any]()],
          ]
        }
        if (tool["type"] as? String) == "function", tool["name"] is String {
          return tool
        }
        return nil
      }
      if !responsesTools.isEmpty {
        payload["tools"] = responsesTools
      }
    }

    return try JSONSerialization.data(withJSONObject: payload)
  }

  nonisolated static func parseResponsesStream(
    _ body: String
  ) -> Result<ParsedStreamOutput, StreamParseError> {
    var deltaText = ""
    var fallbackCompletedText = ""
    var toolCalls: [ParsedStreamOutput.ToolCall] = []
    var seenCallIDs = Set<String>()
    var sawValidEvent = false

    for rawLine in body.components(separatedBy: .newlines) {
      let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
      guard trimmed.hasPrefix("data:") else { continue }
      let dataPart = String(trimmed.dropFirst("data:".count)).trimmingCharacters(in: .whitespaces)
      if dataPart.isEmpty || dataPart == "[DONE]" { continue }
      guard let event = (try? JSONSerialization.jsonObject(with: Data(dataPart.utf8))) as? [String: Any] else {
        continue
      }

      switch event["type"] as? String {
      case "response.created", "response.in_progress":
        sawValidEvent = true

      case "response.output_text.delta":
        sawValidEvent = true
        if let delta = event["delta"] as? String {
          deltaText += delta
        }

      case "response.output_text.done":
        sawValidEvent = true
        if fallbackCompletedText.isEmpty, let text = event["text"] as? String {
          fallbackCompletedText += text
        }

      case "response.content_part.done":
        sawValidEvent = true
        if fallbackCompletedText.isEmpty,
           let part = event["part"] as? [String: Any],
           let pType = part["type"] as? String,
           (pType == "output_text" || pType == "text"),
           let text = part["text"] as? String {
          fallbackCompletedText += text
        }

      case "response.output_item.done":
        sawValidEvent = true
        if let item = event["item"] as? [String: Any] {
          collectOutputItem(item, intoCalls: &toolCalls, seenIDs: &seenCallIDs, fallbackText: &fallbackCompletedText)
        }

      case "response.completed", "response.incomplete":
        sawValidEvent = true
        if let resp = event["response"] as? [String: Any] {
          if (resp["status"] as? String) == "failed" {
            let message = extractStreamErrorMessage(from: event)
            return .failure(.streamFailed(message))
          }
          if let outputs = resp["output"] as? [[String: Any]] {
            var completedFallback = ""
            for item in outputs {
              collectOutputItem(item, intoCalls: &toolCalls, seenIDs: &seenCallIDs, fallbackText: &completedFallback)
            }
            if fallbackCompletedText.isEmpty && !completedFallback.isEmpty {
              fallbackCompletedText = completedFallback
            }
          }
        }

      case "response.failed", "error":
        let message = extractStreamErrorMessage(from: event)
        return .failure(.streamFailed(message))

      default:
        break
      }
    }

    // 兼容部分代理或网关将 Responses SSE 合并为单段 JSON 返回的场景
    if !sawValidEvent,
       let root = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] {
      if root["error"] != nil && !(root["error"] is NSNull) {
        return .failure(.streamFailed(extractStreamErrorMessage(from: root)))
      }
      if let outputs = root["output"] as? [[String: Any]] {
        sawValidEvent = true
        for item in outputs {
          collectOutputItem(item, intoCalls: &toolCalls, seenIDs: &seenCallIDs, fallbackText: &fallbackCompletedText)
        }
      }
      if let outputText = root["output_text"] as? String {
        sawValidEvent = true
        if fallbackCompletedText.isEmpty {
          fallbackCompletedText = outputText
        }
      }
      if !sawValidEvent, (root["object"] as? String) == "response" || (root["status"] as? String) == "completed" {
        sawValidEvent = true
      }
    }

    let finalText = deltaText.isEmpty ? fallbackCompletedText : deltaText
    return .success(ParsedStreamOutput(text: finalText, toolCalls: toolCalls, sawValidEvent: sawValidEvent))
  }

  private nonisolated static func collectOutputItem(
    _ item: [String: Any],
    intoCalls toolCalls: inout [ParsedStreamOutput.ToolCall],
    seenIDs: inout Set<String>,
    fallbackText: inout String
  ) {
    let itemType = item["type"] as? String
    if itemType == "function_call", let name = item["name"] as? String {
      let id = (item["call_id"] as? String) ?? (item["id"] as? String) ?? "call_\(toolCalls.count + 1)"
      guard seenIDs.insert(id).inserted else { return }
      let args: String = {
        if let raw = item["arguments"] as? String {
          return raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : raw
        }
        if let obj = item["arguments"], JSONSerialization.isValidJSONObject(obj),
           let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) {
          return String(decoding: d, as: UTF8.self)
        }
        return "{}"
      }()
      toolCalls.append(ParsedStreamOutput.ToolCall(id: id, name: name, arguments: args))
    } else if itemType == "message", let content = item["content"] as? [[String: Any]] {
      for part in content {
        let pType = part["type"] as? String
        if (pType == "output_text" || pType == "text"), let text = part["text"] as? String {
          fallbackText += text
        }
      }
    }
  }

  private nonisolated static func extractStreamErrorMessage(from event: [String: Any]) -> String? {
    if let resp = event["response"] as? [String: Any],
       let err = resp["error"] as? [String: Any],
       let msg = err["message"] as? String, !msg.isEmpty {
      return msg
    }
    if let err = event["error"] as? [String: Any],
       let msg = err["message"] as? String, !msg.isEmpty {
      return msg
    }
    if let msg = event["message"] as? String, !msg.isEmpty {
      return msg
    }
    return nil
  }

  private nonisolated static func encodeAsOpenAIChatResponseData(
    _ parsed: ParsedStreamOutput
  ) throws -> Data {
    var message: [String: Any] = [
      "role": "assistant",
      "content": parsed.text,
    ]
    if !parsed.toolCalls.isEmpty {
      message["tool_calls"] = parsed.toolCalls.map { call in
        [
          "id": call.id,
          "type": "function",
          "function": [
            "name": call.name,
            "arguments": call.arguments,
          ],
        ] as [String: Any]
      }
    }
    return try JSONSerialization.data(withJSONObject: [
      "choices": [["message": message]],
    ])
  }

  private nonisolated static func extractPlainText(from content: Any?) -> String {
    if let str = content as? String { return str }
    if let parts = content as? [[String: Any]] {
      return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
    }
    return ""
  }
}

//
//  RemoteTranslationProvider.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation, OpenAICompatibleChatClient, AgentCLITextRunner, FreeWebTranslator, BilibiliIndexTranslator, CustomOCRModel, and TranslationLanguage
 * [OUTPUT]: provides TranslationPromptCompleter and RemoteTranslationProvider (with optional sourceAppName context injection for UI/technical term accuracy)
 * [POS]: remote translation execution adapter in Services/Media/Translation; translates text via Google Free, Index-Translate 35B, OpenAI-compatible endpoints, or Agent CLIs
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

struct TranslationPromptLeakError: LocalizedError, Equatable {
  var errorDescription: String? { L10n.Translate.promptLeakRetryFailed }
}

struct TranslationPromptCompleter {
  let complete: @MainActor (String) async throws -> String
  private let completeWithSystem: (@MainActor (_ system: String, _ user: String, _ fallbackPrompt: String) async throws -> String)?

  init(_ complete: @escaping @MainActor (String) async throws -> String) {
    self.complete = complete
    self.completeWithSystem = nil
  }

  init(
    complete: @escaping @MainActor (String) async throws -> String,
    completeWithSystem: @escaping @MainActor (_ system: String, _ user: String, _ fallbackPrompt: String) async throws -> String
  ) {
    self.complete = complete
    self.completeWithSystem = completeWithSystem
  }

  @MainActor
  func complete(system: String, user: String, fallbackPrompt: String) async throws -> String {
    if let completeWithSystem {
      return try await completeWithSystem(system, user, fallbackPrompt)
    }
    return try await complete(fallbackPrompt)
  }

  static func endpoint(
    _ model: CustomOCRModel,
    keychainStore: OCRKeychainStoring = OCRKeychainStore(),
    session: URLSessionProtocol = URLSession.shared,
    timeout: TimeInterval
  ) -> TranslationPromptCompleter {
    let client = OpenAICompatibleChatClient(model: model, keychainStore: keychainStore, session: session, timeout: timeout)
    return TranslationPromptCompleter(
      complete: { prompt in
        try await client.complete(messages: [
          ChatCompletionMessage(role: "user", text: prompt),
        ])
      },
      completeWithSystem: { system, user, fallbackPrompt in
        do {
          return try await client.complete(messages: [
            ChatCompletionMessage(role: "system", text: system),
            ChatCompletionMessage(role: "user", text: user),
          ])
        } catch RemoteOCRError.httpStatus(400, _) {
          return try await client.complete(messages: [
            ChatCompletionMessage(role: "user", text: fallbackPrompt),
          ])
        }
      }
    )
  }

  static func agentCLI(_ kind: AnnotateAgentCLIKind) -> TranslationPromptCompleter {
    TranslationPromptCompleter { prompt in
      try await AgentCLITextRunner(kind: kind).complete(prompt)
    }
  }

  static func engine(_ engine: RemoteTranslationEngine, endpointTimeout: TimeInterval) -> TranslationPromptCompleter {
    switch engine {
    case .freeGoogle:
      return TranslationPromptCompleter { prompt in prompt }
    case .freeBilibili:
      return .endpoint(BilibiliIndexTranslator.freeModel, timeout: endpointTimeout)
    case .endpoint(let model):
      return .endpoint(model, timeout: endpointTimeout)
    case .agentCLI(let kind):
      return .agentCLI(kind)
    }
  }
}

struct RemoteTranslationProvider {
  private let completer: TranslationPromptCompleter
  private let directEngine: RemoteTranslationEngine?

  init(
    model: CustomOCRModel,
    keychainStore: OCRKeychainStoring = OCRKeychainStore(),
    session: URLSessionProtocol = URLSession.shared,
    timeout: TimeInterval = 60
  ) {
    completer = .endpoint(model, keychainStore: keychainStore, session: session, timeout: timeout)
    directEngine = nil
  }

  init(engine: RemoteTranslationEngine) {
    completer = .engine(engine, endpointTimeout: 60)
    directEngine = engine
  }

  init(completer: TranslationPromptCompleter) {
    self.completer = completer
    directEngine = nil
  }

  func translate(
    _ text: String,
    to target: TranslationLanguage,
    sourceAppName: String? = nil
  ) async throws -> String {
    if directEngine == .freeGoogle {
      let translated = try await FreeWebTranslator.translateSingle(text, targetLanguage: target.identifier)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !translated.isEmpty else { throw RemoteOCRError.invalidResponse }
      return translated
    }
    let content = try await completer.complete(
      system: Self.systemInstruction(target: target, sourceAppName: sourceAppName),
      user: text,
      fallbackPrompt: Self.singleMessageFallbackPrompt(text: text, target: target, sourceAppName: sourceAppName)
    )
    var translated = Self.stripWrapperTags(from: content)
    if Self.isPromptLeak(translated, sourceText: text) {
      let retried = try await completer.complete(Self.minimalDirectPrompt(text: text, target: target))
      translated = Self.stripWrapperTags(from: retried)
      if Self.isPromptLeak(translated, sourceText: text) {
        throw TranslationPromptLeakError()
      }
    }
    guard !translated.isEmpty else {
      throw RemoteOCRError.invalidResponse
    }
    return translated
  }

  static func minimalDirectPrompt(text: String, target: TranslationLanguage) -> String {
    "Translate into \(target.englishName) (\(target.identifier)):\n\n\(text)"
  }

  /// Detects when a custom API endpoint echoes or translates our instruction prompt
  /// instead of translating `sourceText` (e.g., models/proxies that concatenate or translate
  /// the `system` message or choke on `<text>` delimiter tags).
  static func isPromptLeak(_ output: String, sourceText: String) -> Bool {
    let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    let lowerOut = trimmed.lowercased()
    let lowerSource = sourceText.lowercased()

    if (lowerOut.contains("<text>") || lowerOut.contains("</text>")),
       !lowerSource.contains("<text>"), !lowerSource.contains("</text>") {
      return true
    }

    let fingerprints = [
      "between <text> tags",
      "output only the translation, with no explanation",
      "keep the original line breaks and paragraph structure",
      "标签之间的文本译为",
      "保留原有的换行和段落结构",
      "仅输出译文，不要解释",
      "僅輸出譯文，不要解釋",
    ]
    for marker in fingerprints where lowerOut.contains(marker) && !lowerSource.contains(marker) {
      return true
    }
    return false
  }

  static func systemInstruction(target: TranslationLanguage, sourceAppName: String? = nil) -> String {
    let appHint = normalizedAppHint(sourceAppName)
    return """
    Translate the user's text into \(target.englishName) (\(target.identifier)).\(appHint) \
    Keep the original line breaks and paragraph structure. \
    Output only the translation, with no explanation, no quotes, and no tags.
    """
  }

  static func singleMessageFallbackPrompt(text: String, target: TranslationLanguage, sourceAppName: String? = nil) -> String {
    let appHint = normalizedAppHint(sourceAppName)
    return """
    Translate the text between <text> tags into \(target.englishName) (\(target.identifier)).\(appHint) \
    Keep the original line breaks and paragraph structure. \
    Output only the translation, with no explanation, no quotes, and no tags.

    <text>
    \(text)
    </text>
    """
  }

  private static func normalizedAppHint(_ sourceAppName: String?) -> String {
    guard let trimmed = sourceAppName?.trimmingCharacters(in: .whitespacesAndNewlines),
          !trimmed.isEmpty else {
      return ""
    }
    return " The text was captured from \(trimmed); translate UI labels and technical terms accurately for that context."
  }

  static func stripWrapperTags(from raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    guard lower.hasPrefix("<text>"), lower.hasSuffix("</text>"), trimmed.count >= 13 else {
      return trimmed
    }
    let start = trimmed.index(trimmed.startIndex, offsetBy: 6)
    let end = trimmed.index(trimmed.endIndex, offsetBy: -7)
    return String(trimmed[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

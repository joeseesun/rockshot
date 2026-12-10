//
//  BobTranslationCardTests.swift
//  RockshotTests
//
/**
 * [INPUT]: depends on XCTest, AVFoundation, and @testable import Rockshot
 * [OUTPUT]: provides BobTranslationCardTests covering SubCast/Capwise preset catalog & protocol transport, lossless FreeWebTranslator chunking, mixed-Chinese bidirectional auto-pair, session target overrides, same-language guidance, and neural/enhanced TTS
 * [POS]: dedicated screenshot translation & AI preset catalog unit test suite in RockshotTests/Services/Media
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AVFoundation
import XCTest
@testable import Rockshot

@MainActor
final class BobTranslationCardTests: XCTestCase {
  func testBidirectionalResolution_englishTranslatesToChineseAndMixedChineseTranslatesToEnglish() async throws {
    let defaults = UserDefaultsFactory.make()

    let enTarget = TranslationLanguage.resolveEffectiveTarget(
      for: "Rockshot translates screenshots instantaneously without modifying the original image.",
      defaults: defaults,
      appLanguageIdentifier: "zh-Hans"
    )
    XCTAssertEqual(enTarget.identifier, "zh-Hans")

    let enWithQuotedToken = TranslationLanguage.resolveEffectiveTarget(
      for: "In Mandarin conversation, the phrase 你好 means hello to everyone.",
      defaults: defaults,
      appLanguageIdentifier: "zh-Hans"
    )
    XCTAssertEqual(enWithQuotedToken.identifier, "zh-Hans")

    let liveMixedChinese = "我们的 AI 和翻译模型中，应该有常用的 API 支持模型吧"
    let liveMixedTarget = TranslationLanguage.resolveEffectiveTarget(
      for: liveMixedChinese,
      defaults: defaults,
      appLanguageIdentifier: "zh-Hans"
    )
    XCTAssertEqual(liveMixedTarget.identifier, "en")

    let codeMixedChinese = "这个函数返回 nil，请检查 guard let 条件以及 async throws"
    let codeMixedTarget = TranslationLanguage.resolveEffectiveTarget(
      for: codeMixedChinese,
      defaults: defaults,
      appLanguageIdentifier: "zh-Hans"
    )
    XCTAssertEqual(codeMixedTarget.identifier, "en")

    // Verify TranslationCardModel does NOT get stuck in isAlreadyInTarget on mixed Chinese+English
    var invokedTargets: [String] = []
    let cardModel = TranslationCardModel(
      sourceText: liveMixedChinese,
      defaults: defaults,
      appLanguageIdentifier: "zh-Hans",
      isAppleTranslationSupported: false,
      cache: TranslationResultCache(capacity: 8)
    ) { _, _, target, _ in
      invokedTargets.append(target.identifier)
      return "Our AI and translation models should support mainstream APIs."
    }
    cardModel.start()
    XCTAssertFalse(cardModel.isAlreadyInTarget)
    XCTAssertTrue(cardModel.isAutoBidirectionalTarget)
    XCTAssertTrue(cardModel.didAutoTranslateFromPrimary)
    XCTAssertEqual(cardModel.target.identifier, "en")

    for _ in 0 ..< 40 where cardModel.isTranslatingAny {
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTAssertEqual(invokedTargets, ["en"])
    XCTAssertEqual(cardModel.translatedText, "Our AI and translation models should support mainstream APIs.")
  }

  func testBidirectionalResolution_predominantlyChineseAndJapaneseKanjiBoundaries() {
    let defaults = UserDefaultsFactory.make()

    XCTAssertEqual(
      TranslationLanguage.resolveEffectiveTarget(
        for: "今天天气真好，我们一起去公园散步顺便喝杯咖啡吧！",
        defaults: defaults,
        appLanguageIdentifier: "zh-Hans"
      ).identifier,
      "en"
    )

    XCTAssertEqual(
      TranslationLanguage.resolveEffectiveTarget(
        for: "翻訳ウィンドウを開いてテキストをコピーします",
        defaults: defaults,
        appLanguageIdentifier: "zh-Hans"
      ).identifier,
      "zh-Hans"
    )

    XCTAssertEqual(
      TranslationLanguage.resolveEffectiveTarget(
        for: "東京都渋谷区道玄坂のご案内",
        defaults: defaults,
        appLanguageIdentifier: "zh-Hans"
      ).identifier,
      "zh-Hans"
    )

    XCTAssertEqual(
      TranslationLanguage.resolveEffectiveTarget(
        for: "欢迎来到向阳乔木の个人技术博客，这里记录独立产品实战。",
        defaults: defaults,
        appLanguageIdentifier: "zh-Hans"
      ).identifier,
      "en"
    )
  }

  func testSessionTargetOverridePreservesGlobalAutoPairAndSameLanguageGuidanceRecovers() async throws {
    let defaults = UserDefaultsFactory.make()
    TranslationLanguage.storePrimaryRaw("zh-Hans", defaults: defaults)
    TranslationLanguage.storeSecondaryRaw("en", defaults: defaults)
    TranslationLanguage.clearStoredTarget(defaults: defaults)

    let model = TranslationCardModel(
      sourceText: "欢迎使用截图翻译",
      defaults: defaults,
      appLanguageIdentifier: "zh-Hans",
      isAppleTranslationSupported: false,
      cache: TranslationResultCache(capacity: 16)
    ) { _, text, target, _ in
      "[\(target.identifier)] \(text)"
    }
    model.start()
    XCTAssertTrue(model.isAutoBidirectionalTarget)
    XCTAssertEqual(model.target.identifier, "en")

    // One-off session target override inside the card MUST NOT clobber global auto-pair in UserDefaults!
    model.selectSessionTarget(TranslationLanguage(identifier: "ja"))
    XCTAssertFalse(model.isAutoBidirectionalTarget)
    XCTAssertEqual(model.target.identifier, "ja")
    XCTAssertNil(
      TranslationLanguage.storedTarget(defaults: defaults),
      "Session-scoped target selection must keep global Auto Bidirectional Pair intact"
    )

    // Locking fixed global target to zh-Hans on Chinese text enters isAlreadyInTarget guidance state
    model.lockGlobalDefaultTarget(TranslationLanguage(identifier: "zh-Hans"))
    XCTAssertEqual(TranslationLanguage.storedTarget(defaults: defaults)?.identifier, "zh-Hans")
    XCTAssertTrue(model.isAlreadyInTarget)
    XCTAssertEqual(model.sameLanguageSuggestedTargets.map(\.identifier), ["en", "ja", "ko"])

    // Clicking "开启简体中文 ⇄ English自动互译" clears fixed target and translates immediately
    model.selectAutoBidirectionalTarget()
    XCTAssertNil(TranslationLanguage.storedTarget(defaults: defaults))
    XCTAssertFalse(model.isAlreadyInTarget)
    XCTAssertTrue(model.isAutoBidirectionalTarget)
    XCTAssertEqual(model.target.identifier, "en")

    for _ in 0 ..< 40 where model.isTranslatingAny {
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTAssertEqual(model.translatedText, "[en] 欢迎使用截图翻译")
  }

  func testSubCastPresetCatalog_containsAllGatewaysOfficialProvidersAndLocalServers() async {
    let ids = Set(AIProviderPresetCatalog.presets.map(\.id))
    let expectedIDs: Set<String> = [
      "tokendance", "siliconflow", "openrouter", "opencode-go",
      "deepseek", "openai", "anthropic", "google-gemini",
      "moonshot", "kimi-code", "zhipu", "glm-coding", "zai",
      "qwen-cn", "qwen-intl", "bailian-plan", "doubao", "doubao-coding",
      "minimax-cn", "stepfun", "qianfan", "hunyuan", "mimo",
      "xai", "mistral", "groq", "perplexity", "nvidia", "together",
      "fireworks", "cerebras", "bilibili-free",
      "magpie", "ollama", "lmstudio", "mlx-local", "vllm-local",
      "custom-openai", "custom-anthropic",
    ]
    for expected in expectedIDs {
      XCTAssertTrue(ids.contains(expected), "Missing SubCast/Capwise preset: \(expected)")
    }

    let anthropic = AIProviderPresetCatalog.presets.first { $0.id == "anthropic" }
    XCTAssertEqual(anthropic?.protocolKind, .anthropicMessages)
    XCTAssertEqual(anthropic?.baseURL, "https://api.anthropic.com/v1")

    let localPresets = AIProviderPresetCatalog.presets.filter { $0.group == .local }
    XCTAssertEqual(localPresets.count, 5)
    XCTAssertTrue(localPresets.allSatisfy { !$0.requiresKey })

    let probeSession = MockURLSession { request in
      let url = request.url?.absoluteString ?? ""
      if url.contains("127.0.0.1:11434/api/tags") {
        let tags = try! JSONSerialization.data(withJSONObject: [
          "models": [["model": "qwen3:8b"], ["name": "gemma3:12b"]],
        ])
        return MockURLSession.makeResponse(statusCode: 200, data: tags)
      }
      if url.contains("127.0.0.1:3425/v1/models") {
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer magpie")
        let data = try! JSONSerialization.data(withJSONObject: [
          "data": [["id": "magpie-fast"]],
        ])
        return MockURLSession.makeResponse(statusCode: 200, data: data)
      }
      throw URLError(.cannotConnectToHost)
    }

    let statuses = await AIProviderPresetCatalog.probeLocalServers(session: probeSession)
    XCTAssertEqual(statuses["ollama"]?.isRunning, true)
    XCTAssertEqual(statuses["ollama"]?.models, ["gemma3:12b", "qwen3:8b"])
    XCTAssertEqual(statuses["magpie"]?.isRunning, true)
    XCTAssertEqual(statuses["magpie"]?.models, ["magpie-fast"])
    XCTAssertEqual(statuses["lmstudio"]?.isRunning, false)
  }

  func testAnthropicMessagesTransport_formatsSystemImageAndHeadersAndParsesContentBlocks() async throws {
    let model = CustomOCRModel(
      id: UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!,
      name: "Claude Sonnet",
      baseURL: "https://api.anthropic.com/v1",
      modelIdentifier: "claude-sonnet-4-5"
    )
    XCTAssertEqual(model.effectiveProtocolKind, .anthropicMessages)

    let anthropicReply = try JSONSerialization.data(withJSONObject: [
      "id": "msg_01",
      "type": "message",
      "role": "assistant",
      "content": [
        ["type": "thinking", "thinking": "internal"],
        ["type": "text", "text": "Bonjour "],
        ["type": "text", "text": "le monde"],
      ],
    ])
    let session = MockURLSession { _ in
      MockURLSession.makeResponse(statusCode: 200, data: anthropicReply)
    }

    let client = OpenAICompatibleChatClient(
      model: model,
      keychainStore: FakeOCRKeychainStore(),
      session: session,
      environment: ["ANTHROPIC_API_KEY": "sk-ant-env-test"]
    )
    let result = try await client.complete(messages: [
      ChatCompletionMessage(role: "system", text: "Translate accurately into French."),
      ChatCompletionMessage(role: "user", content: [
        .text("Hello world"),
        .imageURL("data:image/jpeg;base64,AAECAw=="),
      ]),
    ])

    XCTAssertEqual(result, "Bonjour le monde")
    let req = try XCTUnwrap(session.requests.first)
    XCTAssertEqual(req.url?.absoluteString, "https://api.anthropic.com/v1/messages")
    XCTAssertEqual(req.value(forHTTPHeaderField: "x-api-key"), "sk-ant-env-test")
    XCTAssertEqual(req.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
    XCTAssertNil(req.value(forHTTPHeaderField: "Authorization"))

    let body = try XCTUnwrap(req.httpBody)
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(json["model"] as? String, "claude-sonnet-4-5")
    XCTAssertEqual(json["max_tokens"] as? Int, 4096)
    XCTAssertEqual(json["system"] as? String, "Translate accurately into French.")

    let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
    XCTAssertEqual(messages.count, 1)
    XCTAssertEqual(messages[0]["role"] as? String, "user")
    let blocks = try XCTUnwrap(messages[0]["content"] as? [[String: Any]])
    XCTAssertEqual(blocks.count, 2)
    XCTAssertEqual(blocks[0]["type"] as? String, "text")
    XCTAssertEqual(blocks[0]["text"] as? String, "Hello world")
    XCTAssertEqual(blocks[1]["type"] as? String, "image")
    let source = try XCTUnwrap(blocks[1]["source"] as? [String: Any])
    XCTAssertEqual(source["type"] as? String, "base64")
    XCTAssertEqual(source["media_type"] as? String, "image/jpeg")
    XCTAssertEqual(source["data"] as? String, "AAECAw==")
  }

  func testOpenCodeSessionHeaderMagpieDefaultBearerAndModelDiscoveryFallbacks() async throws {
    let defaults = UserDefaultsFactory.make()
    let openCodeModel = CustomOCRModel(
      name: "OpenCode Go",
      baseURL: "https://opencode.ai/zen/go/v1",
      modelIdentifier: "deepseek-v4.1-flash"
    )
    let magpieModel = CustomOCRModel(
      name: "Magpie",
      baseURL: "http://127.0.0.1:3425/v1",
      modelIdentifier: "default"
    )
    let okReply = try JSONSerialization.data(withJSONObject: [
      "choices": [["message": ["content": "OK"]]],
    ])
    let session = MockURLSession { _ in
      MockURLSession.makeResponse(statusCode: 200, data: okReply)
    }

    let keychain = FakeOCRKeychainStore()
    keychain.seedKey("oc-key", for: openCodeModel.id)
    _ = try await OpenAICompatibleChatClient(
      model: openCodeModel,
      keychainStore: keychain,
      session: session,
      defaults: defaults
    ).complete(messages: [ChatCompletionMessage(role: "user", text: "Ping")])

    _ = try await OpenAICompatibleChatClient(
      model: magpieModel,
      keychainStore: FakeOCRKeychainStore(),
      session: session,
      defaults: defaults
    ).complete(messages: [ChatCompletionMessage(role: "user", text: "Ping")])

    let req1 = try XCTUnwrap(session.requests.first)
    let sessionHeader = try XCTUnwrap(req1.value(forHTTPHeaderField: "x-opencode-session"))
    XCTAssertFalse(sessionHeader.isEmpty)
    XCTAssertEqual(sessionHeader, OpenAICompatibleChatClient.openCodeSessionID(defaults: defaults))
    XCTAssertEqual(req1.value(forHTTPHeaderField: "Authorization"), "Bearer oc-key")

    let req2 = try XCTUnwrap(session.requests.last)
    XCTAssertEqual(req2.value(forHTTPHeaderField: "Authorization"), "Bearer magpie")

    // Anthropic /v1/models + Ollama /api/tags fallback discovery
    let discoverySession = MockURLSession { request in
      let url = request.url?.absoluteString ?? ""
      if url == "https://api.anthropic.com/v1/models" {
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "ant-k")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        let payload = try! JSONSerialization.data(withJSONObject: [
          "data": [["id": "claude-sonnet-4-5"], ["id": "claude-haiku-4-5"]],
        ])
        return MockURLSession.makeResponse(statusCode: 200, data: payload)
      }
      if url == "http://127.0.0.1:11434/v1/models" {
        return MockURLSession.makeResponse(statusCode: 404, data: Data())
      }
      if url == "http://127.0.0.1:11434/api/tags" {
        let payload = try! JSONSerialization.data(withJSONObject: [
          "models": [["model": "qwen2.5vl:7b"], ["name": "llama3.2:3b"]],
        ])
        return MockURLSession.makeResponse(statusCode: 200, data: payload)
      }
      return MockURLSession.makeResponse(statusCode: 500, data: Data())
    }

    let anthropicModels = try await AIProviderPresetCatalog.discoverModels(
      baseURL: "https://api.anthropic.com/v1",
      apiKey: "ant-k",
      protocolKind: .anthropicMessages,
      session: discoverySession
    )
    XCTAssertEqual(anthropicModels, ["claude-haiku-4-5", "claude-sonnet-4-5"])

    let ollamaModels = try await AIProviderPresetCatalog.discoverModels(
      baseURL: "http://127.0.0.1:11434/v1",
      apiKey: nil,
      session: discoverySession
    )
    XCTAssertEqual(ollamaModels, ["llama3.2:3b", "qwen2.5vl:7b"])

    // Versioned baseURLs do not duplicate /v1
    XCTAssertEqual(
      OpenAICompatibleChatClient.endpointURL(forBaseURL: "https://ark.cn-beijing.volces.com/api/v3")?.absoluteString,
      "https://ark.cn-beijing.volces.com/api/v3/chat/completions"
    )
    XCTAssertEqual(
      OpenAICompatibleChatClient.endpointURL(forBaseURL: "https://qianfan.baidubce.com/v2")?.absoluteString,
      "https://qianfan.baidubce.com/v2/chat/completions"
    )
    XCTAssertEqual(
      OpenAICompatibleChatClient.endpointURL(forBaseURL: "https://api.perplexity.ai")?.absoluteString,
      "https://api.perplexity.ai/chat/completions"
    )
  }

  func testFreeWebTranslator_preservesMultiParagraphNewlinesAndNeverTruncatesAcrossRelayFallback() async throws {
    let p1 = (1 ... 12).map { "Sentence \($0) verifies full region OCR extraction without loss." }.joined(separator: " ")
    let p2 = (13 ... 24).map { "Sentence \($0) confirms relay fallback chunks above 280 chars cleanly." }.joined(separator: " ")
    let longMultiParagraph = "\(p1)\n\nHeading Line\n\(p2)"
    XCTAssertGreaterThan(longMultiParagraph.count, 900)

    let chunks = FreeWebTranslator.chunkTextPreservingNewlines(
      longMultiParagraph,
      maxCharacters: FreeWebTranslator.relayChunkLimit
    )
    XCTAssertGreaterThan(chunks.count, 3)
    XCTAssertTrue(chunks.allSatisfy { $0.count <= FreeWebTranslator.relayChunkLimit })
    XCTAssertEqual(
      chunks.joined(),
      longMultiParagraph,
      "chunkTextPreservingNewlines must be 100% lossless with zero dropped characters"
    )

    // Simulate direct endpoint blocked/failing -> automatic fallback to 280-char relay endpoint
    let relaySession = MockURLSession { request in
      let urlStr = request.url?.absoluteString ?? ""
      if urlStr.contains("translate.googleapis.com") {
        throw URLError(.timedOut)
      }
      let comps = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
      let q = comps?.queryItems?.first(where: { $0.name == "q" })?.value ?? ""
      XCTAssertLessThanOrEqual(q.count, FreeWebTranslator.relayChunkLimit)
      let gtxPayload: [Any] = [[[q.uppercased(), q]]]
      let data = try! JSONSerialization.data(withJSONObject: gtxPayload)
      return MockURLSession.makeResponse(statusCode: 200, data: data)
    }

    let translated = try await FreeWebTranslator.translateSingle(
      longMultiParagraph,
      targetLanguage: "zh-Hans",
      session: relaySession
    )

    XCTAssertTrue(translated.contains("\n\nHEADING LINE\n"), "Paragraph and single-line breaks must be preserved")
    XCTAssertTrue(translated.contains("SENTENCE 1 VERIFIES"), "Start of text must be present")
    XCTAssertTrue(translated.contains("SENTENCE 24 CONFIRMS RELAY FALLBACK CHUNKS ABOVE 280 CHARS CLEANLY."), "Tail beyond 280/600 chars must never be truncated")

    // Also verify translateLines does not truncate a >600-char single line on relay fallback
    let singleLongLine = (1 ... 20).map { "Segment#\($0)- intact" }.joined(separator: "; ")
    XCTAssertGreaterThan(singleLongLine.count, 380)
    let lineResults = try await FreeWebTranslator.translateLines(
      [singleLongLine],
      targetLanguage: "en",
      session: relaySession
    )
    XCTAssertEqual(lineResults.count, 1)
    XCTAssertTrue(lineResults[0].contains("SEGMENT#1- INTACT"))
    XCTAssertTrue(lineResults[0].contains("SEGMENT#20- INTACT"))
  }

  func testSpeechPlayer_prefersPremiumAndEnhancedVoicesOverDefaultCompactVoices() {
    let candidates = [
      TranslationVoiceCandidate(identifier: "com.apple.voice.compact.en-US.Samantha", language: "en-US", qualityRawValue: AVSpeechSynthesisVoiceQuality.default.rawValue),
      TranslationVoiceCandidate(identifier: "com.apple.voice.enhanced.en-GB.Daniel", language: "en-GB", qualityRawValue: AVSpeechSynthesisVoiceQuality.enhanced.rawValue),
      TranslationVoiceCandidate(identifier: "com.apple.voice.premium.en-US.Zoe", language: "en-US", qualityRawValue: AVSpeechSynthesisVoiceQuality.premium.rawValue),
      TranslationVoiceCandidate(identifier: "com.apple.voice.compact.zh-CN.Tingting", language: "zh-CN", qualityRawValue: AVSpeechSynthesisVoiceQuality.default.rawValue),
      TranslationVoiceCandidate(identifier: "com.apple.voice.enhanced.zh-CN.Tingting", language: "zh-CN", qualityRawValue: AVSpeechSynthesisVoiceQuality.enhanced.rawValue),
      TranslationVoiceCandidate(identifier: "com.apple.voice.premium.zh-TW.Meijia", language: "zh-TW", qualityRawValue: AVSpeechSynthesisVoiceQuality.premium.rawValue),
    ]

    let bestEnglish = TranslationSpeechPlayer.bestVoiceCandidate(for: "en", candidates: candidates)
    XCTAssertEqual(bestEnglish?.identifier, "com.apple.voice.premium.en-US.Zoe")

    let withoutPremium = candidates.filter { $0.qualityRawValue != AVSpeechSynthesisVoiceQuality.premium.rawValue }
    let bestEnhancedEn = TranslationSpeechPlayer.bestVoiceCandidate(for: "en", candidates: withoutPremium)
    XCTAssertEqual(bestEnhancedEn?.identifier, "com.apple.voice.enhanced.en-GB.Daniel")

    // Mainland zh-Hans picks Enhanced zh-CN over Default zh-CN without crossing into zh-TW dialect
    let bestZhHans = TranslationSpeechPlayer.bestVoiceCandidate(for: "zh-Hans", candidates: candidates)
    XCTAssertEqual(bestZhHans?.identifier, "com.apple.voice.enhanced.zh-CN.Tingting")

    let bestZhHant = TranslationSpeechPlayer.bestVoiceCandidate(for: "zh-Hant", candidates: candidates)
    XCTAssertEqual(bestZhHant?.identifier, "com.apple.voice.premium.zh-TW.Meijia")

    let longSpeech = String(repeating: "Natural neural TTS reads the translated text fluently. ", count: 8)
    let ttsChunks = TranslationSpeechPlayer.splitTTSChunks(longSpeech, maxCharacters: 180)
    XCTAssertGreaterThan(ttsChunks.count, 2)
    XCTAssertTrue(ttsChunks.allSatisfy { $0.count <= 180 })
    let ttsURL = TranslationSpeechPlayer.neuralTTSURL(chunk: "Hello world", googleLang: "en")
    XCTAssertEqual(ttsURL?.host, "translate.googleapis.com")
    XCTAssertTrue(ttsURL?.query?.contains("client=tw-ob") == true)
  }

  func testMergeLineBreaksAndLRUCacheAndParallelExecutionAndTOMLRoundTrip() async throws {
    XCTAssertEqual(
      TranslationTextNormalizer.mergeLineBreaks("Rockshot makes screenshots\nand recordings effortless.\n\nSecond paragraph\nstays clean."),
      "Rockshot makes screenshots and recordings effortless.\n\nSecond paragraph stays clean."
    )
    XCTAssertEqual(
      TranslationTextNormalizer.mergeLineBreaks("对标 Bob 经典截图\n翻译体验。\n\n默认引擎\n开箱即用。"),
      "对标 Bob 经典截图翻译体验。\n\n默认引擎开箱即用。"
    )

    let cache = TranslationResultCache(capacity: 2)
    let k1 = TranslationResultCache.Key(sourceText: "A", enginePersistedValue: "free:google", sourceLanguageID: "en", targetLanguageID: "zh-Hans")
    let k2 = TranslationResultCache.Key(sourceText: "B", enginePersistedValue: "free:google", sourceLanguageID: "en", targetLanguageID: "zh-Hans")
    let k3 = TranslationResultCache.Key(sourceText: "C", enginePersistedValue: "free:google", sourceLanguageID: "en", targetLanguageID: "zh-Hans")
    cache.set(TranslationOutput(text: "甲", sourceLanguageIdentifier: "en"), for: k1)
    cache.set(TranslationOutput(text: "乙", sourceLanguageIdentifier: "en"), for: k2)
    XCTAssertEqual(cache.get(k1)?.text, "甲")
    cache.set(TranslationOutput(text: "丙", sourceLanguageIdentifier: "en"), for: k3)
    XCTAssertNil(cache.get(k2))
    XCTAssertEqual(cache.get(k1)?.text, "甲")
    XCTAssertEqual(cache.get(k3)?.text, "丙")

    let defaults = UserDefaultsFactory.make()
    TranslationLanguage.storePrimaryRaw("zh-Hans", defaults: defaults)
    TranslationLanguage.storeSecondaryRaw("en", defaults: defaults)
    let resolver = TranslationEngineResolver(defaults: defaults, isAppleTranslationSupported: false)
    resolver.storeEnabledSelections([.freeGoogle, .freeBilibili])

    var calls = 0
    let model = TranslationCardModel(
      sourceText: "Build failed\nin target Rockshot",
      sourceAppName: "Xcode",
      defaults: defaults,
      appLanguageIdentifier: "zh-Hans",
      isAppleTranslationSupported: false,
      cache: TranslationResultCache(capacity: 32)
    ) { engine, text, target, _ in
      calls += 1
      return "[\(engine.logName)->\(target.identifier)] \(text)"
    }
    model.start()
    for _ in 0 ..< 40 where model.isTranslatingAny {
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTAssertEqual(calls, 2)
    model.toggleEngine(.freeBilibili)
    model.toggleEngine(.freeBilibili)
    XCTAssertEqual(calls, 2)

    // TOML configuration round-trip including protocolKind-enabled CustomOCRModel
    let sourceDefaults = UserDefaultsFactory.make()
    let customModel = CustomOCRModel(
      id: UUID(uuidString: "00000000-0000-4000-8000-000000000099")!,
      name: "Claude 4.5 Sonnet",
      baseURL: "https://api.anthropic.com/v1",
      modelIdentifier: "claude-sonnet-4-5",
      protocolKind: .anthropicMessages
    )
    sourceDefaults.set(try JSONEncoder().encode([customModel]), forKey: PreferencesKeys.ocrCustomModels)
    TranslationLanguage.storePrimaryRaw("zh-Hans", defaults: sourceDefaults)
    TranslationLanguage.storeSecondaryRaw("ja", defaults: sourceDefaults)
    TranslationLanguage.clearStoredTarget(defaults: sourceDefaults)
    TranslationEngineResolver(defaults: sourceDefaults, isAppleTranslationSupported: true)
      .storeEnabledSelections([.freeGoogle, .custom(customModel.id)])

    let exportedTOML = RockshotConfigurationExporter.exportTOML(defaults: sourceDefaults)
    let parsed = try SimpleTOMLParser.parse(exportedTOML)
    let customJSON = try XCTUnwrap(parsed.value(at: "capture", "ocr", "custom_models")?.stringValue)

    let targetDefaults = UserDefaultsFactory.make()
    let importResult = RockshotConfigurationImporter.importTOML(
      """
      schema_version = 1
      [capture.ocr]
      custom_models = \(SimpleTOMLTestQuoter.quote(customJSON))
      [capture.translate]
      primary_language = "zh-Hans"
      secondary_language = "ja"
      target_language = ""
      selected_engine = "free:google"
      enabled_engines = ["free:google", "custom:\(customModel.id.uuidString)"]
      """,
      defaults: targetDefaults,
      keychainStore: FakeOCRKeychainStore()
    )
    XCTAssertFalse(importResult.hasErrors, "Import issues: \(importResult.issues)")
    let decodedModels = try JSONDecoder().decode(
      [CustomOCRModel].self,
      from: XCTUnwrap(targetDefaults.data(forKey: PreferencesKeys.ocrCustomModels))
    )
    XCTAssertEqual(decodedModels.first?.protocolKind, .anthropicMessages)
    XCTAssertEqual(decodedModels.first?.effectiveProtocolKind, .anthropicMessages)
  }

  func testPopularPresets_returnsBeginnerChoicesAndPrependsRunningLocalServersWithoutDuplicates() {
    let beginnerIDs = [
      "tokendance", "openrouter", "deepseek", "siliconflow",
      "codex-oauth", "chatgpt-oauth", "openai", "anthropic",
    ]
    XCTAssertEqual(AIProviderPresetCatalog.popularPresetIDs, beginnerIDs)
    XCTAssertEqual(AIProviderPresetCatalog.preset(id: "deepseek")?.id, "deepseek")
    XCTAssertEqual(AIProviderPresetCatalog.preset(id: "tokendance")?.id, "tokendance")
    XCTAssertNil(AIProviderPresetCatalog.preset(id: "nonexistent"))
    XCTAssertNil(AIProviderPresetCatalog.preset(id: nil))

    let defaultPopular = AIProviderPresetCatalog.popularPresets()
    XCTAssertEqual(defaultPopular.map(\.id), beginnerIDs)

    let liveStatuses: [String: LocalServerProbeStatus] = [
      "ollama": LocalServerProbeStatus(presetID: "ollama", isRunning: true, models: ["qwen3:8b"]),
      "magpie": LocalServerProbeStatus(presetID: "magpie", isRunning: true, models: ["default"]),
      "lmstudio": LocalServerProbeStatus(presetID: "lmstudio", isRunning: false, models: []),
    ]
    let livePopular = AIProviderPresetCatalog.popularPresets(localStatuses: liveStatuses)
    XCTAssertEqual(livePopular.map(\.id), ["magpie", "ollama"] + beginnerIDs)

    XCTAssertFalse(L10n.Translate.settingsAdvancedDisclosureTitle.isEmpty)
    XCTAssertFalse(L10n.Translate.aiAdvancedDisclosureTitle.isEmpty)
    XCTAssertFalse(L10n.Translate.speechAdvancedDisclosureTitle.isEmpty)
  }

  @MainActor
  func testTranslationCardModel_recognizingStateTransitionsToTranslationAndFailure() async throws {
    let suite = "BobTranslationCardTests.recognizing.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    var translatedRequests: [String] = []
    let model = TranslationCardModel(
      sourceText: "",
      isRecognizingSource: true,
      defaults: defaults,
      appLanguageIdentifier: "zh-Hans",
      isAppleTranslationSupported: false,
      cache: TranslationResultCache(capacity: 8),
      remoteRunner: { _, text, _, _ in
        translatedRequests.append(text)
        return "你好，世界"
      }
    )

    XCTAssertTrue(model.isRecognizingSource)
    XCTAssertNil(model.sourceRecognitionFailureMessage)
    XCTAssertTrue(model.engineStates.isEmpty)

    model.finishSourceRecognition(text: "Hello world")
    XCTAssertFalse(model.isRecognizingSource)
    XCTAssertEqual(model.sourceText, "Hello world")
    XCTAssertFalse(model.engineStates.isEmpty)

    // Allow the mock remote runner task to finish.
    try await Task.sleep(nanoseconds: 50_000_000)
    XCTAssertEqual(translatedRequests, ["Hello world"])
    XCTAssertEqual(model.translatedText, "你好，世界")

    model.failSourceRecognition(message: "No text found")
    XCTAssertFalse(model.isRecognizingSource)
    XCTAssertEqual(model.sourceRecognitionFailureMessage, "No text found")
    XCTAssertTrue(model.engineStates.isEmpty)
  }
}

private enum SimpleTOMLTestQuoter {
  static func quote(_ value: String) -> String {
    let escaped = value
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "\"", with: "\\\"")
    return "\"\(escaped)\""
  }
}

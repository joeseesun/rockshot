//
//  TranslationTests.swift
//  RockshotTests
//
/**
 * [INPUT]: depends on XCTest and @testable import Rockshot
 * [OUTPUT]: provides TranslationEngineResolverTests, TranslationTextSegmentsTests, and RemoteTranslationProviderTests
 * [POS]: unit test suite in RockshotTests/Services/Media verifying engine migration to free:google, multi-engine toggling, text segmentation, and remote LLM provider prompts
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import XCTest
@testable import Rockshot

@MainActor
final class TranslationEngineResolverTests: XCTestCase {
  private func makeModel(id: UUID = UUID(), name: String = "Endpoint") -> CustomOCRModel {
    CustomOCRModel(id: id, name: name, baseURL: "https://api.example.com", modelIdentifier: "m")
  }

  private func store(_ models: [CustomOCRModel], in defaults: UserDefaults) throws {
    defaults.set(try JSONEncoder().encode(models), forKey: PreferencesKeys.ocrCustomModels)
  }

  func testDefaultsToFreeGoogleOutOfTheBox() {
    let defaults = UserDefaultsFactory.make()
    let resolver = TranslationEngineResolver(defaults: defaults, isAppleTranslationSupported: true)
    XCTAssertEqual(resolver.storedSelection(), .freeGoogle)
    XCTAssertEqual(resolver.enabledSelections(), [.freeGoogle])
    XCTAssertEqual(resolver.resolve(), .remote(.freeGoogle))
    XCTAssertTrue(defaults.bool(forKey: PreferencesKeys.translateMigratedDefaultToFreeGoogleV1))
  }

  func testMigratesLegacyBuiltInDefaultToFreeGoogleOnceAndHonorsSubsequentExplicitBuiltIn() {
    let defaults = UserDefaultsFactory.make()
    defaults.set("builtin", forKey: PreferencesKeys.translateSelectedEngine)

    let resolver = TranslationEngineResolver(defaults: defaults, isAppleTranslationSupported: true)
    XCTAssertEqual(resolver.storedSelection(), .freeGoogle)
    XCTAssertEqual(defaults.string(forKey: PreferencesKeys.translateSelectedEngine), "free:google")

    // User explicitly chooses Apple Translation afterwards -> honored cleanly!
    resolver.store(.builtIn)
    XCTAssertEqual(resolver.storedSelection(), .builtIn)
    XCTAssertEqual(resolver.resolve(), .apple)

    let unsupportedResolver = TranslationEngineResolver(defaults: defaults, isAppleTranslationSupported: false)
    XCTAssertEqual(unsupportedResolver.resolve(), .unavailable(.requiresMacOS15))
  }

  func testMigrationPreservesLegacyCustomOrCLISelection() throws {
    let defaults = UserDefaultsFactory.make()
    let model = makeModel()
    try store([model], in: defaults)
    defaults.set(TranslationEngineSelection.custom(model.id).persistedValue, forKey: PreferencesKeys.translateSelectedEngine)

    let resolver = TranslationEngineResolver(defaults: defaults, isAppleTranslationSupported: false)
    XCTAssertEqual(resolver.storedSelection(), .custom(model.id))
    XCTAssertEqual(resolver.resolve(), .remote(.endpoint(model)))
  }

  func testMissingEndpointCanonicalizesToFreeGoogle() {
    let defaults = UserDefaultsFactory.make()
    let resolver = TranslationEngineResolver(defaults: defaults, isAppleTranslationSupported: false)
    resolver.store(.custom(UUID()))
    XCTAssertEqual(resolver.resolve(), .remote(.freeGoogle))
    XCTAssertEqual(defaults.string(forKey: PreferencesKeys.translateSelectedEngine), "free:google")
  }

  func testMultiEngineToggleDeduplicatesFiltersDeletedEndpointsAndKeepsAtLeastOne() throws {
    let defaults = UserDefaultsFactory.make()
    let liveModel = makeModel(name: "DeepSeek")
    let deletedID = UUID()
    try store([liveModel], in: defaults)

    defaults.set(
      ["free:google", "custom:\(deletedID.uuidString)", "free:bilibili", "free:google", "custom:\(liveModel.id.uuidString)"],
      forKey: PreferencesKeys.translateEnabledEngines
    )

    let resolver = TranslationEngineResolver(defaults: defaults, isAppleTranslationSupported: true)
    XCTAssertEqual(resolver.enabledSelections(), [.freeGoogle, .freeBilibili, .custom(liveModel.id)])

    // Toggling off the leading engine promotes the remaining first engine into translateSelectedEngine.
    let afterRemovingGoogle = resolver.toggleEngine(.freeGoogle)
    XCTAssertEqual(afterRemovingGoogle, [.freeBilibili, .custom(liveModel.id)])
    XCTAssertEqual(defaults.string(forKey: PreferencesKeys.translateSelectedEngine), "free:bilibili")

    // Removing down to 1 works, removing the last 1 is a no-op so >= 1 engine is always active.
    _ = resolver.toggleEngine(.custom(liveModel.id))
    XCTAssertEqual(resolver.enabledSelections(), [.freeBilibili])
    XCTAssertEqual(resolver.toggleEngine(.freeBilibili), [.freeBilibili])

    // selectSingleEngine resets active set to [selection].
    resolver.selectSingleEngine(.builtIn)
    XCTAssertEqual(resolver.enabledSelections(), [.builtIn])
    XCTAssertEqual(resolver.storedSelection(), .builtIn)
  }

  func testTargetLanguageUnsetMeansAutoBidirectionalModeUntilLocked() {
    let defaults = UserDefaultsFactory.make()
    XCTAssertNil(TranslationLanguage.storedTarget(defaults: defaults))
    TranslationLanguage.storeTarget(TranslationLanguage(identifier: "vi"), defaults: defaults)
    XCTAssertEqual(TranslationLanguage.storedTarget(defaults: defaults)?.identifier, "vi")
    TranslationLanguage.clearStoredTarget(defaults: defaults)
    XCTAssertNil(TranslationLanguage.storedTarget(defaults: defaults))
  }

  func testUnknownStoredTargetReadsAsUnset() {
    let defaults = UserDefaultsFactory.make()
    defaults.set("xx-unknown", forKey: PreferencesKeys.translateTargetLanguage)
    XCTAssertNil(TranslationLanguage.storedTarget(defaults: defaults))
  }
}

final class TranslationTextSegmentsTests: XCTestCase {
  func testKeepsParagraphAndLineLayout() {
    let segments = TranslationTextSegments(text: "First paragraph.\n\nItem one\nItem two")
    XCTAssertEqual(segments.translatableTexts, ["First paragraph.", "Item one", "Item two"])
    XCTAssertEqual(segments.rebuilt(with: ["A", "B", "C"]), "A\n\nB\nC")
  }

  func testTrimsLinesAndNormalizesCRLF() {
    let segments = TranslationTextSegments(text: "  Hello \r\n\r\n World")
    XCTAssertEqual(segments.translatableTexts, ["Hello", "World"])
    XCTAssertEqual(segments.rebuilt(with: ["Xin chào", "Thế giới"]), "Xin chào\n\nThế giới")
  }

  func testMissingTranslationsKeepOriginalLines() {
    let segments = TranslationTextSegments(text: "One\nTwo")
    XCTAssertEqual(segments.rebuilt(with: ["Một"]), "Một\nTwo")
  }

  func testWhitespaceOnlyIsEmpty() {
    XCTAssertTrue(TranslationTextSegments(text: " \n\n ").isEmpty)
    XCTAssertTrue(TranslationTextSegments(text: "").isEmpty)
  }
}

final class RemoteTranslationProviderTests: XCTestCase {
  private let model = CustomOCRModel(
    id: UUID(uuidString: "00000000-0000-0000-0000-000000000077")!,
    name: "Endpoint",
    baseURL: "https://api.example.com/v1",
    modelIdentifier: "gpt-test"
  )

  private func completion(_ content: String) -> Data {
    try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
  }

  func testSendsTextOnlyPromptWithTargetLanguageAndOptionalSourceAppContext() async throws {
    let session = MockURLSession { _ in MockURLSession.makeResponse(statusCode: 200, data: self.completion(" Xin chào \n")) }
    let provider = RemoteTranslationProvider(model: model, keychainStore: FakeOCRKeychainStore(), session: session)

    let output = try await provider.translate("Hello", to: TranslationLanguage(identifier: "vi"), sourceAppName: "Xcode")

    XCTAssertEqual(output, "Xin chào")
    let request = try XCTUnwrap(session.requests.first)
    XCTAssertEqual(request.url?.absoluteString, "https://api.example.com/v1/chat/completions")
    let body = try XCTUnwrap(request.httpBody)
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(json["model"] as? String, "gpt-test")
    let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
    XCTAssertEqual(messages.count, 2)
    XCTAssertEqual(messages[0]["role"] as? String, "system")
    let systemContent = try XCTUnwrap(messages[0]["content"] as? String)
    XCTAssertTrue(systemContent.contains("Vietnamese"))
    XCTAssertTrue(systemContent.contains("Xcode"))
    XCTAssertEqual(messages[1]["role"] as? String, "user")
    XCTAssertEqual(messages[1]["content"] as? String, "Hello", "user message must carry only source text")
  }

  func testFallsBackToSingleUserMessageWhenServerRejectsSystemRoleWithHTTP400() async throws {
    var callCount = 0
    let session = MockURLSession { _ in
      callCount += 1
      if callCount == 1 {
        return MockURLSession.makeResponse(statusCode: 400, data: Data("system role unsupported".utf8))
      }
      return MockURLSession.makeResponse(statusCode: 200, data: self.completion("<text>\nXin chào\n</text>"))
    }
    let provider = RemoteTranslationProvider(model: model, keychainStore: FakeOCRKeychainStore(), session: session)

    let output = try await provider.translate("Hello", to: TranslationLanguage(identifier: "vi"))

    XCTAssertEqual(output, "Xin chào")
    XCTAssertEqual(session.requests.count, 2)
    let fallbackBody = try XCTUnwrap(session.requests[1].httpBody)
    let fallbackJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: fallbackBody) as? [String: Any])
    let fallbackMessages = try XCTUnwrap(fallbackJSON["messages"] as? [[String: Any]])
    XCTAssertEqual(fallbackMessages.count, 1)
    XCTAssertEqual(fallbackMessages[0]["role"] as? String, "user")
    let fallbackPrompt = try XCTUnwrap(fallbackMessages[0]["content"] as? String)
    XCTAssertTrue(fallbackPrompt.contains("Vietnamese"))
    XCTAssertTrue(fallbackPrompt.contains("<text>\nHello\n</text>"))
  }

  func testStripsAccidentalTextWrapperTags() async throws {
    let session = MockURLSession { _ in MockURLSession.makeResponse(statusCode: 200, data: self.completion("  <text>  你好世界  </text>  ")) }
    let provider = RemoteTranslationProvider(model: model, keychainStore: FakeOCRKeychainStore(), session: session)

    let output = try await provider.translate("Hello world", to: TranslationLanguage(identifier: "zh-Hans"))
    XCTAssertEqual(output, "你好世界")
  }

  func testEmptyCompletionIsInvalidResponse() async {
    let session = MockURLSession { _ in MockURLSession.makeResponse(statusCode: 200, data: self.completion("  ")) }
    let provider = RemoteTranslationProvider(model: model, keychainStore: FakeOCRKeychainStore(), session: session)
    do {
      _ = try await provider.translate("Hello", to: TranslationLanguage(identifier: "vi"))
      XCTFail("expected error")
    } catch {
      XCTAssertEqual(error as? RemoteOCRError, .invalidResponse)
    }
  }

  func testUnauthorizedMapsToTypedError() async {
    let session = MockURLSession { _ in MockURLSession.makeResponse(statusCode: 401) }
    let provider = RemoteTranslationProvider(model: model, keychainStore: FakeOCRKeychainStore(), session: session)
    do {
      _ = try await provider.translate("Hello", to: TranslationLanguage(identifier: "vi"))
      XCTFail("expected error")
    } catch {
      XCTAssertEqual(error as? RemoteOCRError, .unauthorized)
    }
  }

  func testDetectsAndRecoversFromCustomAPIPromptLeak() async throws {
    var attempts = 0
    let session = MockURLSession { _ in
      attempts += 1
      if attempts == 1 {
        return MockURLSession.makeResponse(
          statusCode: 200,
          data: self.completion("将 <text> 标签之间的文本译为简体中文（zh-Hans）。保留原有的换行和段落结构。仅输出译文，不要解释，不要加引号，也不要输出标签。")
        )
      }
      return MockURLSession.makeResponse(statusCode: 200, data: self.completion("你好，世界"))
    }
    let provider = RemoteTranslationProvider(model: model, keychainStore: FakeOCRKeychainStore(), session: session)
    let output = try await provider.translate("Hello, world", to: TranslationLanguage(identifier: "zh-Hans"))
    XCTAssertEqual(attempts, 2)
    XCTAssertEqual(output, "你好，世界")
  }

  func testThrowsTypedErrorWhenPromptLeakPersistsAfterRetry() async {
    let leaked = "将 <text> 标签之间的文本译为简体中文（zh-Hans）。保留原有的换行和段落结构。仅输出译文，不要解释。"
    let session = MockURLSession { _ in MockURLSession.makeResponse(statusCode: 200, data: self.completion(leaked)) }
    let provider = RemoteTranslationProvider(model: model, keychainStore: FakeOCRKeychainStore(), session: session)
    do {
      _ = try await provider.translate("Hello", to: TranslationLanguage(identifier: "zh-Hans"))
      XCTFail("expected TranslationPromptLeakError")
    } catch {
      XCTAssertEqual(error as? TranslationPromptLeakError, TranslationPromptLeakError())
    }
  }
}

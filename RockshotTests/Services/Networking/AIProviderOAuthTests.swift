/**
 * [INPUT]: depends on XCTest, MockURLSession, FakeOCRKeychainStore, and @testable import Rockshot
 * [OUTPUT]: provides AIProviderOAuthTests (PKCE vector, oauth:<base64> round trip, JWT claims, Responses SSE parsing, real loopback callback, OAuth chat routing, live-local preset ordering, cross-task model wiring)
 * [POS]: behavior suite for AIProviderOAuthService, OAuthLoopbackServer, OpenAIResponsesOAuthAdapter, and AIProviderPresetCatalog in RockshotTests/Services/Networking
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation
import XCTest
@testable import Rockshot

final class AIProviderOAuthTests: XCTestCase {
  private var defaults: UserDefaults!
  private var suiteName: String!

  override func setUp() {
    super.setUp()
    suiteName = "AIProviderOAuthTests.\(UUID().uuidString)"
    defaults = UserDefaults(suiteName: suiteName)
  }

  override func tearDown() {
    defaults.removePersistentDomain(forName: suiteName)
    defaults = nil
    super.tearDown()
  }


  func testPKCEChallenge_matchesRFC7636AppendixBVector() {
    XCTAssertEqual(
      AIProviderOAuthService.pkceChallenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
      "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
    )
    let verifier = AIProviderOAuthService.randomString(length: 64)
    XCTAssertEqual(verifier.count, 64)
    let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
    XCTAssertTrue(verifier.unicodeScalars.allSatisfy(allowed.contains))
  }

  func testEncodedCredentials_roundTripWithoutWhitespace() {
    let creds = OAuthAccountCredentials(
      kind: .codex, clientID: "app_x", access: "acc", refresh: "ref",
      expiresAtMs: 1_900_000_000_000, accountID: "acct_1", email: "a@b.c", plan: "plus"
    )
    let encoded = AIProviderOAuthService.encodeCredentials(creds)
    XCTAssertTrue(encoded.hasPrefix("oauth:"))
    XCTAssertNil(encoded.rangeOfCharacter(from: .whitespacesAndNewlines))
    XCTAssertTrue(AIProviderOAuthService.isEncodedCredentials(encoded))
    XCTAssertEqual(AIProviderOAuthService.decodeCredentials(encoded), creds)
    XCTAssertEqual(creds.displayLabel, "a@b.c · plus")
    XCTAssertNil(AIProviderOAuthService.decodeCredentials("sk-plain"))
    XCTAssertNil(AIProviderOAuthService.decodeCredentials("oauth:!!notbase64"))
    XCTAssertEqual(AIProviderOAuthFlow.inferred(fromBaseURL: "", apiKey: encoded), .codexAccount)
  }

  func testBuildCredentials_extractsEmailPlanAndAccountFromJWT() {
    let idToken = Self.jwt([
      "email": "joe@example.com",
      "https://api.openai.com/auth": ["chatgpt_account_id": "acct_42", "chatgpt_plan_type": "pro"],
    ])
    let creds = AIProviderOAuthService.buildCredentials(
      kind: .codex,
      tokenObject: ["access_token": Self.jwt([:]), "refresh_token": "r1", "id_token": idToken, "expires_in": 3600],
      clientID: AIProviderOAuthService.codexClientID,
      nowMs: 1_000
    )
    XCTAssertEqual(creds.email, "joe@example.com")
    XCTAssertEqual(creds.plan, "pro")
    XCTAssertEqual(creds.accountID, "acct_42")
    XCTAssertEqual(creds.refresh, "r1")
    XCTAssertEqual(creds.expiresAtMs, 1_000 + 3_600_000)
  }


  func testParseResponsesStream_collectsDeltasAndFunctionCalls() throws {
    let body = """
    event: response.output_text.delta
    data: {"type":"response.output_text.delta","delta":"Hel"}

    data: {"type":"response.output_text.delta","delta":"lo"}

    data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"c1","name":"draw","arguments":"{\\"x\\":1}"}}

    data: [DONE]
    """
    let parsed = try OpenAIResponsesOAuthAdapter.parseResponsesStream(body).get()
    XCTAssertEqual(parsed.text, "Hello")
    XCTAssertEqual(parsed.toolCalls, [.init(id: "c1", name: "draw", arguments: "{\"x\":1}")])
  }

  func testParseResponsesStream_surfacesFailureMessage() {
    let body = #"data: {"type":"response.failed","response":{"error":{"message":"quota exceeded"}}}"#
    XCTAssertEqual(
      OpenAIResponsesOAuthAdapter.parseResponsesStream(body),
      .failure(.streamFailed("quota exceeded"))
    )
  }

  func testChatClient_routesOAuthCredentialsThroughCodexResponses() async throws {
    let model = CustomOCRModel(
      name: "Codex", baseURL: "https://chatgpt.com/backend-api/codex", modelIdentifier: "gpt-5.3-codex"
    )
    let keychain = FakeOCRKeychainStore()
    let creds = OAuthAccountCredentials(
      kind: .codex, clientID: AIProviderOAuthService.codexClientID, access: "tok", refresh: "r",
      expiresAtMs: AIProviderOAuthService.nowMilliseconds() + 3_600_000, accountID: "acct_9", email: nil, plan: nil
    )
    try keychain.saveKey(AIProviderOAuthService.encodeCredentials(creds), for: model.id)
    let sse = "data: {\"type\":\"response.output_text.delta\",\"delta\":\"你好\"}\n\n"
    let session = MockURLSession { _ in MockURLSession.makeResponse(statusCode: 200, data: Data(sse.utf8)) }

    let client = OpenAICompatibleChatClient(model: model, keychainStore: keychain, session: session, defaults: defaults)
    let text = try await client.complete(messages: [
      ChatCompletionMessage(role: "system", text: "Translate"),
      ChatCompletionMessage(role: "user", text: "hello"),
    ])

    XCTAssertEqual(text, "你好")
    let request = try XCTUnwrap(session.requests.first)
    XCTAssertEqual(request.url?.absoluteString, "https://chatgpt.com/backend-api/codex/responses")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
    XCTAssertEqual(request.value(forHTTPHeaderField: "chatgpt-account-id"), "acct_9")
    XCTAssertEqual(request.value(forHTTPHeaderField: "originator"), "codex_cli_rs")
    let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
    XCTAssertEqual(payload["instructions"] as? String, "Translate")
    XCTAssertEqual(payload["stream"] as? Bool, true)
    XCTAssertEqual(payload["store"] as? Bool, false)
  }

  func testCodexOAuth_validEmptyCompletedStreamSucceedsForProbeAndInvalidBodyFails() async throws {
    let model = CustomOCRModel(
      name: "Codex (账号登录)",
      baseURL: "https://chatgpt.com/backend-api/codex",
      modelIdentifier: "gpt-6.1-terra"
    )
    let keychain = FakeOCRKeychainStore()
    let creds = OAuthAccountCredentials(
      kind: .codex, clientID: AIProviderOAuthService.codexClientID, access: "tok", refresh: "r",
      expiresAtMs: AIProviderOAuthService.nowMilliseconds() + 3_600_000, accountID: "acct_9", email: "u@e.com", plan: "plus"
    )
    try keychain.saveKey(AIProviderOAuthService.encodeCredentials(creds), for: model.id)

    // 1. 空白探针图收到合法 response.completed 空输出时，testConnection 必须成功，且携带非空 instructions 与 detail: auto
    let emptyCompletedSSE = """
    event: response.created
    data: {"type":"response.created","response":{"id":"resp_1","status":"in_progress"}}

    event: response.completed
    data: {"type":"response.completed","response":{"id":"resp_1","status":"completed","output":[]}}

    """
    let okSession = MockURLSession { _ in MockURLSession.makeResponse(statusCode: 200, data: Data(emptyCompletedSSE.utf8)) }
    let provider = RemoteOCRProvider(model: model, keychainStore: keychain, session: okSession)
    let probeResult = await provider.testConnection()
    if case .failure(let error) = probeResult {
      XCTFail("Expected valid empty Codex SSE completion to pass testConnection, got \(error)")
    }
    let probeRequest = try XCTUnwrap(okSession.requests.first)
    let probePayload = try XCTUnwrap(JSONSerialization.jsonObject(with: probeRequest.httpBody ?? Data()) as? [String: Any])
    XCTAssertFalse(((probePayload["instructions"] as? String) ?? "").isEmpty)
    let input = try XCTUnwrap(probePayload["input"] as? [[String: Any]])
    let content = try XCTUnwrap(input.first?["content"] as? [[String: Any]])
    let imageBlock = try XCTUnwrap(content.first(where: { ($0["type"] as? String) == "input_image" }))
    XCTAssertEqual(imageBlock["detail"] as? String, "auto")

    // 2. 非法 HTML/空响应体（无任何 Responses 事件）仍须返回 invalidResponse
    let badSession = MockURLSession { _ in MockURLSession.makeResponse(statusCode: 200, data: Data("<html>bad gateway</html>".utf8)) }
    let badClient = OpenAICompatibleChatClient(model: model, keychainStore: keychain, session: badSession, defaults: defaults)
    do {
      _ = try await badClient.complete(messages: [ChatCompletionMessage(role: "user", text: "hi")])
      XCTFail("Expected invalidResponse for non-SSE body")
    } catch let error as RemoteOCRError {
      XCTAssertEqual(error, .invalidResponse)
    }

    // 3. 代理缓冲为单段 JSON Responses 对象时也能正确提取文本
    let bufferedJSON = #"{"id":"resp_2","object":"response","status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"OK"}]}]}"#
    let parsedBuffered = try OpenAIResponsesOAuthAdapter.parseResponsesStream(bufferedJSON).get()
    XCTAssertTrue(parsedBuffered.sawValidEvent)
    XCTAssertEqual(parsedBuffered.text, "OK")
  }


  func testLoopbackServer_404sStrayPathsThenCompletesOnCallback() async throws {
    let server = try OAuthLoopbackServer(requestedPort: 0)
    let port = server.port
    XCTAssertGreaterThan(port, 0)
    let waiter = Task { try await server.waitForCallback(timeout: 10) }

    let (_, favicon) = try await Self.get("http://127.0.0.1:\(port)/favicon.ico")
    XCTAssertEqual((favicon as? HTTPURLResponse)?.statusCode, 404)

    let (html, callback) = try await Self.get("http://127.0.0.1:\(port)/auth/callback?code=abc&state=xyz")
    XCTAssertEqual((callback as? HTTPURLResponse)?.statusCode, 200)
    XCTAssertTrue(String(decoding: html, as: UTF8.self).contains("Signed in to Rockshot"))

    let url = try await waiter.value
    XCTAssertEqual(AIProviderOAuthService.queryValue(in: url, name: "code"), "abc")
    XCTAssertEqual(AIProviderOAuthService.queryValue(in: url, name: "state"), "xyz")
    try await Self.assertConnectionRefused(port: port)
  }

  func testLoopbackServer_cancelReleasesSocketImmediately() async throws {
    let server = try OAuthLoopbackServer(requestedPort: 0)
    let port = server.port
    let waiter = Task { try await server.waitForCallback(timeout: 30) }
    try await Task.sleep(nanoseconds: 50_000_000)

    waiter.cancel()
    do {
      _ = try await waiter.value
      XCTFail("Expected cancellation")
    } catch {
      XCTAssertEqual(error as? AIProviderOAuthError, .cancelled)
    }
    try await Self.assertConnectionRefused(port: port)
    XCTAssertNoThrow(try OAuthLoopbackServer(requestedPort: port).cancel())
  }

  func testOpenRouterFlow_exchangesCallbackCodeForKey() async throws {
    let pending = try AIProviderOAuthService.begin(flow: .openRouter, defaults: defaults, overridePort: 0)
    let query = pending.authorizeURL.query ?? ""
    XCTAssertTrue(pending.authorizeURL.absoluteString.hasPrefix("https://openrouter.ai/auth?"))
    XCTAssertTrue(query.contains("code_challenge=\(AIProviderOAuthService.pkceChallenge(for: pending.verifier))"))
    XCTAssertTrue(query.contains("state=\(pending.state)"))

    let session = MockURLSession { _ in
      MockURLSession.makeResponse(statusCode: 200, data: Data(#"{"key":"sk-or-123"}"#.utf8))
    }
    let finisher = Task { try await pending.finish(session: session, timeout: 10) }
    _ = try await Self.get("http://127.0.0.1:\(pending.boundPort)/auth/callback?code=c0de&state=\(pending.state)")

    let key = try await finisher.value
    XCTAssertEqual(key, "sk-or-123")
    let exchange = try XCTUnwrap(session.requests.first)
    XCTAssertEqual(exchange.url?.absoluteString, AIProviderOAuthService.openRouterExchangeEndpoint)
    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: exchange.httpBody ?? Data()) as? [String: String])
    XCTAssertEqual(body, ["code": "c0de", "code_verifier": pending.verifier, "code_challenge_method": "S256"])
  }


  func testPopularPresets_floatLiveLocalServersToTopInPriorityOrder() {
    let statuses: [String: LocalServerProbeStatus] = [
      "ollama": LocalServerProbeStatus(presetID: "ollama", isRunning: true, models: ["qwen3:8b", "llama3"]),
      "magpie": LocalServerProbeStatus(presetID: "magpie", isRunning: true, models: ["default"]),
      "lmstudio": LocalServerProbeStatus(presetID: "lmstudio", isRunning: false, models: []),
    ]
    let ids = AIProviderPresetCatalog.popularPresets(localStatuses: statuses).map(\.id)
    XCTAssertEqual(Array(ids.prefix(3)), ["magpie", "ollama", "tokendance"])
    XCTAssertFalse(ids.contains("lmstudio"))

    let preferred = AIProviderPresetCatalog.preferredLiveLocalPreset(in: statuses)
    XCTAssertEqual(preferred?.preset.id, "magpie")
    XCTAssertEqual(preferred?.status.models, ["default"])

    let saved = CustomOCRModel(name: "Magpie", baseURL: "http://localhost:3425/v1", modelIdentifier: "default")
    let unconfigured = AIProviderPresetCatalog.unconfiguredLiveLocalPresets(in: statuses, existingModels: [saved])
    XCTAssertEqual(unconfigured.map(\.preset.id), ["ollama"])
  }

  func testApplyModelAcrossTasks_wiresTranslationAndAnnotateToSavedEndpoint() throws {
    let model = CustomOCRModel(name: "Ollama", baseURL: "http://127.0.0.1:11434/v1", modelIdentifier: "qwen3:8b")
    defaults.set(try JSONEncoder().encode([model]), forKey: PreferencesKeys.ocrCustomModels)

    AIProviderPresetCatalog.applyModelAcrossTasks(model: model, defaults: defaults)

    XCTAssertEqual(defaults.string(forKey: PreferencesKeys.aiGlobalDefaultProvider), "endpoint:\(model.id.uuidString)")
    XCTAssertEqual(
      defaults.string(forKey: PreferencesKeys.annotateAgentProvider),
      AgentProviderSelection.followGlobalDefault.persistedValue
    )
    let resolver = TranslationEngineResolver(defaults: defaults)
    XCTAssertEqual(resolver.enabledSelections(), [.followGlobalDefault])
    XCTAssertEqual(resolver.resolve(), .remote(.endpoint(model)))
  }


  private static func jwt(_ payload: [String: Any]) -> String {
    let header = AIProviderOAuthService.base64URLEncodeNoPadding(Data(#"{"alg":"none"}"#.utf8))
    let body = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    return "\(header).\(AIProviderOAuthService.base64URLEncodeNoPadding(body)).sig"
  }

  private static func get(_ urlString: String) async throws -> (Data, URLResponse) {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 5
    config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    return try await session.data(from: URL(string: urlString)!)
  }

  private static func assertConnectionRefused(port: UInt16, file: StaticString = #filePath, line: UInt = #line) async throws {
    do {
      _ = try await get("http://127.0.0.1:\(port)/auth/callback?code=late")
      XCTFail("Port \(port) still accepts connections", file: file, line: line)
    } catch let error as URLError {
      XCTAssertEqual(error.code, .cannotConnectToHost, file: file, line: line)
    }
  }
}

/**
 * [INPUT]: depends on Foundation, CryptoKit, OAuthLoopbackServer, OCRKeychainStoring, URLSessionProtocol, and L10n
 * [OUTPUT]: provides AIProviderOAuthFlow, OAuthAccountKind, OAuthAccountCredentials, AIProviderOAuthError, PendingOAuthSignIn, OAuthTokenRefreshCoordinator, and AIProviderOAuthService
 * [POS]: SubCast/Capwise-compatible browser OAuth + RFC-7636 PKCE sign-in and serialized token refresh in Services/Networking; exchanges TokenDance/OpenRouter codes for API keys and Codex/ChatGPT codes for keychain-safe oauth:<base64> credentials
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import CryptoKit
import Foundation

nonisolated enum AIProviderOAuthFlow: String, CaseIterable, Equatable, Sendable {
  case tokenDance
  case openRouter
  case codexAccount
  case chatGPTAccount

  var isAccountSignIn: Bool {
    switch self {
    case .codexAccount, .chatGPTAccount:
      return true
    case .tokenDance, .openRouter:
      return false
    }
  }

  static func inferred(
    fromBaseURL baseURL: String,
    name: String = "",
    apiKey: String? = nil
  ) -> AIProviderOAuthFlow? {
    if let creds = AIProviderOAuthService.decodeCredentials(apiKey) {
      return creds.kind == .codex ? .codexAccount : .chatGPTAccount
    }
    let lowerURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if lowerURL.contains("tokendance.space") {
      return .tokenDance
    }
    if lowerURL.contains("openrouter.ai") {
      return .openRouter
    }
    if lowerURL.contains("chatgpt.com/backend-api/codex") {
      return .codexAccount
    }
    if lowerURL.contains("api.openai.com") {
      let lowerName = name.lowercased()
      if lowerURL.contains("/responses") || lowerName.contains("chatgpt") {
        return .chatGPTAccount
      }
    }
    return nil
  }
}

nonisolated enum OAuthAccountKind: String, Codable, Equatable, Sendable {
  case chatgpt
  case codex
}

nonisolated struct OAuthAccountCredentials: Codable, Equatable, Sendable {
  let kind: OAuthAccountKind
  let clientID: String
  let access: String
  let refresh: String
  let expiresAtMs: Int64
  let accountID: String?
  let email: String?
  let plan: String?

  enum CodingKeys: String, CodingKey {
    case kind
    case clientID = "client_id"
    case access
    case refresh
    case expiresAtMs = "expires"
    case accountID = "account_id"
    case email
    case plan
  }

  var displayLabel: String {
    switch (email, plan) {
    case (let email?, let plan?) where !email.isEmpty && !plan.isEmpty:
      return "\(email) · \(plan)"
    case (let email?, _) where !email.isEmpty:
      return email
    case (_, let plan?) where !plan.isEmpty:
      return plan
    default:
      return kind == .codex ? "Codex" : "ChatGPT"
    }
  }
}

nonisolated enum AIProviderOAuthError: LocalizedError, Equatable, Sendable {
  case portBusy(UInt16)
  case socketFailed(String)
  case cancelled
  case timedOut
  case stateMismatch
  case missingAuthorizationCode(String)
  case missingDirectTokenScope
  case incompleteTokenResponse
  case sessionExpired(String)
  case networkFailure(String)
  case exchangeFailed(Int, String)

  var errorDescription: String? {
    switch self {
    case .portBusy(let port):
      return L10n.Translate.oauthErrorPortBusy(Int(port))
    case .socketFailed(let detail):
      return detail
    case .cancelled:
      return L10n.Translate.oauthErrorCancelled
    case .timedOut:
      return L10n.Translate.oauthErrorTimedOut
    case .stateMismatch:
      return L10n.Translate.oauthErrorStateMismatch
    case .missingAuthorizationCode(let detail):
      return detail.isEmpty ? L10n.Translate.oauthErrorIncomplete : detail
    case .missingDirectTokenScope:
      return L10n.Translate.oauthErrorMissingPlanScope
    case .incompleteTokenResponse:
      return L10n.Translate.oauthErrorIncomplete
    case .sessionExpired(let provider):
      return L10n.Translate.oauthErrorExpired(provider)
    case .networkFailure(let detail):
      return L10n.Translate.oauthErrorNetwork(detail)
    case .exchangeFailed(let status, let reason):
      return L10n.Translate.oauthErrorHTTP(status: status, reason: reason)
    }
  }
}

nonisolated final class PendingOAuthSignIn: Sendable {
  let flow: AIProviderOAuthFlow
  let authorizeURL: URL
  let redirectURI: String
  let verifier: String
  let state: String
  let nonce: String
  private let server: OAuthLoopbackServer

  init(
    flow: AIProviderOAuthFlow,
    authorizeURL: URL,
    redirectURI: String,
    verifier: String,
    state: String,
    nonce: String,
    server: OAuthLoopbackServer
  ) {
    self.flow = flow
    self.authorizeURL = authorizeURL
    self.redirectURI = redirectURI
    self.verifier = verifier
    self.state = state
    self.nonce = nonce
    self.server = server
  }

  var boundPort: UInt16 { server.port }

  func cancel() {
    server.cancel()
  }

  func finish(
    session: URLSessionProtocol = URLSession.shared,
    timeout: TimeInterval = 600
  ) async throws -> String {
    let callbackURL = try await server.waitForCallback(timeout: timeout)
    return try await AIProviderOAuthService.completeCallback(
      callbackURL: callbackURL,
      flow: flow,
      redirectURI: redirectURI,
      verifier: verifier,
      expectedState: state,
      expectedNonce: nonce,
      session: session
    )
  }
}

actor OAuthTokenRefreshCoordinator {
  static let shared = OAuthTokenRefreshCoordinator()

  func freshCredentials(
    stored: String,
    modelID: UUID? = nil,
    providerName: String = "OpenAI",
    keychainStore: OCRKeychainStoring? = nil,
    session: URLSessionProtocol = URLSession.shared,
    nowMs: Int64 = AIProviderOAuthService.nowMilliseconds()
  ) async throws -> OAuthAccountCredentials {
    guard let decoded = AIProviderOAuthService.decodeCredentials(stored) else {
      throw AIProviderOAuthError.sessionExpired(providerName)
    }
    if decoded.expiresAtMs - nowMs > AIProviderOAuthService.refreshMarginMilliseconds {
      return decoded
    }

    if let modelID,
       let keychainStore,
       let latestRaw = keychainStore.readKey(for: modelID),
       let latest = AIProviderOAuthService.decodeCredentials(latestRaw),
       latest.expiresAtMs - nowMs > AIProviderOAuthService.refreshMarginMilliseconds {
      return latest
    }

    let refreshed = try await AIProviderOAuthService.refreshCredentials(
      decoded,
      providerName: providerName,
      session: session,
      nowMs: nowMs
    )
    if let modelID, let keychainStore {
      let encoded = AIProviderOAuthService.encodeCredentials(refreshed)
      try? keychainStore.saveKey(encoded, for: modelID)
    }
    return refreshed
  }
}

enum AIProviderOAuthService {
  nonisolated static let codexClientID = "app_EMoamEEZ73f0CkXaXp7hrann"
  nonisolated static let codexAuthorizeEndpoint = "https://auth.openai.com/oauth/authorize"
  nonisolated static let codexTokenEndpoint = "https://auth.openai.com/oauth/token"
  nonisolated static let codexScopes = "openid profile email offline_access api.connectors.read api.connectors.invoke"
  nonisolated static let codexBaseURL = "https://chatgpt.com/backend-api/codex"
  nonisolated static let codexClientVersion = "0.159.0"

  nonisolated static let chatGPTAuthorizeEndpoint = "https://auth.openai.com/api/accounts/authorize"
  nonisolated static let chatGPTTokenEndpoint = "https://auth.openai.com/api/accounts/oauth/token"
  nonisolated static let chatGPTIssuer = "https://auth.openai.com"
  nonisolated static let chatGPTResource = "https://api.openai.com/v1"
  nonisolated static let chatGPTDirectScope = "chatgpt.tokens.use.direct"
  nonisolated static let chatGPTBaseURL = "https://api.openai.com/v1"
  nonisolated static let chatGPTAgentHostDefaultsKey = "ai.chatgptAgentHostID"

  nonisolated static let tokenDanceAuthorizeEndpoint = "https://tokendance.space/auth"
  nonisolated static let tokenDanceExchangeEndpoint = "https://tokendance.space/portal/api/v1/auth/keys"
  nonisolated static let openRouterAuthorizeEndpoint = "https://openrouter.ai/auth"
  nonisolated static let openRouterExchangeEndpoint = "https://openrouter.ai/api/v1/auth/keys"

  nonisolated static let rockshotAppURL = "https://rockshot.qiaomu.ai"
  nonisolated static let rockshotAppName = "Rockshot"

  nonisolated static let openAIPort: UInt16 = 1455
  nonisolated static let callbackPath = "/auth/callback"
  nonisolated static let storedPrefix = "oauth:"
  nonisolated static let refreshMarginMilliseconds: Int64 = 180_000

  private nonisolated static let pkceAlphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
  private nonisolated static let unreservedCharacters = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
  )

  nonisolated static func nowMilliseconds() -> Int64 {
    Int64((Date().timeIntervalSince1970 * 1000.0).rounded())
  }

  nonisolated static func isEncodedCredentials(_ rawKey: String?) -> Bool {
    guard let trimmed = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
    return trimmed.hasPrefix(storedPrefix)
  }

  nonisolated static func encodeCredentials(_ credentials: OAuthAccountCredentials) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let json = (try? encoder.encode(credentials)) ?? Data()
    return storedPrefix + json.base64EncodedString()
  }

  nonisolated static func decodeCredentials(_ rawKey: String?) -> OAuthAccountCredentials? {
    guard let trimmed = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines),
          trimmed.hasPrefix(storedPrefix) else {
      return nil
    }
    let encoded = String(trimmed.dropFirst(storedPrefix.count))
    guard let data = Data(base64Encoded: encoded) else { return nil }
    return try? JSONDecoder().decode(OAuthAccountCredentials.self, from: data)
  }

  nonisolated static func randomString(length: Int) -> String {
    var generator = SystemRandomNumberGenerator()
    var result = ""
    result.reserveCapacity(length)
    for _ in 0..<length {
      let idx = Int.random(in: 0..<pkceAlphabet.count, using: &generator)
      result.append(pkceAlphabet[idx])
    }
    return result
  }

  nonisolated static func pkceChallenge(for verifier: String) -> String {
    let digest = SHA256.hash(data: Data(verifier.utf8))
    return base64URLEncodeNoPadding(Data(digest))
  }

  nonisolated static func base64URLEncodeNoPadding(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  nonisolated static func base64URLDecode(_ segment: String) -> Data? {
    var base64 = segment
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let remainder = base64.count % 4
    if remainder > 0 {
      base64 += String(repeating: "=", count: 4 - remainder)
    }
    return Data(base64Encoded: base64)
  }

  nonisolated static func jwtClaims(_ token: String) -> [String: Any] {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count >= 2,
          let payload = base64URLDecode(String(parts[1])),
          let obj = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] else {
      return [:]
    }
    return obj
  }

  nonisolated static func buildCredentials(
    kind: OAuthAccountKind,
    tokenObject: [String: Any],
    existing: OAuthAccountCredentials? = nil,
    clientID: String,
    nowMs: Int64 = nowMilliseconds()
  ) -> OAuthAccountCredentials {
    let access = nonEmptyString(tokenObject["access_token"]) ?? ""
    let idClaims = nonEmptyString(tokenObject["id_token"]).map(jwtClaims) ?? [:]
    let accessClaims = jwtClaims(access)

    func authClaim(_ claims: [String: Any], _ key: String) -> String? {
      guard let authDict = claims["https://api.openai.com/auth"] as? [String: Any] else { return nil }
      return nonEmptyString(authDict[key])
    }

    let lifetimeSeconds: Double = {
      if let expiresIn = doubleValue(tokenObject["expires_in"]) {
        return expiresIn
      }
      if let exp = doubleValue(accessClaims["exp"]) {
        return exp - (Double(nowMs) / 1000.0)
      }
      return 3600.0
    }()

    let refresh = nonEmptyString(tokenObject["refresh_token"]) ?? existing?.refresh ?? ""
    let accountID = authClaim(idClaims, "chatgpt_account_id")
      ?? authClaim(accessClaims, "chatgpt_account_id")
      ?? existing?.accountID
    let email = nonEmptyString(idClaims["email"])
      ?? nonEmptyString(accessClaims["email"])
      ?? existing?.email
    let plan = authClaim(idClaims, "chatgpt_plan_type")
      ?? authClaim(accessClaims, "chatgpt_plan_type")
      ?? existing?.plan

    return OAuthAccountCredentials(
      kind: kind,
      clientID: clientID,
      access: access,
      refresh: refresh,
      expiresAtMs: nowMs + Int64((lifetimeSeconds * 1000.0).rounded()),
      accountID: accountID,
      email: email,
      plan: plan
    )
  }

  nonisolated static func chatGPTAgentHostID(defaults: UserDefaults = .standard) -> String {
    if let saved = defaults.string(forKey: chatGPTAgentHostDefaultsKey)?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      saved.hasPrefix("urn:uuid:") {
      return saved
    }
    let created = "urn:uuid:\(UUID().uuidString.lowercased())"
    defaults.set(created, forKey: chatGPTAgentHostDefaultsKey)
    return created
  }

  nonisolated static func begin(
    flow: AIProviderOAuthFlow,
    defaults: UserDefaults = .standard,
    overridePort: UInt16? = nil
  ) throws -> PendingOAuthSignIn {
    let verifier = randomString(length: 64)
    let challenge = pkceChallenge(for: verifier)
    let state = randomString(length: 32)
    let nonce = randomString(length: 24)

    let server: OAuthLoopbackServer
    let redirect: String
    let url: URL?

    switch flow {
    case .codexAccount:
      server = try OAuthLoopbackServer(requestedPort: overridePort ?? openAIPort)
      redirect = "http://localhost:\(server.port)\(callbackPath)"
      url = buildURL(base: codexAuthorizeEndpoint, params: [
        ("response_type", "code"),
        ("client_id", codexClientID),
        ("redirect_uri", redirect),
        ("scope", codexScopes),
        ("code_challenge", challenge),
        ("code_challenge_method", "S256"),
        ("id_token_add_organizations", "true"),
        ("codex_cli_simplified_flow", "true"),
        ("state", state),
        ("originator", "codex_cli_rs"),
      ])

    case .chatGPTAccount:
      server = try OAuthLoopbackServer(requestedPort: overridePort ?? openAIPort)
      redirect = "http://127.0.0.1:\(server.port)\(callbackPath)"
      let scopes = "openid profile email offline_access resource.invoke \(chatGPTDirectScope)"
      let hostID = chatGPTAgentHostID(defaults: defaults)
      url = buildURL(base: chatGPTAuthorizeEndpoint, params: [
        ("client_id", "dynamic_agent_client"),
        ("agent_name_hint", "rockshot"),
        ("ext_agent_host_id", hostID),
        ("response_type", "code"),
        ("redirect_uri", redirect),
        ("resource", chatGPTResource),
        ("scope", scopes),
        ("state", state),
        ("nonce", nonce),
        ("code_challenge", challenge),
        ("code_challenge_method", "S256"),
      ])

    case .tokenDance:
      server = try OAuthLoopbackServer(requestedPort: overridePort ?? 0)
      redirect = "http://127.0.0.1:\(server.port)\(callbackPath)"
      url = buildURL(base: tokenDanceAuthorizeEndpoint, params: [
        ("callback_url", redirect),
        ("code_challenge", challenge),
        ("code_challenge_method", "S256"),
        ("app_url", rockshotAppURL),
        ("key_name", rockshotAppName),
      ])

    case .openRouter:
      server = try OAuthLoopbackServer(requestedPort: overridePort ?? 0)
      redirect = "http://127.0.0.1:\(server.port)\(callbackPath)"
      url = buildURL(base: openRouterAuthorizeEndpoint, params: [
        ("callback_url", redirect),
        ("code_challenge", challenge),
        ("code_challenge_method", "S256"),
        ("key_label", rockshotAppName),
        ("state", state),
      ])
    }

    guard let authorizeURL = url else {
      server.cancel()
      throw AIProviderOAuthError.incompleteTokenResponse
    }

    return PendingOAuthSignIn(
      flow: flow,
      authorizeURL: authorizeURL,
      redirectURI: redirect,
      verifier: verifier,
      state: state,
      nonce: nonce,
      server: server
    )
  }

  nonisolated static func completeCallback(
    callbackURL: URL,
    flow: AIProviderOAuthFlow,
    redirectURI: String,
    verifier: String,
    expectedState: String,
    expectedNonce: String,
    session: URLSessionProtocol = URLSession.shared
  ) async throws -> String {
    if flow != .tokenDance {
      guard queryValue(in: callbackURL, name: "state") == expectedState else {
        throw AIProviderOAuthError.stateMismatch
      }
    }

    guard let code = queryValue(in: callbackURL, name: "code") else {
      let detail = queryValue(in: callbackURL, name: "error_description")
        ?? queryValue(in: callbackURL, name: "error")
        ?? ""
      throw AIProviderOAuthError.missingAuthorizationCode(detail)
    }

    switch flow {
    case .codexAccount:
      let token = try await postToken(
        urlString: codexTokenEndpoint,
        payload: .form([
          ("grant_type", "authorization_code"),
          ("code", code),
          ("redirect_uri", redirectURI),
          ("client_id", codexClientID),
          ("code_verifier", verifier),
        ]),
        session: session
      )
      guard nonEmptyString(token["access_token"]) != nil,
            nonEmptyString(token["refresh_token"]) != nil else {
        throw AIProviderOAuthError.incompleteTokenResponse
      }
      let creds = buildCredentials(kind: .codex, tokenObject: token, clientID: codexClientID)
      return encodeCredentials(creds)

    case .chatGPTAccount:
      guard let dynamicClientID = queryValue(in: callbackURL, name: "client_id") else {
        throw AIProviderOAuthError.incompleteTokenResponse
      }
      let token = try await postToken(
        urlString: chatGPTTokenEndpoint,
        payload: .form([
          ("grant_type", "authorization_code"),
          ("client_id", dynamicClientID),
          ("code", code),
          ("code_verifier", verifier),
          ("redirect_uri", redirectURI),
          ("resource", chatGPTResource),
        ]),
        session: session
      )
      guard nonEmptyString(token["access_token"]) != nil,
            nonEmptyString(token["refresh_token"]) != nil,
            let idToken = nonEmptyString(token["id_token"]) else {
        throw AIProviderOAuthError.incompleteTokenResponse
      }
      let idClaims = jwtClaims(idToken)
      let issuer = nonEmptyString(idClaims["iss"]).map { raw -> String in
        var trimmed = raw
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return trimmed
      }
      let audienceMatches: Bool = {
        if let single = idClaims["aud"] as? String {
          return single == dynamicClientID
        }
        if let array = idClaims["aud"] as? [Any] {
          return array.contains { ($0 as? String) == dynamicClientID }
        }
        return false
      }()
      guard issuer == chatGPTIssuer,
            audienceMatches,
            nonEmptyString(idClaims["nonce"]) == expectedNonce else {
        throw AIProviderOAuthError.stateMismatch
      }
      let scopes = (nonEmptyString(token["scope"]) ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
      guard scopes.contains(chatGPTDirectScope) else {
        throw AIProviderOAuthError.missingDirectTokenScope
      }
      let creds = buildCredentials(kind: .chatgpt, tokenObject: token, clientID: dynamicClientID)
      return encodeCredentials(creds)

    case .tokenDance, .openRouter:
      let endpoint = flow == .openRouter ? openRouterExchangeEndpoint : tokenDanceExchangeEndpoint
      let response = try await postToken(
        urlString: endpoint,
        payload: .json([
          "code": code,
          "code_verifier": verifier,
          "code_challenge_method": "S256",
        ]),
        session: session
      )
      guard let key = nonEmptyString(response["key"]) else {
        throw AIProviderOAuthError.incompleteTokenResponse
      }
      return key
    }
  }

  nonisolated static func refreshCredentials(
    _ old: OAuthAccountCredentials,
    providerName: String,
    session: URLSessionProtocol = URLSession.shared,
    nowMs: Int64 = nowMilliseconds()
  ) async throws -> OAuthAccountCredentials {
    let clientID = old.clientID.isEmpty ? codexClientID : old.clientID
    let token: [String: Any]
    do {
      switch old.kind {
      case .codex:
        token = try await postToken(
          urlString: codexTokenEndpoint,
          payload: .json([
            "client_id": clientID,
            "grant_type": "refresh_token",
            "refresh_token": old.refresh,
            "scope": "openid profile email",
          ]),
          session: session
        )
      case .chatgpt:
        token = try await postToken(
          urlString: chatGPTTokenEndpoint,
          payload: .form([
            ("grant_type", "refresh_token"),
            ("client_id", clientID),
            ("refresh_token", old.refresh),
            ("resource", chatGPTResource),
          ]),
          session: session
        )
      }
    } catch let AIProviderOAuthError.exchangeFailed(status, _) where status == 400 || status == 401 {
      throw AIProviderOAuthError.sessionExpired(providerName)
    }

    guard nonEmptyString(token["access_token"]) != nil else {
      throw AIProviderOAuthError.sessionExpired(providerName)
    }
    return buildCredentials(
      kind: old.kind,
      tokenObject: token,
      existing: old,
      clientID: clientID,
      nowMs: nowMs
    )
  }


  private enum TokenRequestPayload {
    case form([(String, String)])
    case json([String: Any])
  }

  private nonisolated static func postToken(
    urlString: String,
    payload: TokenRequestPayload,
    session: URLSessionProtocol
  ) async throws -> [String: Any] {
    guard let url = URL(string: urlString) else {
      throw AIProviderOAuthError.incompleteTokenResponse
    }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.timeoutInterval = 30
    request.setValue("application/json", forHTTPHeaderField: "Accept")

    switch payload {
    case .form(let pairs):
      request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
      request.httpBody = Data(percentEncodedQuery(pairs).utf8)
    case .json(let dict):
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try JSONSerialization.data(withJSONObject: dict)
    }

    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch {
      throw AIProviderOAuthError.networkFailure(error.localizedDescription)
    }

    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    let bodyText = String(data: data, encoding: .utf8) ?? ""
    guard (200...299).contains(status) else {
      throw AIProviderOAuthError.exchangeFailed(status, extractErrorReason(from: data, fallbackText: bodyText))
    }
    guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      throw AIProviderOAuthError.exchangeFailed(status, extractErrorReason(from: data, fallbackText: bodyText))
    }
    return object
  }

  private nonisolated static func extractErrorReason(from data: Data, fallbackText: String) -> String {
    if let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
      if let desc = nonEmptyString(obj["error_description"]) { return desc }
      if let errDict = obj["error"] as? [String: Any],
         let msg = nonEmptyString(errDict["message"]) {
        return msg
      }
      if let err = nonEmptyString(obj["error"]) { return err }
      if let msg = nonEmptyString(obj["message"]) { return msg }
    }
    return String(fallbackText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
  }

  nonisolated static func queryValue(in url: URL, name: String) -> String? {
    guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
      return nil
    }
    guard let raw = items.first(where: { $0.name == name })?.value?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !raw.isEmpty else {
      return nil
    }
    return raw
  }

  nonisolated static func buildURL(base: String, params: [(String, String)]) -> URL? {
    guard !params.isEmpty else { return URL(string: base) }
    let separator = base.contains("?") ? "&" : "?"
    return URL(string: base + separator + percentEncodedQuery(params))
  }

  nonisolated static func percentEncodedQuery(_ params: [(String, String)]) -> String {
    params.map { key, value in
      let k = key.addingPercentEncoding(withAllowedCharacters: unreservedCharacters) ?? key
      let v = value.addingPercentEncoding(withAllowedCharacters: unreservedCharacters) ?? value
      return "\(k)=\(v)"
    }
    .joined(separator: "&")
  }

  private nonisolated static func nonEmptyString(_ value: Any?) -> String? {
    guard let str = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
          !str.isEmpty else {
      return nil
    }
    return str
  }

  private nonisolated static func doubleValue(_ value: Any?) -> Double? {
    if let d = value as? Double { return d }
    if let i = value as? Int { return Double(i) }
    if let i64 = value as? Int64 { return Double(i64) }
    if let n = value as? NSNumber { return n.doubleValue }
    return nil
  }
}

//
//  OCRKeychainStore.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation, Security, and DiagnosticLogger
 * [OUTPUT]: provides OCRKeychainStoring, OCRKeychainError, and OCRKeychainStore (data-protection keychain -> file-based keychain with ACL delete-and-readd recovery -> 0600 local fallback file on errSecAuthFailed/-25293)
 * [POS]: local credential store in Services/Security for custom OCR/Translation/AI endpoint API keys and OAuth tokens
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation
import Security

/// Storage seam for custom OCR model API keys. Keeps `CustomOCRModelStore`
/// and `RemoteOCRProvider` testable with in-memory fakes.
nonisolated protocol OCRKeychainStoring: Sendable {
  func readKey(for modelID: UUID) -> String?
  func saveKey(_ key: String, for modelID: UUID) throws
  func deleteKey(for modelID: UUID)
}

enum OCRKeychainError: LocalizedError, Equatable {
  case encodingFailed
  case saveFailed(OSStatus)

  var errorDescription: String? {
    switch self {
    case .encodingFailed:
      return "Failed to encode the API key for Keychain storage"
    case .saveFailed(let status):
      return "Failed to save the API key to the Keychain (error \(status))"
    }
  }
}

/// Keychain-backed API key & OAuth token store for custom AI/OCR/Translation endpoints.
///
/// Storage hierarchy:
/// 1. Data-protection keychain (`kSecAttrAccessibleWhenUnlocked`) when entitled.
/// 2. File-based login keychain with stale-ACL delete-and-readd recovery (`-25293` / `-25299`).
/// 3. Owner-only (`0600`) local app-private fallback file under Application Support when
///    macOS Keychain refuses writes (`errSecAuthFailed`, `errSecUserCanceled`, `errSecInteractionNotAllowed`).
nonisolated struct OCRKeychainStore: OCRKeychainStoring {
  private static let service = "ai.qiaomu.rockshot.ocr"
  private static let fallbackLock = NSLock()

  private struct Location: Equatable {
    let usesDataProtection: Bool
  }

  private let fallbackFileURL: URL

  init(fallbackFileURL: URL = OCRKeychainStore.defaultFallbackFileURL()) {
    self.fallbackFileURL = fallbackFileURL
  }

  func readKey(for modelID: UUID) -> String? {
    let account = account(for: modelID)
    if case .success(let value) = readValue(at: Location(usesDataProtection: true), account: account) {
      return value
    }
    // 本地 0600 兜底文件仅在系统钥匙串写入失败时存在条目，优先于旧版文件钥匙串读取，防止陈旧 ACL 条目遮蔽新凭证。
    if let fallbackValue = readFallbackKey(for: account) {
      return fallbackValue
    }
    if case .success(let value) = readValue(at: Location(usesDataProtection: false), account: account) {
      return value
    }
    return nil
  }

  func saveKey(_ key: String, for modelID: UUID) throws {
    guard let data = key.data(using: .utf8) else {
      throw OCRKeychainError.encodingFailed
    }

    let account = account(for: modelID)
    let dataProtectionLocation = Location(usesDataProtection: true)
    switch upsertValue(data, at: dataProtectionLocation, account: account) {
    case .success:
      deleteValue(at: Location(usesDataProtection: false), account: account)
      deleteFallbackKey(for: account)
      return
    case .unavailable:
      break
    case .failed(let status):
      if !Self.shouldFallbackToLocalFile(for: status) {
        throw OCRKeychainError.saveFailed(status)
      }
    }

    let fileBasedLocation = Location(usesDataProtection: false)
    switch upsertValue(data, at: fileBasedLocation, account: account) {
    case .success:
      deleteFallbackKey(for: account)
      DiagnosticLogger.shared.log(
        .warning,
        .ocr,
        "OCR API key stored in file-based keychain due missing data-protection entitlement",
        context: ["account": account]
      )
      return
    case .unavailable:
      if writeFallbackKey(key, for: account) {
        DiagnosticLogger.shared.log(
          .warning,
          .ocr,
          "OCR credential stored in 0600 local fallback due unavailable keychain",
          context: ["account": account]
        )
        return
      }
      throw OCRKeychainError.saveFailed(errSecMissingEntitlement)
    case .failed(let status):
      if Self.shouldFallbackToLocalFile(for: status), writeFallbackKey(key, for: account) {
        deleteValue(at: fileBasedLocation, account: account)
        DiagnosticLogger.shared.log(
          .warning,
          .ocr,
          "OCR credential stored in 0600 local fallback after keychain write failed",
          context: ["account": account, "status": "\(status)"]
        )
        return
      }
      throw OCRKeychainError.saveFailed(status)
    }
  }

  func deleteKey(for modelID: UUID) {
    let account = account(for: modelID)
    deleteValue(at: Location(usesDataProtection: true), account: account)
    deleteValue(at: Location(usesDataProtection: false), account: account)
    deleteFallbackKey(for: account)
  }

  // MARK: - Private

  private enum OperationResult {
    case success(String)
    case itemNotFound
    case unavailable
    case failed(OSStatus)
  }

  private enum UpsertResult {
    case success
    case unavailable
    case failed(OSStatus)
  }

  nonisolated static func shouldRecoverByDeleteAndReadd(for status: OSStatus) -> Bool {
    status == errSecAuthFailed
      || status == errSecInteractionNotAllowed
      || status == errSecUserCanceled
      || status == errSecDuplicateItem
  }

  nonisolated static func shouldFallbackToLocalFile(for status: OSStatus) -> Bool {
    status == errSecAuthFailed
      || status == errSecInteractionNotAllowed
      || status == errSecUserCanceled
      || status == errSecMissingEntitlement
      || status == errSecDuplicateItem
  }

  nonisolated static func defaultFallbackFileURL() -> URL {
    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
    return appSupport
      .appendingPathComponent("Rockshot", isDirectory: true)
      .appendingPathComponent("Secrets", isDirectory: true)
      .appendingPathComponent("ocr-credentials.json", isDirectory: false)
  }

  private func account(for modelID: UUID) -> String {
    modelID.uuidString
  }

  private func baseQuery(at location: Location, account: String) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrAccount as String: account,
      kSecAttrService as String: Self.service,
    ]
    if location.usesDataProtection {
      query[kSecUseDataProtectionKeychain as String] = true
    }
    return query
  }

  private func readValue(at location: Location, account: String) -> OperationResult {
    var query = baseQuery(at: location, account: account)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne

    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)

    switch status {
    case errSecSuccess:
      guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
        return .failed(errSecDecode)
      }
      return .success(value)
    case errSecItemNotFound:
      return .itemNotFound
    case errSecMissingEntitlement:
      return .unavailable
    default:
      DiagnosticLogger.shared.log(
        .error,
        .ocr,
        "OCR keychain read failed",
        context: ["account": account, "status": "\(status)"]
      )
      return .failed(status)
    }
  }

  private func deleteValue(at location: Location, account: String) {
    SecItemDelete(baseQuery(at: location, account: account) as CFDictionary)
  }

  private func upsertValue(_ data: Data, at location: Location, account: String) -> UpsertResult {
    let matchQuery = baseQuery(at: location, account: account)
    var attributes: [String: Any] = [kSecValueData as String: data]
    if location.usesDataProtection {
      attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
    }

    let updateStatus = SecItemUpdate(matchQuery as CFDictionary, attributes as CFDictionary)
    if updateStatus == errSecSuccess {
      return .success
    }
    if updateStatus == errSecMissingEntitlement {
      return .unavailable
    }

    // 重签名/版本更新后旧版文件钥匙串条目 ACL 失效时，SecItemUpdate 会返回 -25293 (errSecAuthFailed)；
    // 先删旧条目再重新 SecItemAdd，以当前签名重建 ACL。
    if Self.shouldRecoverByDeleteAndReadd(for: updateStatus) {
      SecItemDelete(matchQuery as CFDictionary)
    } else if updateStatus != errSecItemNotFound {
      return .failed(updateStatus)
    }

    var addQuery = matchQuery
    attributes.forEach { addQuery[$0.key] = $0.value }
    var addStatus = SecItemAdd(addQuery as CFDictionary, nil)
    if addStatus == errSecDuplicateItem {
      SecItemDelete(matchQuery as CFDictionary)
      addStatus = SecItemAdd(addQuery as CFDictionary, nil)
    }
    if addStatus == errSecMissingEntitlement {
      return .unavailable
    }
    guard addStatus == errSecSuccess else {
      return .failed(addStatus)
    }
    return .success
  }

  // MARK: - 0600 Local Fallback Store

  func readFallbackKey(for account: String) -> String? {
    Self.fallbackLock.withLock {
      loadFallbackDictionary()[account]
    }
  }

  @discardableResult
  func writeFallbackKey(_ value: String, for account: String) -> Bool {
    Self.fallbackLock.withLock {
      var dict = loadFallbackDictionary()
      dict[account] = value
      return persistFallbackDictionary(dict)
    }
  }

  func deleteFallbackKey(for account: String) {
    Self.fallbackLock.withLock {
      var dict = loadFallbackDictionary()
      guard dict.removeValue(forKey: account) != nil else { return }
      if dict.isEmpty {
        try? FileManager.default.removeItem(at: fallbackFileURL)
      } else {
        _ = persistFallbackDictionary(dict)
      }
    }
  }

  private func loadFallbackDictionary() -> [String: String] {
    guard let data = try? Data(contentsOf: fallbackFileURL),
          let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
      return [:]
    }
    return dict
  }

  private func persistFallbackDictionary(_ dict: [String: String]) -> Bool {
    let fm = FileManager.default
    let dir = fallbackFileURL.deletingLastPathComponent()
    do {
      try fm.createDirectory(
        at: dir,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
      )
      let data = try JSONEncoder().encode(dict)
      try data.write(to: fallbackFileURL, options: [.atomic])
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fallbackFileURL.path)
      return true
    } catch {
      return false
    }
  }
}

//
//  AppIdentityManager.swift
//  Rockshot
//
//  Tracks bundle identity health for permission-sensitive release builds.
//

import Combine
import Foundation
import Security

nonisolated enum AppBundleIdentity {
  static let releaseIdentifier = "ai.qiaomu.rockshot"
  static let debugIdentifier = "ai.qiaomu.rockshot.debug"

  #if DEBUG
  static let isDebugBuild = true
  #else
  static let isDebugBuild = false
  #endif

  nonisolated static let expected = isDebugBuild ? debugIdentifier : releaseIdentifier

  static func matches(_ identifier: String?, debugBuild: Bool = isDebugBuild) -> Bool {
    // Local development builds may retain the normal app identity and signing
    // certificate to preserve existing macOS capture permissions across rebuilds.
    // Release builds still require the release identity; arbitrary IDs are rejected.
    identifier == releaseIdentifier || (debugBuild && identifier == debugIdentifier)
  }
}

nonisolated enum AppIdentityIssue: Equatable, Hashable, Sendable {
  case unexpectedBundleIdentifier(String?)
  case invalidBundleSignature
  case outsideApplications(URL)
  case quarantined

  @MainActor
  var description: String {
    switch self {
    case .unexpectedBundleIdentifier(let bundleIdentifier):
      let currentIdentifier = bundleIdentifier ?? "missing"
      return L10n.AppIdentity.unexpectedBundleIdentifier(currentIdentifier)
    case .invalidBundleSignature:
      return L10n.AppIdentity.invalidSignature
    case .outsideApplications(let bundleURL):
      return L10n.AppIdentity.outsideApplications(bundleURL.path)
    case .quarantined:
      return L10n.AppIdentity.quarantined
    }
  }
}

nonisolated struct AppIdentityHealth: Equatable, Sendable {
  let bundleURL: URL
  let issues: [AppIdentityIssue]

  var isHealthy: Bool {
    issues.isEmpty
  }

  @MainActor
  var summary: String {
    if issues.isEmpty {
      return L10n.AppIdentity.healthy
    }

    return issues.map(\.description).joined(separator: " ")
  }
}

/// Cheap fingerprint of the bundle on disk. Strict signature validation costs
/// hundreds of milliseconds, so its result is reused until the executable that
/// actually carries the signature changes (reinstall, `brew upgrade --cask`).
nonisolated struct AppBundleSignature: Equatable, Codable {
  let path: String
  let modificationTime: TimeInterval
  let size: Int64
}

@MainActor
final class AppIdentityManager: ObservableObject {
  static let shared = AppIdentityManager()

  private static let cachedHealthySignatureKey = "appIdentity.cachedHealthySignature"

  @Published private(set) var health = AppIdentityHealth(
    bundleURL: Bundle.main.bundleURL.standardizedFileURL,
    issues: []
  )

  private var evaluatedSignature: AppBundleSignature?
  private var validationGeneration: UInt64 = 0
  private var backgroundRefreshTask: Task<Void, Never>?

  private init() {}

  /// Re-reads the bundle health synchronously. Without `force`, an unchanged bundle is served
  /// from the previous evaluation instead of re-validating nested code, and an in-flight
  /// background refresh is allowed to finish instead of blocking MainActor.
  func refresh(force: Bool = false) {
    if !force && backgroundRefreshTask != nil {
      return
    }
    let bundleURL = Bundle.main.bundleURL.standardizedFileURL
    let signature = Self.signature(for: bundleURL)
    guard force || Self.needsRevalidation(previous: evaluatedSignature, current: signature) else {
      return
    }
    if !force, let signature, Self.matchesPersistedHealthySignature(signature, bundleURL: bundleURL) {
      health = AppIdentityHealth(bundleURL: bundleURL, issues: [])
      evaluatedSignature = signature
      return
    }

    backgroundRefreshTask?.cancel()
    backgroundRefreshTask = nil
    validationGeneration &+= 1
    let startedAt = Date()
    health = Self.evaluate()
    evaluatedSignature = signature
    if health.isHealthy, let signature {
      Self.persistHealthySignature(signature)
    } else {
      Self.clearPersistedHealthySignature()
    }
    DiagnosticLogger.shared.log(.info, .system, "App identity revalidated", context: [
      "duration_ms": "\(Int(Date().timeIntervalSince(startedAt) * 1000))",
      "forced": "\(force)",
      "issues": "\(health.issues.count)",
    ])
  }

  /// Off-main startup validation so strict nested-code signature checks never stall app launch.
  func refreshInBackground(force: Bool = false) {
    let bundleURL = Bundle.main.bundleURL.standardizedFileURL
    let signature = Self.signature(for: bundleURL)
    guard force || Self.needsRevalidation(previous: evaluatedSignature, current: signature) else {
      return
    }
    if !force, let signature, Self.matchesPersistedHealthySignature(signature, bundleURL: bundleURL) {
      health = AppIdentityHealth(bundleURL: bundleURL, issues: [])
      evaluatedSignature = signature
      return
    }

    backgroundRefreshTask?.cancel()
    validationGeneration &+= 1
    let generation = validationGeneration
    backgroundRefreshTask = Task.detached(priority: .utility) { [weak self] in
      let startedAt = Date()
      let evaluatedHealth = Self.evaluate()
      let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
      await MainActor.run {
        guard let self, self.validationGeneration == generation else { return }
        self.health = evaluatedHealth
        self.evaluatedSignature = signature
        if evaluatedHealth.isHealthy, let signature {
          Self.persistHealthySignature(signature)
        } else {
          Self.clearPersistedHealthySignature()
        }
        self.backgroundRefreshTask = nil
        DiagnosticLogger.shared.log(.info, .system, "App identity revalidated", context: [
          "duration_ms": "\(elapsedMs)",
          "forced": "\(force)",
          "background": "true",
          "issues": "\(evaluatedHealth.issues.count)",
        ])
      }
    }
  }

  nonisolated static func matchesPersistedHealthySignature(
    _ current: AppBundleSignature,
    bundleURL: URL,
    defaults: UserDefaults = .standard
  ) -> Bool {
    guard AppBundleIdentity.matches(Bundle.main.bundleIdentifier),
          !isQuarantined(bundleURL),
          let data = defaults.data(forKey: cachedHealthySignatureKey),
          let cached = try? JSONDecoder().decode(AppBundleSignature.self, from: data) else {
      return false
    }
    return cached == current
  }

  nonisolated static func persistHealthySignature(
    _ signature: AppBundleSignature,
    defaults: UserDefaults = .standard
  ) {
    guard let data = try? JSONEncoder().encode(signature) else { return }
    defaults.set(data, forKey: cachedHealthySignatureKey)
  }

  nonisolated static func clearPersistedHealthySignature(defaults: UserDefaults = .standard) {
    defaults.removeObject(forKey: cachedHealthySignatureKey)
  }

  nonisolated static func needsRevalidation(
    previous: AppBundleSignature?,
    current: AppBundleSignature?
  ) -> Bool {
    // An unreadable bundle means the fingerprint cannot prove anything, so keep
    // validating instead of trusting a stale result.
    guard let previous, let current else { return true }
    return previous != current
  }

  nonisolated static func signature(for bundleURL: URL) -> AppBundleSignature? {
    guard let executableURL = Bundle(url: bundleURL)?.executableURL else { return nil }
    let values = try? executableURL.resourceValues(forKeys: [
      .contentModificationDateKey,
      .fileSizeKey,
    ])
    guard let modificationDate = values?.contentModificationDate, let fileSize = values?.fileSize else {
      return nil
    }

    return AppBundleSignature(
      path: executableURL.path,
      modificationTime: modificationDate.timeIntervalSince1970,
      size: Int64(fileSize)
    )
  }

  nonisolated private static func evaluate() -> AppIdentityHealth {
    let bundleURL = Bundle.main.bundleURL.standardizedFileURL
    var issues: [AppIdentityIssue] = []
    let quarantined = isQuarantined(bundleURL)

    if !AppBundleIdentity.matches(Bundle.main.bundleIdentifier) {
      issues.append(.unexpectedBundleIdentifier(Bundle.main.bundleIdentifier))
    }

    // Quarantine flag check: Only flag as an issue if the app is running from
    // outside standard Applications folders. Homebrew Cask upgrades (`brew upgrade`)
    // use command-line `mv`/`cp` which preserves the quarantine xattr even after
    // the app is placed in /Applications. Since the app is Apple Notarized, macOS
    // Gatekeeper handles the quarantine-to-clearance flow automatically on first
    // launch. Flagging quarantine inside /Applications would be a false positive
    // that blocks permissions after every Cask upgrade (see issue #337).
    if quarantined {
      let homePath = NSHomeDirectory()
      let isInsideApplications =
        bundleURL.path.hasPrefix("/Applications/")
        || bundleURL.path.hasPrefix("\(homePath)/Applications/")
      if !isInsideApplications {
        issues.append(.outsideApplications(bundleURL))
        issues.append(.quarantined)
      }
    }

    // Skip strict signature validation in debug builds — Xcode uses ad-hoc
    // signing which always fails kSecCSStrictValidate, blocking the entire
    // permission flow during development.
    #if !DEBUG
    if !hasValidBundleSignature(bundleURL) {
      issues.append(.invalidBundleSignature)
    }
    #endif

    return AppIdentityHealth(bundleURL: bundleURL, issues: issues)
  }

  nonisolated private static func isQuarantined(_ bundleURL: URL) -> Bool {
    let values = try? bundleURL.resourceValues(forKeys: [.quarantinePropertiesKey])
    return values?.quarantineProperties != nil
  }

  nonisolated private static func hasValidBundleSignature(_ bundleURL: URL) -> Bool {
    var staticCode: SecStaticCode?
    let createStatus = SecStaticCodeCreateWithPath(bundleURL as CFURL, SecCSFlags(), &staticCode)
    guard createStatus == errSecSuccess, let staticCode else {
      return false
    }

    let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
    let verifyStatus = SecStaticCodeCheckValidity(staticCode, flags, nil)
    return verifyStatus == errSecSuccess
  }
}

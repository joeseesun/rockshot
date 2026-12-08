//
//  TranslationEngineResolver.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation, PreferencesKeys, CustomOCRModel, AnnotateAgentCLIKind, AgentProviderSelection, and L10n
 * [OUTPUT]: provides TranslationEngineSelection, RemoteTranslationEngine, TranslationRoute, TranslationUnavailableReason, and TranslationEngineResolver (with one-time free:google default migration and Bob-style multi-engine selection)
 * [POS]: single source of truth for translation engine persistence and route resolution in Services/Media/Translation; serves floating TranslationCard, Preferences › Translate, Video Captions, Annotate Auto Translate, and Automations
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

/// Persisted engine choice: `free:google` = Free Web Translate (default), `free:bilibili` = Index-Translate 35B,
/// `builtin` = Apple Translation, `global` = Settings › AI default, `custom:<uuid>` = custom endpoint, `cli:<kind>` = agent CLI.
enum TranslationEngineSelection: Hashable {
  case builtIn
  case followGlobalDefault
  case freeGoogle
  case freeBilibili
  case custom(UUID)
  case agentCLI(AnnotateAgentCLIKind)

  private static let customPrefix = "custom:"
  private static let cliPrefix = "cli:"

  var persistedValue: String {
    switch self {
    case .builtIn: "builtin"
    case .followGlobalDefault: "global"
    case .freeGoogle: "free:google"
    case .freeBilibili: "free:bilibili"
    case .custom(let id): Self.customPrefix + id.uuidString
    case .agentCLI(let kind): Self.cliPrefix + kind.rawValue
    }
  }

  /// Unknown or corrupt values read as `.builtIn`, preserving legacy decoder contract.
  init(persistedValue: String) {
    if persistedValue == "global" {
      self = .followGlobalDefault
    } else if persistedValue == "free:google" {
      self = .freeGoogle
    } else if persistedValue == "free:bilibili" {
      self = .freeBilibili
    } else if persistedValue.hasPrefix(Self.customPrefix),
              let id = UUID(uuidString: String(persistedValue.dropFirst(Self.customPrefix.count))) {
      self = .custom(id)
    } else if persistedValue.hasPrefix(Self.cliPrefix),
              let kind = AnnotateAgentCLIKind(rawValue: String(persistedValue.dropFirst(Self.cliPrefix.count))) {
      self = .agentCLI(kind)
    } else {
      self = .builtIn
    }
  }
}

/// An engine that sends the text off this Mac.
enum RemoteTranslationEngine: Equatable {
  /// Free web translation (Google gtx + automatic relay fallback).
  case freeGoogle
  /// Free Bilibili Index-Translate-35B-A3B model.
  case freeBilibili
  /// A user-configured OpenAI-compatible endpoint.
  case endpoint(CustomOCRModel)
  /// An agent CLI run headless with no tools; the text goes to whatever model provider the CLI is signed in to.
  case agentCLI(AnnotateAgentCLIKind)

  var displayName: String {
    switch self {
    case .freeGoogle: L10n.Translate.settingsFreeGoogleTitle
    case .freeBilibili: L10n.Translate.settingsFreeBilibiliTitle
    case .endpoint(let model): model.name
    case .agentCLI(let kind): kind.displayName
    }
  }

  /// Short engine name for logs.
  var logName: String {
    switch self {
    case .freeGoogle: "free:google"
    case .freeBilibili: "free:bilibili"
    case .endpoint: "remote"
    case .agentCLI(let kind): "cli:\(kind.rawValue)"
    }
  }
}

/// Where a translation runs.
enum TranslationRoute: Equatable {
  /// Apple Translation, on device (macOS 15+).
  case apple
  /// A free web engine, custom endpoint, or agent CLI. Text leaves the device.
  case remote(RemoteTranslationEngine)
  /// Nothing can translate right now.
  case unavailable(TranslationUnavailableReason)
}

enum TranslationUnavailableReason: Equatable {
  /// Apple Translation is selected but this macOS is older than 15.
  case requiresMacOS15
}

@MainActor
struct TranslationEngineResolver {
  private let defaults: UserDefaults
  private let isAppleTranslationSupported: Bool

  init(defaults: UserDefaults = .standard, isAppleTranslationSupported: Bool? = nil) {
    self.defaults = defaults
    self.isAppleTranslationSupported = isAppleTranslationSupported ?? Self.systemSupportsAppleTranslation
  }

  static var systemSupportsAppleTranslation: Bool {
    if #available(macOS 15.0, *) {
      return true
    }
    return false
  }

  /// One-time migration moving untouched legacy `nil` / `"builtin"` defaults to zero-setup `"free:google"`.
  private func migrateDefaultToFreeGoogleIfNeeded() {
    guard !defaults.bool(forKey: PreferencesKeys.translateMigratedDefaultToFreeGoogleV1) else { return }
    defaults.set(true, forKey: PreferencesKeys.translateMigratedDefaultToFreeGoogleV1)
    let raw = defaults.string(forKey: PreferencesKeys.translateSelectedEngine)
    if raw == nil || raw == TranslationEngineSelection.builtIn.persistedValue {
      defaults.set(TranslationEngineSelection.freeGoogle.persistedValue, forKey: PreferencesKeys.translateSelectedEngine)
    }
  }

  func storedSelection() -> TranslationEngineSelection {
    migrateDefaultToFreeGoogleIfNeeded()
    guard let rawValue = defaults.string(forKey: PreferencesKeys.translateSelectedEngine) else {
      return .freeGoogle
    }
    return TranslationEngineSelection(persistedValue: rawValue)
  }

  func store(_ selection: TranslationEngineSelection) {
    defaults.set(true, forKey: PreferencesKeys.translateMigratedDefaultToFreeGoogleV1)
    defaults.set(selection.persistedValue, forKey: PreferencesKeys.translateSelectedEngine)
    if defaults.object(forKey: PreferencesKeys.translateEnabledEngines) != nil {
      let existing = sanitizeSelections(rawEnabledPersistedValues().map(TranslationEngineSelection.init(persistedValue:)))
      if existing.count <= 1 {
        defaults.set([selection.persistedValue], forKey: PreferencesKeys.translateEnabledEngines)
      } else if !existing.contains(selection) {
        var updated = existing
        updated.insert(selection, at: 0)
        defaults.set(updated.map(\.persistedValue), forKey: PreferencesKeys.translateEnabledEngines)
      }
    }
  }

  // MARK: - Multi-Engine Parallel Selection

  func enabledSelections() -> [TranslationEngineSelection] {
    migrateDefaultToFreeGoogleIfNeeded()
    let rawValues = rawEnabledPersistedValues()
    let parsed = sanitizeSelections(rawValues.map(TranslationEngineSelection.init(persistedValue:)))
    if !parsed.isEmpty {
      return parsed
    }
    let fallback = sanitizeSelections([storedSelection()])
    return fallback.isEmpty ? [.freeGoogle] : fallback
  }

  func storeEnabledSelections(_ selections: [TranslationEngineSelection]) {
    defaults.set(true, forKey: PreferencesKeys.translateMigratedDefaultToFreeGoogleV1)
    let clean = sanitizeSelections(selections)
    let effective = clean.isEmpty ? [.freeGoogle] : clean
    defaults.set(effective.map(\.persistedValue), forKey: PreferencesKeys.translateEnabledEngines)
    defaults.set(effective[0].persistedValue, forKey: PreferencesKeys.translateSelectedEngine)
  }

  @discardableResult
  func toggleEngine(_ selection: TranslationEngineSelection) -> [TranslationEngineSelection] {
    var current = enabledSelections()
    if let index = current.firstIndex(of: selection) {
      guard current.count > 1 else { return current }
      current.remove(at: index)
    } else {
      current.append(selection)
    }
    storeEnabledSelections(current)
    return enabledSelections()
  }

  func selectSingleEngine(_ selection: TranslationEngineSelection) {
    storeEnabledSelections([selection])
  }

  // MARK: - Route Resolution

  func resolve() -> TranslationRoute {
    let current = storedSelection()
    if case .custom(let id) = current, customModels().first(where: { $0.id == id }) == nil {
      store(.freeGoogle)
      DiagnosticLogger.shared.log(
        .warning,
        .ocr,
        "Translation endpoint missing; selection reset to Free Web Translate",
        context: ["selection": TranslationEngineSelection.custom(id).persistedValue]
      )
      return .remote(.freeGoogle)
    }
    return resolve(current)
  }

  func resolve(_ selection: TranslationEngineSelection) -> TranslationRoute {
    switch selection {
    case .builtIn:
      return appleRoute
    case .followGlobalDefault:
      return resolveGlobalDefault()
    case .freeGoogle:
      return .remote(.freeGoogle)
    case .freeBilibili:
      return .remote(.freeBilibili)
    case .agentCLI(let kind):
      return .remote(.agentCLI(kind))
    case .custom(let id):
      if let model = customModels().first(where: { $0.id == id }) {
        return .remote(.endpoint(model))
      }
      return .remote(.freeGoogle)
    }
  }

  func displayName(for selection: TranslationEngineSelection) -> String {
    switch selection {
    case .builtIn:
      return L10n.Translate.settingsAppleTileTitle
    case .followGlobalDefault:
      return L10n.Translate.settingsFollowGlobalTitle
    case .freeGoogle:
      return L10n.Translate.settingsFreeGoogleTitle
    case .freeBilibili:
      return L10n.Translate.settingsFreeBilibiliTitle
    case .custom(let id):
      return customModels().first(where: { $0.id == id })?.name ?? "Custom LLM"
    case .agentCLI(let kind):
      return kind.displayName
    }
  }

  func shortDisplayName(for selection: TranslationEngineSelection) -> String {
    switch selection {
    case .freeGoogle:
      return "Google 免费"
    case .freeBilibili:
      return "Index 35B"
    case .builtIn:
      return "Apple 端侧"
    case .followGlobalDefault:
      return "全局 AI"
    case .custom(let id):
      return customModels().first(where: { $0.id == id })?.name ?? "Custom LLM"
    case .agentCLI(let kind):
      return kind.displayName
    }
  }

  func iconSystemName(for selection: TranslationEngineSelection) -> String {
    switch selection {
    case .builtIn: return "apple.logo"
    case .followGlobalDefault: return "cpu"
    case .freeGoogle: return "globe"
    case .freeBilibili: return "captions.bubble"
    case .custom: return "server.rack"
    case .agentCLI: return "terminal"
    }
  }

  private func resolveGlobalDefault() -> TranslationRoute {
    let globalRaw = defaults.string(forKey: PreferencesKeys.aiGlobalDefaultProvider)
    switch AgentProviderSelection(persistedValue: globalRaw) {
    case .endpoint(let id):
      if let model = customModels().first(where: { $0.id == id }) {
        return .remote(.endpoint(model))
      }
      return .remote(.freeGoogle)
    case .cli(let kind):
      return .remote(.agentCLI(kind))
    case .automatic, .followGlobalDefault:
      return .remote(.freeGoogle)
    case .appleIntelligence:
      return appleRoute
    }
  }

  private var appleRoute: TranslationRoute {
    isAppleTranslationSupported ? .apple : .unavailable(.requiresMacOS15)
  }

  /// First configured endpoint, offered as an explicit one-off alternative
  /// when Apple Translation can't help.
  func firstAvailableEndpoint() -> CustomOCRModel? {
    customModels().first
  }

  func availableCustomModels() -> [CustomOCRModel] {
    customModels()
  }

  private func customModels() -> [CustomOCRModel] {
    guard let data = defaults.data(forKey: PreferencesKeys.ocrCustomModels) else { return [] }
    return (try? JSONDecoder().decode([CustomOCRModel].self, from: data)) ?? []
  }

  private func rawEnabledPersistedValues() -> [String] {
    if let array = defaults.stringArray(forKey: PreferencesKeys.translateEnabledEngines) {
      return array
    }
    guard let rawString = defaults.string(forKey: PreferencesKeys.translateEnabledEngines)?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !rawString.isEmpty else {
      return []
    }
    if rawString.hasPrefix("["),
       let data = rawString.data(using: .utf8),
       let decoded = try? JSONDecoder().decode([String].self, from: data) {
      return decoded
    }
    return rawString
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
  }

  private func sanitizeSelections(_ selections: [TranslationEngineSelection]) -> [TranslationEngineSelection] {
    let validCustomIDs = Set(customModels().map(\.id))
    var seen = Set<TranslationEngineSelection>()
    var ordered: [TranslationEngineSelection] = []
    for item in selections {
      if case .custom(let id) = item, !validCustomIDs.contains(id) {
        continue
      }
      if seen.insert(item).inserted {
        ordered.append(item)
      }
    }
    return ordered
  }
}

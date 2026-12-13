//
//  TranslationCardModel.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation, Combine, Translation, TranslationEngineResolver, TranslationLanguage, TranslationResultCache, RemoteTranslationProvider, AppleTranslationRunner, and TranslationSpeechPlayer
 * [OUTPUT]: provides TranslationCardModel and TranslationEngineCardState (Bob-style multi-service parallel translation state machine with mixed-Chinese bidirectional pair, session target override, same-language guidance state, PDF line-break merging, LRU cache, and neural TTS)
 * [POS]: core state machine for Features/Capture/Translation; drives TranslationCardView and coordinates concurrent remote engines alongside Apple Translation
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import Combine
import Foundation
import Translation

struct TranslationEngineCardState: Identifiable, Equatable {
  enum Phase: Equatable {
    case translating
    case done(TranslationOutput)
    case failed(TranslationFailure)
    case unavailable(TranslationUnavailableReason)
  }

  let selection: TranslationEngineSelection
  var route: TranslationRoute
  var phase: Phase
  var isCollapsed: Bool = false

  var id: String { selection.persistedValue }

  var translatedText: String? {
    if case .done(let output) = phase { return output.text }
    return nil
  }
}

@MainActor
final class TranslationCardModel: ObservableObject {
  typealias RemoteTranslateRunner = @MainActor (
    _ engine: RemoteTranslationEngine,
    _ text: String,
    _ target: TranslationLanguage,
    _ sourceAppName: String?
  ) async throws -> String

  @Published private(set) var sourceText: String
  @Published private(set) var isRecognizingSource: Bool
  @Published private(set) var sourceRecognitionFailureMessage: String?
  @Published var isPinned: Bool
  @Published private(set) var sourceOverride: TranslationLanguage?
  @Published private(set) var sessionTargetOverride: TranslationLanguage?
  @Published private(set) var detectedSourceIdentifier: String?
  @Published private(set) var isAutoBidirectionalTarget: Bool
  @Published private(set) var didAutoTranslateFromPrimary = false
  @Published private(set) var target: TranslationLanguage
  @Published private(set) var enabledEngines: [TranslationEngineSelection]
  @Published private(set) var engineStates: [TranslationEngineCardState] = []
  @Published private(set) var appleRequestToken = 0
  @Published private(set) var isAlreadyInTarget = false
  @Published var canSwitchToImageMode = false

  let sourceAppName: String?
  let speechPlayer: TranslationSpeechPlayer

  private let defaults: UserDefaults
  private let appLanguageIdentifier: String?
  private let isAppleTranslationSupported: Bool?
  private let cache: TranslationResultCache
  private let remoteRunner: RemoteTranslateRunner
  private var remoteTasks: [String: Task<Void, Never>] = [:]
  private var runGeneration: Int = 0
  private var speechCancellable: AnyCancellable?

  init(
    sourceText: String,
    sourceAppName: String? = nil,
    isPinned: Bool = false,
    isRecognizingSource: Bool = false,
    forcedUnavailableReason: TranslationUnavailableReason? = nil,
    defaults: UserDefaults = .standard,
    appLanguageIdentifier: String? = nil,
    isAppleTranslationSupported: Bool? = nil,
    cache: TranslationResultCache? = nil,
    speechPlayer: TranslationSpeechPlayer? = nil,
    remoteRunner: RemoteTranslateRunner? = nil
  ) {
    self.sourceText = sourceText
    self.isRecognizingSource = isRecognizingSource
    self.sourceRecognitionFailureMessage = nil
    self.sourceAppName = sourceAppName
    self.isPinned = isPinned
    self.defaults = defaults
    self.appLanguageIdentifier = appLanguageIdentifier
    self.isAppleTranslationSupported = isAppleTranslationSupported
    self.cache = cache ?? .shared
    let resolvedSpeechPlayer = speechPlayer ?? TranslationSpeechPlayer()
    self.speechPlayer = resolvedSpeechPlayer
    self.remoteRunner = remoteRunner ?? { engine, text, targetLang, appName in
      try await RemoteTranslationProvider(engine: engine).translate(text, to: targetLang, sourceAppName: appName)
    }

    let resolver = TranslationEngineResolver(defaults: defaults, isAppleTranslationSupported: isAppleTranslationSupported)
    let selections = resolver.enabledSelections()
    self.enabledEngines = selections

    let resolvedPrimary = TranslationLanguage.resolvedPrimary(
      defaults: defaults,
      appLanguageIdentifier: appLanguageIdentifier
    )
    self.detectedSourceIdentifier = Self.detectSourceLanguage(for: sourceText, primary: resolvedPrimary)
    let isAuto = (TranslationLanguage.storedTarget(defaults: defaults) == nil)
    self.isAutoBidirectionalTarget = isAuto
    let initialTarget = TranslationLanguage.resolveEffectiveTarget(
      for: sourceText,
      sourceOverride: nil,
      defaults: defaults,
      appLanguageIdentifier: appLanguageIdentifier
    )
    self.target = initialTarget
    let resolvedSecondary = TranslationLanguage.resolvedSecondary(
      primary: resolvedPrimary,
      defaults: defaults,
      appLanguageIdentifier: appLanguageIdentifier
    )
    self.didAutoTranslateFromPrimary = isAuto
      && !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && initialTarget == resolvedSecondary

    if isRecognizingSource {
      self.engineStates = []
    } else if let reason = forcedUnavailableReason {
      self.engineStates = [
        TranslationEngineCardState(
          selection: .builtIn,
          route: .unavailable(reason),
          phase: .unavailable(reason)
        ),
      ]
    } else {
      self.engineStates = selections.map { sel in
        let route = resolver.resolve(sel)
        if case .unavailable(let reason) = route {
          return TranslationEngineCardState(selection: sel, route: route, phase: .unavailable(reason))
        }
        return TranslationEngineCardState(selection: sel, route: route, phase: .translating)
      }
    }

    self.speechCancellable = resolvedSpeechPlayer.objectWillChange.sink { [weak self] _ in
      self?.objectWillChange.send()
    }
  }

  private var resolver: TranslationEngineResolver {
    TranslationEngineResolver(defaults: defaults, isAppleTranslationSupported: isAppleTranslationSupported)
  }

  var primaryLanguage: TranslationLanguage {
    TranslationLanguage.resolvedPrimary(defaults: defaults, appLanguageIdentifier: appLanguageIdentifier)
  }

  var secondaryLanguage: TranslationLanguage {
    TranslationLanguage.resolvedSecondary(
      primary: primaryLanguage,
      defaults: defaults,
      appLanguageIdentifier: appLanguageIdentifier
    )
  }

  var lockedGlobalTarget: TranslationLanguage? {
    TranslationLanguage.storedTarget(defaults: defaults)
  }

  var hasActiveAppleRoute: Bool {
    engineStates.contains { $0.route == .apple && $0.phase == .translating }
  }

  var isTranslatingAny: Bool {
    engineStates.contains { $0.phase == .translating }
  }

  var appleSourceLanguage: Locale.Language? {
    if let sourceOverride {
      return sourceOverride.localeLanguage
    }
    guard let detectedSourceIdentifier else { return nil }
    let source = Locale.Language(identifier: detectedSourceIdentifier)
    let isSupported = TranslationLanguage.all.contains { $0.localeLanguage.languageCode == source.languageCode }
    return isSupported ? source : nil
  }

  var translatedText: String? {
    for state in engineStates {
      if let text = state.translatedText, !text.isEmpty {
        return text
      }
    }
    return nil
  }

  var effectiveSourceLanguageIdentifier: String? {
    sourceOverride?.identifier ?? detectedSourceIdentifier
  }

  var sameLanguageSuggestedTargets: [TranslationLanguage] {
    let preferredIDs = [secondaryLanguage.identifier, "en", "ja", "ko", "zh-Hans", "zh-Hant", "fr"]
    var seen = Set<String>([target.identifier])
    var result: [TranslationLanguage] = []
    for id in preferredIDs {
      guard seen.insert(id).inserted,
            let lang = TranslationLanguage.language(for: id) else { continue }
      result.append(lang)
      if result.count == 3 { break }
    }
    return result
  }

  var quickSwitchTargets: [TranslationLanguage] {
    let preferredIDs = ["ja", "ko", "zh-Hant", "fr", "de", "es", "en", "zh-Hans"]
    var excluded = Set<String>([target.identifier, primaryLanguage.identifier])
    var result: [TranslationLanguage] = []
    for id in preferredIDs {
      guard excluded.insert(id).inserted,
            let lang = TranslationLanguage.language(for: id) else { continue }
      result.append(lang)
      if result.count == 3 { break }
    }
    return result
  }

  func finishSourceRecognition(text: String) {
    isRecognizingSource = false
    sourceRecognitionFailureMessage = nil
    sourceText = text
    start()
  }

  func failSourceRecognition(message: String) {
    cancelRemoteTasks()
    isRecognizingSource = false
    sourceRecognitionFailureMessage = message
    engineStates = []
  }

  func start() {
    cancelRemoteTasks()
    runGeneration += 1
    let generation = runGeneration

    let currentPrimary = primaryLanguage
    let currentSecondary = secondaryLanguage
    detectedSourceIdentifier = Self.detectSourceLanguage(for: sourceText, primary: currentPrimary)

    let globalStoredTarget = TranslationLanguage.storedTarget(defaults: defaults)
    isAutoBidirectionalTarget = (sessionTargetOverride == nil && globalStoredTarget == nil)

    if let sessionTargetOverride {
      target = sessionTargetOverride
    } else {
      target = TranslationLanguage.resolveEffectiveTarget(
        for: sourceText,
        sourceOverride: sourceOverride,
        defaults: defaults,
        appLanguageIdentifier: appLanguageIdentifier
      )
    }

    let currentResolver = resolver
    let selections = currentResolver.enabledSelections()
    enabledEngines = selections

    let collapsedIDs = Set(engineStates.filter(\.isCollapsed).map(\.id))
    let trimmedSource = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmedSource.isEmpty {
      isAlreadyInTarget = false
      didAutoTranslateFromPrimary = false
      engineStates = selections.map { sel in
        let route = currentResolver.resolve(sel)
        if case .unavailable(let reason) = route {
          return TranslationEngineCardState(selection: sel, route: route, phase: .unavailable(reason))
        }
        return TranslationEngineCardState(
          selection: sel,
          route: route,
          phase: .done(TranslationOutput(text: "", sourceLanguageIdentifier: nil)),
          isCollapsed: collapsedIDs.contains(sel.persistedValue)
        )
      }
      return
    }

    if isAutoBidirectionalTarget && sourceOverride == nil {
      isAlreadyInTarget = false
      didAutoTranslateFromPrimary = (target == currentSecondary)
    } else {
      isAlreadyInTarget = isSameLanguageAsTarget(target)
      didAutoTranslateFromPrimary = false
    }

    if isAlreadyInTarget {
      let output = TranslationOutput(text: sourceText, sourceLanguageIdentifier: effectiveSourceLanguageIdentifier)
      engineStates = selections.map { sel in
        let route = currentResolver.resolve(sel)
        return TranslationEngineCardState(
          selection: sel,
          route: route,
          phase: .done(output),
          isCollapsed: collapsedIDs.contains(sel.persistedValue)
        )
      }
      return
    }

    var nextStates: [TranslationEngineCardState] = []
    var needsAppleSession = false

    for sel in selections {
      let route = currentResolver.resolve(sel)
      let isCollapsed = collapsedIDs.contains(sel.persistedValue)
      if case .unavailable(let reason) = route {
        nextStates.append(
          TranslationEngineCardState(selection: sel, route: route, phase: .unavailable(reason), isCollapsed: isCollapsed)
        )
        continue
      }

      let key = cacheKey(for: sel)
      if let cached = cache.get(key) {
        nextStates.append(
          TranslationEngineCardState(selection: sel, route: route, phase: .done(cached), isCollapsed: isCollapsed)
        )
        continue
      }

      nextStates.append(
        TranslationEngineCardState(selection: sel, route: route, phase: .translating, isCollapsed: isCollapsed)
      )
      if route == .apple {
        needsAppleSession = true
      }
    }

    engineStates = nextStates

    for state in nextStates where state.phase == .translating {
      if case .remote(let engine) = state.route {
        launchRemoteEngine(selection: state.selection, engine: engine, generation: generation)
      }
    }

    if needsAppleSession {
      appleRequestToken += 1
    }
  }

  private func launchRemoteEngine(
    selection: TranslationEngineSelection,
    engine: RemoteTranslationEngine,
    generation: Int
  ) {
    let text = sourceText
    let targetLanguage = target
    let appName = sourceAppName
    let detected = effectiveSourceLanguageIdentifier
    let key = cacheKey(for: selection)
    let id = selection.persistedValue

    remoteTasks[id] = Task { [weak self] in
      guard let self else { return }
      do {
        let translated = try await self.remoteRunner(engine, text, targetLanguage, appName)
        guard !Task.isCancelled, self.runGeneration == generation else { return }
        let output = TranslationOutput(text: translated, sourceLanguageIdentifier: detected)
        self.cache.set(output, for: key)
        self.updatePhase(.done(output), for: selection)
      } catch is CancellationError {
        return
      } catch {
        guard !Task.isCancelled, self.runGeneration == generation else { return }
        DiagnosticLogger.shared.logError(.ocr, error, "Remote translation failed (\(engine.logName))")
        self.updatePhase(.failed(.other(error.localizedDescription)), for: selection)
      }
    }
  }

  func updateSourceText(_ newText: String) {
    let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, newText != sourceText else { return }
    sourceText = newText
    start()
  }

  @discardableResult
  func mergeLineBreaksAndRetranslate() -> String {
    let merged = TranslationTextNormalizer.mergeLineBreaks(sourceText)
    guard !merged.isEmpty else { return sourceText }
    if merged != sourceText {
      sourceText = merged
      start()
    }
    return merged
  }

  func selectSource(_ language: TranslationLanguage?) {
    sourceOverride = language
    sessionTargetOverride = nil
    start()
  }

  func selectAutoBidirectionalTarget() {
    TranslationLanguage.clearStoredTarget(defaults: defaults)
    sessionTargetOverride = nil
    isAutoBidirectionalTarget = true
    start()
  }

  func selectSessionTarget(_ language: TranslationLanguage) {
    sessionTargetOverride = language
    isAutoBidirectionalTarget = false
    didAutoTranslateFromPrimary = false
    target = language
    start()
  }

  func setDefaultLanguagePair(primary: String, secondary: String) {
    TranslationLanguage.storePrimaryRaw(primary, defaults: defaults)
    TranslationLanguage.storeSecondaryRaw(secondary, defaults: defaults)
    TranslationLanguage.clearStoredTarget(defaults: defaults)
    sessionTargetOverride = nil
    isAutoBidirectionalTarget = true
    start()
  }

  func lockGlobalDefaultTarget(_ language: TranslationLanguage) {
    TranslationLanguage.storeTarget(language, defaults: defaults)
    sessionTargetOverride = nil
    isAutoBidirectionalTarget = false
    didAutoTranslateFromPrimary = false
    target = language
    start()
  }

  func swapLanguages() {
    let currentTarget = target
    let currentSource: TranslationLanguage = {
      if let sourceOverride { return sourceOverride }
      if let detectedSourceIdentifier,
         let matched = TranslationLanguage.language(for: detectedSourceIdentifier),
         matched != currentTarget {
        return matched
      }
      return currentTarget == primaryLanguage ? secondaryLanguage : primaryLanguage
    }()

    sourceOverride = currentTarget
    sessionTargetOverride = currentSource
    isAutoBidirectionalTarget = false
    target = currentSource
    start()
  }

  func toggleEngine(_ selection: TranslationEngineSelection) {
    let updatedSelections = resolver.toggleEngine(selection)
    guard updatedSelections != enabledEngines else { return }

    let activeIDs = Set(updatedSelections.map(\.persistedValue))
    for (id, task) in remoteTasks where !activeIDs.contains(id) {
      task.cancel()
      remoteTasks.removeValue(forKey: id)
    }

    let currentResolver = resolver
    let existingBySelection = Dictionary(uniqueKeysWithValues: engineStates.map { ($0.selection, $0) })
    enabledEngines = updatedSelections

    var nextStates: [TranslationEngineCardState] = []
    var newlyAdded: [(TranslationEngineSelection, TranslationRoute)] = []

    for sel in updatedSelections {
      if let existing = existingBySelection[sel] {
        nextStates.append(existing)
      } else {
        let route = currentResolver.resolve(sel)
        if case .unavailable(let reason) = route {
          nextStates.append(TranslationEngineCardState(selection: sel, route: route, phase: .unavailable(reason)))
        } else if isAlreadyInTarget {
          let out = TranslationOutput(text: sourceText, sourceLanguageIdentifier: effectiveSourceLanguageIdentifier)
          nextStates.append(TranslationEngineCardState(selection: sel, route: route, phase: .done(out)))
        } else if let cached = cache.get(cacheKey(for: sel)) {
          nextStates.append(TranslationEngineCardState(selection: sel, route: route, phase: .done(cached)))
        } else {
          nextStates.append(TranslationEngineCardState(selection: sel, route: route, phase: .translating))
          newlyAdded.append((sel, route))
        }
      }
    }

    engineStates = nextStates
    let generation = runGeneration
    var needsApple = false
    for (sel, route) in newlyAdded {
      switch route {
      case .apple:
        needsApple = true
      case .remote(let engine):
        launchRemoteEngine(selection: sel, engine: engine, generation: generation)
      case .unavailable:
        break
      }
    }
    if needsApple {
      appleRequestToken += 1
    }
  }

  func selectSingleEngine(_ selection: TranslationEngineSelection) {
    resolver.selectSingleEngine(selection)
    enabledEngines = [selection]
    start()
  }

  func toggleEngineCollapsed(_ selection: TranslationEngineSelection) {
    guard let idx = engineStates.firstIndex(where: { $0.selection == selection }) else { return }
    engineStates[idx].isCollapsed.toggle()
  }

  func retryEngine(_ selection: TranslationEngineSelection) {
    guard let idx = engineStates.firstIndex(where: { $0.selection == selection }) else { return }
    let route = resolver.resolve(selection)
    engineStates[idx].route = route
    if case .unavailable(let reason) = route {
      engineStates[idx].phase = .unavailable(reason)
      return
    }
    remoteTasks[selection.persistedValue]?.cancel()
    engineStates[idx].phase = .translating
    switch route {
    case .apple:
      appleRequestToken += 1
    case .remote(let engine):
      launchRemoteEngine(selection: selection, engine: engine, generation: runGeneration)
    case .unavailable:
      break
    }
  }

  func switchAppleToFreeGoogle() {
    var updated = enabledEngines.map { $0 == .builtIn ? TranslationEngineSelection.freeGoogle : $0 }
    if !updated.contains(.freeGoogle) {
      updated.insert(.freeGoogle, at: 0)
    }
    resolver.storeEnabledSelections(updated)
    enabledEngines = resolver.enabledSelections()
    start()
  }

  func cancel() {
    cancelRemoteTasks()
    speechPlayer.stop()
  }

  @available(macOS 15.0, *)
  func runApple(session: TranslationSession) async {
    let appleIndices = engineStates.indices.filter {
      engineStates[$0].route == .apple && engineStates[$0].phase == .translating
    }
    guard !appleIndices.isEmpty else { return }
    let generation = runGeneration
    let startTime = CFAbsoluteTimeGetCurrent()
    do {
      let output = try await AppleTranslationRunner.run(sourceText, session: session)
      guard runGeneration == generation else { return }
      DiagnosticLogger.shared.log(
        .info,
        .ocr,
        "Apple translation completed",
        context: ["durationMs": String(Int((CFAbsoluteTimeGetCurrent() - startTime) * 1000))]
      )
      for idx in engineStates.indices where engineStates[idx].route == .apple {
        cache.set(output, for: cacheKey(for: engineStates[idx].selection))
        engineStates[idx].phase = .done(output)
      }
    } catch {
      guard runGeneration == generation else { return }
      let failure = AppleTranslationRunner.failure(from: error)
      DiagnosticLogger.shared.log(.warning, .ocr, "Apple translation failed", context: ["failure": "\(failure)"])
      for idx in engineStates.indices where engineStates[idx].route == .apple {
        engineStates[idx].phase = .failed(failure)
      }
    }
  }

  func engineDisplayName(_ selection: TranslationEngineSelection) -> String {
    resolver.displayName(for: selection)
  }

  func engineShortName(_ selection: TranslationEngineSelection) -> String {
    resolver.shortDisplayName(for: selection)
  }

  func engineIconName(_ selection: TranslationEngineSelection) -> String {
    resolver.iconSystemName(for: selection)
  }

  func availableCustomEndpoints() -> [CustomOCRModel] {
    resolver.availableCustomModels()
  }

  private static func detectSourceLanguage(for text: String, primary: TranslationLanguage) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let nlDetected = TranslationSourceLanguageDetector.detect(trimmed)
    let zhProbe = primary.identifier.hasPrefix("zh") ? primary : TranslationLanguage(identifier: "zh-Hans")
    if TranslationLanguage.isPredominantlyLanguage(zhProbe, text: trimmed) {
      if let nlDetected, nlDetected.lowercased().hasPrefix("zh") {
        return nlDetected
      }
      return zhProbe.identifier
    }
    return nlDetected
  }

  private func cacheKey(for selection: TranslationEngineSelection) -> TranslationResultCache.Key {
    TranslationResultCache.Key(
      sourceText: sourceText,
      enginePersistedValue: selection.persistedValue,
      sourceLanguageID: effectiveSourceLanguageIdentifier,
      targetLanguageID: target.identifier,
      sourceAppName: sourceAppName
    )
  }

  private func updatePhase(_ phase: TranslationEngineCardState.Phase, for selection: TranslationEngineSelection) {
    guard let idx = engineStates.firstIndex(where: { $0.selection == selection }) else { return }
    engineStates[idx].phase = phase
  }

  private func cancelRemoteTasks() {
    for task in remoteTasks.values {
      task.cancel()
    }
    remoteTasks.removeAll()
  }

  private func isSameLanguageAsTarget(_ target: TranslationLanguage) -> Bool {
    guard let sourceID = effectiveSourceLanguageIdentifier else { return false }
    let source = Locale.Language(identifier: sourceID)
    let targetLanguage = target.localeLanguage
    guard source.languageCode == targetLanguage.languageCode else { return false }
    return source.script == nil || targetLanguage.script == nil || source.script == targetLanguage.script
  }
}

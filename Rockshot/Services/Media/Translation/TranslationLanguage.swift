//
//  TranslationLanguage.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation, NaturalLanguage, PreferencesKeys, and AppLanguageManager
 * [OUTPUT]: provides TranslationLanguage (with primary/secondary language pair and automatic bidirectional target resolution) and TranslationTextNormalizer (PDF hard line-break joiner)
 * [POS]: language model and pure text normalizer in Services/Media/Translation; drives Bob-style automatic bidirectional translation across floating cards, settings, and TOML configuration
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation
import NaturalLanguage

struct TranslationLanguage: Hashable, Identifiable {
  static let systemPrimaryToken = "system"
  static let defaultPrimaryIdentifier = systemPrimaryToken
  static let defaultSecondaryIdentifier = "en"

  let identifier: String

  var id: String { identifier }

  var localeLanguage: Locale.Language {
    Locale.Language(identifier: identifier)
  }

  var displayName: String {
    let displayLocale = Locale(identifier: AppLanguageManager.shared.activeEffectiveLanguageIdentifier)
    return displayLocale.localizedString(forIdentifier: identifier)?.localizedCapitalized(with: displayLocale)
      ?? identifier
  }

  var englishName: String {
    Locale(identifier: "en").localizedString(forIdentifier: identifier) ?? identifier
  }

  /// Languages supported by Apple Translation (macOS 15) and remote engines.
  static let all: [TranslationLanguage] = [
    "ar", "de", "en", "es", "fr", "hi", "id", "it", "ja", "ko", "nl", "pl",
    "pt", "ru", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant",
  ].map(TranslationLanguage.init(identifier:))

  static func language(for identifier: String?) -> TranslationLanguage? {
    guard let identifier = identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
          !identifier.isEmpty else { return nil }
    if let exact = all.first(where: { $0.identifier.caseInsensitiveCompare(identifier) == .orderedSame }) {
      return exact
    }
    return matchAppLanguage(identifier)
  }

  static func matchAppLanguage(_ rawIdentifier: String) -> TranslationLanguage? {
    let lower = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !lower.isEmpty else { return nil }
    if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") || lower.hasPrefix("zh-mo") {
      return TranslationLanguage(identifier: "zh-Hant")
    }
    if lower.hasPrefix("zh") {
      return TranslationLanguage(identifier: "zh-Hans")
    }
    let code = languageCode(for: rawIdentifier)
    return all.first { languageCode(for: $0.identifier) == code }
  }

  static func storedTarget(defaults: UserDefaults = .standard) -> TranslationLanguage? {
    guard let raw = defaults.string(forKey: PreferencesKeys.translateTargetLanguage),
          !raw.isEmpty else { return nil }
    return all.first { $0.identifier == raw }
  }

  static func storeTarget(_ language: TranslationLanguage, defaults: UserDefaults = .standard) {
    defaults.set(language.identifier, forKey: PreferencesKeys.translateTargetLanguage)
  }

  static func clearStoredTarget(defaults: UserDefaults = .standard) {
    defaults.removeObject(forKey: PreferencesKeys.translateTargetLanguage)
  }

  static func storedPrimaryRaw(defaults: UserDefaults = .standard) -> String {
    guard let raw = defaults.string(forKey: PreferencesKeys.translatePrimaryLanguage)?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      !raw.isEmpty else {
      return defaultPrimaryIdentifier
    }
    if raw == systemPrimaryToken { return systemPrimaryToken }
    return all.first(where: { $0.identifier == raw })?.identifier ?? defaultPrimaryIdentifier
  }

  static func storePrimaryRaw(_ raw: String, defaults: UserDefaults = .standard) {
    let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if normalized.isEmpty || normalized == systemPrimaryToken {
      defaults.set(systemPrimaryToken, forKey: PreferencesKeys.translatePrimaryLanguage)
    } else if let valid = all.first(where: { $0.identifier == normalized }) {
      defaults.set(valid.identifier, forKey: PreferencesKeys.translatePrimaryLanguage)
    }
  }

  static func storedSecondaryRaw(defaults: UserDefaults = .standard) -> String {
    guard let raw = defaults.string(forKey: PreferencesKeys.translateSecondaryLanguage)?
      .trimmingCharacters(in: .whitespacesAndNewlines),
      let valid = all.first(where: { $0.identifier == raw }) else {
      return defaultSecondaryIdentifier
    }
    return valid.identifier
  }

  static func storeSecondaryRaw(_ raw: String, defaults: UserDefaults = .standard) {
    if let valid = all.first(where: { $0.identifier == raw }) {
      defaults.set(valid.identifier, forKey: PreferencesKeys.translateSecondaryLanguage)
    }
  }

  static func resolvedPrimary(
    defaults: UserDefaults = .standard,
    appLanguageIdentifier: String? = nil
  ) -> TranslationLanguage {
    let stored = defaults.string(forKey: PreferencesKeys.translatePrimaryLanguage)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !stored.isEmpty, stored != systemPrimaryToken,
       let explicit = all.first(where: { $0.identifier == stored }) {
      return explicit
    }
    let effectiveAppLang = appLanguageIdentifier ?? AppLanguageManager.shared.activeEffectiveLanguageIdentifier
    return matchAppLanguage(effectiveAppLang) ?? TranslationLanguage(identifier: "en")
  }

  static func resolvedSecondary(
    primary: TranslationLanguage? = nil,
    defaults: UserDefaults = .standard,
    appLanguageIdentifier: String? = nil
  ) -> TranslationLanguage {
    let resolvedPrimary = primary ?? self.resolvedPrimary(defaults: defaults, appLanguageIdentifier: appLanguageIdentifier)
    let storedRaw = defaults.string(forKey: PreferencesKeys.translateSecondaryLanguage)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let candidate = all.first(where: { $0.identifier == storedRaw })
      ?? TranslationLanguage(identifier: defaultSecondaryIdentifier)
    if candidate.identifier == resolvedPrimary.identifier {
      return resolvedPrimary.identifier.hasPrefix("zh")
        ? TranslationLanguage(identifier: "en")
        : TranslationLanguage(identifier: "zh-Hans")
    }
    return candidate
  }

  static func resolveEffectiveTarget(
    for sourceText: String,
    sourceOverride: TranslationLanguage? = nil,
    defaults: UserDefaults = .standard,
    appLanguageIdentifier: String? = nil
  ) -> TranslationLanguage {
    let primary = resolvedPrimary(defaults: defaults, appLanguageIdentifier: appLanguageIdentifier)
    let secondary = resolvedSecondary(primary: primary, defaults: defaults, appLanguageIdentifier: appLanguageIdentifier)

    if let fixedTarget = storedTarget(defaults: defaults) {
      if sourceOverride == fixedTarget {
        return fixedTarget == primary ? secondary : primary
      }
      return fixedTarget
    }

    let isPrimary: Bool
    if let sourceOverride {
      isPrimary = languageCode(for: sourceOverride.identifier) == languageCode(for: primary.identifier)
    } else {
      isPrimary = isPredominantlyLanguage(primary, text: sourceText)
    }

    return isPrimary ? secondary : primary
  }

  nonisolated static func isPredominantlyLanguage(_ language: TranslationLanguage, text: String) -> Bool {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }

    if language.identifier.hasPrefix("zh") {
      var letterCount = 0
      var hanCount = 0
      var kanaOrHangulCount = 0
      for scalar in trimmed.unicodeScalars {
        let han = Self.isHanScalar(scalar)
        let kanaHangul = Self.isKanaOrHangulScalar(scalar)
        if scalar.properties.isAlphabetic || han || kanaHangul {
          letterCount += 1
        }
        if han {
          hanCount += 1
        }
        if kanaHangul {
          kanaOrHangulCount += 1
        }
      }
      guard letterCount > 0,
            Double(kanaOrHangulCount) / Double(max(hanCount, 1)) < 0.15 else {
        return false
      }
      if Double(hanCount) / Double(letterCount) >= 0.30 {
        return true
      }
      if hanCount >= 4 {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        if let dominant = recognizer.dominantLanguage,
           dominant.rawValue.lowercased().hasPrefix("zh") {
          return true
        }
      }
      return false
    }

    let recognizer = NLLanguageRecognizer()
    recognizer.processString(trimmed)
    let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
    if let dominant = recognizer.dominantLanguage,
       dominant != .undetermined,
       (hypotheses[dominant] ?? 0) >= 0.72,
       languageCode(for: dominant.rawValue) == languageCode(for: language.identifier) {
      return true
    }
    return false
  }

  nonisolated static func languageCode(for identifier: String) -> String {
    if let code = Locale.Language(identifier: identifier).languageCode?.identifier, !code.isEmpty {
      return code.lowercased()
    }
    return identifier
      .split(whereSeparator: { $0 == "-" || $0 == "_" })
      .first
      .map { String($0).lowercased() } ?? identifier.lowercased()
  }

  nonisolated fileprivate static func isHanScalar(_ scalar: Unicode.Scalar) -> Bool {
    if scalar.properties.isIdeographic { return true }
    let v = scalar.value
    return (0x4E00 ... 0x9FFF).contains(v)
      || (0x3400 ... 0x4DBF).contains(v)
      || (0x20000 ... 0x2A6DF).contains(v)
      || (0xF900 ... 0xFAFF).contains(v)
  }

  nonisolated private static let hiraganaRange: ClosedRange<UInt32> = 0x3040 ... 0x309F
  nonisolated private static let katakanaRange: ClosedRange<UInt32> = 0x30A0 ... 0x30FF
  nonisolated private static let katakanaPhoneticExtRange: ClosedRange<UInt32> = 0x31F0 ... 0x31FF
  nonisolated private static let halfwidthKatakanaRange: ClosedRange<UInt32> = 0xFF66 ... 0xFF9F
  nonisolated private static let hangulSyllablesRange: ClosedRange<UInt32> = 0xAC00 ... 0xD7AF
  nonisolated private static let hangulJamoRange: ClosedRange<UInt32> = 0x1100 ... 0x11FF
  nonisolated private static let hangulCompatJamoRange: ClosedRange<UInt32> = 0x3130 ... 0x318F

  nonisolated fileprivate static func isKanaOrHangulScalar(_ scalar: Unicode.Scalar) -> Bool {
    let v = scalar.value
    return hiraganaRange.contains(v)
      || katakanaRange.contains(v)
      || katakanaPhoneticExtRange.contains(v)
      || halfwidthKatakanaRange.contains(v)
      || hangulSyllablesRange.contains(v)
      || hangulJamoRange.contains(v)
      || hangulCompatJamoRange.contains(v)
  }
}

nonisolated enum TranslationTextNormalizer {
  private static let cjkSymbolsAndPunctuationRange: ClosedRange<UInt32> = 0x3000 ... 0x303F
  private static let fullwidthFormsRange: ClosedRange<UInt32> = 0xFF01 ... 0xFF60

  static func mergeLineBreaks(_ text: String) -> String {
    let normalized = text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty else { return "" }

    let rawLines = normalized.components(separatedBy: "\n")
    var paragraphs: [[String]] = []
    var currentParagraph: [String] = []

    for rawLine in rawLines {
      let trimmed = collapseHorizontalSpaces(in: rawLine)
      if trimmed.isEmpty {
        if !currentParagraph.isEmpty {
          paragraphs.append(currentParagraph)
          currentParagraph = []
        }
      } else {
        currentParagraph.append(trimmed)
      }
    }
    if !currentParagraph.isEmpty {
      paragraphs.append(currentParagraph)
    }

    return paragraphs.map(joinParagraphLines).joined(separator: "\n\n")
  }

  private static func joinParagraphLines(_ lines: [String]) -> String {
    guard var result = lines.first else { return "" }
    for next in lines.dropFirst() {
      if let leftScalar = result.unicodeScalars.last,
         let rightScalar = next.unicodeScalars.first,
         isCJKNoSpaceBoundary(leftScalar) && isCJKNoSpaceBoundary(rightScalar) {
        result.append(next)
      } else {
        result.append(" ")
        result.append(next)
      }
    }
    return collapseHorizontalSpaces(in: result)
  }

  private static func isCJKNoSpaceBoundary(_ scalar: Unicode.Scalar) -> Bool {
    if TranslationLanguage.isHanScalar(scalar) || TranslationLanguage.isKanaOrHangulScalar(scalar) {
      return true
    }
    let v = scalar.value
    return cjkSymbolsAndPunctuationRange.contains(v) || fullwidthFormsRange.contains(v)
  }

  private static func collapseHorizontalSpaces(in line: String) -> String {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return "" }
    var out = ""
    out.reserveCapacity(trimmed.count)
    var previousWasSpace = false
    for ch in trimmed {
      if ch == " " || ch == "\t" {
        if !previousWasSpace {
          out.append(" ")
          previousWasSpace = true
        }
      } else {
        out.append(ch)
        previousWasSpace = false
      }
    }
    return out
  }
}

private extension String {
  func localizedCapitalized(with locale: Locale) -> String {
    guard let first else { return self }
    return String(first).uppercased(with: locale) + dropFirst()
  }
}

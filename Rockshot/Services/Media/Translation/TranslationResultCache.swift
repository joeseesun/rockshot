//
//  TranslationResultCache.swift
//  Rockshot
//
/**
 * [INPUT]: depends on Foundation and TranslationOutput from AppleTranslationRunner
 * [OUTPUT]: provides TranslationResultCache (64-entry MainActor LRU cache for floating translation card results)
 * [POS]: in-memory translation result cache in Services/Media/Translation; eliminates redundant network/model calls on language swap, engine re-toggle, or repeat captures
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import Foundation

@MainActor
final class TranslationResultCache {
  struct Key: Hashable {
    let sourceText: String
    let enginePersistedValue: String
    let sourceLanguageID: String
    let targetLanguageID: String
    let sourceAppName: String

    init(
      sourceText: String,
      enginePersistedValue: String,
      sourceLanguageID: String?,
      targetLanguageID: String,
      sourceAppName: String? = nil
    ) {
      self.sourceText = sourceText
      self.enginePersistedValue = enginePersistedValue
      self.sourceLanguageID = sourceLanguageID ?? "auto"
      self.targetLanguageID = targetLanguageID
      self.sourceAppName = sourceAppName ?? ""
    }
  }

  static let shared = TranslationResultCache(capacity: 64)

  let capacity: Int
  private var storage: [Key: TranslationOutput] = [:]
  private var order: [Key] = []

  init(capacity: Int = 64) {
    self.capacity = max(1, capacity)
  }

  var count: Int {
    storage.count
  }

  func get(_ key: Key) -> TranslationOutput? {
    guard let value = storage[key] else { return nil }
    if order.last != key {
      order.removeAll { $0 == key }
      order.append(key)
    }
    return value
  }

  func set(_ output: TranslationOutput, for key: Key) {
    if storage[key] != nil {
      order.removeAll { $0 == key }
    } else if order.count >= capacity, let oldest = order.first {
      order.removeFirst()
      storage.removeValue(forKey: oldest)
    }
    storage[key] = output
    order.append(key)
  }

  func clear() {
    storage.removeAll()
    order.removeAll()
  }
}

//
//  TextCaptureContinuousSession.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Foundation、CoreGraphics 与 Combine
 * [OUTPUT]: 导出 TextCaptureStreamPurpose、TextCaptureStreamEntry、TextCaptureStreamState 与 TextCaptureContinuousSession（支持未钉住 5 分钟回溯栈、钉住后流式追加、原区记忆、批量结果入栈、合并视图展开与逐条复制/删除）
 * [POS]: Features/Capture/Shared 的连续 OCR / 翻译会话核心状态机，连接 CaptureViewModel、OCRResultCardManager 与 TranslationCardManager
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Combine
import CoreGraphics
import Foundation

nonisolated enum TextCaptureStreamPurpose: String, Equatable, Sendable {
  case ocr
  case translate
}

nonisolated struct TextCaptureStreamEntry: Identifiable, Equatable, Sendable {
  let id: UUID
  let capturedAt: Date
  let captureRect: CGRect?
  var sourceText: String
  var translatedText: String?
  let sourceAppName: String?

  init(
    id: UUID = UUID(),
    capturedAt: Date = Date(),
    captureRect: CGRect? = nil,
    sourceText: String,
    translatedText: String? = nil,
    sourceAppName: String? = nil
  ) {
    self.id = id
    self.capturedAt = capturedAt
    self.captureRect = captureRect
    self.sourceText = sourceText
    self.translatedText = translatedText
    self.sourceAppName = sourceAppName
  }
}

nonisolated struct TextCaptureStreamState: Equatable, Sendable {
  static let defaultMaxEntries = 20
  static let defaultUnpinnedRecallWindow: TimeInterval = 300

  let maxEntries: Int
  let unpinnedRecallWindow: TimeInterval

  private(set) var entries: [TextCaptureStreamEntry] = []
  private(set) var activeIndex: Int = 0
  private(set) var isStreamExpanded: Bool = false
  private(set) var lastCaptureRect: CGRect?

  init(
    maxEntries: Int = Self.defaultMaxEntries,
    unpinnedRecallWindow: TimeInterval = Self.defaultUnpinnedRecallWindow
  ) {
    self.maxEntries = max(1, maxEntries)
    self.unpinnedRecallWindow = max(0, unpinnedRecallWindow)
  }

  var activeEntry: TextCaptureStreamEntry? {
    guard entries.indices.contains(activeIndex) else { return nil }
    return entries[activeIndex]
  }

  var canNavigatePrevious: Bool {
    activeIndex > 0
  }

  var canNavigateNext: Bool {
    activeIndex < entries.count - 1
  }

  mutating func record(
    _ entry: TextCaptureStreamEntry,
    isPinned: Bool,
    now: Date = Date()
  ) {
    if !isPinned {
      pruneExpired(now: now)
    }

    if let rect = entry.captureRect, rect.width >= 1, rect.height >= 1 {
      lastCaptureRect = rect
    }

    entries.append(entry)
    trimOverflowIfNeeded()
    activeIndex = max(0, entries.count - 1)

    if isPinned && entries.count >= 2 {
      isStreamExpanded = true
    } else if !isPinned && entries.count < 2 {
      isStreamExpanded = false
    }
  }

  mutating func recordBatch(
    _ newEntries: [TextCaptureStreamEntry],
    now: Date = Date()
  ) {
    guard !newEntries.isEmpty else { return }

    // A batch represents one intentional multi-select capture session.
    entries.removeAll()
    for entry in newEntries {
      entries.append(entry)
      if let rect = entry.captureRect, rect.width >= 1, rect.height >= 1 {
        lastCaptureRect = rect
      }
    }
    trimOverflowIfNeeded()
    activeIndex = max(0, entries.count - 1)
    isStreamExpanded = entries.count >= 2
    _ = now
  }

  mutating func setLastCaptureRect(_ rect: CGRect?) {
    guard let rect, rect.width >= 1, rect.height >= 1 else { return }
    lastCaptureRect = rect
  }

  mutating func updateEntry(
    id: UUID,
    sourceText: String? = nil,
    translatedText: String? = nil
  ) {
    guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
    if let sourceText {
      entries[index].sourceText = sourceText
    }
    if let translatedText {
      entries[index].translatedText = translatedText
    }
  }

  mutating func navigatePrevious() -> TextCaptureStreamEntry? {
    guard canNavigatePrevious else { return activeEntry }
    activeIndex -= 1
    return activeEntry
  }

  mutating func navigateNext() -> TextCaptureStreamEntry? {
    guard canNavigateNext else { return activeEntry }
    activeIndex += 1
    return activeEntry
  }

  mutating func expandMergedStream() {
    guard entries.count >= 2 else { return }
    isStreamExpanded = true
  }

  mutating func collapseStream() {
    isStreamExpanded = false
  }

  mutating func removeEntry(id: UUID) -> TextCaptureStreamEntry? {
    guard let removedIndex = entries.firstIndex(where: { $0.id == id }) else {
      return activeEntry
    }
    entries.remove(at: removedIndex)
    if entries.isEmpty {
      activeIndex = 0
      isStreamExpanded = false
      return nil
    }
    if activeIndex > removedIndex {
      activeIndex -= 1
    } else if activeIndex >= entries.count {
      activeIndex = entries.count - 1
    }
    if entries.count < 2 {
      isStreamExpanded = false
    }
    return activeEntry
  }

  mutating func clear() {
    entries.removeAll()
    activeIndex = 0
    isStreamExpanded = false
    // Preserve lastCaptureRect so users can still refresh the same screen region after clearing.
  }

  func combinedSourceText(separator: String = "\n\n") -> String {
    entries
      .map { $0.sourceText.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: separator)
  }

  func combinedTranslatedText(separator: String = "\n\n") -> String {
    entries
      .compactMap { entry -> String? in
        let candidate = (entry.translatedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? nil : candidate
      }
      .joined(separator: separator)
  }

  private mutating func pruneExpired(now: Date) {
    entries.removeAll { entry in
      now.timeIntervalSince(entry.capturedAt) > unpinnedRecallWindow
    }
    if entries.isEmpty {
      activeIndex = 0
      isStreamExpanded = false
    } else if activeIndex >= entries.count {
      activeIndex = entries.count - 1
    }
  }

  private mutating func trimOverflowIfNeeded() {
    guard entries.count > maxEntries else { return }
    let overflow = entries.count - maxEntries
    entries.removeFirst(overflow)
  }
}

@MainActor
final class TextCaptureContinuousSession: ObservableObject {
  static let ocr = TextCaptureContinuousSession(purpose: .ocr)
  static let translate = TextCaptureContinuousSession(purpose: .translate)

  let purpose: TextCaptureStreamPurpose
  @Published private(set) var state = TextCaptureStreamState()

  init(purpose: TextCaptureStreamPurpose, maxEntries: Int = TextCaptureStreamState.defaultMaxEntries) {
    self.purpose = purpose
    self.state = TextCaptureStreamState(maxEntries: maxEntries)
  }

  var entries: [TextCaptureStreamEntry] { state.entries }
  var activeIndex: Int { state.activeIndex }
  var activeEntry: TextCaptureStreamEntry? { state.activeEntry }
  var isStreamExpanded: Bool { state.isStreamExpanded }
  var lastCaptureRect: CGRect? { state.lastCaptureRect }

  @discardableResult
  func record(
    sourceText: String,
    translatedText: String? = nil,
    captureRect: CGRect?,
    sourceAppName: String?,
    isPinned: Bool,
    now: Date = Date()
  ) -> TextCaptureStreamEntry {
    let entry = TextCaptureStreamEntry(
      capturedAt: now,
      captureRect: captureRect,
      sourceText: sourceText,
      translatedText: translatedText,
      sourceAppName: sourceAppName
    )
    state.record(entry, isPinned: isPinned, now: now)
    return entry
  }

  func recordBatch(
    _ entries: [TextCaptureStreamEntry],
    now: Date = Date()
  ) {
    state.recordBatch(entries, now: now)
  }

  func setLastCaptureRect(_ rect: CGRect?) {
    state.setLastCaptureRect(rect)
  }

  func updateEntry(id: UUID, sourceText: String? = nil, translatedText: String? = nil) {
    state.updateEntry(id: id, sourceText: sourceText, translatedText: translatedText)
  }

  @discardableResult
  func navigatePrevious() -> TextCaptureStreamEntry? {
    state.navigatePrevious()
  }

  @discardableResult
  func navigateNext() -> TextCaptureStreamEntry? {
    state.navigateNext()
  }

  func expandMergedStream() {
    state.expandMergedStream()
  }

  func collapseStream() {
    state.collapseStream()
  }

  @discardableResult
  func removeEntry(id: UUID) -> TextCaptureStreamEntry? {
    state.removeEntry(id: id)
  }

  func clear() {
    state.clear()
  }

  func combinedSourceText(separator: String = "\n\n") -> String {
    state.combinedSourceText(separator: separator)
  }

  func combinedTranslatedText(separator: String = "\n\n") -> String {
    state.combinedTranslatedText(separator: separator)
  }
}

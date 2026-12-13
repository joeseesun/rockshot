//
//  OCRResultCardModel.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Foundation、CoreGraphics、Combine、OCRTextLine、OCRStructuredContent、OCRActionableEntity 与 TranslationTextNormalizer
 * [OUTPUT]: 导出 OCRResultCardModel（原图与可编辑识别文本的双栏状态、图文选区同步：识别中/就绪/失败、未保存编辑保护、选区感知、PDF 合并换行与原文还原）
 * [POS]: Features/Capture/OCR 的核心状态机，驱动 OCRResultCardView 与 OCRResultCardManager 的窗口生命周期判断
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Combine
import CoreGraphics
import Foundation

@MainActor
final class OCRResultCardModel: ObservableObject {
  enum Phase: Equatable {
    case recognizing
    case ready
    case failed(String)
  }

  @Published private(set) var phase: Phase
  @Published private(set) var image: CGImage?
  @Published private(set) var lines: [OCRTextLine] = []
  @Published private(set) var originalText: String
  @Published var currentText: String {
    didSet {
      guard currentText != oldValue else { return }
      hasCopiedCurrentEdit = false
      imageOnlyRange = nil
      let clamped = Self.clampedSelection(selectedRange, for: currentText)
      if clamped != selectedRange {
        selectedRange = clamped
      }
    }
  }
  @Published private(set) var selectedRange: NSRange?
  // The image refers to the original Vision transcript. After an edit the
  // same offsets may refer to completely different words in the editor.
  @Published private(set) var imageOnlyRange: NSRange?
  var imageSelection: NSRange? { isDirty ? imageOnlyRange : selectedRange }
  @Published var isPinned: Bool
  @Published private(set) var hasCopiedCurrentEdit: Bool
  @Published private(set) var autoCopiedOnArrival: Bool
  @Published private(set) var copyFeedbackGeneration: Int = 0
  @Published private(set) var structuredContent: OCRStructuredContent?
  @Published private(set) var entities: [OCRActionableEntity]
  let sourceAppName: String?

  init(
    phase: Phase = .recognizing,
    originalText: String = "",
    currentText: String? = nil,
    isPinned: Bool = false,
    autoCopiedOnArrival: Bool = false,
    structuredContent: OCRStructuredContent? = nil,
    entities: [OCRActionableEntity] = [],
    sourceAppName: String? = nil
  ) {
    self.phase = phase
    self.originalText = originalText
    self.currentText = currentText ?? originalText
    self.selectedRange = nil
    self.isPinned = isPinned
    self.autoCopiedOnArrival = autoCopiedOnArrival
    self.hasCopiedCurrentEdit = autoCopiedOnArrival && (currentText ?? originalText) == originalText
    self.structuredContent = structuredContent
    self.entities = entities
    self.sourceAppName = sourceAppName
  }

  /// Whether the user modified the text away from the recognized original.
  var isDirty: Bool {
    currentText != originalText
  }

  /// Unsaved edits protect the window from accidental dismissal on outside clicks.
  var hasUnsavedEdits: Bool {
    isDirty && !hasCopiedCurrentEdit
  }

  /// Outside clicks only dismiss an unpinned window that has no unsaved user edits.
  var shouldDismissOnOutsideClick: Bool {
    !isPinned && !hasUnsavedEdits
  }

  func attachImage(_ image: CGImage) {
    guard phase == .recognizing else { return }
    self.image = image
  }

  func selectInImage(_ range: NSRange?) {
    guard phase == .ready else { return }
    let original = Self.clampedSelection(range, for: originalText)
    if isDirty {
      if selectedRange != nil { selectedRange = nil }
      if imageOnlyRange != original { imageOnlyRange = original }
    } else {
      updateSelection(original)
    }
  }

  var selectedText: String? {
    let source = imageOnlyRange == nil ? currentText : originalText
    guard let range = Self.clampedSelection(imageOnlyRange ?? selectedRange, for: source) else { return nil }
    let slice = (source as NSString).substring(with: range)
    guard !slice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return nil
    }
    return slice
  }

  var isSelectionActive: Bool {
    selectedText != nil
  }

  /// Text targeted by primary Copy (`⌘↩`) and Translate (`⌘T`) actions.
  var effectiveText: String {
    selectedText ?? currentText
  }

  func completeRecognition(
    text: String,
    autoCopied: Bool = false,
    structuredContent: OCRStructuredContent? = nil,
    entities: [OCRActionableEntity] = [],
    lines: [OCRTextLine] = []
  ) {
    self.lines = lines
    imageOnlyRange = nil
    phase = .ready
    originalText = text
    currentText = text
    selectedRange = nil
    autoCopiedOnArrival = autoCopied
    hasCopiedCurrentEdit = autoCopied
    self.structuredContent = structuredContent
    self.entities = entities
  }

  func failRecognition(message: String) {
    phase = .failed(message)
    lines = []
    imageOnlyRange = nil
    originalText = ""
    currentText = ""
    selectedRange = nil
    autoCopiedOnArrival = false
    hasCopiedCurrentEdit = false
    structuredContent = nil
    entities = []
  }

  func updateText(_ newText: String) {
    guard newText != currentText else { return }
    currentText = newText
  }

  func updateSelection(_ range: NSRange?) {
    if imageOnlyRange != nil { imageOnlyRange = nil }
    let clamped = Self.clampedSelection(range, for: currentText)
    guard clamped != selectedRange else { return }
    selectedRange = clamped
  }

  var copyIncludesCurrentEdit: Bool {
    guard let selectedText else { return true }
    return imageOnlyRange == nil && selectedText == currentText
  }

  func markCopiedCurrentEdit(emitFeedback: Bool = false) {
    // Copying an excerpt must not mark unrelated edits as safely copied.
    if copyIncludesCurrentEdit { hasCopiedCurrentEdit = true }
    if emitFeedback {
      copyFeedbackGeneration += 1
    }
  }

  @discardableResult
  func mergeLineBreaks() -> String {
    let merged = TranslationTextNormalizer.mergeLineBreaks(currentText)
    guard !merged.isEmpty else { return currentText }
    if merged != currentText {
      selectedRange = nil
      currentText = merged
    }
    return currentText
  }

  func restoreOriginal() {
    imageOnlyRange = nil
    selectedRange = nil
    if currentText != originalText {
      currentText = originalText
    }
    hasCopiedCurrentEdit = autoCopiedOnArrival
  }

  private static func clampedSelection(_ range: NSRange?, for text: String) -> NSRange? {
    guard let range, range.location != NSNotFound, range.length > 0 else {
      return nil
    }
    let utf16Length = (text as NSString).length
    guard range.location >= 0, range.location < utf16Length else {
      return nil
    }
    let maxLength = utf16Length - range.location
    let clampedLength = min(range.length, maxLength)
    guard clampedLength > 0 else { return nil }
    return (text as NSString).rangeOfComposedCharacterSequences(
      for: NSRange(location: range.location, length: clampedLength)
    )
  }
}

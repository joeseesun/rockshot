//
//  OCRDelivery.swift
//  Rockshot
//
//  How an OCR capture reports a slow run and hands over a late result.
//
/**
 * [INPUT]: 依赖 PreferencesKeys 读取 OCR 交付偏好；依赖 OCRStructuredCache / OCRStructuredContent 取回表格与代码结构；依赖 OCRPendingResultPrompt 显示结果卡；依赖 ClipboardHelper 的 RockshotPasteboardWrites 登记写入
 * [OUTPUT]: 导出 OCRAfterAction、OCRDeliveryPlan、OCRTextOutcome、OCRDeliveryPolicy、OCRSlowRunNotice、OCRStructuredAction、OCRStructuredPayload、OCRStructuredDelivery
 * [POS]: Features/Capture 的 OCR 交付层。统一解析 OCR 识别后走静默复制还是可编辑结果窗口（含 ⌥ 单次反转），并管慢任务提示、迟到结果的剪贴板策略，以及表格/代码一键复制。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit

/// Configured delivery mode after a text OCR capture completes.
nonisolated enum OCRAfterAction: String, CaseIterable, Identifiable, Sendable {
  case copy
  case window

  var id: String { rawValue }
  static let defaultValue: OCRAfterAction = .copy

  static func current(defaults: UserDefaults = .standard) -> OCRAfterAction {
    guard let raw = defaults.string(forKey: PreferencesKeys.ocrAfterAction),
          let value = OCRAfterAction(rawValue: raw) else {
      return defaultValue
    }
    return value
  }

  static func windowAutoCopy(defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: PreferencesKeys.ocrWindowAutoCopy) as? Bool ?? false
  }
}

/// Concrete delivery decision for a single OCR capture.
nonisolated struct OCRDeliveryPlan: Equatable, Sendable {
  let openWindow: Bool
  let autoCopy: Bool
}

/// What text recognition produced for one capture. "Failed" must never be shown as "no text".
enum OCRTextOutcome {
  case recognized(String)
  case noText
  case failed(Error)

  var text: String? {
    if case .recognized(let text) = self { return text }
    return nil
  }

  var failure: Error? {
    if case .failed(let error) = self { return error }
    return nil
  }
}

/// Rules for post-OCR delivery routing and results that arrive after the user has likely moved on.
nonisolated enum OCRDeliveryPolicy {
  /// Recognition running longer than this is announced as slow.
  static let slowThreshold: TimeInterval = 3
  /// Past this, a translation waits for a click instead of popping up.
  static let unattendedThreshold: TimeInterval = 10

  /// Resolves whether one OCR capture opens the editable result window and whether it writes
  /// to the clipboard automatically. Holding Option flips `copy ⇄ window` for that capture only;
  /// flipping `copy` into `window` never auto-copies so Option+release cannot pollute the clipboard.
  static func resolve(
    afterAction: OCRAfterAction,
    windowAutoCopy: Bool,
    optionModifierHeld: Bool,
    forceWindow: Bool = false
  ) -> OCRDeliveryPlan {
    if forceWindow {
      return OCRDeliveryPlan(
        openWindow: true,
        autoCopy: afterAction == .window ? windowAutoCopy : false
      )
    }

    let opensWindow: Bool
    switch afterAction {
    case .copy:
      opensWindow = optionModifierHeld
    case .window:
      opensWindow = !optionModifierHeld
    }

    let autoCopy: Bool
    if opensWindow {
      autoCopy = (afterAction == .window && !optionModifierHeld) ? windowAutoCopy : false
    } else {
      autoCopy = true
    }
    return OCRDeliveryPlan(openWindow: opensWindow, autoCopy: autoCopy)
  }

  /// A late result must not replace something the user copied while waiting.
  /// Quick runs always write: the capture is still what the user is doing.
  static func shouldHoldClipboard(
    elapsed: TimeInterval,
    changeCountAtStart: Int,
    currentChangeCount: Int
  ) -> Bool {
    elapsed >= slowThreshold && currentChangeCount != changeCountAtStart
  }

  static func shouldHoldTranslation(elapsed: TimeInterval) -> Bool {
    elapsed >= unattendedThreshold
  }

  /// Live Accessibility text lookup must be skipped when pixels come from a frozen frame:
  /// underlying video frames, menus, or tooltips may have changed or dismissed while frozen,
  /// so reading live AX would mismatch what the user actually selected on screen.
  static func shouldUseAccessibilityDirectRead(capturedFromFrozenFrame: Bool) -> Bool {
    !capturedFromFrozenFrame
  }
}

/// Tells the user why one OCR capture is taking long, whether or not the menu bar
/// spinner is visible.
@MainActor
final class OCRSlowRunNotice {
  private let progressToast: AppToastHandle?
  private var ownToast: AppToastHandle?
  private var timer: Task<Void, Never>?
  private var isSlow = false
  private var usesBuiltInEngine = true

  /// - Parameter progressToast: the capture's existing progress toast, reused when present.
  init(progressToast: AppToastHandle?) {
    self.progressToast = progressToast
  }

  /// Message for a repeated shortcut press, or nil while the run is not slow yet.
  var repeatTriggerMessage: String? {
    isSlow && usesBuiltInEngine ? L10n.OCR.stillPreparing : nil
  }

  func start() {
    usesBuiltInEngine = OCRModelResolver().resolveStoredSelection().selection == .builtIn
    timer = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(OCRDeliveryPolicy.slowThreshold * 1_000_000_000))
      guard !Task.isCancelled else { return }
      self?.announce()
    }
  }

  /// Recognition finished: stop waiting, but leave any toast for the result to replace.
  func stop() {
    timer?.cancel()
    timer = nil
  }

  /// Removes the slow toast unless another toast has already replaced it.
  func dismiss() {
    stop()
    if let ownToast {
      AppToastManager.shared.dismiss(ownToast)
      self.ownToast = nil
    }
  }

  private func announce() {
    isSlow = true
    DiagnosticLogger.shared.log(.info, .ocr, "OCR capture is slow", context: OCRDiagnostics.runtimeContext())
    let message = usesBuiltInEngine ? L10n.OCR.preparingModel : L10n.OCR.takingLonger
    if let progressToast {
      AppToastManager.shared.update(
        progressToast,
        message: message,
        style: .info,
        duration: nil,
        variant: .compact,
        iconMode: .spinner
      )
    } else {
      ownToast = AppToastManager.shared.show(
        message: message,
        style: .info,
        duration: nil,
        variant: .compact,
        iconMode: .spinner
      )
    }
  }
}

// MARK: - Structured results (table / code)

/// One-click copies offered after a table or code capture. The plain text is already on
/// the clipboard; each action replaces it with a richer representation.
nonisolated enum OCRStructuredAction: Equatable {
  case copyTable
  case copyMarkdownTable
  case copyCode
}

nonisolated extension OCRStructuredContent {
  var actions: [OCRStructuredAction] {
    switch self {
    case .table: return [.copyTable, .copyMarkdownTable]
    case .code: return [.copyCode]
    }
  }
}

extension OCRStructuredAction {
  var title: String {
    switch self {
    case .copyTable: return L10n.SmartOCR.copyTable
    case .copyMarkdownTable: return L10n.SmartOCR.copyMarkdownTable
    case .copyCode: return L10n.SmartOCR.copyCode
    }
  }

  var systemImage: String {
    switch self {
    case .copyTable: return "tablecells"
    case .copyMarkdownTable: return "number"
    case .copyCode: return "chevron.left.forwardslash.chevron.right"
    }
  }
}

extension OCRStructuredContent {
  var cardTitle: String {
    switch self {
    case .table: return L10n.SmartOCR.tableTitle
    case .code(let block): return block.kind == .terminal ? L10n.SmartOCR.terminalTitle : L10n.SmartOCR.codeTitle
    }
  }

  var cardSummary: String {
    switch self {
    case .table(let table): return L10n.SmartOCR.tableSummary(rows: table.rowCount, columns: table.columnCount)
    case .code(let block): return L10n.SmartOCR.codeSummary(lines: block.lineCount)
    }
  }

  var headerIcon: String {
    switch self {
    case .table: return "tablecells"
    case .code(let block): return block.kind == .terminal ? "terminal" : "chevron.left.forwardslash.chevron.right"
    }
  }
}

/// What each action puts on the pasteboard. Pure, so tests can check it without a pasteboard.
nonisolated enum OCRStructuredPayload {
  /// Flavours in the order they are declared. A table carries HTML and TSV together: apps
  /// that read HTML (Feishu, Notion, Google Sheets) get cells, and so do those that read
  /// tabular text (Excel, Numbers). `.string` is the fallback for everything else.
  static func items(
    for action: OCRStructuredAction,
    content: OCRStructuredContent
  ) -> [(type: NSPasteboard.PasteboardType, value: String)]? {
    switch (action, content) {
    case (.copyTable, .table(let table)):
      return [(.html, table.html), (.tabularText, table.tsv), (.string, table.tsv)]
    case (.copyMarkdownTable, .table(let table)):
      return [(.string, table.markdown)]
    case (.copyCode, .code(let block)):
      return [(.string, block.text)]
    default:
      return nil
    }
  }

  /// Text shown in the card preview: what the action will paste.
  static func previewText(for content: OCRStructuredContent) -> String {
    switch content {
    case .table(let table): return table.tsv.replacingOccurrences(of: "\t", with: "  ")
    case .code(let block): return block.text
    }
  }
}

@MainActor
enum OCRStructuredDelivery {
  /// Replaces the clipboard with the rich representation. Returns false for a mismatched pair.
  @discardableResult
  static func write(
    _ action: OCRStructuredAction,
    content: OCRStructuredContent,
    to pasteboard: NSPasteboard = .general
  ) -> Bool {
    guard let items = OCRStructuredPayload.items(for: action, content: content) else { return false }
    pasteboard.clearContents()
    pasteboard.declareTypes(items.map(\.type), owner: nil)
    for item in items {
      pasteboard.setString(item.value, forType: item.type)
    }
    RockshotPasteboardWrites.record(pasteboard)
    return true
  }

  /// Looks for a table or code block behind `copiedText` and, when found, shows the action
  /// card. Prose finds nothing and shows nothing. Analysis runs off the main actor.
  static func offer(forCopiedText copiedText: String) {
    Task { @MainActor in
      let content = await Task.detached(priority: .userInitiated) {
        OCRStructuredCache.shared.content(forClipboardText: copiedText)
      }.value
      guard let content else { return }
      DiagnosticLogger.shared.log(.info, .ocr, "OCR structured content detected", context: [
        "kind": content.diagnosticName
      ])
      OCRPendingResultPrompt.shared.showStructured(
        content: content,
        previewText: OCRStructuredPayload.previewText(for: content)
      ) { action in
        guard write(action, content: content) else { return }
        AppToastManager.shared.show(
          message: L10n.Common.copiedToClipboard,
          style: .success,
          position: .bottomCenter
        )
      }
    }
  }
}

nonisolated extension OCRStructuredContent {
  var diagnosticName: String {
    switch self {
    case .table: return "table"
    case .code(let block): return "code-\(block.kind.rawValue)"
    }
  }
}

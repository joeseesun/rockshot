//
//  OCRResultCardManager.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit、SwiftUI、CaptureChromeWindowRegistry、OCRResultCardModel、OCRResultCardView、TranslationCardManager、AnnotateTextFont、ClipboardHelper、AppStatusBarController 与 ThemeManager
 * [OUTPUT]: 导出 OCRResultCardManager 与 OCRResultCardWindow（可调整大小的图文 OCR 分析窗口：截图选字、未保存编辑防误丢、⌘↩ 复制/关闭、⌘T 原地接力翻译、⌘⇧J 合并换行、⌘P 钉住、⌘R 重截、设置直达 Capture → OCR）
 * [POS]: Features/Capture/OCR 的窗口生命周期管理器，与 TranslationCardManager 对齐视觉壳体并实现方案 A 原地无缝切换
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class OCRResultCardManager: NSObject, NSWindowDelegate {
  static let shared = OCRResultCardManager()

  static let cardWindowLevel = TranslationCardManager.cardWindowLevel
  static let minimumSize = CGSize(width: 680, height: 360)
  static let compactMinimumSize = CGSize(width: 420, height: 280)

  static func storedShowsImagePane(defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: PreferencesKeys.comparisonWindowShowsImagePane) as? Bool ?? false
  }

  static func storedSize(showsImagePane: Bool, defaults: UserDefaults = .standard) -> CGSize? {
    let key = showsImagePane
      ? PreferencesKeys.comparisonWindowExpandedSize
      : PreferencesKeys.comparisonWindowCompactSize
    guard let values = defaults.array(forKey: key) as? [Double], values.count == 2 else {
      return nil
    }
    let width = values[0]
    let height = values[1]
    guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
    return CGSize(width: width, height: height)
  }

  static func storeSize(_ size: CGSize, showsImagePane: Bool, defaults: UserDefaults = .standard) {
    guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
    let key = showsImagePane
      ? PreferencesKeys.comparisonWindowExpandedSize
      : PreferencesKeys.comparisonWindowCompactSize
    defaults.set([Double(size.width.rounded()), Double(size.height.rounded())], forKey: key)
  }

  static func preferredCompactHeight(
    for anchorHeight: CGFloat,
    text: String?,
    maxHeight: CGFloat,
    hasSupplementalContent: Bool = false
  ) -> CGFloat {
    let floorHeight: CGFloat = hasSupplementalContent ? 360 : 296
    let ceiling = max(floorHeight, floor(maxHeight * 0.84))
    guard let text else {
      return min(maxHeight, max(floorHeight, min(420, anchorHeight + 130)))
    }
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    let estimatedLines = max(2, lines.reduce(0) { $0 + max(1, Int(ceil(Double($1.count) / 26.0))) })
    let supplementalBonus: CGFloat = hasSupplementalContent ? 96 : 0
    return min(maxHeight, max(floorHeight, min(ceiling, 184 + CGFloat(estimatedLines) * 22 + 28 + supplementalBonus)))
  }

  // Match the display containing the captured area, including screens at
  // negative coordinates. A long document scrolls inside a bounded window.
  static func initialFrame(
    for anchor: CGRect,
    visible: CGRect,
    showsImagePane: Bool = false,
    preferredSize: CGSize? = nil,
    recognizedText: String? = nil
  ) -> CGRect {
    let area = visible.insetBy(dx: 14, dy: 14)
    let minTarget = showsImagePane ? minimumSize : compactMinimumSize
    let width: CGFloat
    let height: CGFloat
    if let preferredSize {
      width = min(area.width, max(min(area.width, minTarget.width), preferredSize.width))
      height = min(area.height, max(min(area.height, minTarget.height), preferredSize.height))
    } else if showsImagePane {
      width = min(area.width, max(740, min(980, anchor.width + 380)))
      height = min(area.height, max(380, min(640, anchor.height + 168)))
    } else {
      width = min(area.width, TranslationCardManager.cardWidth)
      height = preferredCompactHeight(for: anchor.height, text: recognizedText, maxHeight: area.height)
    }
    return CGRect(
      x: (area.midX - width / 2).rounded(), y: (area.midY - height / 2).rounded(),
      width: width, height: height
    )
  }

  private var window: OCRResultCardWindow?
  private(set) var model: OCRResultCardModel?
  private var showsImagePane: Bool = false
  private var userDidResizeInSession = false
  private var anchorRect: CGRect = .zero
  private var previousApp: NSRunningApplication?
  private var outsideClickMonitors: [Any] = []
  private var resnipSavedPin: Bool?

  override private init() {
    super.init()
  }

  var isVisible: Bool {
    window?.isVisible == true
  }

  /// Present only once the source pixels have been captured. Recognition can
  /// proceed while the user inspects the screenshot.
  @discardableResult
  func presentRecognizing(
    anchorRect: CGRect,
    sourceAppName: String? = nil
  ) -> OCRResultCardModel {
    let keepPinned = resnipSavedPin ?? (model?.isPinned == true)
    resnipSavedPin = nil

    if keepPinned, isVisible, let existingModel = model {
      self.anchorRect = anchorRect
      return existingModel
    }

    let newModel = OCRResultCardModel(
      phase: .recognizing,
      isPinned: keepPinned,
      sourceAppName: sourceAppName
    )
    show(model: newModel, anchorRect: anchorRect)
    return newModel
  }

  func presentBatchStream(
    entries: [TextCaptureStreamEntry],
    anchorRect: CGRect,
    sourceAppName: String? = nil
  ) {
    guard !entries.isEmpty else { return }
    TextCaptureContinuousSession.ocr.recordBatch(entries)
    let keepPinned = resnipSavedPin ?? (model?.isPinned == true)
    resnipSavedPin = nil
    let targetModel: OCRResultCardModel
    if let existingModel = model, isVisible {
      targetModel = existingModel
      self.anchorRect = anchorRect
    } else {
      targetModel = OCRResultCardModel(
        phase: .ready,
        isPinned: keepPinned,
        sourceAppName: sourceAppName
      )
      show(model: targetModel, anchorRect: anchorRect)
    }
    let lastText = entries.last?.sourceText ?? ""
    targetModel.completeRecognition(
      text: lastText,
      autoCopied: false,
      structuredContent: OCRStructuredCache.shared.content(forClipboardText: lastText),
      entities: [],
      lines: []
    )
  }

  func navigateHistory(delta: Int) {
    let session = TextCaptureContinuousSession.ocr
    let target = delta < 0 ? session.navigatePrevious() : session.navigateNext()
    guard let target, let model else { return }
    model.completeRecognition(
      text: target.sourceText,
      autoCopied: false,
      structuredContent: OCRStructuredCache.shared.content(forClipboardText: target.sourceText),
      entities: [],
      lines: []
    )
  }

  func toggleMergedStream() {
    let session = TextCaptureContinuousSession.ocr
    if session.isStreamExpanded {
      session.collapseStream()
    } else {
      session.expandMergedStream()
    }
  }

  func copyAllStreamText() {
    let combined = TextCaptureContinuousSession.ocr.combinedSourceText()
    guard !combined.isEmpty else { return }
    ClipboardHelper.copyText(combined)
    QuickAccessSound.complete.play()
  }

  func refreshLastRegion() {
    AppStatusBarController.shared.triggerRefreshLastOCRRegion()
  }

  func clearStream() {
    TextCaptureContinuousSession.ocr.clear()
    dismiss()
  }

  func removeStreamEntry(id: UUID) {
    let remaining = TextCaptureContinuousSession.ocr.removeEntry(id: id)
    guard let remaining else {
      dismiss()
      return
    }
    model?.completeRecognition(
      text: remaining.sourceText,
      autoCopied: false,
      structuredContent: OCRStructuredCache.shared.content(forClipboardText: remaining.sourceText),
      entities: [],
      lines: []
    )
  }

  func attachImage(_ image: CGImage, to targetModel: OCRResultCardModel) {
    guard model === targetModel else { return }
    targetModel.attachImage(image)
  }

  func completeRecognition(
    for targetModel: OCRResultCardModel,
    text: String,
    autoCopied: Bool,
    structuredContent: OCRStructuredContent?,
    entities: [OCRActionableEntity],
    lines: [OCRTextLine] = []
  ) {
    guard model === targetModel else { return }
    targetModel.completeRecognition(
      text: text,
      autoCopied: autoCopied,
      structuredContent: structuredContent,
      entities: entities,
      lines: lines
    )
    if !userDidResizeInSession, let window {
      let visible = (screen(containing: window.frame) ?? NSScreen.main)?.visibleFrame
        ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
      let area = visible.insetBy(dx: 14, dy: 14)
      let contentHeight = Self.preferredCompactHeight(
        for: anchorRect.height,
        text: text,
        maxHeight: area.height,
        hasSupplementalContent: structuredContent != nil || !entities.isEmpty
      )
      let targetHeight = showsImagePane ? max(window.frame.height, contentHeight) : contentHeight
      if abs(targetHeight - window.frame.height) >= 12 {
        let newY = min(max(area.minY, window.frame.maxY - targetHeight), area.maxY - targetHeight)
        window.setFrame(
          CGRect(
            x: window.frame.minX,
            y: newY.rounded(),
            width: window.frame.width,
            height: targetHeight.rounded()
          ),
          display: true,
          animate: true
        )
      }
    }
  }

  func failRecognition(for targetModel: OCRResultCardModel, message: String) {
    guard model === targetModel else { return }
    targetModel.failRecognition(message: message)
  }

  func dismiss() {
    guard let window else { return }
    window.close()
  }

  /// Copies `effectiveText` (selection if active, otherwise full edited text).
  /// Keep the window open if pinned or if the selection omits unsaved edits.
  @discardableResult
  func copyPrimaryAction() -> Bool {
    let session = TextCaptureContinuousSession.ocr
    if session.isStreamExpanded && session.entries.count >= 2 {
      let combined = session.combinedSourceText()
      guard !combined.isEmpty else { return false }
      ClipboardHelper.copyText(combined)
      QuickAccessSound.complete.play()
      model?.markCopiedCurrentEdit(emitFeedback: true)
      if model?.isPinned != true { dismiss() }
      return true
    }
    guard let model, model.phase == .ready else { return false }
    let text = model.effectiveText
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

    ClipboardHelper.copyText(text)
    QuickAccessSound.complete.play()
    let keepOpen = model.isPinned || (model.hasUnsavedEdits && !model.copyIncludesCurrentEdit)
    model.markCopiedCurrentEdit(emitFeedback: keepOpen)
    if !keepOpen { dismiss() }
    return true
  }

  /// Unlike the primary action, ⌘C keeps the selection and the panel open.
  @discardableResult
  func copyWithoutClosing() -> Bool {
    let session = TextCaptureContinuousSession.ocr
    if session.isStreamExpanded && session.entries.count >= 2 {
      let combined = session.combinedSourceText()
      guard !combined.isEmpty else { return false }
      ClipboardHelper.copyText(combined)
      QuickAccessSound.complete.play()
      model?.markCopiedCurrentEdit(emitFeedback: true)
      return true
    }
    guard let model, model.phase == .ready else { return false }
    let text = model.effectiveText
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

    ClipboardHelper.copyText(text)
    QuickAccessSound.complete.play()
    model.markCopiedCurrentEdit(emitFeedback: true)
    return true
  }

  /// Option A in-place handoff: closes the OCR window and opens the Bob-style TranslationCard
  /// at the exact same top-left coordinates while preserving pinned state.
  @discardableResult
  func handoffToTranslation() -> Bool {
    guard let model, model.phase == .ready else { return false }
    let text = model.effectiveText
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

    let currentAnchor = anchorRect
    let currentFrame = window?.frame
    let currentTopLeft = currentFrame.map { CGPoint(x: $0.minX, y: $0.maxY) }
    let currentPinned = model.isPinned
    let currentSourceApp = model.sourceAppName
    let sourceImage = model.image.map { NSImage(cgImage: $0, size: currentAnchor.size) }

    closeWithoutRestoringFocus()
    if let sourceImage {
      TranslationCardManager.shared.presentComparison(
        image: sourceImage,
        sourceText: text,
        anchorRect: currentAnchor,
        sourceAppName: currentSourceApp,
        startsWithOverlayImage: TranslateCapturePresentation.current() == .inPlaceImage,
        initialPinned: currentPinned,
        preferredFrame: currentFrame
      )
    } else {
      TranslationCardManager.shared.present(
        sourceText: text,
        anchorRect: currentAnchor,
        sourceAppName: currentSourceApp,
        initialPinned: currentPinned,
        preferredTopLeft: currentTopLeft
      )
    }
    return true
  }

  func togglePin() {
    guard let model else { return }
    model.isPinned.toggle()
    window?.level = Self.cardWindowLevel
    window?.hidesOnDeactivate = false
  }

  func triggerResnip() {
    guard resnipSavedPin == nil, model?.phase != .recognizing else { return }
    resnipSavedPin = model?.isPinned ?? false
    removeOutsideClickMonitors()
    window?.orderOut(nil)
    AppStatusBarController.shared.triggerCaptureOCR(forceWindow: true)
  }

  func cancelResnipIfNeeded() {
    guard resnipSavedPin != nil else { return }
    resnipSavedPin = nil
    if let window, model != nil {
      window.makeKeyAndOrderFront(nil)
      installOutsideClickMonitors()
    }
  }

  // MARK: - Outside Click Monitors

  private func installOutsideClickMonitors() {
    removeOutsideClickMonitors()
    let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    let localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      guard let self, self.window != nil, let model = self.model,
            model.shouldDismissOnOutsideClick, self.resnipSavedPin == nil else {
        return event
      }
      if !self.isClickInsideCardOrAttachedPopup(eventWindow: event.window, screenPoint: NSEvent.mouseLocation) {
        self.dismiss()
      }
      return event
    }
    let globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
      let screenPoint = NSEvent.mouseLocation
      MainActor.assumeIsolated {
        guard let self, let model = self.model,
              model.shouldDismissOnOutsideClick, self.resnipSavedPin == nil else {
          return
        }
        if !self.isClickInsideCardOrAttachedPopup(eventWindow: nil, screenPoint: screenPoint) {
          self.dismiss()
        }
      }
    }
    outsideClickMonitors = [localMonitor, globalMonitor].compactMap { $0 }
  }

  private func removeOutsideClickMonitors() {
    for monitor in outsideClickMonitors {
      NSEvent.removeMonitor(monitor)
    }
    outsideClickMonitors.removeAll()
  }

  private func isClickInsideCardOrAttachedPopup(eventWindow: NSWindow?, screenPoint: CGPoint) -> Bool {
    guard let window else { return false }
    if let eventWindow {
      if eventWindow === window || eventWindow.parent === window {
        return true
      }
      if eventWindow.level.rawValue >= NSWindow.Level.popUpMenu.rawValue {
        return true
      }
    }
    if window.frame.contains(screenPoint) {
      return true
    }
    return NSApp.windows.contains { candidate in
      candidate.isVisible
        && (candidate.parent === window || candidate.level.rawValue >= NSWindow.Level.popUpMenu.rawValue)
        && candidate.frame.contains(screenPoint)
    }
  }

  // MARK: - Window Construction & Lifecycle

  private func show(model: OCRResultCardModel, anchorRect: CGRect) {
    AppIconManager.shared.recordSuperpower(.ocrOrTranslate)
    AnnotateTextFont.registerBundledFonts()
    closeWithoutRestoringFocus()
    self.model = model
    self.anchorRect = anchorRect
    self.showsImagePane = Self.storedShowsImagePane()
    self.userDidResizeInSession = false

    let visible = (screen(containing: anchorRect) ?? NSScreen.main)?.visibleFrame
      ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let frame = Self.initialFrame(
      for: anchorRect,
      visible: visible,
      showsImagePane: showsImagePane,
      preferredSize: Self.storedSize(showsImagePane: showsImagePane)
    )
    let container = NSHostingView(rootView: makeView(model: model))
    container.sizingOptions = []
    container.frame = CGRect(origin: .zero, size: frame.size)
    container.autoresizingMask = [.width, .height]

    let newWindow = OCRResultCardWindow(
      contentRect: frame,
      styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel, .resizable],
      backing: .buffered,
      defer: false
    )
    let minTarget = showsImagePane ? Self.minimumSize : Self.compactMinimumSize
    newWindow.minSize = CGSize(
      width: min(minTarget.width, frame.width),
      height: min(minTarget.height, frame.height)
    )
    newWindow.isFloatingPanel = true
    newWindow.becomesKeyOnlyIfNeeded = false
    newWindow.title = L10n.OCRResult.windowTitle
    newWindow.titleVisibility = .hidden
    newWindow.titlebarAppearsTransparent = true
    newWindow.standardWindowButton(.closeButton)?.isHidden = true
    newWindow.standardWindowButton(.miniaturizeButton)?.isHidden = true
    newWindow.standardWindowButton(.zoomButton)?.isHidden = true
    newWindow.isMovableByWindowBackground = true
    newWindow.isReleasedWhenClosed = false
    newWindow.hidesOnDeactivate = false
    newWindow.level = Self.cardWindowLevel
    newWindow.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    newWindow.appearance = ThemeManager.shared.nsAppearance
    newWindow.delegate = self
    newWindow.setFrame(frame, display: false)
    CaptureChromeWindowRegistry.configureAppWindow(newWindow)
    window = newWindow

    if #available(macOS 26.0, *) {
      newWindow.isOpaque = false
      newWindow.backgroundColor = .clear
      let glass = NSGlassEffectView()
      glass.cornerRadius = 0
      glass.contentView = container
      newWindow.contentView = glass
    } else {
      newWindow.backgroundColor = .windowBackgroundColor
      newWindow.contentView = container
    }

    newWindow.onCancel = { [weak self] in self?.dismiss() }
    newWindow.onCopyPrimary = { [weak self] in self?.copyPrimaryAction() ?? false }
    newWindow.onCopy = { [weak self] in self?.copyWithoutClosing() ?? false }
    newWindow.onTranslate = { [weak self] in self?.handoffToTranslation() ?? false }
    newWindow.onTogglePin = { [weak self] in self?.togglePin() }
    newWindow.onResnip = { [weak self] in self?.triggerResnip() }
    newWindow.onRefreshLastRegion = { [weak self] in self?.refreshLastRegion() }
    newWindow.onNavigateHistory = { [weak self] delta in self?.navigateHistory(delta: delta) }
    newWindow.onMergeLineBreaks = { [weak model] in _ = model?.mergeLineBreaks() }

    let frontmost = NSWorkspace.shared.frontmostApplication
    if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
      previousApp = frontmost
    }
    newWindow.makeKeyAndOrderFront(nil)
    installOutsideClickMonitors()
  }

  private func toggleImagePane() {
    guard let window, let model else { return }
    showsImagePane.toggle()
    UserDefaults.standard.set(showsImagePane, forKey: PreferencesKeys.comparisonWindowShowsImagePane)
    let minTarget = showsImagePane ? Self.minimumSize : Self.compactMinimumSize
    window.minSize = minTarget

    let visible = (screen(containing: window.frame) ?? NSScreen.main)?.visibleFrame
      ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let area = visible.insetBy(dx: 14, dy: 14)
    let targetWidth: CGFloat
    let targetHeight: CGFloat
    if let stored = Self.storedSize(showsImagePane: showsImagePane) {
      targetWidth = min(area.width, max(min(area.width, minTarget.width), stored.width))
      targetHeight = min(area.height, max(min(area.height, minTarget.height), stored.height))
    } else if showsImagePane {
      targetWidth = min(area.width, max(740, min(980, anchorRect.width + 380)))
      targetHeight = max(window.frame.height, min(area.height, max(380, min(640, anchorRect.height + 168))))
    } else {
      targetWidth = min(area.width, TranslationCardManager.cardWidth)
      targetHeight = Self.preferredCompactHeight(
        for: anchorRect.height,
        text: model.phase == .ready ? model.currentText : nil,
        maxHeight: area.height,
        hasSupplementalContent: model.structuredContent != nil || !model.entities.isEmpty
      )
    }
    let newX = min(max(area.minX, window.frame.maxX - targetWidth), area.maxX - targetWidth)
    let newY = min(max(area.minY, window.frame.maxY - targetHeight), area.maxY - targetHeight)
    window.setFrame(
      CGRect(x: newX.rounded(), y: newY.rounded(), width: targetWidth.rounded(), height: targetHeight.rounded()),
      display: true,
      animate: true
    )

    let hosting = NSHostingView(rootView: makeView(model: model))
    hosting.sizingOptions = []
    hosting.frame = CGRect(origin: .zero, size: window.contentView?.bounds.size ?? window.frame.size)
    hosting.autoresizingMask = [.width, .height]
    if #available(macOS 26.0, *), let glass = window.contentView as? NSGlassEffectView {
      glass.contentView = hosting
    } else {
      window.contentView = hosting
    }
  }

  private func makeView(model: OCRResultCardModel) -> OCRResultCardView {
    OCRResultCardView(
      model: model,
      showsImagePane: Binding(
        get: { [weak self] in self?.showsImagePane ?? true },
        set: { [weak self] value in
          guard let self, self.showsImagePane != value else { return }
          self.toggleImagePane()
        }
      ),
      onToggleImagePane: { [weak self] in self?.toggleImagePane() },
      onClose: { [weak self] in self?.dismiss() },
      onTogglePin: { [weak self] in self?.togglePin() },
      onResnip: { [weak self] in self?.triggerResnip() },
      onRefreshLastRegion: { [weak self] in self?.refreshLastRegion() },
      onNavigateHistory: { [weak self] delta in self?.navigateHistory(delta: delta) },
      onToggleMergedStream: { [weak self] in self?.toggleMergedStream() },
      onCopyAllStream: { [weak self] in self?.copyAllStreamText() },
      onClearStream: { [weak self] in self?.clearStream() },
      onRemoveStreamEntry: { [weak self] id in self?.removeStreamEntry(id: id) },
      onCopyPrimary: { [weak self] in _ = self?.copyPrimaryAction() },
      onTranslate: { [weak self] in _ = self?.handoffToTranslation() },
      onOpenSettings: { [weak self] in self?.openSettings() }
    )
  }

  private func closeWithoutRestoringFocus() {
    removeOutsideClickMonitors()
    guard let window else { return }
    CaptureChromeWindowRegistry.shared.unregister(window)
    window.delegate = nil
    window.orderOut(nil)
    self.window = nil
    model = nil
    previousApp = nil
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    guard let resizing = notification.object as? NSWindow, resizing === window else { return }
    userDidResizeInSession = true
    Self.storeSize(resizing.frame.size, showsImagePane: showsImagePane)
  }

  func windowWillClose(_ notification: Notification) {
    guard let closing = notification.object as? NSWindow, closing === window else { return }
    removeOutsideClickMonitors()
    let wasPinned = model?.isPinned ?? false
    model = nil
    window = nil
    let previous = previousApp
    previousApp = nil
    if !wasPinned, NSApp.isActive, let previous, !previous.isTerminated {
      previous.activate()
    }
  }

  private func screen(containing rect: CGRect) -> NSScreen? {
    let center = CGPoint(x: rect.midX, y: rect.midY)
    return NSScreen.screens.first { $0.frame.contains(center) }
      ?? NSScreen.screens.max { lhs, rhs in
        lhs.frame.intersection(rect).width * lhs.frame.intersection(rect).height
          < rhs.frame.intersection(rect).width * rhs.frame.intersection(rect).height
      }
  }

  private func openSettings() {
    if model?.isPinned != true {
      closeWithoutRestoringFocus()
    }
    AppStatusBarController.shared.openPreferencesWindow(tab: .capture, pane: "ocr")
  }
}

final class OCRResultCardWindow: NSPanel {
  var onCancel: (() -> Void)?
  var onCopyPrimary: (() -> Bool)?
  var onCopy: (() -> Bool)?
  var onTranslate: (() -> Bool)?
  var onTogglePin: (() -> Void)?
  var onResnip: (() -> Void)?
  var onRefreshLastRegion: (() -> Void)?
  var onNavigateHistory: ((Int) -> Void)?
  var onMergeLineBreaks: (() -> Void)?

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func cancelOperation(_ sender: Any?) {
    onCancel?()
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    let char = event.charactersIgnoringModifiers?.lowercased()

    if flags.isEmpty && event.keyCode == UInt16(kVK_Escape) {
      onCancel?()
      return true
    }

    if flags == [.command, .shift], char == "j" {
      onMergeLineBreaks?()
      return true
    }

    if flags == [.command, .shift], char == "r" {
      onRefreshLastRegion?()
      return true
    }

    guard flags == .command else { return super.performKeyEquivalent(with: event) }

    switch event.keyCode {
    case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
      if onCopyPrimary?() == true { return true }
    default:
      switch char {
      case "[":
        onNavigateHistory?(-1)
        return true
      case "]":
        onNavigateHistory?(1)
        return true
      case "c":
        if !hasTextSelection, onCopy?() == true { return true }
      case "t":
        if onTranslate?() == true { return true }
      case "w", "q":
        onCancel?()
        return true
      case "p":
        onTogglePin?()
        return true
      case "r":
        onResnip?()
        return true
      default:
        break
      }
    }
    return super.performKeyEquivalent(with: event)
  }

  private var hasTextSelection: Bool {
    guard let textView = firstResponder as? NSTextView else { return false }
    return textView.selectedRanges.contains { $0.rangeValue.length > 0 }
  }
}

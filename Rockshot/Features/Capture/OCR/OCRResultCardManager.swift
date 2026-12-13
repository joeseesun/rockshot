//
//  OCRResultCardManager.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit、SwiftUI、CaptureChromeWindowRegistry、OCRResultCardModel、OCRResultCardView、TranslationCardManager、AnnotateTextFont、ClipboardHelper、AppStatusBarController 与 ThemeManager
 * [OUTPUT]: 导出 OCRResultCardManager 与 OCRResultCardWindow（440pt Liquid Glass 非激活悬浮 OCR 结果窗：0ms 识别中骨架、未保存编辑防误丢、⌘↩ 复制/关闭、⌘T 原地接力翻译、⌘⇧J 合并换行、⌘P 钉住、⌘R 重截、设置直达 Capture → OCR）
 * [POS]: Features/Capture/OCR 的窗口生命周期管理器，与 TranslationCardManager 对齐视觉壳体并实现方案 A 原地无缝切换
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class OCRResultCardManager: NSObject, NSWindowDelegate {
  static let shared = OCRResultCardManager()

  static let cardWidth: CGFloat = TranslationCardManager.cardWidth
  static let cardWindowLevel = TranslationCardManager.cardWindowLevel
  private static let anchorGap: CGFloat = 12
  private static let screenMargin: CGFloat = 12
  private static let canvasHeight: CGFloat = 1400

  private var window: OCRResultCardWindow?
  private(set) var model: OCRResultCardModel?
  private var anchorRect: CGRect = .zero
  private var pendingHeight: CGFloat?
  private var previousApp: NSRunningApplication?
  private var outsideClickMonitors: [Any] = []
  private var resnipSavedPin: Bool?

  override private init() {
    super.init()
  }

  var isVisible: Bool {
    window?.isVisible == true
  }

  /// Opens the OCR result window immediately in its recognizing skeleton state so users get
  /// 0ms visual feedback while text extraction finishes in the background.
  @discardableResult
  func presentRecognizing(
    anchorRect: CGRect,
    sourceAppName: String? = nil
  ) -> OCRResultCardModel {
    let keepPinned = resnipSavedPin ?? (model?.isPinned == true)
    resnipSavedPin = nil

    let newModel = OCRResultCardModel(
      phase: .recognizing,
      isPinned: keepPinned,
      sourceAppName: sourceAppName
    )
    show(model: newModel, anchorRect: anchorRect)
    return newModel
  }

  func completeRecognition(
    for targetModel: OCRResultCardModel,
    text: String,
    autoCopied: Bool,
    structuredContent: OCRStructuredContent?,
    entities: [OCRActionableEntity]
  ) {
    guard model === targetModel else { return }
    targetModel.completeRecognition(
      text: text,
      autoCopied: autoCopied,
      structuredContent: structuredContent,
      entities: entities
    )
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
  /// Unpinned windows close immediately after copy; pinned windows stay open with inline feedback.
  @discardableResult
  func copyPrimaryAction() -> Bool {
    guard let model, model.phase == .ready else { return false }
    let text = model.effectiveText
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

    ClipboardHelper.copyText(text)
    QuickAccessSound.complete.play()
    model.markCopiedCurrentEdit(emitFeedback: model.isPinned)

    if !model.isPinned {
      dismiss()
    }
    return true
  }

  /// Copies full text when ⌘C is pressed without an active text selection.
  @discardableResult
  func copyFullWithoutClosing() -> Bool {
    guard let model, model.phase == .ready else { return false }
    let text = model.currentText
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }

    ClipboardHelper.copyText(text)
    QuickAccessSound.complete.play()
    model.markCopiedCurrentEdit(emitFeedback: model.isPinned)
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
    let currentTopLeft = window.map { CGPoint(x: $0.frame.minX, y: $0.frame.maxY) }
    let currentPinned = model.isPinned
    let currentSourceApp = model.sourceAppName

    closeWithoutRestoringFocus()
    TranslationCardManager.shared.present(
      sourceText: text,
      anchorRect: currentAnchor,
      sourceAppName: currentSourceApp,
      initialPinned: currentPinned,
      preferredTopLeft: currentTopLeft
    )
    return true
  }

  func togglePin() {
    guard let model else { return }
    model.isPinned.toggle()
    window?.level = Self.cardWindowLevel
    window?.hidesOnDeactivate = false
  }

  func triggerResnip() {
    guard resnipSavedPin == nil else { return }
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
    AnnotateTextFont.registerBundledFonts()
    closeWithoutRestoringFocus()
    self.model = model
    self.anchorRect = anchorRect

    let view = makeView(model: model)
    let initialHeight = max(148, NSHostingView(rootView: view).fittingSize.height)
    let hostingView = NSHostingView(rootView: view)
    hostingView.sizingOptions = []

    let canvasHeight = Self.canvasHeight
    let container = NSView(frame: CGRect(x: 0, y: 0, width: Self.cardWidth, height: initialHeight))
    container.autoresizingMask = [.width, .height]
    hostingView.frame = CGRect(x: 0, y: initialHeight - canvasHeight, width: Self.cardWidth, height: canvasHeight)
    hostingView.autoresizingMask = [.width, .minYMargin]
    container.addSubview(hostingView)

    let newWindow = OCRResultCardWindow(
      contentRect: frame(forHeight: initialHeight),
      styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
      backing: .buffered,
      defer: false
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
    newWindow.setFrame(frame(forHeight: initialHeight), display: false)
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
    newWindow.onCopyFull = { [weak self] in self?.copyFullWithoutClosing() ?? false }
    newWindow.onTranslate = { [weak self] in self?.handoffToTranslation() ?? false }
    newWindow.onTogglePin = { [weak self] in self?.togglePin() }
    newWindow.onResnip = { [weak self] in self?.triggerResnip() }
    newWindow.onMergeLineBreaks = { [weak model] in _ = model?.mergeLineBreaks() }

    let frontmost = NSWorkspace.shared.frontmostApplication
    if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
      previousApp = frontmost
    }
    newWindow.makeKeyAndOrderFront(nil)
    installOutsideClickMonitors()
  }

  private func makeView(model: OCRResultCardModel) -> OCRResultCardView {
    OCRResultCardView(
      model: model,
      onClose: { [weak self] in self?.dismiss() },
      onTogglePin: { [weak self] in self?.togglePin() },
      onResnip: { [weak self] in self?.triggerResnip() },
      onCopyPrimary: { [weak self] in _ = self?.copyPrimaryAction() },
      onTranslate: { [weak self] in _ = self?.handoffToTranslation() },
      onOpenSettings: { [weak self] in self?.openSettings() },
      onHeightChange: { [weak self] height in self?.updateHeight(height) }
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
    pendingHeight = nil
    previousApp = nil
  }

  private func updateHeight(_ height: CGFloat) {
    guard window != nil, height > 0 else { return }
    let isScheduled = pendingHeight != nil
    pendingHeight = height
    guard !isScheduled else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, let height = self.pendingHeight else { return }
      self.pendingHeight = nil
      self.applyHeight(height)
    }
  }

  private func applyHeight(_ height: CGFloat) {
    guard let window else { return }
    let current = window.frame
    if abs(current.height - height) > 0.5 {
      var newFrame = CGRect(x: current.minX, y: current.maxY - height, width: current.width, height: height)
      if let visible = screen(containing: current)?.visibleFrame, newFrame.minY < visible.minY + Self.screenMargin {
        newFrame.origin.y = visible.minY + Self.screenMargin
      }
      let animates = window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      NSAnimationContext.runAnimationGroup { context in
        context.duration = animates ? TranslationCardMotion.revealDuration : 0
        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
        context.allowsImplicitAnimation = animates
        if animates {
          window.animator().setFrame(newFrame, display: true)
        } else {
          window.setFrame(newFrame, display: true)
        }
      } completionHandler: { [weak window] in
        MainActor.assumeIsolated {
          if let window { Self.pinContentView(of: window) }
        }
      }
    }
    Self.pinContentView(of: window)
  }

  private static func pinContentView(of window: NSWindow) {
    if let contentView = window.contentView, contentView.frame.size != window.frame.size {
      contentView.frame = CGRect(origin: .zero, size: window.frame.size)
    }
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

  private func frame(forHeight height: CGFloat) -> CGRect {
    let size = CGSize(width: Self.cardWidth, height: height)
    let visible = (screen(containing: anchorRect) ?? NSScreen.main)?.visibleFrame
      ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let margin = Self.screenMargin
    let gap = Self.anchorGap

    var origin: CGPoint
    if anchorRect.maxX + gap + size.width <= visible.maxX - margin {
      origin = CGPoint(x: anchorRect.maxX + gap, y: anchorRect.maxY - size.height)
    } else if anchorRect.minX - gap - size.width >= visible.minX + margin {
      origin = CGPoint(x: anchorRect.minX - gap - size.width, y: anchorRect.maxY - size.height)
    } else {
      origin = CGPoint(x: anchorRect.midX - size.width / 2, y: anchorRect.minY - gap - size.height)
    }

    origin.x = min(max(origin.x, visible.minX + margin), visible.maxX - margin - size.width)
    origin.y = min(max(origin.y, visible.minY + margin), visible.maxY - margin - size.height)
    return CGRect(origin: origin, size: size)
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
  var onCopyFull: (() -> Bool)?
  var onTranslate: (() -> Bool)?
  var onTogglePin: (() -> Void)?
  var onResnip: (() -> Void)?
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

    guard flags == .command else { return super.performKeyEquivalent(with: event) }

    switch event.keyCode {
    case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
      if onCopyPrimary?() == true { return true }
    default:
      switch char {
      case "c":
        if !hasTextSelection, onCopyFull?() == true { return true }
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

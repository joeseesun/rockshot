//
//  TranslationCardManager.swift
//  Rockshot
//
/**
 * [INPUT]: depends on AppKit, SwiftUI, CaptureChromeWindowRegistry, TranslationCardModel, TranslationCardView, ScreenshotTranslationView, AnnotateTextFont, AppStatusBarController, and ThemeManager
 * [OUTPUT]: provides TranslationCardManager, TranslationCardPasteboard, and TranslationCardWindow (selection-aligned translated image or 440pt text NSPanel with click-outside dismiss, ⌘P pin, ⌘R re-snip, and ⌘⇧J line-break merge)
 * [POS]: window lifecycle manager for Features/Capture/Translation; single floating card entry point shared by ⇧⌘1 snip translate, QuickAccess card, Super Pin, and Clipboard Panel
 * [PROTOCOL]: Update this header on change, then check CLAUDE.md
 */

import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class TranslationCardManager: NSObject, NSWindowDelegate {
  static let shared = TranslationCardManager()

  static let cardWidth: CGFloat = 440
  /// Sits above pinned/focused AnnotateWindow (.floating + 1) so the card never gets buried.
  static let cardWindowLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
  private static let anchorGap: CGFloat = 12
  private static let screenMargin: CGFloat = 12
  private static let canvasHeight: CGFloat = 1400

  private var window: TranslationCardWindow?
  private(set) var model: TranslationCardModel?
  private var screenshot: ScreenshotTranslationModel?
  private var sourceImageForTextCard: (image: NSImage, atSelection: Bool)?
  private var isPinned: Bool { screenshot?.isPinned ?? model?.isPinned ?? false }
  private var anchorRect: CGRect = .zero
  private var preferredTopLeft: CGPoint?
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

  func present(
    sourceText: String,
    anchorRect: CGRect,
    sourceAppName: String? = nil,
    initialPinned: Bool? = nil,
    preferredTopLeft: CGPoint? = nil
  ) {
    let keepPinned = initialPinned ?? resnipSavedPin ?? isPinned
    resnipSavedPin = nil

    let newModel = TranslationCardModel(
      sourceText: sourceText,
      sourceAppName: sourceAppName,
      isPinned: keepPinned
    )
    newModel.start()
    show(model: newModel, anchorRect: anchorRect, preferredTopLeft: preferredTopLeft)
  }

  /// A single-image entry point for snipping, annotations, pins, and clipboard images.
  /// Only a screen snip has a 1:1 point-space rectangle to cover.
  func presentImage(
    _ image: NSImage,
    anchorRect: CGRect,
    sourceAppName: String? = nil,
    atSelection: Bool = false
  ) {
    let keepPinned = resnipSavedPin ?? isPinned
    resnipSavedPin = nil
    closeWithoutRestoringFocus()
    let session = ScreenshotTranslationModel(image: image, sourceAppName: sourceAppName, isPinned: keepPinned)
    screenshot = session
    let visible = (screen(containing: anchorRect) ?? NSScreen.main)?.visibleFrame
      ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let geometry = ScreenshotTranslationGeometry(
      image: image.size, anchor: anchorRect, visible: visible, atSelection: atSelection
    )
    let view = ScreenshotTranslationView(
      model: session,
      layout: geometry,
      onClose: { [weak self] in self?.dismiss() },
      onTogglePin: { [weak self] in self?.togglePin() },
      onResnip: { [weak self] in self?.triggerResnip() },
      onOpenSettings: { [weak self] in self?.openSettings() },
      onTextMode: { [weak self, weak session] in
        guard let self, let session, screenshot === session, !session.sourceText.isEmpty else { return }
        let retainedImage = session.original
        present(sourceText: session.sourceText, anchorRect: anchorRect, sourceAppName: session.sourceAppName)
        if let activeModel = self.model {
          attachSourceImage(retainedImage, atSelection: atSelection, to: activeModel)
        }
      },
      onCopyImage: { [weak self] in self?.copyTranslationAndClose() }
    )
    let hosting = NSHostingView(rootView: view)
    hosting.sizingOptions = []
    hosting.frame = CGRect(origin: .zero, size: geometry.frame.size)
    hosting.autoresizingMask = [.width, .height]
    showPanel(content: hosting, frame: geometry.frame)
    session.start()
  }

  /// Opens the translation card immediately in its OCR-recognizing skeleton state so
  /// users get 0ms visual feedback while text extraction finishes in the background.
  @discardableResult
  func presentRecognizing(
    anchorRect: CGRect,
    sourceAppName: String? = nil
  ) -> TranslationCardModel {
    let keepPinned = resnipSavedPin ?? isPinned
    resnipSavedPin = nil

    let newModel = TranslationCardModel(
      sourceText: "",
      sourceAppName: sourceAppName,
      isPinned: keepPinned,
      isRecognizingSource: true
    )
    show(model: newModel, anchorRect: anchorRect)
    return newModel
  }

  func attachSourceImage(_ image: NSImage, atSelection: Bool, to targetModel: TranslationCardModel) {
    guard model === targetModel else { return }
    sourceImageForTextCard = (image, atSelection)
    targetModel.canSwitchToImageMode = true
  }

  private func switchToImageMode() {
    guard let source = sourceImageForTextCard else { return }
    let appName = model?.sourceAppName
    let anchor = anchorRect
    presentImage(source.image, anchorRect: anchor, sourceAppName: appName, atSelection: source.atSelection)
  }

  func completeRecognition(for targetModel: TranslationCardModel, text: String) {
    guard model === targetModel else { return }
    targetModel.finishSourceRecognition(text: text)
  }

  func failRecognition(for targetModel: TranslationCardModel, message: String) {
    guard model === targetModel else { return }
    targetModel.failSourceRecognition(message: message)
  }

  func presentUnavailable(_ reason: TranslationUnavailableReason) {
    resnipSavedPin = nil
    let newModel = TranslationCardModel(
      sourceText: "",
      forcedUnavailableReason: reason
    )
    let pointer = NSEvent.mouseLocation
    show(model: newModel, anchorRect: CGRect(x: pointer.x, y: pointer.y, width: 1, height: 1))
  }

  func dismiss() {
    guard let window else { return }
    window.close()
  }

  private func copyResult() -> Bool {
    if let image = screenshot?.translated {
      ClipboardHelper.copyImage(image, format: .png)
      return true
    }
    guard let text = model?.translatedText, !text.isEmpty else { return false }
    TranslationCardPasteboard.copy(text)
    return true
  }

  @discardableResult
  func copyTranslationAndClose() -> Bool {
    guard copyResult() else { return false }
    QuickAccessSound.complete.play()
    dismiss()
    return true
  }

  func togglePin() {
    model?.isPinned.toggle()
    screenshot?.isPinned.toggle()
    window?.level = Self.cardWindowLevel
    window?.hidesOnDeactivate = false
  }

  func triggerResnip() {
    guard resnipSavedPin == nil else { return }
    resnipSavedPin = isPinned
    model?.speechPlayer.stop()
    removeOutsideClickMonitors()
    window?.orderOut(nil)
    AppStatusBarController.shared.triggerCaptureTranslate()
  }

  func cancelResnipIfNeeded() {
    guard resnipSavedPin != nil else { return }
    resnipSavedPin = nil
    if let window {
      window.makeKeyAndOrderFront(nil)
      installOutsideClickMonitors()
    }
  }

  private func installOutsideClickMonitors() {
    removeOutsideClickMonitors()
    let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    let localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      guard let self, self.window != nil,
            !self.isPinned, self.resnipSavedPin == nil else {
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
        guard let self, self.window != nil,
              !self.isPinned, self.resnipSavedPin == nil else {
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
      // SwiftUI Menu / Popover windows open at popUpMenu level or above.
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

  private func show(model: TranslationCardModel, anchorRect: CGRect, preferredTopLeft: CGPoint? = nil) {
    AnnotateTextFont.registerBundledFonts()
    closeWithoutRestoringFocus()
    self.model = model
    self.anchorRect = anchorRect
    self.preferredTopLeft = preferredTopLeft

    let view = makeView(model: model)
    let initialHeight = max(168, NSHostingView(rootView: view).fittingSize.height)
    let hostingView = NSHostingView(rootView: view)
    hostingView.sizingOptions = []

    let canvasHeight = Self.canvasHeight
    let container = NSView(frame: CGRect(x: 0, y: 0, width: Self.cardWidth, height: initialHeight))
    container.autoresizingMask = [.width, .height]
    hostingView.frame = CGRect(x: 0, y: initialHeight - canvasHeight, width: Self.cardWidth, height: canvasHeight)
    hostingView.autoresizingMask = [.width, .minYMargin]
    container.addSubview(hostingView)

    showPanel(content: container, frame: frame(forHeight: initialHeight))
  }

  private func showPanel(content container: NSView, frame: CGRect) {
    let newWindow = TranslationCardWindow(
      contentRect: frame,
      styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    newWindow.isFloatingPanel = true
    newWindow.becomesKeyOnlyIfNeeded = false
    newWindow.title = L10n.Translate.bobWindowTitle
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
    newWindow.onCopyAndClose = { [weak self] in self?.copyTranslationAndClose() ?? false }
    newWindow.onCopy = { [weak self] in self?.copyResult() ?? false }
    newWindow.onTogglePin = { [weak self] in
      self?.togglePin()
    }
    newWindow.onResnip = { [weak self] in
      self?.triggerResnip()
    }
    newWindow.onMergeLineBreaks = { [weak self] in
      _ = self?.model?.mergeLineBreaksAndRetranslate()
    }

    let frontmost = NSWorkspace.shared.frontmostApplication
    if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
      previousApp = frontmost
    }
    // Non-activating floating panel takes keyboard focus directly without calling
    // NSApp.activate, so background Annotate/Preferences windows never pop to the front
    // and async app-activation handoffs can never dismiss the card in a flash.
    newWindow.makeKeyAndOrderFront(nil)
    installOutsideClickMonitors()
  }

  private func makeView(model: TranslationCardModel) -> TranslationCardView {
    TranslationCardView(
      model: model,
      onClose: { [weak self] in self?.dismiss() },
      onTogglePin: { [weak self] in self?.togglePin() },
      onResnip: { [weak self] in self?.triggerResnip() },
      onImageMode: { [weak self] in self?.switchToImageMode() },
      onCopyAndClose: { [weak self] in self?.copyTranslationAndClose() },
      onOpenSettings: { [weak self] in self?.openSettings() },
      onHeightChange: { [weak self, weak model] height in
        guard let self, let model, self.model === model else { return }
        self.updateHeight(height)
      }
    )
  }

  private func closeWithoutRestoringFocus() {
    removeOutsideClickMonitors()
    sourceImageForTextCard = nil
    guard let window else { return }
    CaptureChromeWindowRegistry.shared.unregister(window)
    window.delegate = nil
    window.orderOut(nil)
    self.window = nil
    model?.cancel()
    model = nil
    screenshot?.cancel()
    screenshot = nil
    preferredTopLeft = nil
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
    let wasPinned = isPinned
    model?.cancel()
    model = nil
    screenshot?.cancel()
    screenshot = nil
    pendingHeight = nil
    window = nil
    let previous = previousApp
    previousApp = nil
    if !wasPinned, NSApp.isActive, let previous, !previous.isTerminated {
      previous.activate()
    }
  }

  private func frame(forHeight height: CGFloat) -> CGRect {
    let size = CGSize(width: Self.cardWidth, height: height)
    let referenceRect = preferredTopLeft.map { CGRect(x: $0.x, y: $0.y - 1, width: 1, height: 1) } ?? anchorRect
    let visible = (screen(containing: referenceRect) ?? NSScreen.main)?.visibleFrame
      ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let margin = Self.screenMargin
    let gap = Self.anchorGap

    var origin: CGPoint
    if let topLeft = preferredTopLeft {
      origin = CGPoint(x: topLeft.x, y: topLeft.y - size.height)
    } else if anchorRect.maxX + gap + size.width <= visible.maxX - margin {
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
    if !isPinned {
      closeWithoutRestoringFocus()
    }
    AppStatusBarController.shared.openPreferencesWindow(tab: .translate)
  }
}

enum TranslationCardPasteboard {
  @MainActor
  static func copy(_ text: String) {
    ClipboardHelper.copyText(text)
  }
}

final class TranslationCardWindow: NSPanel {
  var onCancel: (() -> Void)?
  var onCopyAndClose: (() -> Bool)?
  var onCopy: (() -> Bool)?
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

    if flags == [.command, .shift], char == "j" {
      onMergeLineBreaks?()
      return true
    }

    guard flags == .command else { return super.performKeyEquivalent(with: event) }

    switch event.keyCode {
    case UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter):
      if onCopyAndClose?() == true { return true }
    default:
      switch char {
      case "c":
        if !hasTextSelection, onCopy?() == true { return true }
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

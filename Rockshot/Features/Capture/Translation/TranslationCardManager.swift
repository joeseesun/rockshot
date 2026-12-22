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
import Combine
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
  private var comparisonShowsImagePane: Bool = true
  private var comparisonShowsOverlayImage: Bool = false
  private var isPinned: Bool { screenshot?.isPinned ?? model?.isPinned ?? false }
  private var anchorRect: CGRect = .zero
  private var preferredTopLeft: CGPoint?
  private var pendingHeight: CGFloat?
  private var pendingComparisonHeight: CGFloat?
  private var lastDesiredComparisonHeight: CGFloat?
  private var userDidResizeComparisonInSession = false
  private var previousApp: NSRunningApplication?
  private var outsideClickMonitors: [Any] = []
  private var resnipSavedPin: Bool?
  private var streamTranslationSyncCancellable: AnyCancellable?
  private var batchTranslationTasks: [UUID: Task<Void, Never>] = [:]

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
    preferredTopLeft: CGPoint? = nil,
    captureRect: CGRect? = nil,
    recordToSession: Bool = true
  ) {
    let keepPinned = initialPinned ?? resnipSavedPin ?? isPinned
    resnipSavedPin = nil

    if recordToSession {
      TextCaptureContinuousSession.translate.record(
        sourceText: sourceText,
        captureRect: captureRect,
        sourceAppName: sourceAppName,
        isPinned: keepPinned
      )
    }

    if keepPinned, isVisible, let existingModel = model {
      self.anchorRect = anchorRect
      if TextCaptureContinuousSession.translate.isStreamExpanded {
        ensurePendingStreamEntriesTranslated(existingModel: existingModel)
        return
      }
      existingModel.updateSourceText(sourceText)
      observeActiveTranslationSync(for: existingModel)
      return
    }

    let newModel = TranslationCardModel(
      sourceText: sourceText,
      sourceAppName: sourceAppName,
      isPinned: keepPinned
    )
    newModel.start()
    show(model: newModel, anchorRect: anchorRect, preferredTopLeft: preferredTopLeft)
    observeActiveTranslationSync(for: newModel)
  }

  /// Unified dual-pane screenshot comparison window: left collapsible image pane
  /// (Original / In-Place Translated Overlay) paired with right Bob-style text translator.
  @discardableResult
  func presentComparison(
    image: NSImage,
    sourceText: String? = nil,
    anchorRect: CGRect,
    sourceAppName: String? = nil,
    startsWithOverlayImage: Bool = false,
    initialPinned: Bool? = nil,
    preferredFrame: CGRect? = nil
  ) -> TranslationCardModel {
    AnnotateTextFont.registerBundledFonts()
    let keepPinned = initialPinned ?? resnipSavedPin ?? isPinned
    resnipSavedPin = nil

    if keepPinned, isVisible, let existingModel = model, sourceText == nil {
      self.anchorRect = anchorRect
      return existingModel
    }

    closeWithoutRestoringFocus()

    self.anchorRect = anchorRect
    self.comparisonShowsImagePane = startsWithOverlayImage ? true : OCRResultCardManager.storedShowsImagePane()
    self.comparisonShowsOverlayImage = startsWithOverlayImage
    self.userDidResizeComparisonInSession = false
    self.lastDesiredComparisonHeight = nil

    let textModel = TranslationCardModel(
      sourceText: sourceText ?? "",
      sourceAppName: sourceAppName,
      isPinned: keepPinned,
      isRecognizingSource: sourceText == nil
    )
    let overlaySession = ScreenshotTranslationModel(
      image: image,
      sourceAppName: sourceAppName,
      isPinned: keepPinned
    )
    self.model = textModel
    self.screenshot = overlaySession

    let visible = (screen(containing: anchorRect) ?? NSScreen.main)?.visibleFrame
      ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let frame: CGRect
    if let preferredFrame {
      let area = visible.insetBy(dx: 14, dy: 14)
      let minTarget = comparisonShowsImagePane ? OCRResultCardManager.minimumSize : OCRResultCardManager.compactMinimumSize
      let w = min(area.width, max(min(area.width, minTarget.width), preferredFrame.width))
      let h = min(area.height, max(min(area.height, minTarget.height), preferredFrame.height))
      let x = min(max(area.minX, preferredFrame.minX), area.maxX - w)
      let y = min(max(area.minY, preferredFrame.maxY - h), area.maxY - h)
      frame = CGRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded())
    } else {
      frame = Self.initialComparisonFrame(
        for: anchorRect,
        visible: visible,
        showsImagePane: comparisonShowsImagePane,
        sourceText: sourceText,
        imageSize: image.size
      )
    }

    let hosting = NSHostingView(rootView: makeComparisonView(textModel: textModel, overlayModel: overlaySession))
    hosting.sizingOptions = []
    hosting.frame = CGRect(origin: .zero, size: frame.size)
    hosting.autoresizingMask = [.width, .height]
    showPanel(content: hosting, frame: frame, resizable: true)

    if sourceText != nil {
      textModel.start()
    }
    observeActiveTranslationSync(for: textModel)
    if startsWithOverlayImage {
      overlaySession.start()
    }
    return textModel
  }

  /// A single-image entry point for snipping, annotations, pins, and clipboard images.
  /// Opens the unified comparison window with the left pane immediately rendering the
  /// translated image overlay while the right pane recognizes & translates text.
  func presentImage(
    _ image: NSImage,
    anchorRect: CGRect,
    sourceAppName: String? = nil,
    atSelection: Bool = false
  ) {
    let textModel = presentComparison(
      image: image,
      sourceText: nil,
      anchorRect: anchorRect,
      sourceAppName: sourceAppName,
      startsWithOverlayImage: true
    )
    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
      textModel.failSourceRecognition(message: L10n.OCR.noTextFound)
      return
    }
    Task { @MainActor [weak self, weak textModel] in
      guard let self, let textModel, self.model === textModel else { return }
      let request = OCRRequest(
        image: cgImage,
        preferredLanguageIdentifier: AppLanguageManager.shared.activeOCRLanguageIdentifier,
        contentType: .interfaceText
      )
      do {
        let recognized = try await OCRService.shared.recognize(request).text
          .trimmingCharacters(in: .whitespacesAndNewlines)
        guard self.model === textModel else { return }
        if recognized.isEmpty {
          textModel.failSourceRecognition(message: L10n.OCR.noTextFound)
        } else {
          TextCaptureContinuousSession.translate.record(
            sourceText: recognized,
            captureRect: anchorRect,
            sourceAppName: sourceAppName,
            isPinned: textModel.isPinned
          )
          self.completeRecognition(for: textModel, text: recognized)
        }
      } catch {
        guard self.model === textModel else { return }
        textModel.failSourceRecognition(message: L10n.OCR.noTextFound)
      }
    }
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
    if TextCaptureContinuousSession.translate.isStreamExpanded {
      ensurePendingStreamEntriesTranslated(existingModel: targetModel)
      return
    }
    targetModel.finishSourceRecognition(text: text)
    observeActiveTranslationSync(for: targetModel)
  }

  private func ensurePendingStreamEntriesTranslated(existingModel: TranslationCardModel?) {
    let session = TextCaptureContinuousSession.translate
    if let existingModel,
       let ready = existingModel.translatedText?.trimmingCharacters(in: .whitespacesAndNewlines),
       !ready.isEmpty {
      for entry in session.entries where entry.sourceText == existingModel.sourceText {
        let existing = (entry.translatedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if existing.isEmpty {
          session.updateEntry(id: entry.id, translatedText: ready)
        }
      }
    }
    for entry in session.entries {
      let existing = (entry.translatedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if existing.isEmpty, batchTranslationTasks[entry.id] == nil {
        translateStreamEntryInBackground(entry)
      }
    }
  }

  func presentBatchStream(
    entries: [TextCaptureStreamEntry],
    anchorRect: CGRect,
    sourceAppName: String? = nil
  ) {
    guard !entries.isEmpty else { return }
    TextCaptureContinuousSession.translate.recordBatch(entries)
    let keepPinned = resnipSavedPin ?? isPinned
    resnipSavedPin = nil
    let lastText = entries.last?.sourceText ?? ""
    if let existingModel = model, isVisible {
      self.anchorRect = anchorRect
      existingModel.updateSourceText(lastText)
      observeActiveTranslationSync(for: existingModel)
    } else {
      let newModel = TranslationCardModel(
        sourceText: lastText,
        sourceAppName: sourceAppName,
        isPinned: keepPinned
      )
      show(model: newModel, anchorRect: anchorRect)
      observeActiveTranslationSync(for: newModel)
    }
    for entry in entries {
      translateStreamEntryInBackground(entry)
    }
  }

  func navigateHistory(delta: Int) {
    let session = TextCaptureContinuousSession.translate
    let target = delta < 0 ? session.navigatePrevious() : session.navigateNext()
    guard let target, let model else { return }
    model.updateSourceText(target.sourceText)
    observeActiveTranslationSync(for: model)
  }

  func toggleMergedStream() {
    let session = TextCaptureContinuousSession.translate
    if session.isStreamExpanded {
      session.collapseStream()
    } else {
      session.expandMergedStream()
      ensurePendingStreamEntriesTranslated(existingModel: model)
    }
  }

  func copyAllStreamTranslations() {
    let session = TextCaptureContinuousSession.translate
    let combined = session.combinedTranslatedText()
    let payload = combined.isEmpty ? session.combinedSourceText() : combined
    guard !payload.isEmpty else { return }
    TranslationCardPasteboard.copy(payload)
    QuickAccessSound.complete.play()
  }

  func refreshLastRegion() {
    AppStatusBarController.shared.triggerRefreshLastTranslateRegion()
  }

  func clearStream() {
    cancelBatchTranslationTasks()
    TextCaptureContinuousSession.translate.clear()
    dismiss()
  }

  func removeStreamEntry(id: UUID) {
    batchTranslationTasks[id]?.cancel()
    batchTranslationTasks.removeValue(forKey: id)
    let remaining = TextCaptureContinuousSession.translate.removeEntry(id: id)
    guard let remaining else {
      dismiss()
      return
    }
    model?.updateSourceText(remaining.sourceText)
    if let model {
      observeActiveTranslationSync(for: model)
    }
  }

  private func observeActiveTranslationSync(for targetModel: TranslationCardModel) {
    streamTranslationSyncCancellable?.cancel()
    streamTranslationSyncCancellable = targetModel.$engineStates
      .sink { [weak targetModel] _ in
        guard let targetModel,
              let translated = targetModel.translatedText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !translated.isEmpty else {
          return
        }
        let session = TextCaptureContinuousSession.translate
        guard let active = session.activeEntry,
              active.sourceText == targetModel.sourceText else {
          return
        }
        if active.translatedText != translated {
          session.updateEntry(id: active.id, translatedText: translated)
        }
      }
  }

  private func translateStreamEntryInBackground(_ entry: TextCaptureStreamEntry) {
    batchTranslationTasks[entry.id]?.cancel()
    let resolver = TranslationEngineResolver()
    let selectedRemoteEngine: RemoteTranslationEngine = resolver.enabledSelections().lazy.compactMap { selection in
      if case .remote(let engine) = resolver.resolve(selection) {
        return engine
      }
      return nil
    }.first ?? .freeGoogle
    let targetLanguage = TranslationLanguage.resolveEffectiveTarget(
      for: entry.sourceText,
      sourceOverride: nil
    )

    batchTranslationTasks[entry.id] = Task { [weak self] in
      defer {
        Task { @MainActor [weak self] in
          self?.batchTranslationTasks.removeValue(forKey: entry.id)
        }
      }
      do {
        let translated = try await RemoteTranslationProvider(engine: selectedRemoteEngine).translate(
          entry.sourceText,
          to: targetLanguage,
          sourceAppName: entry.sourceAppName
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Task.isCancelled, !translated.isEmpty else { return }
        TextCaptureContinuousSession.translate.updateEntry(id: entry.id, translatedText: translated)
      } catch {
        guard !Task.isCancelled else { return }
        DiagnosticLogger.shared.logError(.ocr, error, "Stream batch translation failed")
      }
    }
  }

  private func cancelBatchTranslationTasks() {
    for task in batchTranslationTasks.values {
      task.cancel()
    }
    batchTranslationTasks.removeAll()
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
    let session = TextCaptureContinuousSession.translate
    if session.isStreamExpanded && session.entries.count >= 2 {
      let combined = session.combinedTranslatedText()
      let payload = combined.isEmpty ? session.combinedSourceText() : combined
      guard !payload.isEmpty else { return false }
      TranslationCardPasteboard.copy(payload)
      return true
    }
    if comparisonShowsOverlayImage, let image = screenshot?.translated, model?.translatedText == nil {
      ClipboardHelper.copyImage(image, format: .png)
      return true
    }
    if let text = model?.translatedText, !text.isEmpty {
      TranslationCardPasteboard.copy(text)
      return true
    }
    if let image = screenshot?.translated {
      ClipboardHelper.copyImage(image, format: .png)
      return true
    }
    return false
  }

  private func copyTranslatedOverlayImage() {
    guard let image = screenshot?.translated else { return }
    ClipboardHelper.copyImage(image, format: .png)
    QuickAccessSound.complete.play()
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
    AppIconManager.shared.recordSuperpower(.ocrOrTranslate)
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

  private func showPanel(content container: NSView, frame: CGRect, resizable: Bool = false) {
    let styleMask: NSWindow.StyleMask = resizable
      ? [.titled, .fullSizeContentView, .nonactivatingPanel, .resizable]
      : [.titled, .fullSizeContentView, .nonactivatingPanel]
    let newWindow = TranslationCardWindow(
      contentRect: frame,
      styleMask: styleMask,
      backing: .buffered,
      defer: false
    )
    if resizable {
      let minTarget = comparisonShowsImagePane ? OCRResultCardManager.minimumSize : OCRResultCardManager.compactMinimumSize
      newWindow.minSize = CGSize(
        width: min(minTarget.width, frame.width),
        height: min(minTarget.height, frame.height)
      )
    }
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
    newWindow.onRefreshLastRegion = { [weak self] in
      self?.refreshLastRegion()
    }
    newWindow.onNavigateHistory = { [weak self] delta in
      self?.navigateHistory(delta: delta)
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

  private func toggleComparisonImagePane() {
    guard let window, let textModel = model, let overlayModel = screenshot else { return }
    comparisonShowsImagePane.toggle()
    UserDefaults.standard.set(comparisonShowsImagePane, forKey: PreferencesKeys.comparisonWindowShowsImagePane)
    let minTarget = comparisonShowsImagePane ? OCRResultCardManager.minimumSize : OCRResultCardManager.compactMinimumSize
    window.minSize = minTarget

    let visible = (screen(containing: window.frame) ?? NSScreen.main)?.visibleFrame
      ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let area = visible.insetBy(dx: 14, dy: 14)
    let targetWidth: CGFloat
    let targetHeight: CGFloat
    let desiredHeight = lastDesiredComparisonHeight ?? window.frame.height
    if comparisonShowsImagePane {
      if let stored = Self.storedExpandedSize() {
        targetWidth = min(area.width, max(min(area.width, minTarget.width), stored.width))
      } else {
        targetWidth = min(area.width, max(760, min(1020, anchorRect.width + 420)))
      }
      let adapted = Self.clampedComparisonFrame(
        currentFrame: CGRect(x: window.frame.minX, y: window.frame.minY, width: targetWidth, height: window.frame.height),
        desiredContentHeight: desiredHeight,
        visibleFrame: visible,
        showsImagePane: true,
        imageAspectSize: overlayModel.original.size
      )
      targetHeight = adapted.height
    } else {
      targetWidth = min(area.width, Self.storedCompactWidth() ?? Self.cardWidth)
      let adapted = Self.clampedComparisonFrame(
        currentFrame: CGRect(x: window.frame.minX, y: window.frame.minY, width: targetWidth, height: window.frame.height),
        desiredContentHeight: desiredHeight,
        visibleFrame: visible,
        showsImagePane: false,
        imageAspectSize: nil
      )
      targetHeight = adapted.height
    }
    let newX = min(max(area.minX, window.frame.maxX - targetWidth), area.maxX - targetWidth)
    let newY = min(max(area.minY, window.frame.maxY - targetHeight), area.maxY - targetHeight)
    window.setFrame(
      CGRect(x: newX.rounded(), y: newY.rounded(), width: targetWidth.rounded(), height: targetHeight.rounded()),
      display: true,
      animate: true
    )

    let hosting = NSHostingView(rootView: makeComparisonView(textModel: textModel, overlayModel: overlayModel))
    hosting.sizingOptions = []
    hosting.frame = CGRect(origin: .zero, size: window.contentView?.bounds.size ?? window.frame.size)
    hosting.autoresizingMask = [.width, .height]
    if #available(macOS 26.0, *), let glass = window.contentView as? NSGlassEffectView {
      glass.contentView = hosting
    } else {
      window.contentView = hosting
    }
  }

  private func makeComparisonView(
    textModel: TranslationCardModel,
    overlayModel: ScreenshotTranslationModel
  ) -> TranslationComparisonView {
    TranslationComparisonView(
      textModel: textModel,
      overlayModel: overlayModel,
      showsImagePane: comparisonShowsImagePane,
      initialShowsOverlayImage: comparisonShowsOverlayImage,
      onToggleImagePane: { [weak self] in self?.toggleComparisonImagePane() },
      onShowsOverlayChanged: { [weak self] value in
        self?.comparisonShowsOverlayImage = value
      },
      onClose: { [weak self] in self?.dismiss() },
      onTogglePin: { [weak self] in self?.togglePin() },
      onResnip: { [weak self] in self?.triggerResnip() },
      onRefreshLastRegion: { [weak self] in self?.refreshLastRegion() },
      onNavigateHistory: { [weak self] delta in self?.navigateHistory(delta: delta) },
      onToggleMergedStream: { [weak self] in self?.toggleMergedStream() },
      onCopyAllStream: { [weak self] in self?.copyAllStreamTranslations() },
      onClearStream: { [weak self] in self?.clearStream() },
      onRemoveStreamEntry: { [weak self] id in self?.removeStreamEntry(id: id) },
      onCopyAndClose: { [weak self] in self?.copyTranslationAndClose() },
      onCopyTranslatedImage: { [weak self] in self?.copyTranslatedOverlayImage() },
      onOpenSettings: { [weak self] in self?.openSettings() },
      onDesiredWindowHeightChange: { [weak self, weak textModel] desiredHeight in
        guard let self, let textModel, self.model === textModel else { return }
        self.scheduleComparisonHeightAdaptation(desiredHeight)
      }
    )
  }

  private func makeView(model: TranslationCardModel) -> TranslationCardView {
    TranslationCardView(
      model: model,
      onClose: { [weak self] in self?.dismiss() },
      onTogglePin: { [weak self] in self?.togglePin() },
      onResnip: { [weak self] in self?.triggerResnip() },
      onRefreshLastRegion: { [weak self] in self?.refreshLastRegion() },
      onNavigateHistory: { [weak self] delta in self?.navigateHistory(delta: delta) },
      onToggleMergedStream: { [weak self] in self?.toggleMergedStream() },
      onCopyAllStream: { [weak self] in self?.copyAllStreamTranslations() },
      onClearStream: { [weak self] in self?.clearStream() },
      onRemoveStreamEntry: { [weak self] id in self?.removeStreamEntry(id: id) },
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
    streamTranslationSyncCancellable?.cancel()
    streamTranslationSyncCancellable = nil
    cancelBatchTranslationTasks()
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
    pendingComparisonHeight = nil
    lastDesiredComparisonHeight = nil
    userDidResizeComparisonInSession = false
    previousApp = nil
  }

  static func storedCompactWidth(defaults: UserDefaults = .standard) -> CGFloat? {
    let raw = defaults.double(forKey: PreferencesKeys.translationComparisonCompactWidth)
    guard raw.isFinite, raw >= OCRResultCardManager.compactMinimumSize.width else { return nil }
    return CGFloat(raw)
  }

  static func storedExpandedSize(defaults: UserDefaults = .standard) -> CGSize? {
    guard let values = defaults.array(forKey: PreferencesKeys.translationComparisonExpandedSize) as? [Double],
          values.count == 2 else { return nil }
    let w = values[0]
    let h = values[1]
    guard w.isFinite, h.isFinite, w >= OCRResultCardManager.minimumSize.width, h >= OCRResultCardManager.minimumSize.height else {
      return nil
    }
    return CGSize(width: w, height: h)
  }

  static func initialComparisonFrame(
    for anchor: CGRect,
    visible: CGRect,
    showsImagePane: Bool,
    sourceText: String?,
    imageSize: CGSize?,
    defaults: UserDefaults = .standard
  ) -> CGRect {
    let area = visible.insetBy(dx: 14, dy: 14)
    let minTarget = showsImagePane ? OCRResultCardManager.minimumSize : OCRResultCardManager.compactMinimumSize
    let width: CGFloat
    if showsImagePane {
      if let stored = storedExpandedSize(defaults: defaults) {
        width = min(area.width, max(min(area.width, minTarget.width), stored.width))
      } else {
        width = min(area.width, max(760, min(1020, anchor.width + 420)))
      }
    } else {
      let preferredW = storedCompactWidth(defaults: defaults) ?? cardWidth
      width = min(area.width, max(min(area.width, minTarget.width), preferredW))
    }

    let estimatedTextHeight: CGFloat
    if let sourceText, !sourceText.isEmpty {
      let lines = max(2, TranslationCardView.estimatedLineCount(sourceText))
      estimatedTextHeight = 250 + CGFloat(lines) * 22
    } else {
      estimatedTextHeight = max(280, min(460, anchor.height + 150))
    }

    let provisional = CGRect(
      x: (area.midX - width / 2).rounded(),
      y: (area.midY - estimatedTextHeight / 2).rounded(),
      width: width.rounded(),
      height: estimatedTextHeight.rounded()
    )
    let adapted = clampedComparisonFrame(
      currentFrame: provisional,
      desiredContentHeight: estimatedTextHeight,
      visibleFrame: visible,
      showsImagePane: showsImagePane,
      imageAspectSize: imageSize
    )
    return CGRect(
      x: (area.midX - adapted.width / 2).rounded(),
      y: (area.midY - adapted.height / 2).rounded(),
      width: adapted.width,
      height: adapted.height
    )
  }

  static func clampedComparisonFrame(
    currentFrame: CGRect,
    desiredContentHeight: CGFloat,
    visibleFrame: CGRect,
    showsImagePane: Bool,
    imageAspectSize: CGSize?
  ) -> CGRect {
    let area = visibleFrame.insetBy(dx: 14, dy: 14)
    let minTarget = showsImagePane ? OCRResultCardManager.minimumSize : OCRResultCardManager.compactMinimumSize
    let maxAutoHeight = min(area.height, max(minTarget.height, floor(area.height * 0.86)))

    let imagePaneComfortHeight: CGFloat
    if showsImagePane, let img = imageAspectSize, img.width > 0, img.height > 0 {
      let leftPaneWidth = max(320, currentFrame.width * 0.50)
      let fittedImageHeight = leftPaneWidth * (img.height / img.width)
      imagePaneComfortHeight = min(640, max(minTarget.height, ceil(fittedImageHeight + 145)))
    } else {
      imagePaneComfortHeight = showsImagePane ? minTarget.height : compactMinimumHeight
    }

    let rawDesired = showsImagePane ? max(desiredContentHeight, imagePaneComfortHeight) : desiredContentHeight
    let minBound = min(area.height, minTarget.height)
    let targetHeight = min(maxAutoHeight, max(minBound, ceil(rawDesired)))
    let targetWidth = min(area.width, max(min(area.width, minTarget.width), currentFrame.width))

    let newX = min(max(area.minX, currentFrame.minX), area.maxX - targetWidth)
    let newY = min(max(area.minY, currentFrame.maxY - targetHeight), area.maxY - targetHeight)
    return CGRect(
      x: newX.rounded(),
      y: newY.rounded(),
      width: targetWidth.rounded(),
      height: targetHeight.rounded()
    )
  }

  private static let compactMinimumHeight: CGFloat = 240

  private func scheduleComparisonHeightAdaptation(_ desiredHeight: CGFloat) {
    lastDesiredComparisonHeight = desiredHeight
    guard window != nil, screenshot != nil, !userDidResizeComparisonInSession, desiredHeight > 0 else { return }
    let isScheduled = pendingComparisonHeight != nil
    pendingComparisonHeight = desiredHeight
    guard !isScheduled else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, let height = self.pendingComparisonHeight else { return }
      self.pendingComparisonHeight = nil
      self.applyComparisonHeight(height)
    }
  }

  private func applyComparisonHeight(_ desiredHeight: CGFloat) {
    guard let window, let overlayModel = screenshot, !userDidResizeComparisonInSession else { return }
    let visible = (screen(containing: window.frame) ?? NSScreen.main)?.visibleFrame
      ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let newFrame = Self.clampedComparisonFrame(
      currentFrame: window.frame,
      desiredContentHeight: desiredHeight,
      visibleFrame: visible,
      showsImagePane: comparisonShowsImagePane,
      imageAspectSize: overlayModel.original.size
    )
    guard abs(newFrame.height - window.frame.height) >= 4 else { return }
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
    }
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    guard let resized = notification.object as? NSWindow,
          resized === window,
          screenshot != nil else { return }
    userDidResizeComparisonInSession = true
    if comparisonShowsImagePane {
      UserDefaults.standard.set(
        [Double(resized.frame.width.rounded()), Double(resized.frame.height.rounded())],
        forKey: PreferencesKeys.translationComparisonExpandedSize
      )
    } else {
      UserDefaults.standard.set(
        Double(resized.frame.width.rounded()),
        forKey: PreferencesKeys.translationComparisonCompactWidth
      )
    }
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
    streamTranslationSyncCancellable?.cancel()
    streamTranslationSyncCancellable = nil
    cancelBatchTranslationTasks()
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
      if onCopyAndClose?() == true { return true }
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

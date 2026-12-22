//
//  CaptureViewModel.swift
//  Rockshot
//
//  [INPUT]: ScreenCaptureManager、WindowListDisplaySnapshot、AreaSelectionController、CaptureChromeWindowRegistry、PostCaptureActionHandler、TranslationCardManager、OCRService、OCRAnalysisTranscript、OCRResultCardManager
//  [OUTPUT]: ImageFormatOption、VideoFormatOption、ScreenCaptureViewModel
//  [POS]: Features/Capture 的总编排器，协调区域/窗口/全屏/冻结/OCR/滚动截图与录屏入口，松手即时抓取无叠加层与无软件光标快照
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

// MARK: - Image Format Option

enum ImageFormatOption: String, CaseIterable {
  case png
  case jpeg
  case webp
  case heic
  case avif

  var format: ImageFormat {
    switch self {
    case .png: .png
    case .jpeg: .jpeg(quality: ImageEncoderSupport.configuredLossyQuality())
    case .webp: .webp
    case .heic: .heic(quality: ImageEncoderSupport.configuredLossyQuality())
    case .avif: .avif(quality: ImageEncoderSupport.configuredLossyQuality())
    }
  }

  var displayName: String {
    switch self {
    case .png: "PNG"
    case .jpeg: "JPEG"
    case .webp: "WebP"
    case .heic: "HEIC"
    case .avif: "AVIF"
    }
  }

  /// Whether this Mac can encode the format. AVIF needs a macOS release with
  /// an ImageIO AVIF encoder; older systems can only read it.
  var isEncoderAvailable: Bool { format.isEncoderAvailable }

  /// The saved screenshot format, or PNG when it is missing, unknown, or cannot
  /// be encoded on this Mac (for example AVIF from a config made on a newer macOS).
  static func resolved(rawValue: String?) -> ImageFormatOption {
    guard let rawValue, let option = ImageFormatOption(rawValue: rawValue), option.isEncoderAvailable else {
      return .png
    }
    return option
  }

  /// The user's screenshot format preference, resolved with `resolved(rawValue:)`.
  static var current: ImageFormatOption {
    resolved(rawValue: UserDefaults.standard.string(forKey: PreferencesKeys.screenshotFormat))
  }

  var utType: UTType {
    switch self {
    case .png: .png
    case .jpeg: .jpeg
    case .webp: .webP
    case .heic: .heic
    case .avif: .rockshotAVIF
    }
  }

  /// Types offered by image save panels: every format this Mac can encode.
  static var savePanelContentTypes: [UTType] {
    allCases.filter(\.isEncoderAvailable).map(\.utType)
  }
}

extension UTType {
  /// `public.avif`. The SDK has no `UTType.avif` constant; the system declares the type.
  static let rockshotAVIF = UTType(importedAs: ImageEncoderSupport.avifType)
}

// MARK: - ViewModel

@MainActor
final class ScreenCaptureViewModel: ObservableObject, KeyboardShortcutDelegate {
  @Published var hasPermission: Bool = false
  @Published var isCapturing: Bool = false
  @Published var saveDirectory: URL
  @Published var selectedFormat: ImageFormatOption {
    didSet {
      UserDefaults.standard.set(selectedFormat.rawValue, forKey: PreferencesKeys.screenshotFormat)
    }
  }

  @Published var lastCaptureResult: CaptureResult?
  @Published var shortcutsEnabled: Bool = false {
    didSet {
      if shortcutsEnabled {
        shortcutManager.enable()
      } else {
        shortcutManager.disable()
      }
    }
  }

  private let captureManager = ScreenCaptureManager.shared
  private let shortcutManager = KeyboardShortcutManager.shared
  private let quickAccessManager = QuickAccessManager.shared
  private let postCaptureHandler = PostCaptureActionHandler.shared
  private let fileAccessManager = SandboxFileAccessManager.shared
  private let tempCaptureManager = TempCaptureManager.shared
  private var isAreaSelectionActive = false
  /// True from OCR area selection (mouse-up) until text recognition finishes.
  private var isOCRProcessing = false
  /// The running OCR capture's slow notice, so a repeated shortcut reports the same state.
  private var ocrSlowNotice: OCRSlowRunNotice?
  private var activeAreaSelectionSessionID: UUID?
  private var activeSelectionShortcutAction: ShortcutAction?
  private var lazyAreaSnapshotTasks: [CGDirectDisplayID: Task<Void, Never>] = [:]
  private var lazyAreaSnapshotFailedDisplayIDs = Set<CGDirectDisplayID>()
  private var cancellables = Set<AnyCancellable>()

  // Shortcut bindings for UI
  @Published var fullscreenShortcut: ShortcutConfig
  @Published var areaShortcut: ShortcutConfig
  @Published var scrollingCaptureShortcut: ShortcutConfig
  @Published var recordingShortcut: ShortcutConfig
  @Published var pauseResumeRecordingShortcut: ShortcutConfig?
  @Published var togglePenRecordingShortcut: ShortcutConfig?
  @Published var restartRecordingShortcut: ShortcutConfig?
  @Published var deleteRecordingShortcut: ShortcutConfig?
  @Published var objectCutoutShortcut: ShortcutConfig

  init() {
    // Initialize format from saved preference
    selectedFormat = ImageFormatOption.current

    fileAccessManager.ensureExportLocationInitialized()
    saveDirectory = fileAccessManager.resolvedExportDirectoryURL()

    // Initialize shortcuts from manager
    fullscreenShortcut = KeyboardShortcutManager.shared.fullscreenShortcut
    areaShortcut = KeyboardShortcutManager.shared.areaShortcut
    scrollingCaptureShortcut = KeyboardShortcutManager.shared.scrollingCaptureShortcut
    recordingShortcut = KeyboardShortcutManager.shared.recordingShortcut
    pauseResumeRecordingShortcut = KeyboardShortcutManager.shared.shortcut(for: .pauseResumeRecording)
    togglePenRecordingShortcut = KeyboardShortcutManager.shared.shortcut(for: .togglePenRecording)
    restartRecordingShortcut = KeyboardShortcutManager.shared.shortcut(for: .restartRecording)
    deleteRecordingShortcut = KeyboardShortcutManager.shared.shortcut(for: .deleteRecording)
    objectCutoutShortcut = KeyboardShortcutManager.shared.objectCutoutShortcut

    // Set up shortcut delegate
    shortcutManager.delegate = self

    // Subscribe to capture completions for post-capture actions.
    // `ScreenCaptureManager` is `@MainActor` and always emits on the main thread; omitting
    // `.receive(on: DispatchQueue.main)` avoids queueing behind SwiftUI/AppKit redraws.
    captureManager.captureCompletedPublisher
      .sink { [weak self] event in
        guard let self else { return }
        let upgradedRouting: PostCaptureRouting = AreaSelectionController.shared.consumePinToScreenRequest() && event.routing == .standard
          ? .pinToScreen
          : event.routing
        Task { @MainActor in
          await self.postCaptureHandler.handleScreenshotCapture(url: event.url, routing: upgradedRouting)
        }
      }
      .store(in: &cancellables)

    captureManager.$hasPermission
      .receive(on: DispatchQueue.main)
      .sink { [weak self] hasPermission in
        self?.hasPermission = hasPermission
      }
      .store(in: &cancellables)

    // Sync permission state
    Task {
      await updatePermissionState()
    }
  }

  private var includesOwnAppInScreenshots: Bool {
    UserDefaults.standard.bool(forKey: PreferencesKeys.screenshotIncludeOwnApp)
  }

  private var showsCursorInScreenshots: Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.screenshotShowCursor) as? Bool ?? false
  }

  /// When enabled (default), area capture freezes the screen at shortcut time so transient
  /// menus, popovers, and hover UI are captured WYSIWYG. Users can also press `F` during
  /// selection to toggle between Frozen and Live at any time.
  private var freezesAreaCapture: Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.screenshotFreezeArea) as? Bool ?? true
  }

  private var isBackgroundCutoutAutoCropEnabled: Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.backgroundCutoutAutoCropEnabled) as? Bool ?? true
  }

  /// Always read format from UserDefaults to stay in sync with Settings @AppStorage
  private var resolvedFormat: ImageFormat {
    ImageFormatOption.current.format
  }

  private var preferredScreenshotOutputScaleFactor: CGFloat {
    // Let crop/composite use each display's native density. Mixed-DPI selections
    // still promote low-density slices to the highest native scale in the selection.
    1.0
  }

  private var includesOwnAppInRecordings: Bool {
    UserDefaults.standard.bool(forKey: PreferencesKeys.recordingIncludeOwnApp)
  }

  private var shouldHideOwnWindowsForRecordingToolbarFlow: Bool {
    !includesOwnAppInRecordings
  }

  // Two 60Hz frames (~33ms) give WindowServer time to composite the instant
  // non-animated orderOut before CGDisplayCreateImage reads the framebuffer.
  private let windowHideSettleDelay: TimeInterval = 2.0 / 60.0
  private let frozenSnapshotWindowHideSettleDelay: TimeInterval = 2.0 / 60.0

  @MainActor
  final class HiddenWindowSession {
    static var onPostSyntheticMouseEvent: ((NSEvent) -> Void)?

    private struct Entry {
      weak var window: NSWindow?
      let windowNumber: Int
      let orderIndex: Int
      let originalAnimationBehavior: NSWindow.AnimationBehavior
      let originalAlphaValue: CGFloat
    }

    private var entries: [Entry]
    private let keyWindowNumber: Int?
    private let mainWindowNumber: Int?
    private let shouldReactivateApp: Bool
    private var didRestore = false

    init(
      windows: [NSWindow] = [],
      keyWindow: NSWindow? = nil,
      mainWindow: NSWindow? = nil,
      shouldReactivateApp: Bool = false
    ) {
      entries = windows.enumerated().map { index, window in
        Entry(
          window: window,
          windowNumber: window.windowNumber,
          orderIndex: index,
          originalAnimationBehavior: window.animationBehavior,
          originalAlphaValue: window.alphaValue
        )
      }
      keyWindowNumber = keyWindow?.windowNumber
      mainWindowNumber = mainWindow?.windowNumber
      self.shouldReactivateApp = shouldReactivateApp
    }

    /// Hide captured windows without WindowServer's ~200ms fade-out animation so
    /// fast display snapshots never catch translucent mid-fade ghosts.
    func hideImmediately() {
      for entry in entries {
        guard let window = entry.window else { continue }
        window.animationBehavior = .none
        window.alphaValue = 0
        window.orderOut(nil)
      }
    }

    var didHideWindows: Bool {
      !entries.isEmpty
    }

    func restore() {
      guard !didRestore else { return }
      didRestore = true

      let liveEntries = entries.compactMap { entry -> (
        window: NSWindow,
        windowNumber: Int,
        orderIndex: Int,
        originalAnimationBehavior: NSWindow.AnimationBehavior,
        originalAlphaValue: CGFloat
      )? in
        guard let window = entry.window else { return nil }
        return (
          window,
          entry.windowNumber,
          entry.orderIndex,
          entry.originalAnimationBehavior,
          entry.originalAlphaValue
        )
      }
      guard !liveEntries.isEmpty else { return }

      for entry in liveEntries.sorted(by: { $0.orderIndex < $1.orderIndex }) {
        entry.window.alphaValue = entry.originalAlphaValue
        if !entry.window.isVisible {
          if shouldReactivateApp {
            entry.window.orderFront(nil)
          } else {
            // Rockshot was in the background before capture; restore visibility quietly
            // without yanking an old Annotate/Preferences window in front of other apps.
            entry.window.orderBack(nil)
          }
        }
        entry.window.animationBehavior = entry.originalAnimationBehavior
      }

      if shouldReactivateApp {
        let keyCandidate = liveEntries.first {
          $0.windowNumber == keyWindowNumber && $0.window.canBecomeKey
        } ?? liveEntries.first {
          $0.windowNumber == mainWindowNumber && $0.window.canBecomeKey
        } ?? liveEntries.last(where: { $0.window.canBecomeKey })

        if let keyCandidate {
          keyCandidate.window.makeKeyAndOrderFront(nil)
        }

        NSApp.activate(ignoringOtherApps: true)
      }

      // Force cursor tracking re-evaluation on restored windows.
      // orderFront does not trigger mouseEntered, so if the mouse is
      // already over a restored window, tracking areas won't fire and
      // the cursor may appear stuck or invisible.
      // Post a synthetic mouse-moved event to force macOS to
      // re-evaluate cursor rects immediately.
      DispatchQueue.main.async {
        let mouseLocation = NSEvent.mouseLocation
        if let syntheticEvent = NSEvent.mouseEvent(
          with: .mouseMoved,
          location: mouseLocation,
          modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime,
          windowNumber: 0,
          context: nil,
          eventNumber: 0,
          clickCount: 0,
          pressure: 0
        ) {
          NSApp.postEvent(syntheticEvent, atStart: false)
          Self.onPostSyntheticMouseEvent?(syntheticEvent)
        }
      }

      DiagnosticLogger.shared.log(.debug, .ui, "Hidden Rockshot windows restored", context: [
        "count": "\(liveEntries.count)",
      ])
    }
  }

  private func visibleNormalWindowIDsForExclusion() -> Set<CGWindowID> {
    Set(
      NSApp.windows.compactMap { window in
        guard window.isVisible,
              window.level == .normal,
              window.className != "NSStatusBarWindow",
              window.windowNumber > 0 else {
          return nil
        }
        return CGWindowID(window.windowNumber)
      }
    )
  }

  private func hideVisibleNormalWindowsIfNeeded(_ shouldHide: Bool) -> HiddenWindowSession {
    guard shouldHide else { return HiddenWindowSession() }

    let visibleNormalWindows = NSApp.windows.filter {
      $0.isVisible &&
        $0.level == .normal &&
        $0.className != "NSStatusBarWindow"
    }
    let session = HiddenWindowSession(
      windows: visibleNormalWindows,
      keyWindow: NSApp.keyWindow,
      mainWindow: NSApp.mainWindow,
      shouldReactivateApp: NSApp.isActive
    )
    guard !visibleNormalWindows.isEmpty else { return session }

    session.hideImmediately()
    DiagnosticLogger.shared.log(.debug, .ui, "Rockshot windows hidden for capture", context: [
      "count": "\(visibleNormalWindows.count)",
    ])
    return session
  }

  // MARK: - Quick Access Settings

  var quickAccessEnabled: Bool {
    get { quickAccessManager.isEnabled }
    set { quickAccessManager.isEnabled = newValue }
  }

  var quickAccessPosition: QuickAccessPosition {
    get { quickAccessManager.position }
    set { quickAccessManager.setPosition(newValue) }
  }

  var quickAccessAutoDismiss: Bool {
    get { quickAccessManager.autoDismissEnabled }
    set { quickAccessManager.autoDismissEnabled = newValue }
  }

  var quickAccessAutoDismissDelay: TimeInterval {
    get { quickAccessManager.autoDismissDelay }
    set { quickAccessManager.autoDismissDelay = newValue }
  }

  // MARK: - Shortcut Management

  func updateFullscreenShortcut(_ config: ShortcutConfig) {
    shortcutManager.setFullscreenShortcut(config)
    fullscreenShortcut = config
  }

  func updateAreaShortcut(_ config: ShortcutConfig) {
    shortcutManager.setAreaShortcut(config)
    areaShortcut = config
  }

  func updateRecordingShortcut(_ config: ShortcutConfig) {
    shortcutManager.setRecordingShortcut(config)
    recordingShortcut = config
  }

  func updatePauseResumeRecordingShortcut(_ config: ShortcutConfig?) {
    shortcutManager.setPauseResumeRecordingShortcut(config)
    pauseResumeRecordingShortcut = config
  }

  func updateScrollingCaptureShortcut(_ config: ShortcutConfig) {
    shortcutManager.setScrollingCaptureShortcut(config)
    scrollingCaptureShortcut = config
  }

  func updateObjectCutoutShortcut(_ config: ShortcutConfig) {
    shortcutManager.setObjectCutoutShortcut(config)
    objectCutoutShortcut = config
  }

  // MARK: - KeyboardShortcutDelegate

  func shortcutTriggered(_ action: ShortcutAction) {
    if SystemScreenshotConflictGuard.shared.blockIfConflicting(action: action) {
      return
    }
    // The ruler's opaque frozen overlay would sit on top of any other capture or recording.
    if action != .measureScreen, ScreenRulerController.shared.isActive {
      ScreenRulerController.shared.cancel()
    }
    if SmartElementCaptureController.shared.isActive {
      SmartElementCaptureController.shared.cancel()
      if action == .captureSmartElement {
        return
      }
    }
    if action != .pickColor, ColorPickerController.shared.isActive {
      ColorPickerController.shared.cancel()
    }
    if InlineAreaAnnotateCoordinator.shared.isActive {
      InlineAreaAnnotateCoordinator.shared.cancelActiveSession()
      if action == .captureAreaAnnotate {
        return
      }
    }
    if AreaSelectionController.shared.isPresenting {
      let previousAction = activeSelectionShortcutAction
      activeSelectionShortcutAction = nil
      AreaSelectionController.shared.cancelSelection()
      if previousAction == action {
        return
      }
    }
    activeSelectionShortcutAction = Self.presentsAreaSelectionOverlay(action) ? action : nil
    switch action {
    case .captureFullscreen:
      captureFullscreen()
    case .captureArea:
      captureArea()
    case .captureRepeatArea:
      captureRepeatArea()
    case .captureDelayed:
      captureDelayed()
    case .captureDelayedFullscreen:
      captureDelayedFullscreen()
    case .captureAreaAnnotate:
      captureAreaAnnotate()
    case .capturePin:
      capturePin()
    case .pinClipboard:
      pinClipboard()
    case .openBento:
      ComposerWindowController.shared.show(mode: .bento)
    case .captureApplication:
      captureApplication()
    case .captureActiveWindow:
      captureActiveWindow()
    case .captureScrolling:
      captureScrolling()
    case .captureOCR:
      captureOCR()
    case .captureTranslate:
      captureTranslate()
    case .translateSelection:
      translateSelection()
    case .captureSmartElement:
      SmartElementCaptureController.shared.startCapture()
    case .captureObjectCutout:
      captureObjectCutout()
    case .recordVideo:
      toggleRecordingFromShortcut(initialInteractionMode: .manualRegion)
    case .recordApplication:
      toggleRecordingFromShortcut(initialInteractionMode: .applicationWindow)
    case .pauseResumeRecording:
      togglePauseFromShortcut()
    case .togglePenRecording:
      togglePenRecordingFromShortcut()
    case .restartRecording:
      restartRecordingFromShortcut()
    case .deleteRecording:
      deleteRecordingFromShortcut()
    case .openAnnotate:
      AnnotateManager.shared.openEmptyAnnotation()
    case .openVideoEditor:
      VideoEditorManager.shared.openEmptyEditor()
    case .openCloudUploads:
      if CloudUploadHistoryWindowController.shared.toggleWindow() {
        NSApp.activate(ignoringOtherApps: true)
      }
    case .openShortcutList:
      ShortcutOverlayManager.shared.toggle()
    case .openHistory:
      ClipboardPanelController.shared.toggle(category: .captures)
    case .openClipboard:
      ClipboardPanelController.shared.handleShortcutTrigger()
    case .pickColor:
      pickColor()
    case .measureScreen:
      measureScreen()
    case .runAutomation(let id):
      runAutomation(id: id)
    }
  }

  private static func presentsAreaSelectionOverlay(_ action: ShortcutAction) -> Bool {
    switch action {
    case .captureArea, .captureDelayed, .capturePin, .captureApplication,
         .captureScrolling, .captureOCR, .captureTranslate, .captureObjectCutout,
         .recordVideo, .recordApplication:
      return true
    default:
      return false
    }
  }

  /// Freezes the displays and copies the hex value of the clicked pixel — no screenshot is
  /// saved. Triggering it again while the picker is open cancels it.
  func pickColor() {
    if ColorPickerController.shared.isActive {
      ColorPickerController.shared.cancel()
      return
    }
    guard hasPermission else {
      requestPermission()
      return
    }
    guard !isAreaSelectionActive, !ScreenRulerController.shared.isActive else {
      DiagnosticLogger.shared.log(.debug, .capture, "pickColor blocked: another capture tool is active")
      return
    }
    ColorPickerController.shared.start()
  }

  /// Freezes every display and opens the Screen Ruler. Return saves the display under the
  /// pointer with its measurements drawn on, through the regular screenshot pipeline.
  /// Triggering it again while the ruler is open cancels it.
  func measureScreen() {
    if ScreenRulerController.shared.isActive {
      ScreenRulerController.shared.cancel()
      return
    }
    guard hasPermission else {
      requestPermission()
      return
    }
    guard !isAreaSelectionActive, !isCapturing, !ColorPickerController.shared.isActive else {
      DiagnosticLogger.shared.log(.debug, .capture, "measureScreen blocked: another capture tool is active")
      return
    }
    let captureManager = captureManager
    let excludeDesktopIcons = DesktopIconManager.shared.isIconHidingEnabled
    let excludeDesktopWidgets = DesktopIconManager.shared.isWidgetHidingEnabled
    let excludeOwnApplication = !includesOwnAppInScreenshots
    let captureContext = CaptureContext.fromFrontmostApp()
    ScreenRulerController.shared.start(
      snapshots: {
        Array(try await captureManager.captureDisplaySnapshots(
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication
        ).values)
      },
      save: { [weak self] image, scale in
        Task { @MainActor [weak self] in
          await self?.saveMeasuredScreen(image, scale: scale, context: captureContext)
        }
      }
    )
  }

  private func saveMeasuredScreen(_ image: CGImage, scale: CGFloat, context: CaptureContext) async {
    guard
      let resolvedSaveDirectory = fileAccessManager.ensureExportDirectoryForOperation(
        promptMessage: L10n.Recording.chooseSaveLocationMessage
      )
    else {
      lastCaptureResult = .failure(.saveFailed(L10n.ScreenCapture.saveLocationPermissionRequired))
      return
    }
    saveDirectory = resolvedSaveDirectory
    let actualSaveDirectory = tempCaptureManager.resolveSaveDirectory(
      for: .screenshot,
      exportDirectory: resolvedSaveDirectory
    )
    let result = await captureManager.saveProcessedImage(
      image,
      to: actualSaveDirectory,
      format: resolvedFormat,
      scaleFactor: scale,
      context: context
    )
    lastCaptureResult = result
    switch result {
    case .success:
      SoundManager.playScreenshotCapture()
    case .failure(let error):
      AppToastManager.shared.show(
        message: error.localizedDescription,
        style: .error,
        position: .bottomCenter
      )
      QuickAccessSound.failed.play()
    }
  }

  func updatePermissionState() async {
    await captureManager.checkPermission()
    hasPermission = captureManager.hasPermission
  }

  func requestPermission() {
    Task {
      _ = await captureManager.requestPermission()
      await updatePermissionState()
    }
  }

  func openSettings() {
    captureManager.openScreenRecordingPreferences()
  }

  func captureFullscreen(routing: PostCaptureRouting = .standard) {
    Task {
      let targetDisplayID = ScreenUtility.activeDisplayID()

      guard
        let resolvedSaveDirectory = fileAccessManager.ensureExportDirectoryForOperation(
          promptMessage: L10n.Recording.chooseSaveLocationMessage
        )
      else {
        lastCaptureResult = .failure(.saveFailed(L10n.ScreenCapture.saveLocationPermissionRequired))
        DiagnosticLogger.shared.log(.error, .capture, "Fullscreen capture aborted: no save location")
        AutomationRunner.shared.abandon(routing: routing)
        return
      }
      saveDirectory = resolvedSaveDirectory

      let context = CaptureContext.fromFrontmostApp().withRouting(routing)
      isCapturing = true
      DiagnosticLogger.shared.log(.info, .capture, "Fullscreen capture flow started", context: [
        "displayID": "\(targetDisplayID)",
        "format": resolvedFormat.fileExtension,
      ])
      let excludeDesktopIcons = DesktopIconManager.shared.isIconHidingEnabled
      let excludeDesktopWidgets = DesktopIconManager.shared.isWidgetHidingEnabled
      let excludeOwnApplication = !includesOwnAppInScreenshots
      let canUseFastMultiDisplayPath = !showsCursorInScreenshots
        && !excludeDesktopIcons
        && !excludeDesktopWidgets
      let prefetchedContentTask = canUseFastMultiDisplayPath
        ? nil
        : captureManager.prefetchShareableContent(
          includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
        )
      await Task.yield()
      let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(excludeOwnApplication)

      // Resolve save directory based on auto-save toggle
      let actualSaveDirectory = tempCaptureManager.resolveSaveDirectory(
        for: .screenshot,
        exportDirectory: resolvedSaveDirectory,
        saveOverride: automationSaveOverride(for: routing)
      )

      if hiddenWindowSession.didHideWindows {
        try? await Task.sleep(nanoseconds: UInt64(windowHideSettleDelay * 1_000_000_000))
      }

      let result = await captureManager.captureAllDisplays(
        saveDirectory: actualSaveDirectory,
        format: resolvedFormat,
        showCursor: showsCursorInScreenshots,
        excludeDesktopIcons: excludeDesktopIcons,
        excludeDesktopWidgets: excludeDesktopWidgets,
        excludeOwnApplication: excludeOwnApplication,
        allowFastPathWhenOwnApplicationHidden: excludeOwnApplication,
        prefetchedContentTask: prefetchedContentTask,
        targetDisplayIDs: [targetDisplayID],
        context: context
      )

      isCapturing = false
      lastCaptureResult = result.primaryCaptureResult
      hiddenWindowSession.restore()

      if !result.savedURLs.isEmpty {
        SoundManager.playScreenshotCapture()
        await postCaptureHandler.handleScreenshotCaptures(urls: result.savedURLs, routing: routing)
      } else {
        AutomationRunner.shared.abandon(routing: routing)
      }
    }
  }

  func captureActiveWindow(routing: PostCaptureRouting = .standard) {
    Task {
      guard
        let resolvedSaveDirectory = fileAccessManager.ensureExportDirectoryForOperation(
          promptMessage: L10n.Recording.chooseSaveLocationMessage
        )
      else {
        lastCaptureResult = .failure(.saveFailed(L10n.ScreenCapture.saveLocationPermissionRequired))
        DiagnosticLogger.shared.log(.error, .capture, "Active window capture aborted: no save location")
        AutomationRunner.shared.abandon(routing: routing)
        return
      }
      saveDirectory = resolvedSaveDirectory

      isCapturing = true
      DiagnosticLogger.shared.log(.info, .capture, "Active window capture flow started", context: [
        "format": resolvedFormat.fileExtension,
      ])

      let prefetchedContentTask = captureManager.prefetchShareableContent(includeDesktopWindows: false)
      guard let target = await ActiveWindowResolver.resolveActiveWindowTarget(
        prefetchedContentTask: prefetchedContentTask
      ) else {
        isCapturing = false
        lastCaptureResult = .failure(.captureFailed(L10n.ScreenCapture.failedToCropCapturedImage))
        DiagnosticLogger.shared.log(.error, .capture, "Active window capture failed: no resolvable window")
        AutomationRunner.shared.abandon(routing: routing)
        return
      }

      let actualSaveDirectory = tempCaptureManager.resolveSaveDirectory(
        for: .screenshot,
        exportDirectory: resolvedSaveDirectory,
        saveOverride: automationSaveOverride(for: routing)
      )

      let context = CaptureContext.fromPID(target.ownerPID, windowTitle: target.title).withRouting(routing)
      let result = await captureManager.captureWindow(
        target: target,
        saveDirectory: actualSaveDirectory,
        format: resolvedFormat,
        showCursor: showsCursorInScreenshots,
        excludeDesktopIcons: DesktopIconManager.shared.isIconHidingEnabled,
        excludeDesktopWidgets: DesktopIconManager.shared.isWidgetHidingEnabled,
        excludeOwnApplication: false,
        prefetchedContentTask: prefetchedContentTask,
        context: context
      )

      isCapturing = false
      lastCaptureResult = result

      if case .success = result {
        SoundManager.playScreenshotCapture()
      } else {
        AutomationRunner.shared.abandon(routing: routing)
      }
    }
  }

  /// The Save choice of the automation behind `routing`, or `nil` for the
  /// after-capture Save preference.
  private func automationSaveOverride(for routing: PostCaptureRouting) -> Bool? {
    return AutomationRunner.shared.saveToExportOverride(for: routing)
  }

  /// Hotkey trigger. Rejections stay silent (logged by the launcher) so a
  /// shortcut pressed mid-capture never shows a toast.
  func runAutomation(id: UUID) {
    Task {
      _ = await AutomationLauncher.shared.launch(.id(id), invocation: .hotkey)
    }
  }

  func captureArea(routing: PostCaptureRouting = .standard) {
    if routing == .standard,
       !DatabaseManager.isRunningUnderXCTest,
       AreaSelectionStyleOption.current() == .floating {
      startInlineAreaAnnotateCapture()
      return
    }
    startAreaCapture(initialInteractionMode: .manualRegion, routing: routing)
  }

  private func beginInlineRecordingHandoff(
    selectedRect: CGRect,
    outputMode: RecordingOutputMode,
    autoStart: Bool,
    hiddenWindowSession: HiddenWindowSession
  ) {
    isAreaSelectionActive = false
    UserDefaults.standard.set(outputMode.rawValue, forKey: PreferencesKeys.recordingOutputMode)
    RecordingCoordinator.shared.showToolbar(
      for: selectedRect,
      captureMode: .area,
      preferredOutputMode: outputMode,
      autoStart: autoStart,
      forceIncludeOwnApp: includesOwnAppInScreenshots || includesOwnAppInRecordings,
      onSessionEnded: {
        hiddenWindowSession.restore()
      }
    )
  }

  func captureApplication(routing: PostCaptureRouting = .standard) {
    startAreaCapture(initialInteractionMode: .applicationWindow, routing: routing)
  }

  func captureAreaAnnotate() {
    startInlineAreaAnnotateCapture()
  }

  /// Selects any region or window and pins it directly onto the desktop as a Super Pin.
  func capturePin() {
    captureArea(routing: .pinToScreen)
  }

  /// Floats the current clipboard image, color code, or text snippet onto the desktop as a Super Pin.
  func pinClipboard() {
    Task { @MainActor in
      _ = await ClipboardPinService.shared.pinFromClipboard()
    }
  }

  /// Self-timer area capture: count down (Preferences › Capture › Delayed
  /// capture), then select an area on a frozen snapshot taken when the
  /// countdown ends, so menus and hover states opened meanwhile are kept.
  func captureDelayed() {
    startDelayedCapture(target: .area)
  }

  /// Self-timer fullscreen capture: the same countdown, then a fullscreen
  /// screenshot of the display the pointer is on. The HUD never takes focus,
  /// so menus and hover states opened during the countdown stay open and are
  /// included in the screenshot.
  func captureDelayedFullscreen() {
    startDelayedCapture(target: .fullscreen)
  }

  private func startDelayedCapture(target: CaptureDelayTarget) {
    guard !isAreaSelectionActive else {
      DiagnosticLogger.shared.log(
        .debug,
        .capture,
        "captureDelayed blocked: area selection active",
        context: ["target": target.logName]
      )
      return
    }
    CaptureDelayCountdownController.shared.start(
      seconds: CaptureDelayOption.current().seconds,
      captureName: target.logName,
      detail: target.hudDetail
    ) { [weak self] in
      switch target {
      case .area:
        self?.startAreaCapture(initialInteractionMode: .manualRegion, forceFrozenSelection: true)
      case .fullscreen:
        self?.captureFullscreen()
      }
    }
  }


  /// Re-capture the most recently selected area screenshot rect without
  /// re-entering selection mode. Never opens the selection flow: when no
  /// previous area is stored (or it is no longer visible on any display), the
  /// user is asked to capture an area first — via a native notification,
  /// falling back to an in-app toast when notifications are unavailable.
  func captureRepeatArea() {
    // Prevent repeat capture while a selection overlay is active
    if isAreaSelectionActive {
      DiagnosticLogger.shared.log(.debug, .capture, "captureRepeatArea blocked: already active")
      return
    }

    guard let lastRect = ScreenshotLastAreaStore.load() else {
      // No previous area stored — repeat must never enter the selection flow.
      // Prefer a native notification; fall back to an in-app toast when
      // notifications are unavailable or denied (mirrors OCRResultNotifier).
      DiagnosticLogger.shared.log(.info, .capture, "Repeat area capture skipped: no stored area")
      Task { @MainActor in
        let delivered = await SystemNotificationService.shared.post(
          title: L10n.Actions.captureRepeatArea,
          body: L10n.ScreenCapture.repeatAreaNoPreviousSelection
        )
        if !delivered {
          AppToastManager.shared.show(
            message: L10n.ScreenCapture.repeatAreaNoPreviousSelection,
            style: .warning
          )
        }
      }
      return
    }

    guard
      let resolvedSaveDirectory = fileAccessManager.ensureExportDirectoryForOperation(
        promptMessage: L10n.Recording.chooseSaveLocationMessage
      )
    else {
      lastCaptureResult = .failure(.saveFailed(L10n.ScreenCapture.saveLocationPermissionRequired))
      return
    }
    saveDirectory = resolvedSaveDirectory

    let captureContext = CaptureContext.fromFrontmostApp()
    let showCursor = showsCursorInScreenshots
    let excludeDesktopIcons = DesktopIconManager.shared.isIconHidingEnabled
    let excludeDesktopWidgets = DesktopIconManager.shared.isWidgetHidingEnabled
    let excludeOwnApplication = !includesOwnAppInScreenshots
    let prefetchedContentTask = captureManager.prefetchShareableContent(
      includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
    )
    let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(excludeOwnApplication)

    DiagnosticLogger.shared.log(.info, .capture, "Repeat area capture started", context: [
      "rect": "\(Int(lastRect.width))x\(Int(lastRect.height))",
    ])

    Task { @MainActor in
      defer { hiddenWindowSession.restore() }
      self.isCapturing = true
      await Task.yield()

      let actualSaveDirectory = self.tempCaptureManager.resolveSaveDirectory(
        for: .screenshot,
        exportDirectory: resolvedSaveDirectory
      )

      let result = await self.captureManager.captureArea(
        rect: lastRect,
        saveDirectory: actualSaveDirectory,
        format: self.resolvedFormat,
        showCursor: showCursor,
        excludeDesktopIcons: excludeDesktopIcons,
        excludeDesktopWidgets: excludeDesktopWidgets,
        excludeOwnApplication: excludeOwnApplication,
        prefetchedContentTask: prefetchedContentTask,
        context: captureContext
      )

      self.isCapturing = false
      self.lastCaptureResult = result
      if case .success = result {
        SoundManager.playScreenshotCapture()
      }
    }
  }

  /// - Parameter forceFrozenSelection: select against a frozen snapshot even when
  ///   the Freeze screen preference is off (used by delayed capture).
  private func startAreaCapture(
    initialInteractionMode: AreaSelectionInteractionMode,
    forceFrozenSelection: Bool = false,
    routing: PostCaptureRouting = .standard
  ) {
    // Prevent multiple area captures - only one at a time
    if isAreaSelectionActive {
      DiagnosticLogger.shared.log(.debug, .capture, "captureArea blocked: already active")
      AutomationRunner.shared.abandon(routing: routing)
      return
    }

    guard
      let resolvedSaveDirectory = fileAccessManager.ensureExportDirectoryForOperation(
        promptMessage: L10n.Recording.chooseSaveLocationMessage
      )
    else {
      lastCaptureResult = .failure(.saveFailed(L10n.ScreenCapture.saveLocationPermissionRequired))
      AutomationRunner.shared.abandon(routing: routing)
      return
    }
    saveDirectory = resolvedSaveDirectory

    let captureContext = CaptureContext.fromFrontmostApp().withRouting(routing)
    // Set flag BEFORE delay to close the race window
    isAreaSelectionActive = true
    DiagnosticLogger.shared.log(.info, .capture, "Area capture flow started", context: [
      "format": resolvedFormat.fileExtension,
      "initialMode": initialInteractionMode == .applicationWindow ? "application" : "manual",
    ])
    let targetDisplayID = ScreenUtility.activeDisplayID()
    let showCursor = showsCursorInScreenshots
    let excludeDesktopIcons = DesktopIconManager.shared.isIconHidingEnabled
    let excludeDesktopWidgets = DesktopIconManager.shared.isWidgetHidingEnabled
    let excludeOwnApplication = !includesOwnAppInScreenshots
    let freezesSelection = forceFrozenSelection || freezesAreaCapture

    // Fast-path WYSIWYG freeze at t=0ms: grab ONLY the active display synchronously before
    // hiding windows or hopping queues, excluding Rockshot's own normal windows by ID instead of
    // waiting 33ms for orderOut. Secondary displays snapshot in parallel off-main right away so
    // dual-monitor 4K setups present in single-display latency (~20-45ms vs 200-340ms).
    if freezesSelection, !showCursor, !excludeDesktopIcons, !excludeDesktopWidgets,
       let activeScreen = NSScreen.screens.first(where: { $0.displayID == targetDisplayID }) {
      let snapshotStartedAt = Date()
      var excludedWindowIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()
      if excludeOwnApplication {
        excludedWindowIDs.formUnion(visibleNormalWindowIDsForExclusion())
      }
      if let activeSnapshot = captureManager.captureFastDisplaySnapshotOffMain(
        displayID: targetDisplayID,
        screenFrame: activeScreen.frame,
        backingScaleFactor: activeScreen.backingScaleFactor,
        colorSpaceName: captureManager.preferredCaptureColorSpaceName(for: activeScreen),
        excludedWindowIDs: excludedWindowIDs
      ) {
        let frozenSession = FrozenAreaCaptureSession.fromSnapshot(activeSnapshot)
        let snapshotDurationMs = Int(Date().timeIntervalSince(snapshotStartedAt) * 1000)
        DiagnosticLogger.shared.log(
          .info,
          .capture,
          "Frozen area snapshot prepared",
          context: [
            "displayID": "\(targetDisplayID)",
            "displayCount": "1",
            "duration_ms": "\(snapshotDurationMs)",
            "mode": "coregraphics-sync",
          ]
        )
        let immediateMenuBarPopoverCaptures = WindowSelectionQueryService.captureImmediateMenuBarPopoverCaptures(
          excludeOwnApplication: excludeOwnApplication,
          existingDisplaySnapshots: [targetDisplayID: activeSnapshot.image]
        )
        let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(excludeOwnApplication)
        startInteractiveAreaSelection(
          initialFrozenSession: frozenSession,
          saveDirectory: resolvedSaveDirectory,
          prefetchedContentTask: nil,
          showCursor: false,
          excludeDesktopIcons: false,
          excludeDesktopWidgets: false,
          excludeOwnApplication: excludeOwnApplication,
          immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures,
          initialInteractionMode: initialInteractionMode,
          hiddenWindowSession: hiddenWindowSession,
          context: captureContext
        )
        if let sessionID = activeAreaSelectionSessionID {
          startSecondaryFrozenSnapshots(
            excludingDisplayID: targetDisplayID,
            excludedWindowIDs: excludedWindowIDs,
            frozenSession: frozenSession,
            sessionID: sessionID
          )
        }
        return
      }
    }

    // Capture visible menu-bar popovers synchronously before any overlay or hide runs so
    // both Frozen (window click) and Live (region + window) captures keep them reliably.
    let immediateMenuBarPopoverCaptures = WindowSelectionQueryService.captureImmediateMenuBarPopoverCaptures(
      excludeOwnApplication: excludeOwnApplication
    )
    let prefetchedContentTask = captureManager.prefetchShareableContent(
      includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
    )
    let shouldHideOwnWindows = excludeOwnApplication

    // Hide only normal-level app windows (not overlay panels) to avoid hiding pooled overlay windows
    let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(shouldHideOwnWindows)

    // Live mode: skip the initial frozen snapshot so on-screen content keeps playing during
    // selection; the user can still press `F` mid-session to freeze the live frame on demand.
    if !freezesSelection {
      startInteractiveAreaSelection(
        initialFrozenSession: nil,
        saveDirectory: resolvedSaveDirectory,
        prefetchedContentTask: prefetchedContentTask,
        showCursor: showCursor,
        excludeDesktopIcons: excludeDesktopIcons,
        excludeDesktopWidgets: excludeDesktopWidgets,
        excludeOwnApplication: excludeOwnApplication,
        immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures,
        initialInteractionMode: initialInteractionMode,
        hiddenWindowSession: hiddenWindowSession,
        context: captureContext
      )
      return
    }

    // Give WindowServer enough time to fully remove hidden app windows before
    // the frozen backdrop is prepared.
    let snapshotDelay = hiddenWindowSession.didHideWindows ? frozenSnapshotWindowHideSettleDelay : 0

    // Resolve NSScreen data on main thread (AppKit requirement), then pass as
    // value types across the thread boundary for off-main CGDisplayCreateImage.
    // Eligibility mirrors captureFastDisplaySnapshot guards for these call-site args;
    // the own-application guard always passes because own windows were hidden above.
    // Both call sites are on the main thread, so NSScreen access stays safe.
    let makeFastSnapshotTask: () -> Task<FrozenDisplaySnapshot?, Never>? = {
      guard !showCursor && !excludeDesktopIcons && !excludeDesktopWidgets,
            let screen = NSScreen.screens.first(where: { $0.displayID == targetDisplayID })
      else { return nil }
      let screenFrame = screen.frame
      let backingScaleFactor = screen.backingScaleFactor
      let colorSpaceName = self.captureManager.preferredCaptureColorSpaceName(for: screen)
      let captureManager = self.captureManager
      let excludedWindowIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()
      // Task.detached ensures CGDisplayCreateImage runs on the cooperative thread
      // pool, freeing the main thread.
      return Task.detached {
        captureManager.captureFastDisplaySnapshotOffMain(
          displayID: targetDisplayID,
          screenFrame: screenFrame,
          backingScaleFactor: backingScaleFactor,
          colorSpaceName: colorSpaceName,
          excludedWindowIDs: excludedWindowIDs
        )
      }
    }
    // Only pre-start the task when no windows were hidden: when they were, the
    // off-main snapshot must wait out the settle delay or it can pick up
    // Rockshot's own just-hidden windows.
    let fastSnapshotTask = hiddenWindowSession.didHideWindows ? nil : makeFastSnapshotTask()

    DispatchQueue.main.asyncAfter(deadline: .now() + snapshotDelay) { [weak self] in
      guard let self else {
        DiagnosticLogger.shared.log(.warning, .capture, "captureArea: self deallocated")
        hiddenWindowSession.restore()
        AreaSelectionController.shared.cancelSelection()
        return
      }

      Task { @MainActor in
        let frozenSession: FrozenAreaCaptureSession
        do {
          self.isCapturing = true
          let snapshotStartedAt = Date()
          let captureMode: String
          if let fastSnapshotTask = fastSnapshotTask ?? makeFastSnapshotTask(),
             let fastSnapshot = await fastSnapshotTask.value
          {
            frozenSession = FrozenAreaCaptureSession.fromSnapshot(fastSnapshot)
            captureMode = "coregraphics-offmain"
          } else {
            let shareableContentTask = prefetchedContentTask ?? self.captureManager.prefetchShareableContent(
              includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
            )
            frozenSession = try await FrozenAreaCaptureSession.prepare(
              displayIDs: [targetDisplayID],
              showCursor: showCursor,
              excludeDesktopIcons: excludeDesktopIcons,
              excludeDesktopWidgets: excludeDesktopWidgets,
              excludeOwnApplication: excludeOwnApplication,
              prefetchedContentTask: shareableContentTask
            )
            captureMode = "screencapturekit"
          }
          let snapshotDurationMs = Int(Date().timeIntervalSince(snapshotStartedAt) * 1000)
          DiagnosticLogger.shared.log(
            .info,
            .capture,
            "Frozen area snapshot prepared",
            context: [
              "displayID": "\(targetDisplayID)",
              "duration_ms": "\(snapshotDurationMs)",
              "mode": captureMode,
            ]
          )
          self.isCapturing = false
        } catch let error as CaptureError {
          self.isCapturing = false
          self.isAreaSelectionActive = false
          self.lastCaptureResult = .failure(error)
          hiddenWindowSession.restore()
          DiagnosticLogger.shared.log(
            .error,
            .capture,
            "Frozen area capture setup failed: \(error.localizedDescription)"
          )
          AutomationRunner.shared.abandon(routing: routing)
          return
        } catch {
          self.isCapturing = false
          self.isAreaSelectionActive = false
          self.lastCaptureResult = .failure(.captureFailed(error.localizedDescription))
          hiddenWindowSession.restore()
          DiagnosticLogger.shared.log(
            .error,
            .capture,
            "Frozen area capture setup failed: \(error.localizedDescription)"
          )
          AutomationRunner.shared.abandon(routing: routing)
          return
        }
        self.startInteractiveAreaSelection(
          initialFrozenSession: frozenSession,
          saveDirectory: resolvedSaveDirectory,
          prefetchedContentTask: prefetchedContentTask,
          showCursor: showCursor,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication,
          immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures,
          initialInteractionMode: initialInteractionMode,
          hiddenWindowSession: hiddenWindowSession,
          context: captureContext
        )
      }
    }
  }

  private func startInlineAreaAnnotateCapture() {
    if isAreaSelectionActive {
      DiagnosticLogger.shared.log(.debug, .capture, "captureAreaAnnotate blocked: already active")
      return
    }

    guard
      let resolvedSaveDirectory = fileAccessManager.ensureExportDirectoryForOperation(
        promptMessage: L10n.Recording.chooseSaveLocationMessage
      )
    else {
      lastCaptureResult = .failure(.saveFailed(L10n.ScreenCapture.saveLocationPermissionRequired))
      return
    }
    saveDirectory = resolvedSaveDirectory

    let captureContext = CaptureContext.fromFrontmostApp()
    isAreaSelectionActive = true
    DiagnosticLogger.shared.log(.info, .capture, "Inline area annotate flow started", context: [
      "format": resolvedFormat.fileExtension,
    ])

    let targetDisplayID = ScreenUtility.activeDisplayID()
    let showCursor = showsCursorInScreenshots
    let excludeDesktopIcons = DesktopIconManager.shared.isIconHidingEnabled
    let excludeDesktopWidgets = DesktopIconManager.shared.isWidgetHidingEnabled
    let excludeOwnApplication = !includesOwnAppInScreenshots

    // Fast-path WYSIWYG freeze at t=0ms for the common single-display case: grab the display
    // synchronously excluding Rockshot's own windows by ID instead of hiding + asyncAfter + Task
    // + TaskGroup, and start SCK shareable-content prefetch only after the overlay is on screen.
    let allScreens = NSScreen.screens
    if !showCursor, !excludeDesktopIcons, !excludeDesktopWidgets,
       allScreens.count == 1,
       let activeScreen = allScreens.first(where: { $0.displayID == targetDisplayID }) ?? allScreens.first,
       let activeDisplayID = activeScreen.displayID {
      let snapshotStartedAt = Date()
      var excludedWindowIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()
      if excludeOwnApplication {
        excludedWindowIDs.formUnion(visibleNormalWindowIDsForExclusion())
      }
      if let activeSnapshot = captureManager.captureFastDisplaySnapshotOffMain(
        displayID: activeDisplayID,
        screenFrame: activeScreen.frame,
        backingScaleFactor: activeScreen.backingScaleFactor,
        colorSpaceName: captureManager.preferredCaptureColorSpaceName(for: activeScreen),
        excludedWindowIDs: excludedWindowIDs
      ) {
        let frozenSession = FrozenAreaCaptureSession.fromSnapshot(activeSnapshot)
        let snapshotDurationMs = Int(Date().timeIntervalSince(snapshotStartedAt) * 1000)
        DiagnosticLogger.shared.log(
          .info,
          .capture,
          "Inline area annotate snapshots prepared",
          context: [
            "displayCount": "1",
            "duration_ms": "\(snapshotDurationMs)",
            "mode": "coregraphics-sync",
          ]
        )
        let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(excludeOwnApplication)
        let autoDetectWindow = UserDefaults.standard.object(forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor) as? Bool ?? true
        let initialWindowSnapshot = autoDetectWindow
          ? WindowSelectionQueryService.prepareImmediateSnapshot(excludeOwnApplication: excludeOwnApplication)
          : nil
        let actualSaveDirectory = tempCaptureManager.resolveSaveDirectory(
          for: .screenshot,
          exportDirectory: resolvedSaveDirectory
        )
        InlineAreaAnnotateCoordinator.shared.start(
          screens: [activeScreen],
          primaryDisplayID: activeDisplayID,
          backdrops: frozenSession.backdrops,
          frozenSession: frozenSession,
          saveDirectory: actualSaveDirectory,
          outputFormat: resolvedFormat,
          context: captureContext,
          prefetchedContentTask: nil,
          initialWindowSnapshot: initialWindowSnapshot,
          excludeOwnApplication: excludeOwnApplication,
          onStartScrollingCapture: { [weak self] selectedRect in
            guard let self else {
              hiddenWindowSession.restore()
              return
            }
            self.isAreaSelectionActive = false
            ScrollingCaptureCoordinator.shared.beginSession(
              rect: selectedRect,
              saveDirectory: actualSaveDirectory,
              format: self.resolvedFormat,
              prefetchedContentTask: nil,
              autoStart: true,
              onSessionEnded: {
                hiddenWindowSession.restore()
              }
            )
          },
          onStartRecording: { [weak self] selectedRect, outputMode, autoStart in
            guard let self else {
              hiddenWindowSession.restore()
              return
            }
            self.beginInlineRecordingHandoff(
              selectedRect: selectedRect,
              outputMode: outputMode,
              autoStart: autoStart,
              hiddenWindowSession: hiddenWindowSession
            )
          }
        ) { [weak self] result in
          guard let self else {
            hiddenWindowSession.restore()
            return
          }
          isAreaSelectionActive = false
          lastCaptureResult = result
          hiddenWindowSession.restore()
          if case .failure(let error) = result {
            DiagnosticLogger.shared.log(.info, .capture, "Inline area annotate ended", context: [
              "result": error.localizedDescription,
            ])
          }
        }
        return
      }
    }

    let prefetchedContentTask = captureManager.prefetchShareableContent(
      includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
    )
    let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(excludeOwnApplication)
    let snapshotDelay = hiddenWindowSession.didHideWindows ? frozenSnapshotWindowHideSettleDelay : 0

    DispatchQueue.main.asyncAfter(deadline: .now() + snapshotDelay) { [weak self] in
      guard let self else {
        hiddenWindowSession.restore()
        return
      }

      Task { @MainActor in
        let frozenSession: FrozenAreaCaptureSession
        do {
          self.isCapturing = true
          let snapshotStartedAt = Date()
          let preparedSession = try await self.prepareInlineAreaAnnotateFrozenSession(
            showCursor: showCursor,
            excludeDesktopIcons: excludeDesktopIcons,
            excludeDesktopWidgets: excludeDesktopWidgets,
            excludeOwnApplication: excludeOwnApplication,
            prefetchedContentTask: prefetchedContentTask
          )
          frozenSession = preparedSession.session
          let snapshotDurationMs = Int(Date().timeIntervalSince(snapshotStartedAt) * 1000)
          DiagnosticLogger.shared.log(
            .info,
            .capture,
            "Inline area annotate snapshots prepared",
            context: [
              "displayCount": "\(frozenSession.displayIDs.count)",
              "duration_ms": "\(snapshotDurationMs)",
              "mode": preparedSession.mode,
            ]
          )
          self.isCapturing = false
        } catch let error as CaptureError {
          self.isCapturing = false
          self.isAreaSelectionActive = false
          self.lastCaptureResult = .failure(error)
          hiddenWindowSession.restore()
          DiagnosticLogger.shared.log(
            .error,
            .capture,
            "Inline area annotate setup failed: \(error.localizedDescription)"
          )
          return
        } catch {
          self.isCapturing = false
          self.isAreaSelectionActive = false
          self.lastCaptureResult = .failure(.captureFailed(error.localizedDescription))
          hiddenWindowSession.restore()
          DiagnosticLogger.shared.log(
            .error,
            .capture,
            "Inline area annotate setup failed: \(error.localizedDescription)"
          )
          return
        }

        let snapshotDisplayIDs = frozenSession.displayIDs
        let screens = NSScreen.screens.filter { screen in
          guard let displayID = screen.displayID else { return false }
          return snapshotDisplayIDs.contains(displayID)
        }
        let primaryDisplayID = snapshotDisplayIDs.contains(targetDisplayID)
          ? targetDisplayID
          : screens.compactMap(\.displayID).first ?? targetDisplayID
        guard !screens.isEmpty else {
          self.isAreaSelectionActive = false
          self.lastCaptureResult = .failure(.noDisplayFound)
          hiddenWindowSession.restore()
          frozenSession.invalidate()
          return
        }

        let autoDetectWindow = UserDefaults.standard.object(forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor) as? Bool ?? true
        let initialWindowSnapshot = autoDetectWindow
          ? WindowSelectionQueryService.prepareImmediateSnapshot(excludeOwnApplication: excludeOwnApplication)
          : nil
        let actualSaveDirectory = self.tempCaptureManager.resolveSaveDirectory(
          for: .screenshot,
          exportDirectory: resolvedSaveDirectory
        )
        InlineAreaAnnotateCoordinator.shared.start(
          screens: screens,
          primaryDisplayID: primaryDisplayID,
          backdrops: frozenSession.backdrops,
          frozenSession: frozenSession,
          saveDirectory: actualSaveDirectory,
          outputFormat: self.resolvedFormat,
          context: captureContext,
          prefetchedContentTask: prefetchedContentTask,
          initialWindowSnapshot: initialWindowSnapshot,
          excludeOwnApplication: excludeOwnApplication,
          onStartScrollingCapture: { [weak self] selectedRect in
            guard let self else {
              hiddenWindowSession.restore()
              return
            }
            self.isAreaSelectionActive = false
            ScrollingCaptureCoordinator.shared.beginSession(
              rect: selectedRect,
              saveDirectory: actualSaveDirectory,
              format: self.resolvedFormat,
              prefetchedContentTask: prefetchedContentTask,
              autoStart: true,
              onSessionEnded: {
                hiddenWindowSession.restore()
              }
            )
          },
          onStartRecording: { [weak self] selectedRect, outputMode, autoStart in
            guard let self else {
              hiddenWindowSession.restore()
              return
            }
            self.beginInlineRecordingHandoff(
              selectedRect: selectedRect,
              outputMode: outputMode,
              autoStart: autoStart,
              hiddenWindowSession: hiddenWindowSession
            )
          }
        ) { [weak self] result in
          guard let self else {
            hiddenWindowSession.restore()
            return
          }
          isAreaSelectionActive = false
          lastCaptureResult = result
          hiddenWindowSession.restore()
          if case .failure(let error) = result {
            DiagnosticLogger.shared.log(.info, .capture, "Inline area annotate ended", context: [
              "result": error.localizedDescription,
            ])
          }
        }
      }
    }
  }

  private func prepareInlineAreaAnnotateFrozenSession(
    showCursor: Bool,
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    excludeOwnApplication: Bool,
    prefetchedContentTask: ShareableContentPrefetchTask?
  ) async throws -> (session: FrozenAreaCaptureSession, mode: String) {
    // Own normal windows are already hidden by the caller, so CoreGraphics can be
    // used even when the user excludes Rockshot from screenshots (same as fullscreen).
    let canUseFastPath = !showCursor
      && !excludeDesktopIcons
      && !excludeDesktopWidgets
    if canUseFastPath {
      // Resolve NSScreen data on main thread (AppKit requirement), then run
      // CGDisplayCreateImage concurrently off-main for all displays.
      let captureManager = captureManager
      let screens = NSScreen.screens
      let screenInputs: [(displayID: CGDirectDisplayID, screenFrame: CGRect, backingScaleFactor: CGFloat, colorSpaceName: CFString?)] =
        screens.compactMap { screen in
          guard let displayID = screen.displayID else { return nil }
          return (
            displayID,
            screen.frame,
            screen.backingScaleFactor,
            captureManager.preferredCaptureColorSpaceName(for: screen)
          )
        }
      let excludedWindowIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()
      let snapshots = await withTaskGroup(of: FrozenDisplaySnapshot?.self) { group in
        for input in screenInputs {
          group.addTask {
            captureManager.captureFastDisplaySnapshotOffMain(
              displayID: input.displayID,
              screenFrame: input.screenFrame,
              backingScaleFactor: input.backingScaleFactor,
              colorSpaceName: input.colorSpaceName,
              excludedWindowIDs: excludedWindowIDs
            )
          }
        }
        var results: [FrozenDisplaySnapshot] = []
        for await snapshot in group {
          if let snapshot { results.append(snapshot) }
        }
        return results
      }
      if !snapshots.isEmpty, snapshots.count == NSScreen.screens.count {
        return (FrozenAreaCaptureSession.fromSnapshots(snapshots), "coregraphics-all")
      }
    }

    let shareableContentTask = prefetchedContentTask ?? captureManager.prefetchShareableContent(
      includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
    )
    let session = try await FrozenAreaCaptureSession.prepare(
      displayIDs: nil,
      showCursor: showCursor,
      excludeDesktopIcons: excludeDesktopIcons,
      excludeDesktopWidgets: excludeDesktopWidgets,
      excludeOwnApplication: excludeOwnApplication,
      prefetchedContentTask: shareableContentTask
    )
    return (session, "screencapturekit-all")
  }

  @MainActor
  private final class AreaCaptureSessionState {
    var frozenSession: FrozenAreaCaptureSession?

    init(frozenSession: FrozenAreaCaptureSession?) {
      self.frozenSession = frozenSession
    }

    var isFrozen: Bool {
      frozenSession != nil
    }
  }

  /// Unified area-selection session supporting both Frozen (WYSIWYG default) and Live modes,
  /// plus instant mid-session `F` toggling between them without tearing down the overlay.
  private func startInteractiveAreaSelection(
    initialFrozenSession: FrozenAreaCaptureSession?,
    saveDirectory resolvedSaveDirectory: URL,
    prefetchedContentTask: ShareableContentPrefetchTask?,
    showCursor: Bool,
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    excludeOwnApplication: Bool,
    immediateMenuBarPopoverCaptures: [ImmediateMenuBarPopoverCapture],
    initialInteractionMode: AreaSelectionInteractionMode = .manualRegion,
    hiddenWindowSession: HiddenWindowSession,
    context: CaptureContext = .empty
  ) {
    cancelLazyAreaSnapshotTasks()
    let sessionID = UUID()
    activeAreaSelectionSessionID = sessionID
    let sessionState = AreaCaptureSessionState(frozenSession: initialFrozenSession)

    // Always keep `dismissesAfterSelection: false` so live sessions (including sessions that
    // unfroze mid-capture via `F`) secure synchronous mouse-up snapshots before dismissing.
    AreaSelectionController.shared.startSelection(
      mode: .screenshot,
      backdrops: initialFrozenSession?.backdrops ?? [:],
      applicationConfiguration: AreaSelectionApplicationConfiguration(
        prefetchedContentTask: prefetchedContentTask,
        excludeOwnApplication: excludeOwnApplication,
        immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures
      ),
      initialInteractionMode: initialInteractionMode,
      dismissesAfterSelection: false,
      onDisplayActivationRequested: { [weak self] displayID in
        guard let self, let frozenSession = sessionState.frozenSession else { return }
        self.prepareLazyFrozenDisplay(
          displayID,
          sessionID: sessionID,
          frozenSession: frozenSession,
          prefetchedContentTask: prefetchedContentTask,
          showCursor: showCursor,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication
        )
      },
      onTransitionRecapture: { [weak self] in
        guard let self, let frozenSession = sessionState.frozenSession else { return }
        self.refreshFrozenDisplaysAfterTransition(
          sessionID: sessionID,
          frozenSession: frozenSession,
          showCursor: showCursor,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication
        )
      },
      isFrozen: sessionState.isFrozen,
      onFreezeToggleRequested: { [weak self] wantsFrozen in
        self?.handleMidSessionFreezeToggle(
          wantsFrozen: wantsFrozen,
          sessionID: sessionID,
          sessionState: sessionState,
          showCursor: showCursor,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication
        )
      },
      allowsRepeatAreaCompletion: true
    ) { [weak self] selection in
      guard let self else {
        DiagnosticLogger.shared.log(.warning, .capture, "captureArea completion: self deallocated")
        sessionState.frozenSession?.invalidate()
        hiddenWindowSession.restore()
        return
      }
      defer {
        self.isAreaSelectionActive = false
      }

      guard let selection else {
        cancelLazyAreaSnapshotTasks()
        sessionState.frozenSession?.invalidate()
        sessionState.frozenSession = nil
        hiddenWindowSession.restore()
        AnnotateManager.shared.discardStandbyController()
        DiagnosticLogger.shared.log(.info, .capture, "Area capture cancelled by user")
        AutomationRunner.shared.abandon(routing: context.postCaptureRouting)
        lastCaptureResult = .failure(.cancelled)
        return
      }

      // Remember the manual area selection for instant repeat capture
      if case .rect(let rect) = selection.target {
        ScreenshotLastAreaStore.save(rect)
      }

      let selectionContext: CaptureContext = switch selection.target {
      case .window(let target):
        CaptureContext.fromPID(target.ownerPID, windowTitle: target.title)
          .withRouting(context.postCaptureRouting)
      case .rect, .display:
        context
      }

      let activeRetainedPopovers = AreaSelectionController.shared.retainedMenuBarPopoverCapturesForSession

      if let frozenSession = sessionState.frozenSession {
        // Kick off single-display frozen crop off-main immediately before tearing down the
        // selection overlay so cropping overlaps with WindowServer orderOut instead of stalling
        // behind an extra `Task.yield()` + SwiftUI `isCapturing` re-render pass.
        let eagerSingleDisplayCropTask: Task<FrozenAreaCropResult, Error>?
        let eagerCropStartedAt = Date()
        if case .rect = selection.target,
           !selection.spansMultipleDisplays,
           frozenSession.containsSnapshot(for: selection.displayID) {
          let snapshotsByID = frozenSession.allSnapshots()
          let outputScaleFactor = self.preferredScreenshotOutputScaleFactor
          eagerSingleDisplayCropTask = Task.detached(priority: .userInitiated) {
            try FrozenAreaCaptureSession.cropImage(
              snapshots: snapshotsByID,
              for: selection,
              minimumOutputScaleFactor: outputScaleFactor
            )
          }
        } else if case .display = selection.target,
                  !selection.spansMultipleDisplays,
                  frozenSession.containsSnapshot(for: selection.displayID) {
          let snapshotsByID = frozenSession.allSnapshots()
          let outputScaleFactor = self.preferredScreenshotOutputScaleFactor
          eagerSingleDisplayCropTask = Task.detached(priority: .userInitiated) {
            try FrozenAreaCaptureSession.cropImage(
              snapshots: snapshotsByID,
              for: selection,
              minimumOutputScaleFactor: outputScaleFactor
            )
          }
        } else {
          eagerSingleDisplayCropTask = nil
        }

        // Frozen pixels are already locked; dismiss overlay immediately.
        AreaSelectionController.shared.cancelSelection()
        cancelLazyAreaSnapshotTasks(clearFailures: false)

        Task { @MainActor in
          defer {
            self.lazyAreaSnapshotFailedDisplayIDs.removeAll()
            hiddenWindowSession.restore()
          }
          self.isCapturing = true

          let actualSaveDirectory = self.tempCaptureManager.resolveSaveDirectory(
            for: .screenshot,
            exportDirectory: resolvedSaveDirectory,
            saveOverride: self.automationSaveOverride(for: selectionContext.postCaptureRouting)
          )

          switch selection.target {
          case .rect, .display:
            DiagnosticLogger.shared.log(
              .info,
              .capture,
              "Area selected from frozen snapshot",
              context: ["rect": "\(Int(selection.rect.width))x\(Int(selection.rect.height))"]
            )

            if selection.spansMultipleDisplays || frozenSession.containsSnapshot(for: selection.displayID) {
              do {
                let cropStartedAt = eagerSingleDisplayCropTask != nil ? eagerCropStartedAt : Date()
                let cropResult: FrozenAreaCropResult
                if let eagerSingleDisplayCropTask {
                  cropResult = try await eagerSingleDisplayCropTask.value
                } else {
                  if selection.spansMultipleDisplays {
                    try await self.ensureFrozenSnapshots(
                      for: selection.displayIDs,
                      frozenSession: frozenSession,
                      prefetchedContentTask: prefetchedContentTask,
                      showCursor: showCursor,
                      excludeDesktopIcons: excludeDesktopIcons,
                      excludeDesktopWidgets: excludeDesktopWidgets,
                      excludeOwnApplication: excludeOwnApplication
                    )
                  }
                  let snapshotsByID = frozenSession.allSnapshots()
                  let outputScaleFactor = self.preferredScreenshotOutputScaleFactor
                  if selection.spansMultipleDisplays {
                    cropResult = try await Task.detached(priority: .userInitiated) {
                      try FrozenAreaCaptureSession.cropCompositeImage(
                        snapshots: snapshotsByID,
                        for: selection,
                        minimumOutputScaleFactor: outputScaleFactor
                      )
                    }.value
                  } else {
                    cropResult = try await Task.detached(priority: .userInitiated) {
                      try FrozenAreaCaptureSession.cropImage(
                        snapshots: snapshotsByID,
                        for: selection,
                        minimumOutputScaleFactor: outputScaleFactor
                      )
                    }.value
                  }
                }
                // Release ~20-57 MB of full-display frozen CGImages immediately after crop,
                // before PNG encoding and disk I/O run.
                frozenSession.invalidate()
                DiagnosticLogger.shared.log(
                  .debug,
                  .capture,
                  "Frozen area crop completed",
                  context: [
                    "duration_ms": "\(Int(Date().timeIntervalSince(cropStartedAt) * 1000))",
                    "mode": selection.spansMultipleDisplays ? "composite" : "single",
                    "width": "\(cropResult.image.width)",
                    "height": "\(cropResult.image.height)",
                  ]
                )
                let result = await self.captureManager.saveProcessedImage(
                  cropResult.image,
                  to: actualSaveDirectory,
                  format: self.resolvedFormat,
                  scaleFactor: cropResult.scaleFactor,
                  context: selectionContext
                )

                self.isCapturing = false
                self.lastCaptureResult = result
                if case .failure = self.lastCaptureResult { AutomationRunner.shared.abandon(routing: selectionContext.postCaptureRouting) }

                if case .success = result {
                  SoundManager.playScreenshotCapture()
                }
              } catch let error as CaptureError {
                frozenSession.invalidate()
                self.isCapturing = false
                self.lastCaptureResult = .failure(error)
                if case .failure = self.lastCaptureResult { AutomationRunner.shared.abandon(routing: selectionContext.postCaptureRouting) }
                DiagnosticLogger.shared.log(.error, .capture, "Frozen area crop failed: \(error.localizedDescription)")
              } catch {
                frozenSession.invalidate()
                self.isCapturing = false
                self.lastCaptureResult = .failure(.captureFailed(error.localizedDescription))
                if case .failure = self.lastCaptureResult { AutomationRunner.shared.abandon(routing: selectionContext.postCaptureRouting) }
                DiagnosticLogger.shared.log(.error, .capture, "Frozen area crop failed: \(error.localizedDescription)")
              }
            } else if self.lazyAreaSnapshotFailedDisplayIDs.contains(selection.displayID) {
              DiagnosticLogger.shared.log(
                .info,
                .capture,
                "Using live area capture fallback after lazy snapshot failure",
                context: ["displayID": "\(selection.displayID)"]
              )
              let result = await self.captureManager.captureArea(
                rect: selection.rect,
                saveDirectory: actualSaveDirectory,
                format: self.resolvedFormat,
                showCursor: showCursor,
                excludeDesktopIcons: excludeDesktopIcons,
                excludeDesktopWidgets: excludeDesktopWidgets,
                excludeOwnApplication: excludeOwnApplication,
                prefetchedContentTask: prefetchedContentTask,
                context: selectionContext
              )
              frozenSession.invalidate()
              self.isCapturing = false
              self.lastCaptureResult = result
              if case .failure = self.lastCaptureResult { AutomationRunner.shared.abandon(routing: selectionContext.postCaptureRouting) }

              if case .success = result {
                SoundManager.playScreenshotCapture()
              }
            } else {
              frozenSession.invalidate()
              self.isCapturing = false
              self.lastCaptureResult = .failure(.captureFailed(L10n.ScreenCapture.selectionOutsideDisplayBounds))
              if case .failure = self.lastCaptureResult { AutomationRunner.shared.abandon(routing: selectionContext.postCaptureRouting) }
              DiagnosticLogger.shared.log(
                .error,
                .capture,
                "Area selection completed without a frozen snapshot",
                context: ["displayID": "\(selection.displayID)"]
              )
            }
          case .window(let target):
            DiagnosticLogger.shared.log(
              .info,
              .capture,
              "Application mode target selected",
              context: [
                "windowID": "\(target.windowID)",
                "rect": "\(Int(target.frame.width))x\(Int(target.frame.height))",
              ]
            )
            let result = await self.captureManager.captureWindow(
              target: target,
              saveDirectory: actualSaveDirectory,
              format: self.resolvedFormat,
              showCursor: showCursor,
              excludeDesktopIcons: excludeDesktopIcons,
              excludeDesktopWidgets: excludeDesktopWidgets,
              excludeOwnApplication: excludeOwnApplication,
              prefetchedContentTask: prefetchedContentTask,
              immediateMenuBarPopoverCapture: activeRetainedPopovers.first {
                $0.target.windowID == target.windowID
              },
              context: selectionContext
            )

            frozenSession.invalidate()
            self.isCapturing = false
            self.lastCaptureResult = result
            if case .failure = self.lastCaptureResult { AutomationRunner.shared.abandon(routing: selectionContext.postCaptureRouting) }

            if case .success = result {
              SoundManager.playScreenshotCapture()
            }
          }
        }
        return
      }

      // Live mode: synchronously snapshot touched displays at mouse-up BEFORE dismissing the overlay,
      // and composite any disappeared menu-bar popovers that the overlay was keeping visible.
      var mouseUpSnapshots: [FrozenDisplaySnapshot]
      if case .rect = selection.target {
        mouseUpSnapshots = self.captureLiveMouseUpSnapshots(
          selection: selection,
          showCursor: showCursor,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets
        )
        if !mouseUpSnapshots.isEmpty, !activeRetainedPopovers.isEmpty {
          let visiblePopoverWindowIDs = WindowSelectionQueryService.visibleWindowIDs(
            for: activeRetainedPopovers.map(\.target)
          )
          mouseUpSnapshots = FrozenAreaCaptureSession.compositingRetainedPopovers(
            into: mouseUpSnapshots,
            popovers: activeRetainedPopovers,
            visibleWindowIDs: visiblePopoverWindowIDs
          )
        }
      } else {
        mouseUpSnapshots = []
      }

      AreaSelectionController.shared.cancelSelection()

      Task { @MainActor in
        defer { hiddenWindowSession.restore() }
        self.isCapturing = true
        await Task.yield()

        let actualSaveDirectory = self.tempCaptureManager.resolveSaveDirectory(
          for: .screenshot,
          exportDirectory: resolvedSaveDirectory,
          saveOverride: self.automationSaveOverride(for: selectionContext.postCaptureRouting)
        )

        let result: CaptureResult
        switch selection.target {
        case .rect, .display:
          result = await self.captureLiveRectFromSnapshots(
            selection: selection,
            snapshots: mouseUpSnapshots,
            saveDirectory: actualSaveDirectory,
            showCursor: showCursor,
            excludeDesktopIcons: excludeDesktopIcons,
            excludeDesktopWidgets: excludeDesktopWidgets,
            excludeOwnApplication: excludeOwnApplication,
            prefetchedContentTask: prefetchedContentTask,
            selectionContext: selectionContext
          )
        case .window(let target):
          result = await self.captureManager.captureWindow(
            target: target,
            saveDirectory: actualSaveDirectory,
            format: self.resolvedFormat,
            showCursor: showCursor,
            excludeDesktopIcons: excludeDesktopIcons,
            excludeDesktopWidgets: excludeDesktopWidgets,
            excludeOwnApplication: excludeOwnApplication,
            prefetchedContentTask: prefetchedContentTask,
            immediateMenuBarPopoverCapture: activeRetainedPopovers.first {
              $0.target.windowID == target.windowID
            },
            context: selectionContext
          )
        }

        self.isCapturing = false
        self.lastCaptureResult = result
        if case .failure = self.lastCaptureResult { AutomationRunner.shared.abandon(routing: selectionContext.postCaptureRouting) }
        if case .success = result {
          SoundManager.playScreenshotCapture()
        }
      }
    }
    scheduleStandbyAnnotatePrewarmIfNeeded()
  }

  private func scheduleStandbyAnnotatePrewarmIfNeeded() {
    let opensAnnotate = PreferencesManager.shared.isActionEnabled(.openAnnotate, for: .screenshot)
      || AutomationStore.shared.defaultMatrix(for: .screenshot)[.openAnnotate] == true
    guard opensAnnotate else { return }
    Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 60_000_000)
      guard let self, self.isAreaSelectionActive else { return }
      AnnotateManager.shared.prewarmStandbyControllerIfNeeded()
    }
  }

  /// Synchronously snapshot each display the live `.rect` selection touches, at the instant
  /// of mouse-up, via the existing CGDisplayCreateImage fast path (~5-20ms per display, no
  /// SCStream, no recording indicator). The area-selection overlay never bakes in: the
  /// snapshot leaves out `CaptureChromeWindowRegistry` windows by ID — the same
  /// mechanism frozen-mode lazy snapshots rely on while overlays are visible.
  /// The system cursor never bakes in either: `WindowListDisplaySnapshot` drops
  /// cursor-level windows, which is where a software cursor (enlarged pointer, shake to
  /// locate) lives at the instant of mouse-up.
  ///
  /// Own-app exclusion does NOT disqualify the fast path here: live sessions hide own
  /// normal windows for their whole duration (`hideVisibleNormalWindowsIfNeeded`), so at
  /// mouse-up no own window is visible — the same reasoning as the fullscreen fast path's
  /// `allowFastPathWhenOwnApplicationHidden`.
  ///
  /// Returns `[]` when the fast path can't honor the capture options (cursor shown /
  /// desktop-icon / widget exclusion — CGDisplayCreateImage can't filter those) or when any
  /// touched display fails to snapshot (mixed-source composites are worse than a uniform
  /// fallback). The caller then falls back to `captureArea()` (status quo).
  private func captureLiveMouseUpSnapshots(
    selection: AreaSelectionResult,
    showCursor: Bool,
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool
  ) -> [FrozenDisplaySnapshot] {
    let grabStartedAt = Date()
    let neededDisplayIDs = selection.spansMultipleDisplays ? selection.displayIDs : [selection.displayID]
    let snapshots = Self.gatherLiveMouseUpSnapshots(
      displayIDs: neededDisplayIDs,
      showCursor: showCursor,
      excludeDesktopIcons: excludeDesktopIcons,
      excludeDesktopWidgets: excludeDesktopWidgets
    ) { displayID in
      let snapshot = captureManager.captureFastDisplaySnapshot(
        displayID: displayID,
        showCursor: false,
        excludeDesktopIcons: false,
        excludeDesktopWidgets: false,
        excludeOwnApplication: false
      )
      if snapshot == nil {
        DiagnosticLogger.shared.log(
          .info, .capture,
          "Mouse-up fast snapshot unavailable; falling back to captureArea",
          context: ["displayID": "\(displayID)"]
        )
      }
      return snapshot
    }
    if !snapshots.isEmpty {
      let grabMs = Int(Date().timeIntervalSince(grabStartedAt) * 1000)
      DiagnosticLogger.shared.log(
        .info, .capture,
        "Mouse-up fast snapshots grabbed",
        context: [
          "displays": "\(snapshots.count)",
          "grabMs": "\(grabMs)"
        ]
      )
      if grabMs > Self.slowMouseUpGrabThresholdMs {
        logWindowCountAfterSlowGrab(grabMs: grabMs)
      }
    }
    return snapshots
  }

  private static let slowMouseUpGrabThresholdMs = 500

  /// A slow grab can mean WindowServer is crowded with another process's off-screen windows
  /// (issue #838). Counting them is itself slow there, so it runs off the main actor.
  private func logWindowCountAfterSlowGrab(grabMs: Int) {
    Task {
      let windowCount = await Task.detached(priority: .utility) {
        (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]])?.count ?? 0
      }.value
      DiagnosticLogger.shared.log(
        .warning, .capture,
        "Slow mouse-up snapshot grab",
        context: ["grabMs": "\(grabMs)", "systemWindows": "\(windowCount)"]
      )
    }
  }

  /// Testable core of `captureLiveMouseUpSnapshots`: fast-path gating plus the
  /// all-or-nothing per-display gather. Returns `[]` when the requested options can't be
  /// honored by the CG fast path or when ANY display's grab fails — a partial result would
  /// produce a mixed-source composite, which is worse than a uniform fallback.
  /// `snapshotProvider` is `captureFastDisplaySnapshot` in production; injected so this
  /// logic is unit-testable without displays or Screen Recording permission.
  static func gatherLiveMouseUpSnapshots(
    displayIDs: Set<CGDirectDisplayID>,
    showCursor: Bool,
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    snapshotProvider: (CGDirectDisplayID) -> FrozenDisplaySnapshot?
  ) -> [FrozenDisplaySnapshot] {
    guard !showCursor, !excludeDesktopIcons, !excludeDesktopWidgets else { return [] }

    var snapshots: [FrozenDisplaySnapshot] = []
    for displayID in displayIDs {
      guard let snapshot = snapshotProvider(displayID) else { return [] }
      snapshots.append(snapshot)
    }
    return snapshots
  }

  /// Crop the live `.rect` selection from the snapshots grabbed synchronously at mouse-up
  /// and save it. The snapshots were read ~5-20ms after release — before any human-initiated
  /// app switch can recomposite the screen — so the captured pixels match what was on screen
  /// at release. If no snapshots are available (fast path gated off or a display grab
  /// failed), fall back to today's `captureArea()` (status quo). Mirrors the frozen
  /// completion's crop+save path (DRY via the shared `FrozenAreaCaptureSession.cropImage` /
  /// `cropCompositeImage`).
  private func captureLiveRectFromSnapshots(
    selection: AreaSelectionResult,
    snapshots: [FrozenDisplaySnapshot],
    saveDirectory: URL,
    showCursor: Bool,
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    excludeOwnApplication: Bool,
    prefetchedContentTask: ShareableContentPrefetchTask?,
    selectionContext: CaptureContext
  ) async -> CaptureResult {
    let mouseUpStartedAt = Date()

    guard !snapshots.isEmpty else {
      DiagnosticLogger.shared.log(
        .info, .capture,
        "Area captured live",
        context: ["rect": "\(Int(selection.rect.width))x\(Int(selection.rect.height))"]
      )
      return await captureManager.captureArea(
        rect: selection.rect,
        saveDirectory: saveDirectory,
        format: resolvedFormat,
        showCursor: showCursor,
        excludeDesktopIcons: excludeDesktopIcons,
        excludeDesktopWidgets: excludeDesktopWidgets,
        excludeOwnApplication: excludeOwnApplication,
        prefetchedContentTask: prefetchedContentTask,
        context: selectionContext
      )
    }

    let frozenSession = FrozenAreaCaptureSession.fromSnapshots(snapshots)

    do {
      let snapshotsByID = frozenSession.allSnapshots()
      let outputScaleFactor = preferredScreenshotOutputScaleFactor
      let cropStartedAt = Date()
      let cropResult: FrozenAreaCropResult
      if selection.spansMultipleDisplays {
        cropResult = try await Task.detached {
          try FrozenAreaCaptureSession.cropCompositeImage(
            snapshots: snapshotsByID,
            for: selection,
            minimumOutputScaleFactor: outputScaleFactor
          )
        }.value
      } else {
        cropResult = try await Task.detached {
          try FrozenAreaCaptureSession.cropImage(
            snapshots: snapshotsByID,
            for: selection,
            minimumOutputScaleFactor: outputScaleFactor
          )
        }.value
      }
      DiagnosticLogger.shared.log(
        .debug, .capture,
        "Frozen area crop completed",
        context: [
          "duration_ms": "\(Int(Date().timeIntervalSince(cropStartedAt) * 1000))",
          "mode": selection.spansMultipleDisplays ? "composite" : "single",
          "width": "\(cropResult.image.width)",
          "height": "\(cropResult.image.height)"
        ]
      )
      let result = await captureManager.saveProcessedImage(
        cropResult.image,
        to: saveDirectory,
        format: resolvedFormat,
        scaleFactor: cropResult.scaleFactor,
        context: selectionContext
      )
      let durationMs = Int(Date().timeIntervalSince(mouseUpStartedAt) * 1000)
      DiagnosticLogger.shared.log(
        .info, .capture,
        "Area captured from mouse-up fast snapshot",
        context: [
          "rect": "\(Int(selection.rect.width))x\(Int(selection.rect.height))",
          "spanMultiple": "\(selection.spansMultipleDisplays)",
          "cropSaveMs": "\(durationMs)"
        ]
      )
      return result
    } catch {
      DiagnosticLogger.shared.log(
        .error, .capture,
        "Mouse-up snapshot crop failed; falling back to captureArea: \(error.localizedDescription)"
      )
      DiagnosticLogger.shared.log(
        .info, .capture,
        "Area captured live",
        context: ["rect": "\(Int(selection.rect.width))x\(Int(selection.rect.height))"]
      )
      return await captureManager.captureArea(
        rect: selection.rect,
        saveDirectory: saveDirectory,
        format: resolvedFormat,
        showCursor: showCursor,
        excludeDesktopIcons: excludeDesktopIcons,
        excludeDesktopWidgets: excludeDesktopWidgets,
        excludeOwnApplication: excludeOwnApplication,
        prefetchedContentTask: prefetchedContentTask,
        context: selectionContext
      )
    }
  }

  /// Resolve the captured image for a live (backdrop-less) selection with the same
  /// transient-UI preservation as live area capture (⌘⇧4):
  /// - a retained menu-bar popover target uses the pixels snapshotted at shortcut time
  ///   (the transient WindowServer window may already be gone by mouse-up);
  /// - otherwise the selection is cropped from the frame-locked mouse-up snapshots,
  ///   which include hover states, dropdowns, tooltips, and popovers exactly as shown;
  /// - when the fast path is unavailable (exclusion options or a failed grab), falls
  ///   back to a fresh ScreenCaptureKit area capture — the same status-quo fallback
  ///   live area capture uses.
  /// Used by OCR and object-cutout captures, which consume an image rather than a
  /// saved file. `minimumOutputScaleFactor: 1` keeps native pixels — no upscale or
  /// sharpen cost beyond the previous behavior.
  private func captureLiveSelectionImage(
    selection: AreaSelectionResult,
    mouseUpSnapshots: [FrozenDisplaySnapshot],
    immediateMenuBarPopoverCaptures: [ImmediateMenuBarPopoverCapture],
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    excludeOwnApplication: Bool,
    prefetchedContentTask: ShareableContentPrefetchTask?
  ) async throws -> (image: CGImage, scaleFactor: CGFloat)? {
    if let windowTarget = selection.target.windowTarget,
       let retained = immediateMenuBarPopoverCaptures.first(where: {
         $0.target.windowID == windowTarget.windowID
       })
    {
      return (retained.image, retained.scaleFactor)
    }

    if !mouseUpSnapshots.isEmpty {
      do {
        let effectiveSnapshots: [FrozenDisplaySnapshot]
        if !immediateMenuBarPopoverCaptures.isEmpty {
          let visiblePopoverWindowIDs = WindowSelectionQueryService.visibleWindowIDs(
            for: immediateMenuBarPopoverCaptures.map(\.target)
          )
          effectiveSnapshots = FrozenAreaCaptureSession.compositingRetainedPopovers(
            into: mouseUpSnapshots,
            popovers: immediateMenuBarPopoverCaptures,
            visibleWindowIDs: visiblePopoverWindowIDs
          )
        } else {
          effectiveSnapshots = mouseUpSnapshots
        }
        let snapshotsByID = FrozenAreaCaptureSession.fromSnapshots(effectiveSnapshots).allSnapshots()
        let cropResult: FrozenAreaCropResult
        if selection.spansMultipleDisplays {
          cropResult = try await Task.detached {
            try FrozenAreaCaptureSession.cropCompositeImage(
              snapshots: snapshotsByID,
              for: selection,
              minimumOutputScaleFactor: 1
            )
          }.value
        } else {
          cropResult = try await Task.detached {
            try FrozenAreaCaptureSession.cropImage(
              snapshots: snapshotsByID,
              for: selection,
              minimumOutputScaleFactor: 1
            )
          }.value
        }
        return (cropResult.image, cropResult.scaleFactor)
      } catch {
        DiagnosticLogger.shared.log(
          .error,
          .capture,
          "Mouse-up snapshot crop failed; falling back to captureAreaAsImage: \(error.localizedDescription)"
        )
      }
    }

    guard
      let image = try await captureManager.captureAreaAsImage(
        rect: selection.rect,
        excludeDesktopIcons: excludeDesktopIcons,
        excludeDesktopWidgets: excludeDesktopWidgets,
        excludeOwnApplication: excludeOwnApplication,
        prefetchedContentTask: prefetchedContentTask
      )
    else { return nil }

    return (image, Self.captureScaleFactor(for: image, rect: selection.rect))
  }

  private func ensureFrozenSnapshots(
    for displayIDs: Set<CGDirectDisplayID>,
    frozenSession: FrozenAreaCaptureSession,
    prefetchedContentTask: ShareableContentPrefetchTask?,
    showCursor: Bool,
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    excludeOwnApplication: Bool
  ) async throws {
    var missingDisplayIDs = frozenSession.missingSnapshotDisplayIDs(for: displayIDs)
    guard !missingDisplayIDs.isEmpty else { return }

    let startedAt = Date()
    if !showCursor, !excludeDesktopIcons, !excludeDesktopWidgets {
      for displayID in missingDisplayIDs {
        let fastSnapshot = captureManager.captureFastDisplaySnapshot(
          displayID: displayID,
          showCursor: false,
          excludeDesktopIcons: false,
          excludeDesktopWidgets: false,
          excludeOwnApplication: false
        )
        if let fastSnapshot {
          frozenSession.addSnapshot(fastSnapshot)
        }
      }
      missingDisplayIDs = frozenSession.missingSnapshotDisplayIDs(for: displayIDs)
    }

    if !missingDisplayIDs.isEmpty {
      let snapshots = try await captureManager.captureDisplaySnapshots(
        displayIDs: missingDisplayIDs,
        showCursor: showCursor,
        excludeDesktopIcons: excludeDesktopIcons,
        excludeDesktopWidgets: excludeDesktopWidgets,
        excludeOwnApplication: excludeOwnApplication,
        prefetchedContentTask: prefetchedContentTask
      )
      for snapshot in snapshots.values {
        frozenSession.addSnapshot(snapshot)
      }
    }

    let unresolvedDisplayIDs = frozenSession.missingSnapshotDisplayIDs(for: displayIDs)
    guard unresolvedDisplayIDs.isEmpty else {
      throw CaptureError.noDisplayFound
    }

    let durationMs = Int(Date().timeIntervalSince(startedAt) * 1000)
    DiagnosticLogger.shared.log(
      durationMs <= 50 ? .info : .warning,
      .capture,
      "Cross-display frozen snapshots ensured",
      context: [
        "displayCount": "\(displayIDs.count)",
        "duration_ms": "\(durationMs)",
        "target_ms": "50",
      ]
    )
  }

  private func prepareLazyFrozenDisplay(
    _ displayID: CGDirectDisplayID,
    sessionID: UUID,
    frozenSession: FrozenAreaCaptureSession,
    prefetchedContentTask: ShareableContentPrefetchTask?,
    showCursor: Bool,
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    excludeOwnApplication: Bool
  ) {
    guard activeAreaSelectionSessionID == sessionID else { return }
    guard !frozenSession.containsSnapshot(for: displayID) else {
      if let backdrop = frozenSession.backdrop(for: displayID) {
        AreaSelectionController.shared.applyBackdrop(backdrop, for: displayID)
      }
      return
    }
    guard lazyAreaSnapshotTasks[displayID] == nil else { return }
    guard !lazyAreaSnapshotFailedDisplayIDs.contains(displayID) else { return }

    let startedAt = Date()
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      guard activeAreaSelectionSessionID == sessionID else { return }

      // Try fast CG path first (only when no cursor/desktop exclusion needed)
      cgFastPath: do {
        guard !showCursor, !excludeDesktopIcons, !excludeDesktopWidgets else { break cgFastPath }

        // Resolve NSScreen data on main thread (AppKit requirement), then pass as
        // value types across the thread boundary for off-main CGDisplayCreateImage.
        guard let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) else {
          // Display not found — fall through to SCK async path below
          break cgFastPath
        }
        let screenFrame = screen.frame
        let backingScale = screen.backingScaleFactor
        let colorSpaceName = captureManager.preferredCaptureColorSpaceName(for: screen)
        let captureManager = captureManager
        // The overlay stays on screen; the snapshot leaves out capture chrome by window ID.
        let excludedWindowIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()

        // Task.detached ensures CGDisplayCreateImage runs on cooperative thread pool,
        // not on MainActor, freeing main thread for mouse event processing.
        let fastSnapshot = await Task.detached {
          captureManager.captureFastDisplaySnapshotOffMain(
            displayID: displayID,
            screenFrame: screenFrame,
            backingScaleFactor: backingScale,
            colorSpaceName: colorSpaceName,
            excludedWindowIDs: excludedWindowIDs
          )
        }.value

        // Re-validate session after awaiting — user may have dismissed capture area.
        guard activeAreaSelectionSessionID == sessionID else { return }

        if let fastSnapshot {
          applyLazyFrozenSnapshot(
            fastSnapshot,
            mode: excludeOwnApplication ? "coregraphics-hidden-overlay" : "coregraphics",
            displayID: displayID,
            startedAt: startedAt,
            sessionID: sessionID,
            frozenSession: frozenSession
          )
          lazyAreaSnapshotTasks[displayID] = nil
          return
        }
      }

      // SCK async path
      do {
        let snapshots = try await captureManager.captureDisplaySnapshots(
          displayIDs: [displayID],
          showCursor: showCursor,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication,
          prefetchedContentTask: prefetchedContentTask
        )
        guard let snapshot = snapshots[displayID] else {
          throw CaptureError.noDisplayFound
        }
        applyLazyFrozenSnapshot(
          snapshot,
          mode: "screencapturekit",
          displayID: displayID,
          startedAt: startedAt,
          sessionID: sessionID,
          frozenSession: frozenSession
        )
      } catch {
        guard activeAreaSelectionSessionID == sessionID else { return }
        lazyAreaSnapshotFailedDisplayIDs.insert(displayID)
        AreaSelectionController.shared.enableLiveFallbackSelection(for: displayID)
        DiagnosticLogger.shared.logError(
          .capture,
          error,
          "Lazy frozen display snapshot failed; enabled live fallback",
          context: ["displayID": "\(displayID)"]
        )
      }
      lazyAreaSnapshotTasks[displayID] = nil
    }
    lazyAreaSnapshotTasks[displayID] = task
  }

  private func applyLazyFrozenSnapshot(
    _ snapshot: FrozenDisplaySnapshot,
    mode: String,
    displayID: CGDirectDisplayID,
    startedAt: Date,
    sessionID: UUID,
    frozenSession: FrozenAreaCaptureSession
  ) {
    guard activeAreaSelectionSessionID == sessionID else { return }
    frozenSession.addSnapshot(snapshot)
    guard let backdrop = frozenSession.backdrop(for: displayID) else { return }
    AreaSelectionController.shared.applyBackdrop(backdrop, for: displayID)

    let durationMs = Int(Date().timeIntervalSince(startedAt) * 1000)
    DiagnosticLogger.shared.log(
      durationMs <= 50 ? .info : .warning,
      .capture,
      "Lazy frozen display snapshot prepared",
      context: [
        "displayID": "\(displayID)",
        "duration_ms": "\(durationMs)",
        "mode": mode,
        "target_ms": "50",
      ]
    )
  }

  /// Re-freeze the frozen session's displays at full quality after a Space/app/desktop
  /// transition settles. Updates both the visible backdrop and the crop source
  /// (`FrozenAreaCaptureSession`) so the on-screen preview AND the final capture reflect
  /// the current screen — not the stale initial freeze. Frozen sessions only. Reuses the
  /// same capture + apply path as lazy display preparation (DRY). Fresh shareable content
  /// (no stale prefetch) so exclusions/window list match the post-transition state.
  private func refreshFrozenDisplaysAfterTransition(
    sessionID: UUID,
    frozenSession: FrozenAreaCaptureSession,
    showCursor: Bool,
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    excludeOwnApplication: Bool
  ) {
    guard activeAreaSelectionSessionID == sessionID else { return }
    let currentDisplayIDs = Set(NSScreen.screens.compactMap { $0.displayID })
    let displayIDs = frozenSession.displayIDs.intersection(currentDisplayIDs)
    guard !displayIDs.isEmpty else { return }

    for displayID in displayIDs {
      Task { @MainActor [weak self] in
        guard let self, self.activeAreaSelectionSessionID == sessionID else { return }
        let startedAt = Date()

        // Fast CoreGraphics path when no cursor/desktop exclusions are needed. The overlay
        // stays on screen; the snapshot leaves out capture chrome by window ID.
        if !showCursor, !excludeDesktopIcons, !excludeDesktopWidgets,
           let screen = NSScreen.screens.first(where: { $0.displayID == displayID }) {
          let screenFrame = screen.frame
          let backingScale = screen.backingScaleFactor
          let colorSpaceName = self.captureManager.preferredCaptureColorSpaceName(for: screen)
          let captureManager = self.captureManager
          let excludedWindowIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()
          let fastSnapshot = await Task.detached {
            captureManager.captureFastDisplaySnapshotOffMain(
              displayID: displayID,
              screenFrame: screenFrame,
              backingScaleFactor: backingScale,
              colorSpaceName: colorSpaceName,
              excludedWindowIDs: excludedWindowIDs
            )
          }.value
          guard self.activeAreaSelectionSessionID == sessionID else { return }
          if let fastSnapshot {
            self.applyLazyFrozenSnapshot(
              fastSnapshot,
              mode: "transition-refreeze-cg",
              displayID: displayID,
              startedAt: startedAt,
              sessionID: sessionID,
              frozenSession: frozenSession
            )
            return
          }
        }

        // ScreenCaptureKit path (exclusions on, or fast path unavailable).
        do {
          let snapshots = try await self.captureManager.captureDisplaySnapshots(
            displayIDs: [displayID],
            showCursor: showCursor,
            excludeDesktopIcons: excludeDesktopIcons,
            excludeDesktopWidgets: excludeDesktopWidgets,
            excludeOwnApplication: excludeOwnApplication,
            prefetchedContentTask: nil
          )
          guard self.activeAreaSelectionSessionID == sessionID,
                let snapshot = snapshots[displayID] else { return }
          self.applyLazyFrozenSnapshot(
            snapshot,
            mode: "transition-refreeze-sck",
            displayID: displayID,
            startedAt: startedAt,
            sessionID: sessionID,
            frozenSession: frozenSession
          )
        } catch {
          DiagnosticLogger.shared.logError(
            .capture,
            error,
            "Frozen transition re-freeze failed",
            context: ["displayID": "\(displayID)"]
          )
        }
      }
    }
  }

  private func cancelLazyAreaSnapshotTasks(clearFailures: Bool = true, keepSessionActive: Bool = false) {
    for task in lazyAreaSnapshotTasks.values {
      task.cancel()
    }
    lazyAreaSnapshotTasks.removeAll()
    if !keepSessionActive {
      activeAreaSelectionSessionID = nil
    }
    if clearFailures {
      lazyAreaSnapshotFailedDisplayIDs.removeAll()
    }
  }

  func captureScrolling(routing: PostCaptureRouting = .standard) {
    guard !ScrollingCaptureCoordinator.shared.isActive else {
      AppToastManager.shared.show(
        message: L10n.ScrollingCapture.toastSessionAlreadyActive,
        style: .warning,
        position: .bottomCenter
      )
      AutomationRunner.shared.abandon(routing: routing)
      return
    }

    if isAreaSelectionActive {
      DiagnosticLogger.shared.log(.debug, .capture, "captureScrolling blocked: area selection active")
      AutomationRunner.shared.abandon(routing: routing)
      return
    }

    guard
      let resolvedSaveDirectory = fileAccessManager.ensureExportDirectoryForOperation(
        promptMessage: L10n.Recording.chooseSaveLocationMessage
      )
    else {
      lastCaptureResult = .failure(.saveFailed(L10n.ScreenCapture.saveLocationPermissionRequired))
      AutomationRunner.shared.abandon(routing: routing)
      return
    }
    saveDirectory = resolvedSaveDirectory

    isAreaSelectionActive = true
    DiagnosticLogger.shared.log(
      .info,
      .capture,
      "Scrolling capture flow started",
      context: ["format": resolvedFormat.fileExtension]
    )
    let excludeDesktopIcons = DesktopIconManager.shared.isIconHidingEnabled
    let excludeDesktopWidgets = DesktopIconManager.shared.isWidgetHidingEnabled
    let prefetchedContentTask = captureManager.prefetchShareableContent(
      includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
    )

    let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(!includesOwnAppInScreenshots)

    DispatchQueue.main
      .asyncAfter(deadline: .now() + (hiddenWindowSession.didHideWindows ? windowHideSettleDelay : 0)) { [weak self] in
        guard let self else {
          DiagnosticLogger.shared.log(.warning, .capture, "captureScrolling: self deallocated")
          hiddenWindowSession.restore()
          AreaSelectionController.shared.cancelSelection()
          AutomationRunner.shared.abandon(routing: routing)
          return
        }

        AreaSelectionController.shared.startSelection(mode: .scrollingCapture) { [weak self] rect, _ in
          guard let self else {
            DiagnosticLogger.shared.log(.warning, .capture, "captureScrolling completion: self deallocated")
            hiddenWindowSession.restore()
            AutomationRunner.shared.abandon(routing: routing)
            return
          }

          defer {
            self.isAreaSelectionActive = false
          }

          guard let selectedRect = rect else {
            DiagnosticLogger.shared.log(.info, .capture, "Scrolling capture cancelled by user")
            lastCaptureResult = .failure(.cancelled)
            hiddenWindowSession.restore()
            AutomationRunner.shared.abandon(routing: routing)
            return
          }

          let actualSaveDirectory = tempCaptureManager.resolveSaveDirectory(
            for: .screenshot,
            exportDirectory: resolvedSaveDirectory,
            saveOverride: AutomationRunner.shared.saveToExportOverride(for: routing)
          )

          ScrollingCaptureCoordinator.shared.beginSession(
            rect: selectedRect,
            saveDirectory: actualSaveDirectory,
            format: resolvedFormat,
            prefetchedContentTask: prefetchedContentTask,
            routing: routing,
            autoStart: true,
            onSessionEnded: {
              hiddenWindowSession.restore()
            }
          )
        }
      }
  }

  func chooseSaveDirectory() {
    if let url = fileAccessManager.chooseExportDirectory(
      message: L10n.Recording.chooseSaveLocationMessage,
      prompt: L10n.PreferencesGeneral.saveHereButton,
      directoryURL: fileAccessManager.resolvedExportDirectoryURL()
    ) {
      saveDirectory = url
    }
  }

  // MARK: - Recording

  func startRecordingFlow() {
    startRecordingFlow(initialInteractionMode: .manualRegion)
  }

  func startApplicationRecordingFlow() {
    startRecordingFlow(initialInteractionMode: .applicationWindow)
  }

  /// Pause/resume entry from global shortcut. No-op when no active recording.
  /// Reuses existing `ScreenRecordingManager.togglePause()` (already used by the menu bar).
  func togglePauseFromShortcut() {
    let state = ScreenRecordingManager.shared.state
    guard state.isPauseResumeEligible else {
      DiagnosticLogger.shared.log(.debug, .recording, "Pause shortcut ignored: no active recording", context: [
        "state": "\(state)",
      ])
      return
    }
    DiagnosticLogger.shared.log(.info, .recording, "Pause shortcut: toggle", context: [
      "fromState": "\(state)",
    ])
    ScreenRecordingManager.shared.togglePause()
  }

  /// Toggle pen/annotations overlay from global shortcut.
  func togglePenRecordingFromShortcut() {
    guard RecordingCoordinator.shared.isActive else { return }
    RecordingCoordinator.shared.togglePenFromShortcut()
  }

  /// Restart/Re-record from global shortcut.
  func restartRecordingFromShortcut() {
    guard RecordingCoordinator.shared.isActive else { return }
    RecordingCoordinator.shared.restartFromShortcut()
  }

  /// Cancel/Delete current recording from global shortcut.
  func deleteRecordingFromShortcut() {
    guard RecordingCoordinator.shared.isActive else { return }
    RecordingCoordinator.shared.deleteFromShortcut()
  }

  /// Toggle entry from global shortcut: stop/cancel if a recording session is active, otherwise start.
  /// Reuses `RecordingCoordinator.stopFromStatusItem()` which is state-aware
  /// (`.recording`/`.paused` → stop, `.preparing` → cancel, `.idle`/`.stopping` → no-op).
  func toggleRecordingFromShortcut(initialInteractionMode: AreaSelectionInteractionMode) {
    if RecordingCoordinator.shared.isActive || HeadlessRecordingService.shared.isActive {
      DiagnosticLogger.shared.log(.info, .recording, "Recording shortcut: stop", context: [
        "recorderState": "\(ScreenRecordingManager.shared.state)",
        "initialMode": initialInteractionMode == .applicationWindow ? "application" : "manual",
      ])
      RecordingCoordinator.shared.stopFromStatusItem()
    } else {
      DiagnosticLogger.shared.log(.info, .recording, "Recording shortcut: start", context: [
        "initialMode": initialInteractionMode == .applicationWindow ? "application" : "manual",
      ])
      startRecordingFlow(initialInteractionMode: initialInteractionMode)
    }
  }

  private func startRecordingFlow(
    initialInteractionMode: AreaSelectionInteractionMode,
    routing: PostCaptureRouting = .standard
  ) {
    guard hasPermission else {
      requestPermission()
      AutomationRunner.shared.abandon(routing: routing)
      return
    }

    // Check if already recording (including a `rockshot record` recording, which has no toolbar)
    guard !RecordingCoordinator.shared.isActive, !ScreenRecordingManager.shared.isActive else {
      AutomationRunner.shared.abandon(routing: routing)
      return
    }

    // Prevent multiple area selections
    guard !isAreaSelectionActive else {
      DiagnosticLogger.shared.log(.debug, .recording, "startRecordingFlow blocked: area selection active")
      AutomationRunner.shared.abandon(routing: routing)
      return
    }

    // Set flag BEFORE delay to close race window
    isAreaSelectionActive = true
    DiagnosticLogger.shared.log(.info, .recording, "Recording flow started", context: [
      "initialMode": initialInteractionMode == .applicationWindow ? "application" : "manual",
    ])

    // Hide only normal-level app windows (not overlay panels)
    let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(shouldHideOwnWindowsForRecordingToolbarFlow)

    // Use the same conditional settle delay as screenshot flows:
    // only wait when windows were actually hidden, and use 1-frame settle (~16ms)
    // instead of the previous hardcoded 200ms which caused perceptible launch lag.
    DispatchQueue.main
      .asyncAfter(deadline: .now() + (hiddenWindowSession.didHideWindows ? windowHideSettleDelay : 0)) { [weak self] in
        guard let self else {
          DiagnosticLogger.shared.log(.warning, .recording, "startRecordingFlow: self deallocated")
          hiddenWindowSession.restore()
          AreaSelectionController.shared.cancelSelection()
          AutomationRunner.shared.abandon(routing: routing)
          return
        }

        // Check for saved recording area - restore if enabled and available
        let rememberLastArea = UserDefaults.standard
          .object(forKey: PreferencesKeys.recordingRememberLastArea) as? Bool ?? true
        if initialInteractionMode == .manualRegion,
           rememberLastArea,
           let savedRect = RecordingCoordinator.shared.loadLastAreaRect() {
          isAreaSelectionActive = false
          DiagnosticLogger.shared.log(
            .info,
            .recording,
            "Using saved recording area",
            context: ["rect": "\(Int(savedRect.width))x\(Int(savedRect.height))"]
          )
          Task { @MainActor in
            RecordingCoordinator.shared.showToolbar(
              for: savedRect,
              routing: routing,
              onSessionEnded: {
                hiddenWindowSession.restore()
              }
            )
          }
          return
        }

        // No saved rect or disabled - start area selection
        let applicationConfiguration = AreaSelectionApplicationConfiguration(
          prefetchedContentTask: captureManager.prefetchShareableContent(),
          excludeOwnApplication: !includesOwnAppInRecordings
        )
        AreaSelectionController.shared.startSelection(
          mode: .recording,
          backdrops: [:],
          applicationConfiguration: applicationConfiguration,
          initialInteractionMode: initialInteractionMode
        ) { [weak self] selection in
          guard let self else {
            DiagnosticLogger.shared.log(.warning, .recording, "startRecordingFlow completion: self deallocated")
            hiddenWindowSession.restore()
            AutomationRunner.shared.abandon(routing: routing)
            return
          }

          isAreaSelectionActive = false

          guard let selection else {
            hiddenWindowSession.restore()
            AutomationRunner.shared.abandon(routing: routing)
            return
          }

          Task { @MainActor in
            switch selection.target {
            case .rect:
              RecordingCoordinator.shared.showToolbar(
                for: selection.rect,
                routing: routing,
                onSessionEnded: {
                  hiddenWindowSession.restore()
                }
              )
            case .display:
              RecordingCoordinator.shared.showToolbar(
                for: selection.rect,
                captureMode: .fullscreen,
                routing: routing,
                onSessionEnded: {
                  hiddenWindowSession.restore()
                }
              )
            case .window(let target):
              RecordingCoordinator.shared.showToolbar(
                for: selection.rect,
                captureMode: .application,
                windowTarget: target,
                routing: routing,
                onSessionEnded: {
                  hiddenWindowSession.restore()
                }
              )
            }
          }
        }
      }
  }

  // MARK: - Smart Element Capture

  func captureSmartElement(rect: CGRect) async {
    guard rect.width > 0, rect.height > 0 else {
      DiagnosticLogger.shared.log(.warning, .capture, "Smart element capture skipped: empty rect")
      return
    }

    guard !isAreaSelectionActive, !isCapturing else {
      DiagnosticLogger.shared.log(.debug, .capture, "captureSmartElement blocked: capture already active")
      return
    }

    guard
      let resolvedSaveDirectory = fileAccessManager.ensureExportDirectoryForOperation(
        promptMessage: L10n.Recording.chooseSaveLocationMessage
      )
    else {
      lastCaptureResult = .failure(.saveFailed(L10n.ScreenCapture.saveLocationPermissionRequired))
      return
    }

    let captureContext = CaptureContext.fromFrontmostApp()

    saveDirectory = resolvedSaveDirectory
    isCapturing = true
    AppStatusBarController.shared.setProcessing(true)
    DiagnosticLogger.shared.log(.info, .capture, "Smart element capture committed")

    let excludeDesktopIcons = DesktopIconManager.shared.isIconHidingEnabled
    let excludeDesktopWidgets = DesktopIconManager.shared.isWidgetHidingEnabled
    let prefetchedContentTask = captureManager.prefetchShareableContent(
      includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
    )
    let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(!includesOwnAppInScreenshots)

    if hiddenWindowSession.didHideWindows {
      let settleNanoseconds = UInt64(windowHideSettleDelay * 1_000_000_000)
      try? await Task.sleep(nanoseconds: settleNanoseconds)
    }

    defer {
      isCapturing = false
      hiddenWindowSession.restore()
      AppStatusBarController.shared.setProcessing(false)
    }

    do {
      guard let image = try await captureManager.captureAreaAsImage(
        rect: rect,
        excludeDesktopIcons: excludeDesktopIcons,
        excludeDesktopWidgets: excludeDesktopWidgets,
        excludeOwnApplication: !includesOwnAppInScreenshots,
        prefetchedContentTask: prefetchedContentTask
      ) else {
        lastCaptureResult = .failure(.captureFailed(L10n.ScreenCapture.unableToCaptureSelectedArea))
        AppToastManager.shared.show(
          message: L10n.ScreenCapture.unableToCaptureSelectedArea,
          style: .error,
          position: .bottomCenter
        )
        QuickAccessSound.failed.play()
        return
      }

      let actualSaveDirectory = tempCaptureManager.resolveSaveDirectory(
        for: .screenshot,
        exportDirectory: resolvedSaveDirectory
      )
      let scaleFactor = Self.captureScaleFactor(for: image, rect: rect)
      let result = await captureManager.saveProcessedImage(
        image,
        to: actualSaveDirectory,
        format: resolvedFormat,
        scaleFactor: scaleFactor,
        context: captureContext
      )
      lastCaptureResult = result

      switch result {
      case .success:
        SoundManager.playScreenshotCapture()
      case .failure(let error):
        AppToastManager.shared.show(
          message: error.localizedDescription,
          style: .error,
          position: .bottomCenter
        )
        QuickAccessSound.failed.play()
      }
    } catch {
      lastCaptureResult = .failure(.captureFailed(error.localizedDescription))
      DiagnosticLogger.shared.logError(.capture, error, "Smart element capture failed")
      AppToastManager.shared.show(
        message: error.localizedDescription,
        style: .error,
        position: .bottomCenter
      )
      QuickAccessSound.failed.play()
    }
  }

  private static func captureScaleFactor(for image: CGImage, rect: CGRect) -> CGFloat {
    if rect.width > 0 {
      return CGFloat(image.width) / rect.width
    }
    if rect.height > 0 {
      return CGFloat(image.height) / rect.height
    }
    return NSScreen.main?.backingScaleFactor ?? 2.0
  }

  // MARK: - OCR Capture

  func captureOCR(forceWindow: Bool = false) {
    runTextCapture(purpose: .copyText, forceOCRWindow: forceWindow)
  }

  /// Translate directly on the snip. Hold Option at mouse-up to request
  /// the editable text card (including its Accessibility text fallback).
  func captureTranslate() {
    let resolver = TranslationEngineResolver()
    let routes = resolver.enabledSelections().map(resolver.resolve(_:))
    if !routes.isEmpty,
       routes.allSatisfy({ if case .unavailable = $0 { return true } else { return false } }),
       case .unavailable(let reason) = routes[0],
       !isOCRProcessing {
      DiagnosticLogger.shared.log(.info, .ocr, "Translate capture unavailable", context: ["reason": "\(reason)"])
      TranslationCardManager.shared.cancelResnipIfNeeded()
      TranslationCardManager.shared.presentUnavailable(reason)
      return
    }
    runTextCapture(purpose: .translate)
  }

  /// Selection Translate (⌥⇧D): reads the currently highlighted text in the frontmost app
  /// (Accessibility first, non-destructive clipboard copy fallback) and opens the Bob translation card.
  func translateSelection() {
    let resolver = TranslationEngineResolver()
    let routes = resolver.enabledSelections().map(resolver.resolve(_:))
    if !routes.isEmpty,
       routes.allSatisfy({ if case .unavailable = $0 { return true } else { return false } }),
       case .unavailable(let reason) = routes[0] {
      DiagnosticLogger.shared.log(.info, .ocr, "Selection translate unavailable", context: ["reason": "\(reason)"])
      TranslationCardManager.shared.presentUnavailable(reason)
      return
    }
    let frontmostAppName: String? = {
      guard let app = NSWorkspace.shared.frontmostApplication,
            app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
        return nil
      }
      return app.localizedName
    }()
    let pointer = NSEvent.mouseLocation
    let anchor = CGRect(x: pointer.x, y: pointer.y, width: 1, height: 1)

    Task { @MainActor in
      guard let selectedText = await SelectionTextReader.readSelectedText() else {
        AppToastManager.shared.show(
          message: L10n.Translate.selectionTranslateNoText,
          style: .warning,
          duration: 2.5,
          variant: .compact
        )
        return
      }
      DiagnosticLogger.shared.log(
        .info,
        .ocr,
        "Selection translate triggered",
        context: ["chars": "\(selectedText.count)", "app": frontmostAppName ?? "unknown"]
      )
      TranslationCardManager.shared.present(
        sourceText: selectedText,
        anchorRect: anchor,
        sourceAppName: frontmostAppName
      )
    }
  }

  private enum TextCapturePurpose: String {
    case copyText
    case translate
  }

  /// Snapshots non-active displays in parallel off-main using the same t=0ms exclusion set so
  /// moving the cursor across monitors hits an already-frozen frame without blocking presentation.
  private func startSecondaryFrozenSnapshots(
    excludingDisplayID primaryDisplayID: CGDirectDisplayID,
    excludedWindowIDs: Set<CGWindowID>,
    frozenSession: FrozenAreaCaptureSession,
    sessionID: UUID
  ) {
    let secondaryInputs: [(displayID: CGDirectDisplayID, screenFrame: CGRect, backingScaleFactor: CGFloat, colorSpaceName: CFString?)] =
      NSScreen.screens.compactMap { screen in
        guard let displayID = screen.displayID, displayID != primaryDisplayID else { return nil }
        return (
          displayID,
          screen.frame,
          screen.backingScaleFactor,
          captureManager.preferredCaptureColorSpaceName(for: screen)
        )
      }
    guard !secondaryInputs.isEmpty else { return }
    let captureManager = self.captureManager
    for input in secondaryInputs {
      let task = Task { @MainActor [weak self] in
        let snapshot = await Task.detached(priority: .userInteractive) {
          captureManager.captureFastDisplaySnapshotOffMain(
            displayID: input.displayID,
            screenFrame: input.screenFrame,
            backingScaleFactor: input.backingScaleFactor,
            colorSpaceName: input.colorSpaceName,
            excludedWindowIDs: excludedWindowIDs
          )
        }.value
        guard let self, self.activeAreaSelectionSessionID == sessionID, !Task.isCancelled else { return }
        self.lazyAreaSnapshotTasks.removeValue(forKey: input.displayID)
        guard let snapshot else { return }
        frozenSession.addSnapshot(snapshot)
        if let backdrop = frozenSession.backdrop(for: input.displayID) {
          AreaSelectionController.shared.applyBackdrop(backdrop, for: input.displayID)
        }
      }
      lazyAreaSnapshotTasks[input.displayID] = task
    }
  }

  /// Handles pressing `F` mid-selection to toggle between Frozen and Live mode for both
  /// screenshot area capture and OCR/Translate text capture.
  private func handleMidSessionFreezeToggle(
    wantsFrozen: Bool,
    sessionID: UUID,
    sessionState: AreaCaptureSessionState,
    showCursor: Bool,
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    excludeOwnApplication: Bool
  ) {
    guard activeAreaSelectionSessionID == sessionID else { return }
    if !wantsFrozen {
      cancelLazyAreaSnapshotTasks(keepSessionActive: true)
      sessionState.frozenSession?.invalidate()
      sessionState.frozenSession = nil
      AreaSelectionController.shared.setFrozenMode(false, backdrops: [:])
      return
    }

    let targetDisplayID = ScreenUtility.activeDisplayID()
    if !showCursor, !excludeDesktopIcons, !excludeDesktopWidgets,
       let fastSnapshot = captureManager.captureFastDisplaySnapshot(
         displayID: targetDisplayID,
         showCursor: false,
         excludeDesktopIcons: false,
         excludeDesktopWidgets: false,
         excludeOwnApplication: false
       ) {
      let newFrozenSession = FrozenAreaCaptureSession.fromSnapshot(fastSnapshot)
      sessionState.frozenSession?.invalidate()
      sessionState.frozenSession = newFrozenSession
      AreaSelectionController.shared.setFrozenMode(true, backdrops: newFrozenSession.backdrops)
      return
    }

    Task { @MainActor [weak self] in
      guard let self, self.activeAreaSelectionSessionID == sessionID else { return }
      do {
        let newFrozenSession = try await FrozenAreaCaptureSession.prepare(
          displayIDs: [targetDisplayID],
          showCursor: showCursor,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication,
          prefetchedContentTask: nil
        )
        guard self.activeAreaSelectionSessionID == sessionID else {
          newFrozenSession.invalidate()
          return
        }
        sessionState.frozenSession?.invalidate()
        sessionState.frozenSession = newFrozenSession
        AreaSelectionController.shared.setFrozenMode(true, backdrops: newFrozenSession.backdrops)
      } catch {
        DiagnosticLogger.shared.log(
          .warning,
          .capture,
          "Mid-session freeze toggle failed: \(error.localizedDescription)"
        )
      }
    }
  }

  private func runTextCapture(purpose: TextCapturePurpose, forceOCRWindow: Bool = false) {
    // A resnip has already hidden the previous card. Restore it if the selection can't start.
    if forceOCRWindow && (isOCRProcessing || isAreaSelectionActive) {
      OCRResultCardManager.shared.cancelResnipIfNeeded()
    }

    // A previous OCR is still capturing/recognizing: tell the user at the pointer
    // instead of silently ignoring the shortcut (which reads as the app hanging).
    if isOCRProcessing {
      DiagnosticLogger.shared.log(.debug, .ocr, "captureOCR blocked: previous OCR still processing")
      CursorBubbleController.shared.show(ocrSlowNotice?.repeatTriggerMessage ?? L10n.OCR.alreadyRunning)
      return
    }

    // Prevent multiple area captures
    if isAreaSelectionActive {
      DiagnosticLogger.shared.log(.debug, .ocr, "captureOCR blocked: area selection active")
      return
    }

    // Set flag BEFORE delay to close the race window
    isAreaSelectionActive = true
    let capturedFrontmostAppName: String? = {
      guard let app = NSWorkspace.shared.frontmostApplication,
            app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
        return nil
      }
      return app.localizedName
    }()
    let targetDisplayID = ScreenUtility.activeDisplayID()
    let excludeDesktopIcons = DesktopIconManager.shared.isIconHidingEnabled
    let excludeDesktopWidgets = DesktopIconManager.shared.isWidgetHidingEnabled
    let excludeOwnApplication = !includesOwnAppInScreenshots
    let freezesSelection = freezesAreaCapture
    DiagnosticLogger.shared.log(
      .info,
      .ocr,
      "OCR capture flow started",
      context: ["purpose": purpose.rawValue, "freeze": freezesSelection ? "true" : "false"]
    )

    // Fast-path WYSIWYG freeze at t=0ms (mirrors area capture): freeze active display
    // synchronously in ~17-25ms so subtitles, tooltips, menus, and scrolling content hold still.
    if freezesSelection, !excludeDesktopIcons, !excludeDesktopWidgets,
       let activeScreen = NSScreen.screens.first(where: { $0.displayID == targetDisplayID }) {
      let snapshotStartedAt = Date()
      var excludedWindowIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()
      if excludeOwnApplication {
        excludedWindowIDs.formUnion(visibleNormalWindowIDsForExclusion())
      }
      if let activeSnapshot = captureManager.captureFastDisplaySnapshotOffMain(
        displayID: targetDisplayID,
        screenFrame: activeScreen.frame,
        backingScaleFactor: activeScreen.backingScaleFactor,
        colorSpaceName: captureManager.preferredCaptureColorSpaceName(for: activeScreen),
        excludedWindowIDs: excludedWindowIDs
      ) {
        let frozenSession = FrozenAreaCaptureSession.fromSnapshot(activeSnapshot)
        DiagnosticLogger.shared.log(
          .info,
          .ocr,
          "Frozen OCR snapshot prepared",
          context: [
            "displayID": "\(targetDisplayID)",
            "duration_ms": "\(Int(Date().timeIntervalSince(snapshotStartedAt) * 1000))",
            "mode": "coregraphics-sync",
          ]
        )
        let immediateMenuBarPopoverCaptures = WindowSelectionQueryService.captureImmediateMenuBarPopoverCaptures(
          excludeOwnApplication: excludeOwnApplication,
          existingDisplaySnapshots: [targetDisplayID: activeSnapshot.image]
        )
        let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(excludeOwnApplication)
        startInteractiveTextSelection(
          purpose: purpose,
          forceOCRWindow: forceOCRWindow,
          capturedFrontmostAppName: capturedFrontmostAppName,
          initialFrozenSession: frozenSession,
          prefetchedContentTask: nil,
          excludeDesktopIcons: false,
          excludeDesktopWidgets: false,
          excludeOwnApplication: excludeOwnApplication,
          immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures,
          hiddenWindowSession: hiddenWindowSession
        )
        if let sessionID = activeAreaSelectionSessionID {
          startSecondaryFrozenSnapshots(
            excludingDisplayID: targetDisplayID,
            excludedWindowIDs: excludedWindowIDs,
            frozenSession: frozenSession,
            sessionID: sessionID
          )
        }
        return
      }
    }

    let prefetchedContentTask = captureManager.prefetchShareableContent(
      includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
    )
    // Retain visible menu-bar popovers before Rockshot presents its selection UI.
    let immediateMenuBarPopoverCaptures = WindowSelectionQueryService.captureImmediateMenuBarPopoverCaptures(
      excludeOwnApplication: excludeOwnApplication
    )

    // Hide only normal-level app windows (not overlay panels)
    let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(excludeOwnApplication)

    if !freezesSelection {
      DispatchQueue.main
        .asyncAfter(deadline: .now() + (hiddenWindowSession.didHideWindows ? windowHideSettleDelay : 0)) { [weak self] in
          guard let self else {
            DiagnosticLogger.shared.log(.warning, .ocr, "captureOCR: self deallocated")
            hiddenWindowSession.restore()
            AreaSelectionController.shared.cancelSelection()
            return
          }
          self.startInteractiveTextSelection(
            purpose: purpose,
            forceOCRWindow: forceOCRWindow,
            capturedFrontmostAppName: capturedFrontmostAppName,
            initialFrozenSession: nil,
            prefetchedContentTask: prefetchedContentTask,
            excludeDesktopIcons: excludeDesktopIcons,
            excludeDesktopWidgets: excludeDesktopWidgets,
            excludeOwnApplication: excludeOwnApplication,
            immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures,
            hiddenWindowSession: hiddenWindowSession
          )
        }
      return
    }

    let snapshotDelay = hiddenWindowSession.didHideWindows ? frozenSnapshotWindowHideSettleDelay : 0
    DispatchQueue.main.asyncAfter(deadline: .now() + snapshotDelay) { [weak self] in
      guard let self else {
        DiagnosticLogger.shared.log(.warning, .ocr, "captureOCR: self deallocated")
        hiddenWindowSession.restore()
        AreaSelectionController.shared.cancelSelection()
        return
      }

      Task { @MainActor in
        let frozenSession: FrozenAreaCaptureSession?
        do {
          frozenSession = try await FrozenAreaCaptureSession.prepare(
            displayIDs: [targetDisplayID],
            showCursor: false,
            excludeDesktopIcons: excludeDesktopIcons,
            excludeDesktopWidgets: excludeDesktopWidgets,
            excludeOwnApplication: excludeOwnApplication,
            prefetchedContentTask: prefetchedContentTask
          )
        } catch {
          DiagnosticLogger.shared.log(
            .warning,
            .ocr,
            "Frozen OCR snapshot failed; falling back to live selection: \(error.localizedDescription)"
          )
          frozenSession = nil
        }

        self.startInteractiveTextSelection(
          purpose: purpose,
          forceOCRWindow: forceOCRWindow,
          capturedFrontmostAppName: capturedFrontmostAppName,
          initialFrozenSession: frozenSession,
          prefetchedContentTask: prefetchedContentTask,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication,
          immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures,
          hiddenWindowSession: hiddenWindowSession
        )
      }
    }
  }

  func refreshLastOCRRegion() {
    refreshLastTextRegion(purpose: .copyText)
  }

  func refreshLastTranslateRegion() {
    refreshLastTextRegion(purpose: .translate)
  }

  /// Refreshes the last captured OCR or translation screen region in place without dimming the screen.
  private func refreshLastTextRegion(purpose: TextCapturePurpose) {
    let session: TextCaptureContinuousSession = purpose == .translate ? .translate : .ocr
    guard let rect = session.lastCaptureRect, rect.width >= 4, rect.height >= 4 else {
      runTextCapture(purpose: purpose, forceOCRWindow: purpose == .copyText)
      return
    }
    guard !isOCRProcessing, !isAreaSelectionActive else {
      CursorBubbleController.shared.show(L10n.OCR.alreadyRunning)
      return
    }
    isOCRProcessing = true
    AppStatusBarController.shared.setProcessing(true)
    CaptureRegionFlashOverlay.flash(screenRect: rect)

    let center = CGPoint(x: rect.midX, y: rect.midY)
    let matchedScreen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
    let displayID = matchedScreen?.displayID ?? ScreenUtility.activeDisplayID()
    let screenFrame = matchedScreen?.frame ?? rect
    let backingScale = matchedScreen?.backingScaleFactor ?? 2.0
    let colorSpaceName = matchedScreen?.colorSpace?.cgColorSpace?.name
    let excludedIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()
    let captureManager = self.captureManager
    let capturedFrontmostAppName: String? = {
      guard let app = NSWorkspace.shared.frontmostApplication,
            app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
        return nil
      }
      return app.localizedName
    }()

    Task { @MainActor in
      defer {
        self.isOCRProcessing = false
        AppStatusBarController.shared.setProcessing(false)
      }
      let snapshot = await Task.detached(priority: .userInitiated) {
        captureManager.captureFastDisplaySnapshotOffMain(
          displayID: displayID,
          screenFrame: screenFrame,
          backingScaleFactor: backingScale,
          colorSpaceName: colorSpaceName,
          excludedWindowIDs: excludedIDs
        )
      }.value
      guard let snapshot else {
        AppToastManager.shared.show(message: L10n.ScreenCapture.unableToCaptureSelectedArea, style: .error)
        QuickAccessSound.failed.play()
        return
      }
      let selection = AreaSelectionResult(
        target: .rect(rect),
        displayID: displayID,
        mode: .screenshot,
        displayIDs: [displayID]
      )
      guard let cropped = try? await Task.detached(priority: .userInitiated, operation: {
        try FrozenAreaCaptureSession.cropImage(
          snapshots: [displayID: snapshot],
          for: selection,
          minimumOutputScaleFactor: 1
        ).image
      }).value else {
        AppToastManager.shared.show(message: L10n.ScreenCapture.unableToCaptureSelectedArea, style: .error)
        QuickAccessSound.failed.play()
        return
      }

      let (outcome, lines) = await self.recognizeOCRText(in: cropped, preservingLayout: purpose == .copyText)
      guard let text = outcome.text?.trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty else {
        AppToastManager.shared.show(message: L10n.OCR.noTextFound, style: .warning)
        QuickAccessSound.failed.play()
        return
      }

      if purpose == .translate {
        TranslationCardManager.shared.present(
          sourceText: text,
          anchorRect: rect,
          sourceAppName: capturedFrontmostAppName,
          captureRect: rect
        )
      } else {
        let isPinned = OCRResultCardManager.shared.model?.isPinned == true
        TextCaptureContinuousSession.ocr.record(
          sourceText: text,
          captureRect: rect,
          sourceAppName: capturedFrontmostAppName,
          isPinned: isPinned
        )
        if OCRResultCardManager.shared.isVisible {
          if let model = OCRResultCardManager.shared.model {
            OCRResultCardManager.shared.completeRecognition(
              for: model,
              text: text,
              autoCopied: false,
              structuredContent: OCRStructuredCache.shared.content(forClipboardText: text),
              entities: Self.detectActionableEntities(in: text, qrPayloads: []),
              lines: lines
            )
          }
        } else {
          let model = OCRResultCardManager.shared.presentRecognizing(
            anchorRect: rect,
            sourceAppName: capturedFrontmostAppName
          )
          OCRResultCardManager.shared.attachImage(cropped, to: model)
          OCRResultCardManager.shared.completeRecognition(
            for: model,
            text: text,
            autoCopied: false,
            structuredContent: OCRStructuredCache.shared.content(forClipboardText: text),
            entities: Self.detectActionableEntities(in: text, qrPayloads: []),
            lines: lines
          )
        }
      }
      QuickAccessSound.complete.play()
    }
  }

  private func captureTextSelectionImage(
    selection: AreaSelectionResult,
    frozenSession: FrozenAreaCaptureSession?,
    mouseUpSnapshots: [FrozenDisplaySnapshot],
    immediateMenuBarPopoverCaptures: [ImmediateMenuBarPopoverCapture],
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    excludeOwnApplication: Bool,
    prefetchedContentTask: ShareableContentPrefetchTask?
  ) async throws -> (image: CGImage, capturedFromFrozenFrame: Bool)? {
    if let windowTarget = selection.target.windowTarget,
       let retained = immediateMenuBarPopoverCaptures.first(where: {
         $0.target.windowID == windowTarget.windowID
       }) {
      frozenSession?.invalidate()
      return (retained.image, frozenSession != nil)
    }

    if let frozenSession,
       selection.spansMultipleDisplays || frozenSession.containsSnapshot(for: selection.displayID) {
      do {
        if selection.spansMultipleDisplays {
          try await ensureFrozenSnapshots(
            for: selection.displayIDs,
            frozenSession: frozenSession,
            prefetchedContentTask: prefetchedContentTask,
            showCursor: false,
            excludeDesktopIcons: excludeDesktopIcons,
            excludeDesktopWidgets: excludeDesktopWidgets,
            excludeOwnApplication: excludeOwnApplication
          )
        }
        let snapshotsByID = frozenSession.allSnapshots()
        let cropResult: FrozenAreaCropResult
        if selection.spansMultipleDisplays {
          cropResult = try await Task.detached {
            try FrozenAreaCaptureSession.cropCompositeImage(
              snapshots: snapshotsByID,
              for: selection,
              minimumOutputScaleFactor: 1
            )
          }.value
        } else {
          cropResult = try await Task.detached {
            try FrozenAreaCaptureSession.cropImage(
              snapshots: snapshotsByID,
              for: selection,
              minimumOutputScaleFactor: 1
            )
          }.value
        }
        frozenSession.invalidate()
        return (cropResult.image, true)
      } catch {
        frozenSession.invalidate()
        DiagnosticLogger.shared.log(
          .warning,
          .ocr,
          "Frozen OCR crop failed; falling back to live capture: \(error.localizedDescription)"
        )
      }
    } else {
      frozenSession?.invalidate()
    }

    guard let liveCapture = try await captureLiveSelectionImage(
      selection: selection,
      mouseUpSnapshots: mouseUpSnapshots,
      immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures,
      excludeDesktopIcons: excludeDesktopIcons,
      excludeDesktopWidgets: excludeDesktopWidgets,
      excludeOwnApplication: excludeOwnApplication,
      prefetchedContentTask: prefetchedContentTask
    ) else { return nil }
    return (liveCapture.image, false)
  }

  private func startInteractiveTextSelection(
    purpose: TextCapturePurpose,
    forceOCRWindow: Bool,
    capturedFrontmostAppName: String?,
    initialFrozenSession: FrozenAreaCaptureSession?,
    prefetchedContentTask: ShareableContentPrefetchTask?,
    excludeDesktopIcons: Bool,
    excludeDesktopWidgets: Bool,
    excludeOwnApplication: Bool,
    immediateMenuBarPopoverCaptures: [ImmediateMenuBarPopoverCapture],
    hiddenWindowSession: HiddenWindowSession
  ) {
    cancelLazyAreaSnapshotTasks()
    let sessionID = UUID()
    activeAreaSelectionSessionID = sessionID
    let sessionState = AreaCaptureSessionState(frozenSession: initialFrozenSession)
    let continuousSession: TextCaptureContinuousSession = purpose == .translate ? .translate : .ocr
    let effectiveForceOCRWindow = forceOCRWindow
      || (purpose == .copyText && OCRResultCardManager.shared.isVisible && OCRResultCardManager.shared.model?.isPinned == true)
    let ghostHintRect = continuousSession.lastCaptureRect
    var queuedRecognitionTasks: [Task<TextCaptureStreamEntry?, Never>] = []

    // Keep `dismissesAfterSelection: false` so live sessions (or sessions unfrozen via `F`)
    // secure synchronous mouse-up snapshots before dismissing.
    AreaSelectionController.shared.startSelection(
      mode: .screenshot,
      backdrops: initialFrozenSession?.backdrops ?? [:],
      applicationConfiguration: AreaSelectionApplicationConfiguration(
        prefetchedContentTask: prefetchedContentTask,
        excludeOwnApplication: excludeOwnApplication,
        immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures
      ),
      initialInteractionMode: .manualRegion,
      dismissesAfterSelection: false,
      onDisplayActivationRequested: { [weak self] displayID in
        guard let self, let frozenSession = sessionState.frozenSession else { return }
        self.prepareLazyFrozenDisplay(
          displayID,
          sessionID: sessionID,
          frozenSession: frozenSession,
          prefetchedContentTask: prefetchedContentTask,
          showCursor: false,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication
        )
      },
      onTransitionRecapture: { [weak self] in
        guard let self, let frozenSession = sessionState.frozenSession else { return }
        self.refreshFrozenDisplaysAfterTransition(
          sessionID: sessionID,
          frozenSession: frozenSession,
          showCursor: false,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication
        )
      },
      isFrozen: sessionState.isFrozen,
      onFreezeToggleRequested: { [weak self] wantsFrozen in
        self?.handleMidSessionFreezeToggle(
          wantsFrozen: wantsFrozen,
          sessionID: sessionID,
          sessionState: sessionState,
          showCursor: false,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: excludeOwnApplication
        )
      },
      ghostHintRect: ghostHintRect,
      allowsMultiSelect: true,
      onQueuedSelectionAdded: { [weak self] queuedSelection, _ in
        guard let self else { return }
        let queuedRect = queuedSelection.rect
        let frozenSnapshotCopy = sessionState.frozenSession?.allSnapshots() ?? [:]
        let mouseUpSnapshots: [FrozenDisplaySnapshot] = frozenSnapshotCopy.isEmpty
          ? self.captureLiveMouseUpSnapshots(
            selection: queuedSelection,
            showCursor: false,
            excludeDesktopIcons: excludeDesktopIcons,
            excludeDesktopWidgets: excludeDesktopWidgets
          )
          : []
        let activeRetainedPopovers = AreaSelectionController.shared.retainedMenuBarPopoverCapturesForSession
        let effectivePopovers = activeRetainedPopovers.isEmpty
          ? immediateMenuBarPopoverCaptures
          : activeRetainedPopovers

        let task = Task { @MainActor [weak self] () -> TextCaptureStreamEntry? in
          guard let self else { return nil }
          let croppedImage: CGImage?
          if !frozenSnapshotCopy.isEmpty {
            croppedImage = try? await Task.detached(priority: .userInitiated) {
              if queuedSelection.spansMultipleDisplays {
                return try FrozenAreaCaptureSession.cropCompositeImage(
                  snapshots: frozenSnapshotCopy,
                  for: queuedSelection,
                  minimumOutputScaleFactor: 1
                ).image
              }
              return try FrozenAreaCaptureSession.cropImage(
                snapshots: frozenSnapshotCopy,
                for: queuedSelection,
                minimumOutputScaleFactor: 1
              ).image
            }.value
          } else {
            croppedImage = try? await self.captureTextSelectionImage(
              selection: queuedSelection,
              frozenSession: nil,
              mouseUpSnapshots: mouseUpSnapshots,
              immediateMenuBarPopoverCaptures: effectivePopovers,
              excludeDesktopIcons: excludeDesktopIcons,
              excludeDesktopWidgets: excludeDesktopWidgets,
              excludeOwnApplication: excludeOwnApplication,
              prefetchedContentTask: prefetchedContentTask
            )?.image
          }
          guard let croppedImage else { return nil }
          let (outcome, _) = await self.recognizeOCRText(in: croppedImage, preservingLayout: false)
          guard let text = outcome.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                !text.isEmpty else {
            return nil
          }
          return TextCaptureStreamEntry(
            captureRect: queuedRect,
            sourceText: text,
            sourceAppName: capturedFrontmostAppName
          )
        }
        queuedRecognitionTasks.append(task)
      },
      onMultiSelectCompleted: { [weak self] results in
        guard let self else {
          sessionState.frozenSession?.invalidate()
          hiddenWindowSession.restore()
          return
        }
        let pendingTasks = queuedRecognitionTasks
        queuedRecognitionTasks.removeAll()
        if sessionState.frozenSession != nil {
          self.cancelLazyAreaSnapshotTasks(clearFailures: false)
        }
        self.isAreaSelectionActive = false
        self.isOCRProcessing = true
        AppStatusBarController.shared.setProcessing(true)
        let lastAnchor = results.last?.rect ?? .zero

        Task { @MainActor in
          defer {
            sessionState.frozenSession?.invalidate()
            self.lazyAreaSnapshotFailedDisplayIDs.removeAll()
            self.isOCRProcessing = false
            AppStatusBarController.shared.setProcessing(false)
            hiddenWindowSession.restore()
          }
          var entries: [TextCaptureStreamEntry] = []
          for task in pendingTasks {
            if let entry = await task.value {
              entries.append(entry)
            }
          }
          guard !entries.isEmpty else {
            if purpose == .translate {
              TranslationCardManager.shared.cancelResnipIfNeeded()
            } else {
              OCRResultCardManager.shared.cancelResnipIfNeeded()
            }
            AppToastManager.shared.show(message: L10n.OCR.noTextFound, style: .warning)
            QuickAccessSound.failed.play()
            return
          }
          if purpose == .translate {
            TranslationCardManager.shared.presentBatchStream(
              entries: entries,
              anchorRect: lastAnchor,
              sourceAppName: capturedFrontmostAppName
            )
          } else {
            OCRResultCardManager.shared.presentBatchStream(
              entries: entries,
              anchorRect: lastAnchor,
              sourceAppName: capturedFrontmostAppName
            )
          }
          QuickAccessSound.complete.play()
        }
      }
    ) { [weak self] selection in
      guard let self else {
        DiagnosticLogger.shared.log(.warning, .ocr, "captureOCR completion: self deallocated")
        sessionState.frozenSession?.invalidate()
        hiddenWindowSession.restore()
        return
      }

      guard let selection else {
        queuedRecognitionTasks.forEach { $0.cancel() }
        queuedRecognitionTasks.removeAll()
        self.cancelLazyAreaSnapshotTasks()
        sessionState.frozenSession?.invalidate()
        sessionState.frozenSession = nil
        self.isAreaSelectionActive = false
        hiddenWindowSession.restore()
        if purpose == .translate {
          TranslationCardManager.shared.cancelResnipIfNeeded()
        } else {
          OCRResultCardManager.shared.cancelResnipIfNeeded()
        }
        DiagnosticLogger.shared.log(.info, .ocr, "OCR capture cancelled")
        return
      }

      let selectedRect = selection.rect
      // Prefer the actual release event if available. The modifier can
      // already be up when the selection callback handles a queued event.
      let event = NSApp.currentEvent
      let flags = event?.type == .leftMouseUp ? event?.modifierFlags : nil
      let optionModifierHeld = (flags ?? NSEvent.modifierFlags).contains(.option)
      let ocrDeliveryPlan = purpose == .copyText
        ? OCRDeliveryPolicy.resolve(
          afterAction: OCRAfterAction.current(),
          windowAutoCopy: OCRAfterAction.windowAutoCopy(),
          optionModifierHeld: optionModifierHeld,
          forceWindow: effectiveForceOCRWindow
        )
        : OCRDeliveryPlan(openWindow: false, autoCopy: false)
      let frozenSession = sessionState.frozenSession
      let activeRetainedPopovers = AreaSelectionController.shared.retainedMenuBarPopoverCapturesForSession
      let effectivePopovers = activeRetainedPopovers.isEmpty
        ? immediateMenuBarPopoverCaptures
        : activeRetainedPopovers

      DiagnosticLogger.shared.log(
        .info,
        .ocr,
        "OCR area selected",
        context: [
          "rect": "\(Int(selectedRect.width))x\(Int(selectedRect.height))",
          "frozen": frozenSession != nil ? "true" : "false",
        ]
      )

      // In live mode (or after toggling `F` off), synchronously snapshot every display the
      // selection touches before dismissing the overlay. Frozen mode already holds the pixels.
      let mouseUpSnapshots: [FrozenDisplaySnapshot] = frozenSession == nil
        ? self.captureLiveMouseUpSnapshots(
          selection: selection,
          showCursor: false,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets
        )
        : []

      AreaSelectionController.shared.cancelSelection()
      if frozenSession != nil {
        self.cancelLazyAreaSnapshotTasks(clearFailures: false)
      }
      self.isAreaSelectionActive = false
      self.isOCRProcessing = true
      let clipboardChangeCount = NSPasteboard.general.changeCount

      let translatesInPlace = purpose == .translate
        && TranslateCapturePolicy.resolve(
          presentation: TranslateCapturePresentation.current(),
          optionModifierHeld: optionModifierHeld
        ) == .inPlaceImage
      let opensOCRWindow = purpose == .copyText && ocrDeliveryPlan.openWindow
      let suppressesProgressToast = purpose == .translate
        || opensOCRWindow
        || AppStatusBarController.shared.isMenuBarIconVisible
      let progressToast: AppToastHandle? = suppressesProgressToast
        ? nil
        : AppToastManager.shared.show(
          message: L10n.OCR.capturingContent,
          style: .info,
          duration: nil,
          variant: .compact,
          iconMode: .spinner
        )

      let slowNotice = OCRSlowRunNotice(progressToast: progressToast)
      self.ocrSlowNotice = slowNotice

      Task { @MainActor in
        var progressToastResolved = false
        var recognizingOCRCardModel: OCRResultCardModel?
        var recognizingTranslateCardModel: TranslationCardModel?
        // A missing mouse-up snapshot or failed crop falls back to live display capture.
        // Only present the analysis window once that read finishes, so the window
        // cannot appear in the region being analyzed.
        @MainActor func presentOCRWindowIfNeeded() {
          guard opensOCRWindow, recognizingOCRCardModel == nil else { return }
          recognizingOCRCardModel = OCRResultCardManager.shared.presentRecognizing(
            anchorRect: selectedRect,
            sourceAppName: capturedFrontmostAppName
          )
        }

        // Closing or replacing an in-progress window invalidates its pending side effects,
        // including any automatic clipboard write after recognition.
        @MainActor func acceptsResult() -> Bool {
          guard !Task.isCancelled else { return false }
          guard let recognizingOCRCardModel else { return true }
          return OCRResultCardManager.shared.model === recognizingOCRCardModel
        }

        defer {
          frozenSession?.invalidate()
          self.lazyAreaSnapshotFailedDisplayIDs.removeAll()
          self.isOCRProcessing = false
          self.ocrSlowNotice = nil
          slowNotice.dismiss()
          hiddenWindowSession.restore()
          if let progressToast, !progressToastResolved {
            AppToastManager.shared.dismiss(progressToast)
          }
        }
        if frozenSession == nil {
          await Task.yield()
        }
        guard acceptsResult() else { return }

        do {
          let operationStartTime = CFAbsoluteTimeGetCurrent()

          // Show menubar spinner for processing feedback
          AppStatusBarController.shared.setProcessing(true)

          // Capture the screen region (frozen crop fast-path or live fallback)
          let captureStartTime = CFAbsoluteTimeGetCurrent()
          let captured = try await self.captureTextSelectionImage(
            selection: selection,
            frozenSession: frozenSession,
            mouseUpSnapshots: mouseUpSnapshots,
            immediateMenuBarPopoverCaptures: effectivePopovers,
            excludeDesktopIcons: excludeDesktopIcons,
            excludeDesktopWidgets: excludeDesktopWidgets,
            excludeOwnApplication: excludeOwnApplication,
            prefetchedContentTask: prefetchedContentTask
          )
          guard acceptsResult() else {
            AppStatusBarController.shared.setProcessing(false)
            return
          }
          presentOCRWindowIfNeeded()
          guard let captured else {
            AppStatusBarController.shared.setProcessing(false)
            if let cardModel = recognizingTranslateCardModel {
              TranslationCardManager.shared.failRecognition(
                for: cardModel,
                message: L10n.ScreenCapture.unableToCaptureSelectedArea
              )
            } else if let ocrCardModel = recognizingOCRCardModel {
              OCRResultCardManager.shared.failRecognition(
                for: ocrCardModel,
                message: L10n.ScreenCapture.unableToCaptureSelectedArea
              )
            } else {
              if purpose == .translate {
                TranslationCardManager.shared.cancelResnipIfNeeded()
              }
              AppToastManager.shared.show(
                message: L10n.ScreenCapture.unableToCaptureSelectedArea,
                style: .error,
                position: .bottomCenter
              )
            }
            QuickAccessSound.failed.play()
            return
          }
          let image = captured.image
          if let ocrCardModel = recognizingOCRCardModel {
            OCRResultCardManager.shared.attachImage(image, to: ocrCardModel)
          }
          if purpose == .translate {
            let capturedImage = NSImage(cgImage: image, size: selectedRect.size)
            recognizingTranslateCardModel = TranslationCardManager.shared.presentComparison(
              image: capturedImage,
              sourceText: nil,
              anchorRect: selectedRect,
              sourceAppName: capturedFrontmostAppName,
              startsWithOverlayImage: translatesInPlace
            )
          }
          let captureDurationMs = Self.elapsedMilliseconds(since: captureStartTime)

          let processingStartTime = CFAbsoluteTimeGetCurrent()
          slowNotice.start()
          // Live AX returns flat text. Both frozen frames and on-image selection
          // need the recognition result to come from the exact captured pixels.
          let needsLayout = recognizingOCRCardModel != nil
          let shouldQueryAXDirectText = !needsLayout && OCRDeliveryPolicy.shouldUseAccessibilityDirectRead(
            capturedFromFrozenFrame: captured.capturedFromFrozenFrame
          )
          let axDirectText: String? = shouldQueryAXDirectText
            ? await Task.detached(priority: .userInitiated) {
              AccessibilityTextReader.extractText(inAppKitRect: selectedRect)
            }.value
            : nil
              let textOutcome: OCRTextOutcome
              var lines: [OCRTextLine] = []
              let usedAccessibilityDirectRead: Bool
              var optionalQRResult: QRCodeDetectionResult?

              if purpose == .translate {
                let visionOutcome = await self.recognizeOCRText(in: image).outcome
                let visionTextCount = visionOutcome.text?.count ?? 0
                if let axDirectText, axDirectText.count >= visionTextCount, axDirectText.count > 0 {
                  textOutcome = .recognized(axDirectText)
                  usedAccessibilityDirectRead = true
                } else {
                  textOutcome = visionOutcome
                  usedAccessibilityDirectRead = false
                }
              } else {
                async let qrResultTask = self.detectQRCodes(in: image)
                if let axDirectText {
                  textOutcome = .recognized(axDirectText)
                  usedAccessibilityDirectRead = true
                } else {
                  (textOutcome, lines) = await self.recognizeOCRText(in: image, preservingLayout: needsLayout)
                  usedAccessibilityDirectRead = false
                }
                optionalQRResult = await qrResultTask
              }
              slowNotice.stop()
              let recognizedText = textOutcome.text
              let processingDuration = CFAbsoluteTimeGetCurrent() - processingStartTime
              let processingDurationMs = Self.elapsedMilliseconds(since: processingStartTime)
              let totalDurationMs = Self.elapsedMilliseconds(since: operationStartTime)

              if purpose == .translate {
                AppStatusBarController.shared.setProcessing(false)
                let performanceContext = [
                  "purpose": purpose.rawValue,
                  "captureMs": captureDurationMs,
                  "processingMs": processingDurationMs,
                  "totalMs": totalDurationMs,
                ]
                if let failure = textOutcome.failure {
                  if let cardModel = recognizingTranslateCardModel {
                    TranslationCardManager.shared.failRecognition(for: cardModel, message: failure.localizedDescription)
                  } else {
                    TranslationCardManager.shared.cancelResnipIfNeeded()
                    AppToastManager.shared.show(message: failure.localizedDescription, style: .error, duration: 4)
                  }
                  QuickAccessSound.failed.play()
                  return
                }
                guard let recognizedText,
                      !recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                  if let cardModel = recognizingTranslateCardModel {
                    TranslationCardManager.shared.failRecognition(for: cardModel, message: L10n.OCR.noTextFound)
                  } else {
                    TranslationCardManager.shared.cancelResnipIfNeeded()
                    AppToastManager.shared.show(message: L10n.OCR.noTextFound, style: .warning)
                  }
                  DiagnosticLogger.shared.log(
                    .warning,
                    .ocr,
                    "Translate capture found no text",
                    context: performanceContext
                  )
                  QuickAccessSound.failed.play()
                  return
                }
                var context = performanceContext
                context["chars"] = "\(recognizedText.count)"
                DiagnosticLogger.shared.log(.info, .ocr, "Translate capture recognized text", context: context)
                if let cardModel = recognizingTranslateCardModel {
                  TextCaptureContinuousSession.translate.record(
                    sourceText: recognizedText,
                    captureRect: selectedRect,
                    sourceAppName: capturedFrontmostAppName,
                    isPinned: cardModel.isPinned
                  )
                  TranslationCardManager.shared.completeRecognition(for: cardModel, text: recognizedText)
                } else {
                  TranslationCardManager.shared.present(
                    sourceText: recognizedText,
                    anchorRect: selectedRect,
                    sourceAppName: capturedFrontmostAppName,
                    captureRect: selectedRect
                  )
                }
                return
              }

              let qrResult = optionalQRResult ?? QRCodeDetectionResult(detections: [], unsupportedPayloadCount: 0)
              let clipboardText = OCRQRPayloadComposer.compose(
                recognizedText: recognizedText,
                qrDetections: qrResult.detections,
                qrSectionTitle: L10n.OCR.qrCodesLabel
              )
              let performanceContext = [
                "captureMs": captureDurationMs,
                "processingMs": processingDurationMs,
                "totalMs": totalDurationMs,
              ]

              AppStatusBarController.shared.setProcessing(false)

              if let ocrCardModel = recognizingOCRCardModel {
                guard acceptsResult() else { return }
                guard let clipboardText else {
                  let failureMessage: String
                  if let failure = textOutcome.failure {
                    failureMessage = failure.localizedDescription
                    DiagnosticLogger.shared.log(.error, .ocr, "OCR window capture failed: recognition error", context: performanceContext)
                  } else if qrResult.unsupportedPayloadCount > 0 {
                    failureMessage = L10n.OCR.qrTextOnlyUnsupported
                    DiagnosticLogger.shared.log(.warning, .ocr, "OCR window capture found unsupported QR payloads", context: performanceContext)
                  } else {
                    failureMessage = L10n.OCR.noTextFound
                    DiagnosticLogger.shared.log(.warning, .ocr, "OCR window capture found no text or QR payload", context: performanceContext)
                  }
                  OCRResultCardManager.shared.failRecognition(for: ocrCardModel, message: failureMessage)
                  QuickAccessSound.failed.play()
                  return
                }

                let structuredContent = await Task.detached(priority: .userInitiated) {
                  OCRStructuredCache.shared.content(forClipboardText: clipboardText)
                }.value
                guard acceptsResult() else { return }
                let entities = Self.detectActionableEntities(
                  in: clipboardText,
                  qrPayloads: qrResult.detections.map(\.payload)
                )
                let shouldAutoCopy = ocrDeliveryPlan.autoCopy && !OCRDeliveryPolicy.shouldHoldClipboard(
                  elapsed: processingDuration,
                  changeCountAtStart: clipboardChangeCount,
                  currentChangeCount: NSPasteboard.general.changeCount
                )
                if shouldAutoCopy {
                  ClipboardHelper.copyText(clipboardText)
                  QuickAccessSound.complete.play()
                }
                TextCaptureContinuousSession.ocr.record(
                  sourceText: clipboardText,
                  captureRect: selectedRect,
                  sourceAppName: capturedFrontmostAppName,
                  isPinned: ocrCardModel.isPinned
                )
                OCRResultCardManager.shared.completeRecognition(
                  for: ocrCardModel,
                  text: clipboardText,
                  autoCopied: shouldAutoCopy,
                  structuredContent: structuredContent,
                  entities: entities,
                  lines: lines
                )
                var windowContext = performanceContext
                windowContext["chars"] = "\(clipboardText.count)"
                windowContext["autoCopied"] = "\(shouldAutoCopy)"
                windowContext["entityCount"] = "\(entities.count)"
                if let structuredContent {
                  windowContext["structured"] = structuredContent.diagnosticName
                }
                DiagnosticLogger.shared.log(.info, .ocr, "OCR result window populated", context: windowContext)
                return
              }

              guard let clipboardText else {
                if let failure = textOutcome.failure {
                  TranslationCardManager.shared.cancelResnipIfNeeded()
                  if let progressToast {
                    AppToastManager.shared.update(
                      progressToast,
                      message: failure.localizedDescription,
                      style: .error,
                      duration: 4,
                      variant: .compact
                    )
                    progressToastResolved = true
                  }
                  DiagnosticLogger.shared.log(.error, .ocr, "OCR capture failed: recognition error", context: performanceContext)
                  OCRResultNotifier.shared.report(.failure(for: failure))
                  QuickAccessSound.failed.play()
                  return
                }
                if let progressToast {
                  AppToastManager.shared.update(
                    progressToast,
                    message: qrResult.unsupportedPayloadCount > 0
                      ? L10n.OCR.qrTextOnlyUnsupported
                      : L10n.OCR.noTextFound,
                    style: .warning,
                    duration: 2.5,
                    variant: .compact
                  )
                  progressToastResolved = true
                }
                if qrResult.unsupportedPayloadCount > 0 {
                  var context = performanceContext
                  context["unsupportedQRCount"] = "\(qrResult.unsupportedPayloadCount)"
                  DiagnosticLogger.shared.log(
                    .warning,
                    .ocr,
                    "OCR QR capture found unsupported QR payloads",
                    context: context
                  )
                  OCRResultNotifier.shared.report(.qrTextOnlyUnsupported)
                } else {
                  DiagnosticLogger.shared.log(
                    .warning,
                    .ocr,
                    "OCR capture failed: no text or QR payload found",
                    context: performanceContext
                  )
                  OCRResultNotifier.shared.report(.noText)
                }
                QuickAccessSound.failed.play()
                return
              }

              let pasteboard = NSPasteboard.general
              if OCRDeliveryPolicy.shouldHoldClipboard(
                elapsed: processingDuration,
                changeCountAtStart: clipboardChangeCount,
                currentChangeCount: pasteboard.changeCount
              ) {
                DiagnosticLogger.shared.log(
                  .info,
                  .ocr,
                  "OCR text held: clipboard changed during slow recognition",
                  context: performanceContext
                )
                OCRPendingResultPrompt.shared.showCopy(text: clipboardText) {
                  ClipboardHelper.copyText(clipboardText)
                  TextCaptureContinuousSession.ocr.record(
                    sourceText: clipboardText,
                    captureRect: selectedRect,
                    sourceAppName: capturedFrontmostAppName,
                    isPinned: false
                  )
                  AppToastManager.shared.show(
                    message: L10n.Common.copiedToClipboard,
                    style: .success,
                    position: .bottomCenter
                  )
                  Self.offerDetectedEntities(
                    in: clipboardText,
                    qrPayloads: qrResult.detections.map(\.payload)
                  )
                }
                if OCRResultNotifier.isEnabled() {
                  QuickAccessSound.complete.play()
                }
                return
              }
              ClipboardHelper.copyText(clipboardText)
              TextCaptureContinuousSession.ocr.record(
                sourceText: clipboardText,
                captureRect: selectedRect,
                sourceAppName: capturedFrontmostAppName,
                isPinned: false
              )

              var successContext = performanceContext
              successContext["chars"] = "\(clipboardText.count)"
              successContext["qrCount"] = "\(qrResult.detections.count)"
              successContext["unsupportedQRCount"] = "\(qrResult.unsupportedPayloadCount)"
              DiagnosticLogger.shared.log(.info, .ocr, "OCR text copied to clipboard", context: successContext)

              if let progressToast {
                AppToastManager.shared.update(
                  progressToast,
                  message: usedAccessibilityDirectRead
                    ? L10n.SmartOCR.axDirectReadCopiedToast
                    : L10n.Common.copiedToClipboard,
                  style: .success,
                  duration: 2.0,
                  variant: .compact
                )
                progressToastResolved = true
              }

              OCRResultNotifier.shared.report(.copied(clipboardText))
              if OCRResultNotifier.isEnabled() {
                QuickAccessSound.complete.play()
              }

              Self.offerDetectedEntities(
                in: clipboardText,
                qrPayloads: qrResult.detections.map(\.payload)
              )

              // Only QR content was copied: say that the text itself was not read.
              if let failure = textOutcome.failure {
                AppToastManager.shared.show(message: failure.localizedDescription, style: .warning, duration: 4)
              }

            } catch {
              // Error feedback
              AppStatusBarController.shared.setProcessing(false)
              guard acceptsResult() else { return }
              presentOCRWindowIfNeeded()
              DiagnosticLogger.shared.logError(.ocr, error, "OCR capture failed")
              if let cardModel = recognizingTranslateCardModel {
                TranslationCardManager.shared.failRecognition(
                  for: cardModel,
                  message: error.localizedDescription
                )
              } else if purpose == .translate {
                TranslationCardManager.shared.cancelResnipIfNeeded()
                AppToastManager.shared.show(message: error.localizedDescription, style: .error, duration: 4)
              } else if let ocrCardModel = recognizingOCRCardModel {
                OCRResultCardManager.shared.failRecognition(
                  for: ocrCardModel,
                  message: error.localizedDescription
                )
              } else if let progressToast {
                AppToastManager.shared.update(
                  progressToast,
                  message: error.localizedDescription,
                  style: .error,
                  duration: 2.5,
                  variant: .compact
                )
                progressToastResolved = true
              }
              if purpose != .translate && recognizingOCRCardModel == nil {
                OCRResultNotifier.shared.report(.failed(errorDescription: error.localizedDescription))
              }
              QuickAccessSound.failed.play()
            }
          }
        }
        VisionOCRWorker.prewarmHelper()
      }

  private func detectQRCodes(in image: CGImage) async -> QRCodeDetectionResult {
    let startTime = CFAbsoluteTimeGetCurrent()

    do {
      // QRCodeService runs Vision on the OCR work queue itself.
      let result = try await QRCodeService.shared.detect(in: image)

      if result.hasCopyablePayloads || result.unsupportedPayloadCount > 0 {
        DiagnosticLogger.shared.log(
          .info,
          .ocr,
          "OCR QR detection completed",
          context: [
            "qrCount": "\(result.detections.count)",
            "unsupportedQRCount": "\(result.unsupportedPayloadCount)",
            "payloadTypes": result.detections
              .map(\.classification.diagnosticName)
              .joined(separator: ","),
            "durationMs": Self.elapsedMilliseconds(since: startTime),
          ]
        )
      } else {
        DiagnosticLogger.shared.log(
          .debug,
          .ocr,
          "OCR QR detection completed without QR payloads",
          context: ["durationMs": Self.elapsedMilliseconds(since: startTime)]
        )
      }
      return result
    } catch {
      DiagnosticLogger.shared.logError(
        .ocr,
        error,
        "OCR QR detection failed",
        context: ["durationMs": Self.elapsedMilliseconds(since: startTime)]
      )
      return .empty
    }
  }

  private static func detectActionableEntities(in text: String, qrPayloads: [String] = []) -> [OCRActionableEntity] {
    let entityPromptEnabled = UserDefaults.standard
      .object(forKey: PreferencesKeys.ocrLinkDetectionEnabled) as? Bool ?? true
    guard entityPromptEnabled else { return [] }
    return OCRLinkDetector.detectEntities(
      in: text,
      qrPayloads: qrPayloads,
      options: OCREntityDetectionOptions.load()
    )
  }

  private static func offerDetectedEntities(in text: String, qrPayloads: [String] = []) {
    let entities = detectActionableEntities(in: text, qrPayloads: qrPayloads)
    if !entities.isEmpty {
      OCRLinkPromptManager.shared.show(entities: entities)
    }
  }

  private func recognizeOCRText(
    in image: CGImage,
    preservingLayout: Bool = false
  ) async -> (outcome: OCRTextOutcome, lines: [OCRTextLine]) {
    let startTime = CFAbsoluteTimeGetCurrent()

    do {
      let request = OCRRequest(
        image: image,
        preferredLanguageIdentifier: AppLanguageManager.shared.activeOCRLanguageIdentifier,
        contentType: .interfaceText
      )
      let text: String
      let lines: [OCRTextLine]
      if preservingLayout {
        let provider = OCRModelResolver().resolveStoredSelection().provider
        switch provider.engine {
        case .vision:
          let vision = try await OCRService.shared.recognizeLayout(request)
          let aspect = CGFloat(image.width) / CGFloat(image.height)
          let transcript = OCRAnalysisTranscript(lines: vision.lines, aspectRatio: aspect)
          lines = transcript.lines
          if !transcript.hasSeparateColumns {
            OCRStructuredCache.shared.record(text: transcript.text, lines: lines, aspectRatio: aspect)
          }
          text = transcript.text
        case .remote:
          // The selected endpoint supplies the text once. Only Vision reads the image
          // for line positions, and unavailable local geometry must not discard that text.
          async let layout = try? OCRService.shared.recognizeLayout(request)
          text = try await provider.recognize(request).text
          lines = await layout?.lines ?? []
        }
      } else {
        text = try await OCRService.shared.recognize(request).text
        lines = []
      }
      DiagnosticLogger.shared.log(
        .debug,
        .ocr,
        "OCR text recognition timing",
        context: ["durationMs": Self.elapsedMilliseconds(since: startTime)]
      )
      return (.recognized(text), lines)
    } catch OCRError.noTextFound {
      DiagnosticLogger.shared.log(
        .debug,
        .ocr,
        "OCR text recognition found no text",
        context: ["durationMs": Self.elapsedMilliseconds(since: startTime)]
      )
      return (.noText, [])
    } catch {
      DiagnosticLogger.shared.logError(
        .ocr,
        error,
        "OCR text recognition failed",
        context: ["durationMs": Self.elapsedMilliseconds(since: startTime)]
      )
      return (.failed(error), [])
    }
  }

  private static func elapsedMilliseconds(since startTime: CFAbsoluteTime) -> String {
    String(format: "%.1f", (CFAbsoluteTimeGetCurrent() - startTime) * 1000)
  }

  // MARK: - Object Cutout Capture

  func captureObjectCutout() {
    // Feature gate: keep app compatible on macOS 13 while disabling this flow safely.
    guard #available(macOS 14.0, *) else {
      DiagnosticLogger.shared.log(.warning, .capture, "Object cutout unavailable: macOS < 14")
      lastCaptureResult = .failure(.unavailable(L10n.ForegroundCutout.unsupportedOS))
      AppToastManager.shared.show(
        message: L10n.ForegroundCutout.unsupportedOS,
        style: .warning,
        position: .bottomCenter
      )
      QuickAccessSound.failed.play()
      return
    }

    // Prevent multiple area captures
    if isAreaSelectionActive {
      DiagnosticLogger.shared.log(.debug, .capture, "captureObjectCutout blocked: area selection active")
      return
    }

    guard
      let resolvedSaveDirectory = fileAccessManager.ensureExportDirectoryForOperation(
        promptMessage: L10n.Recording.chooseSaveLocationMessage
      )
    else {
      lastCaptureResult = .failure(.saveFailed(L10n.ScreenCapture.saveLocationPermissionRequired))
      return
    }
    saveDirectory = resolvedSaveDirectory

    let captureContext = CaptureContext.fromFrontmostApp()

    isAreaSelectionActive = true
    DiagnosticLogger.shared.log(.info, .capture, "Object cutout flow started")
    let excludeDesktopIcons = DesktopIconManager.shared.isIconHidingEnabled
    let excludeDesktopWidgets = DesktopIconManager.shared.isWidgetHidingEnabled
    let excludeOwnApplication = !includesOwnAppInScreenshots
    let prefetchedContentTask = captureManager.prefetchShareableContent(
      includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
    )
    // Same transient-UI preservation as live area capture (⌘⇧4): retain the pixels of
    // any visible menu-bar popover before Rockshot presents its selection UI — menu
    // extras may close as a side effect of global-hotkey handling or overlay ordering.
    let immediateMenuBarPopoverCaptures = WindowSelectionQueryService.captureImmediateMenuBarPopoverCaptures(
      excludeOwnApplication: excludeOwnApplication
    )

    // Hide only normal-level app windows (not overlay panels)
    let hiddenWindowSession = hideVisibleNormalWindowsIfNeeded(excludeOwnApplication)

    DispatchQueue.main
      .asyncAfter(deadline: .now() + (hiddenWindowSession.didHideWindows ? windowHideSettleDelay : 0)) { [weak self] in
        guard let self else {
          DiagnosticLogger.shared.log(.warning, .capture, "captureObjectCutout: self deallocated")
          hiddenWindowSession.restore()
          AreaSelectionController.shared.cancelSelection()
          return
        }

        // `dismissesAfterSelection: false` keeps the overlay visible until the mouse-up
        // snapshots are secured inside the completion (which then calls `cancelSelection()`
        // itself) — the capture-before-hide sequencing live area capture relies on.
        AreaSelectionController.shared.startSelection(
          mode: .screenshot,
          backdrops: [:],
          applicationConfiguration: AreaSelectionApplicationConfiguration(
            prefetchedContentTask: prefetchedContentTask,
            excludeOwnApplication: excludeOwnApplication,
            immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures
          ),
          initialInteractionMode: .manualRegion,
          dismissesAfterSelection: false
        ) { [weak self] selection in
          guard let self else {
            DiagnosticLogger.shared.log(.warning, .capture, "captureObjectCutout completion: self deallocated")
            hiddenWindowSession.restore()
            return
          }

          guard let selection else {
            isAreaSelectionActive = false
            hiddenWindowSession.restore()
            DiagnosticLogger.shared.log(.info, .capture, "Object cutout capture cancelled")
            lastCaptureResult = .failure(.cancelled)
            return
          }

          let selectionContext: CaptureContext = switch selection.target {
          case .window(let target):
            CaptureContext.fromPID(target.ownerPID, windowTitle: target.title)
          case .rect, .display:
            captureContext
          }

          // Frame lock: synchronously snapshot every display the selection touches at the
          // instant of mouse-up, BEFORE any async hop — hover states, dropdowns, tooltips,
          // and popovers are captured exactly as on screen (mirrors live area capture).
          let mouseUpSnapshots = self.captureLiveMouseUpSnapshots(
            selection: selection,
            showCursor: false,
            excludeDesktopIcons: excludeDesktopIcons,
            excludeDesktopWidgets: excludeDesktopWidgets
          )

          // Secure pixels first: immediately after the snapshot is taken, dismiss the overlay.
          AreaSelectionController.shared.cancelSelection()

          Task { @MainActor in
            defer {
              self.isAreaSelectionActive = false
              hiddenWindowSession.restore()
            }

            self.isCapturing = true
            await Task.yield()

            do {
              guard let liveCapture = try await self.captureLiveSelectionImage(
                selection: selection,
                mouseUpSnapshots: mouseUpSnapshots,
                immediateMenuBarPopoverCaptures: immediateMenuBarPopoverCaptures,
                excludeDesktopIcons: excludeDesktopIcons,
                excludeDesktopWidgets: excludeDesktopWidgets,
                excludeOwnApplication: excludeOwnApplication,
                prefetchedContentTask: prefetchedContentTask
              ) else {
                self.isCapturing = false
                self.lastCaptureResult = .failure(.captureFailed(L10n.ScreenCapture.unableToCaptureSelectedArea))
                AppToastManager.shared.show(
                  message: L10n.ScreenCapture.unableToCaptureSelectedArea,
                  style: .error,
                  position: .bottomCenter
                )
                QuickAccessSound.failed.play()
                return
              }

              let capturedImage = liveCapture.image
              let cutoutScaleFactor = liveCapture.scaleFactor
              let cutoutResult = try await ForegroundCutoutService.shared.extractForegroundResult(
                from: capturedImage
              )
              let (outputImage, didAutoCrop) = self.resolveObjectCutoutOutputImage(
                from: cutoutResult,
                autoCropEnabled: self.isBackgroundCutoutAutoCropEnabled
              )
              DiagnosticLogger.shared.log(
                .info,
                .capture,
                "Object cutout auto-crop evaluation",
                context: [
                  "autoCropEnabled": "\(self.isBackgroundCutoutAutoCropEnabled)",
                  "decision": cutoutResult.autoCropDecision.rawValue,
                  "autoCropApplied": "\(didAutoCrop)",
                ]
              )

              // Transparency cannot be stored in JPEG. For this mode we force alpha-capable output.
              let output = self.resolvedCutoutOutputFormat()
              if output.didOverrideFromJPEG {
                DiagnosticLogger.shared.log(
                  .warning,
                  .capture,
                  "Object cutout format overridden to PNG because JPEG does not support transparency"
                )
              }

              let actualSaveDirectory = self.tempCaptureManager.resolveSaveDirectory(
                for: .screenshot,
                exportDirectory: resolvedSaveDirectory
              )

              let result = await self.captureManager.saveProcessedImage(
                outputImage,
                to: actualSaveDirectory,
                format: output.format,
                scaleFactor: cutoutScaleFactor,
                context: selectionContext
              )
              self.lastCaptureResult = result
              self.isCapturing = false

              switch result {
              case .success:
                SoundManager.playScreenshotCapture()
              case .failure(let error):
                AppToastManager.shared.show(
                  message: error.localizedDescription,
                  style: .error,
                  position: .bottomCenter
                )
                QuickAccessSound.failed.play()
              }
            } catch {
              self.isCapturing = false
              self.lastCaptureResult = .failure(.captureFailed(error.localizedDescription))
              self.showCutoutFailureToast(for: error)
              DiagnosticLogger.shared.logError(.capture, error, "Object cutout capture failed")
              QuickAccessSound.failed.play()
            }
          }
        }
      }
  }

  private func resolveObjectCutoutOutputImage(
    from result: ForegroundCutoutResult,
    autoCropEnabled: Bool
  ) -> (image: CGImage, didAutoCrop: Bool) {
    guard autoCropEnabled,
          result.autoCropDecision == .suggested,
          let suggestedRect = result.suggestedAutoCropRect?.integral,
          suggestedRect.width > 0,
          suggestedRect.height > 0
    else {
      return (result.fullCanvasImage, false)
    }

    guard let croppedImage = result.fullCanvasImage.cropping(to: suggestedRect) else {
      DiagnosticLogger.shared.log(
        .warning,
        .capture,
        "Object cutout auto-crop skipped because crop operation failed",
        context: ["rect": "\(suggestedRect)"]
      )
      return (result.fullCanvasImage, false)
    }
    return (croppedImage, true)
  }

  private func resolvedCutoutOutputFormat() -> (format: ImageFormat, didOverrideFromJPEG: Bool) {
    switch ImageFormatOption.current {
    case .jpeg:
      // JPEG has no alpha; keep the cutout transparent.
      return (.png, true)
    case let option:
      return (option.format, false)
    }
  }

  private func showCutoutFailureToast(for error: Error) {
    if let cutoutError = error as? ForegroundCutoutError {
      switch cutoutError {
      case .noSubjectDetected:
        AppToastManager.shared.show(
          message: L10n.ForegroundCutout.noSubjectDetectedTryTighterArea,
          style: .warning,
          position: .bottomCenter
        )
      case .unsupportedOS:
        AppToastManager.shared.show(
          message: L10n.ForegroundCutout.unsupportedOS,
          style: .warning,
          position: .bottomCenter
        )
      case .imageConversionFailed:
        AppToastManager.shared.show(
          message: L10n.ForegroundCutout.unableToProcessImageTryAgain,
          style: .error,
          position: .bottomCenter
        )
      case .cutoutFailed(let underlying):
        AppToastManager.shared.show(
          message: L10n.ForegroundCutout.cutoutFailed(underlying.localizedDescription),
          style: .error,
          position: .bottomCenter
        )
      }
      return
    }

    AppToastManager.shared.show(
      message: L10n.ForegroundCutout.genericFailure,
      style: .error,
      position: .bottomCenter
    )
  }
}

// MARK: - Automation capture seam

extension ScreenCaptureViewModel: AutomationCaptureStarting {
  func automationCaptureBlocker() -> AutomationLaunchRejection? {
    guard hasPermission else {
      requestPermission()
      return .permissionRequired
    }
    guard !isAreaSelectionActive, !isCapturing,
          !RecordingCoordinator.shared.isActive, !ScreenRecordingManager.shared.isActive,
          !ScrollingCaptureCoordinator.shared.isActive
    else {
      return .captureInProgress
    }
    return nil
  }

  /// The saved file comes back to `AutomationRunner` through `PostCaptureRouting.automation`.
  func startAutomationCapture(spec: AutomationCaptureSpec, routing: PostCaptureRouting) {
    switch spec.mode {
    case .area:
      captureArea(routing: routing)
    case .applicationWindow:
      captureApplication(routing: routing)
    case .fullscreen:
      captureFullscreen(routing: routing)
    case .activeWindow:
      captureActiveWindow(routing: routing)
    case .recordingArea:
      startRecordingFlow(initialInteractionMode: .manualRegion, routing: routing)
    case .recordingWindow:
      startRecordingFlow(initialInteractionMode: .applicationWindow, routing: routing)
    case .scrolling:
      captureScrolling(routing: routing)
    }
  }
}

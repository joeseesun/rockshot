//
//  RecordingCoordinator.swift
//  Rockshot
//
/**
 * [INPUT]: Depends on AppKit, Combine, SwiftUI, ScreenRecordingManager, RecordingToolbarWindow, RecordingCountdownController, RecordingDesktopWallpaperShieldController, and RecordingInlineDiscardGuard.
 * [OUTPUT]: Exports RecordingCoordinator singleton managing pre-record toolbar, 3-2-1 countdown, Clean-Stage desktop shield, ⌘⇧R redo-take shortcut, and inline discard confirmation.
 * [POS]: Central UI/session coordinator in Features/Recording; lifecycle and overlay helpers live in sibling +CaptureLifecycle and +Overlays files.
 * [PROTOCOL]: Update this header on change, then check GEMINI.md
 */

import AppKit
import Combine
import SwiftUI

@MainActor
final class RecordingCoordinator: ObservableObject {
  static let shared = RecordingCoordinator()

  @Published private(set) var isActive = false

  var toolbarWindow: RecordingToolbarWindow?
  var regionOverlayWindows: [RecordingRegionOverlayWindow] = []
  var selectedRect: CGRect?
  var selectedWindowTarget: WindowCaptureTarget?
  let captureManager = ScreenCaptureManager.shared
  let recorder = ScreenRecordingManager.shared
  let tempCaptureManager = TempCaptureManager.shared
  let countdownController = RecordingCountdownController()
  let wallpaperShieldController = RecordingDesktopWallpaperShieldController.shared

  var isStartingRecording = false
  /// Invalidated before Stop/Cancel/Restart suspends, even while the toolbar survives.
  var recordingGeneration = UUID()
  var localEscapeMonitor: Any?
  var globalEscapeMonitor: Any?
  var localSessionKeyMonitor: Any?
  var globalSessionKeyMonitor: Any?
  var onSessionEnded: (@MainActor () -> Void)?
  /// `.automation` when an automation started this session; its run gets the file.
  var routing: PostCaptureRouting = .standard
  /// Set when handing off from a selection flow (`⇧⌘7`) where Rockshot windows were purposefully kept visible.
  var sessionForceIncludeOwnApp = false

  // Inline two-click confirmation state (replaces blocking modal dialogs)
  var discardGuard = RecordingInlineDiscardGuard()
  var discardExpiryTask: Task<Void, Never>?

  // Overlays
  var annotationToolbarWindow: RecordingAnnotationToolbarWindow?
  var annotationOverlayWindow: RecordingAnnotationOverlayWindow?
  var clickHighlightWindow: MouseClickHighlightWindow?
  var clickHighlightService: MouseClickHighlightService?
  var keystrokeOverlayWindow: KeystrokeOverlayWindow?
  var keystrokeMonitorService: KeystrokeMonitorService?
  var cameraOverlayWindow: RecordingCameraOverlayWindow?
  var studioCameraWriter: RecordingCameraWriter?

  struct ToolbarConfiguration {
    let format: VideoFormat
    let quality: VideoQuality
    let gifQuality: GIFQualityPreset
    let maxResolution: RecordingMaxResolution
    let captureAudio: Bool
    let captureMicrophone: Bool
    let microphoneDeviceID: String
    let captureCamera: Bool
    let cameraDeviceID: String
    let outputMode: RecordingOutputMode
    let showCursor: Bool
    let studioRecording: Bool
    let highlightClicks: Bool
    let showKeystrokes: Bool
    let dimNonSelectedArea: Bool
    let countdownSeconds: Int
    let hideDesktopIcons: Bool
  }

  init() {
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(dimPreferenceDidChange),
      name: UserDefaults.didChangeNotification,
      object: nil
    )
    recorder.onStreamStoppedUnexpectedly = { [weak self] in
      self?.stopFromStatusItem()
    }
  }

  var includeOwnAppInScreenshots: Bool {
    UserDefaults.standard.bool(forKey: PreferencesKeys.screenshotIncludeOwnApp)
  }

  var showsCursorInScreenshots: Bool {
    UserDefaults.standard.object(forKey: PreferencesKeys.screenshotShowCursor) as? Bool ?? false
  }

  var includeOwnAppInRecordings: Bool {
    UserDefaults.standard.bool(forKey: PreferencesKeys.recordingIncludeOwnApp)
  }

  var isHoverBarVisiblePreference: Bool {
    RecordingToolbarPreferences.hoverBarVisible()
  }

  func recordingCaptureExclusionConfiguration()
    -> (excludeOwnApplication: Bool, excludedWindowIDs: [CGWindowID]) {
    let targetIsOwnWindow = selectedWindowTarget?.bundleIdentifier == Bundle.main.bundleIdentifier
    let excludeOwnApplication = !(includeOwnAppInRecordings || sessionForceIncludeOwnApp || targetIsOwnWindow)
    if excludeOwnApplication {
      return (true, [])
    }

    let windowIDs = CaptureChromeWindowRegistry.shared.windowIDs(roles: [.recordingControls])
    return (false, windowIDs.sorted())
  }

  // MARK: - Recording Area Persistence

  func saveLastAreaRect(_ rect: CGRect) {
    let rectDict: [String: CGFloat] = [
      "x": rect.origin.x,
      "y": rect.origin.y,
      "width": rect.width,
      "height": rect.height,
    ]
    UserDefaults.standard.set(rectDict, forKey: PreferencesKeys.recordingLastAreaRect)
  }

  func loadLastAreaRect() -> CGRect? {
    guard let rectDict = UserDefaults.standard.dictionary(forKey: PreferencesKeys.recordingLastAreaRect),
          let x = rectDict["x"] as? CGFloat,
          let y = rectDict["y"] as? CGFloat,
          let width = rectDict["width"] as? CGFloat,
          let height = rectDict["height"] as? CGFloat else {
      return nil
    }

    let rect = CGRect(x: x, y: y, width: width, height: height)
    guard isRectVisibleOnScreen(rect) else {
      return nil
    }
    return rect
  }

  private func isRectVisibleOnScreen(_ rect: CGRect) -> Bool {
    NSScreen.screens.contains { $0.frame.intersects(rect) }
  }

  // MARK: - Public API

  func stopFromStatusItem() {
    DiagnosticLogger.shared.log(.debug, .recording, "Stop requested from status item", context: [
      "recorderState": "\(recorder.state)",
    ])
    if HeadlessRecordingService.shared.isActive {
      HeadlessRecordingService.shared.stopFromUser()
      return
    }
    if countdownController.isActive {
      cancel()
      return
    }
    switch recorder.state {
    case .recording, .paused:
      stopRecording()
    case .preparing:
      cancel()
    case .idle:
      if isActive {
        cancel()
      }
    case .stopping:
      break
    }
  }

  func togglePenFromShortcut() {
    guard isActive, let toolbarWindow else { return }
    toolbarWindow.annotationState.isAnnotationEnabled.toggle()
  }

  func restartFromShortcut() {
    guard isActive else { return }
    requestRestartRecording()
  }

  func deleteFromShortcut() {
    guard isActive else { return }
    requestDeleteRecording()
  }

  func showToolbar(
    for rect: CGRect,
    captureMode: RecordingCaptureMode = .area,
    windowTarget: WindowCaptureTarget? = nil,
    routing: PostCaptureRouting = .standard,
    preferredOutputMode: RecordingOutputMode? = nil,
    autoStart: Bool = false,
    forceIncludeOwnApp: Bool = false,
    onSessionEnded: (@MainActor () -> Void)? = nil
  ) {
    guard !isActive else {
      DiagnosticLogger.shared.log(.debug, .recording, "Recording toolbar request ignored: coordinator active")
      AutomationRunner.shared.abandon(routing: routing)
      onSessionEnded?()
      return
    }
    isActive = true
    self.onSessionEnded = onSessionEnded
    self.routing = routing
    self.sessionForceIncludeOwnApp = forceIncludeOwnApp || (windowTarget?.bundleIdentifier == Bundle.main.bundleIdentifier)
    presentToolbar(
      for: rect,
      captureMode: captureMode,
      windowTarget: windowTarget,
      configuration: nil,
      showsPreRecordToolbar: !autoStart
    )
    if let preferredOutputMode {
      toolbarWindow?.outputMode = preferredOutputMode
    }
    if let spec = AutomationRunner.shared.pendingAutomation(for: routing)?.captureSpec {
      toolbarWindow?.outputMode = spec.recordingOutput == .gif ? .gif : .video
    }
    if autoStart {
      startRecording()
    }
  }

  func cancel() {
    recordingGeneration = UUID()
    countdownController.close()
    clearArmedDiscardConfirmation()
    DiagnosticLogger.shared.log(.info, .recording, "Recording coordinator cancel requested", context: [
      "isActive": "\(isActive)",
      "recorderState": "\(recorder.state)",
    ])
    Task {
      await recorder.cancelRecording()
      cleanup()
    }
  }

  func setActive(_ active: Bool) {
    isActive = active
  }

  // MARK: - Clean-Stage Desktop Wallpaper Shield

  func syncDesktopWallpaperShield(enabled: Bool) {
    guard NSClassFromString("XCTestCase") == nil else { return }
    if enabled, isActive {
      wallpaperShieldController.activate()
    } else {
      wallpaperShieldController.deactivate()
    }
  }

  // MARK: - Pre-Record & Session Keyboard Monitors

  func setupEscapeMonitors() {
    removeEscapeMonitors()

    localEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      if self?.handlePreRecordKeyEvent(event) == true {
        return nil
      }
      return event
    }

    globalEscapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard self?.isPreRecordKeyEvent(event) == true else { return }
      DispatchQueue.main.async {
        _ = self?.handlePreRecordKeyEvent(event)
      }
    }
  }

  private var isCaptureAreaOverlayPresenting: Bool {
    AreaSelectionController.shared.isPresenting
  }

  private func isPreRecordKeyEvent(_ event: NSEvent) -> Bool {
    if countdownController.isActive { return false }
    if event.keyCode == 53 {
      return !isCaptureAreaOverlayPresenting
    }
    return isApplicationToggleEvent(event)
  }

  @discardableResult
  private func handlePreRecordKeyEvent(_ event: NSEvent) -> Bool {
    if countdownController.isActive { return false }
    if event.keyCode == 53 {
      if isCaptureAreaOverlayPresenting { return false }
      cancel()
      return true
    }

    guard isApplicationToggleEvent(event) else { return false }
    if isCaptureAreaOverlayPresenting,
       AreaSelectionController.shared.selectionMode != .recording {
      return false
    }
    toggleApplicationCaptureMode()
    return true
  }

  private func isApplicationToggleEvent(_ event: NSEvent) -> Bool {
    guard recorder.state == .idle, !isStartingRecording else { return false }
    guard toolbarWindow != nil else { return false }
    return CaptureOverlayShortcutSettings.matchesRecordingApplicationCaptureShortcut(event)
  }

  private func toggleApplicationCaptureMode() {
    guard let toolbarWindow else { return }
    let nextMode: RecordingCaptureMode = toolbarWindow.captureMode == .application ? .area : .application
    toolbarWindow.captureMode = nextMode
    handleCaptureModeChange(nextMode)
  }

  func removeEscapeMonitors() {
    if let monitor = localEscapeMonitor {
      NSEvent.removeMonitor(monitor)
      localEscapeMonitor = nil
    }
    if let monitor = globalEscapeMonitor {
      NSEvent.removeMonitor(monitor)
      globalEscapeMonitor = nil
    }
  }

  /// Installs out-of-the-box `⌘⇧R` redo-take shortcut monitor during active recording
  /// when the user has not bound a custom `.restartRecording` global shortcut.
  func installSessionShortcutMonitors() {
    removeSessionShortcutMonitors()

    localSessionKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self, self.isBuiltInRestartKeyEvent(event) else { return event }
      self.requestRestartRecording()
      return nil
    }

    globalSessionKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard Self.matchesCommandShiftR(event) else { return }
      Task { @MainActor [weak self] in
        guard let self, self.canHandleBuiltInRestartShortcut else { return }
        self.requestRestartRecording()
      }
    }
  }

  func removeSessionShortcutMonitors() {
    if let monitor = localSessionKeyMonitor {
      NSEvent.removeMonitor(monitor)
      localSessionKeyMonitor = nil
    }
    if let monitor = globalSessionKeyMonitor {
      NSEvent.removeMonitor(monitor)
      globalSessionKeyMonitor = nil
    }
  }

  private var canHandleBuiltInRestartShortcut: Bool {
    isActive
      && recorder.state.isPauseResumeEligible
      && KeyboardShortcutManager.shared.shortcut(for: .restartRecording) == nil
  }

  private func isBuiltInRestartKeyEvent(_ event: NSEvent) -> Bool {
    canHandleBuiltInRestartShortcut && Self.matchesCommandShiftR(event)
  }

  nonisolated static func matchesCommandShiftR(_ event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    let required: NSEvent.ModifierFlags = [.command, .shift]
    let forbidden: NSEvent.ModifierFlags = [.option, .control]
    return event.keyCode == 15
      && flags.contains(required)
      && flags.intersection(forbidden).isEmpty
  }

  // MARK: - Toolbar Presentation & Selection

  func presentToolbar(
    for rect: CGRect,
    captureMode: RecordingCaptureMode,
    windowTarget: WindowCaptureTarget?,
    configuration: ToolbarConfiguration?,
    showsPreRecordToolbar: Bool = true
  ) {
    DiagnosticLogger.shared.log(.info, .recording, "Recording toolbar shown", context: [
      "mode": captureMode.rawValue,
      "rect": "\(Int(rect.width))x\(Int(rect.height))",
      "origin": "\(Int(rect.origin.x)),\(Int(rect.origin.y))",
      "windowTarget": windowTarget == nil ? "false" : "true",
    ])

    updateSelectedTarget(
      rect: rect,
      captureMode: captureMode,
      windowTarget: windowTarget,
      syncToolbarMode: false
    )

    let toolbar = RecordingToolbarWindow(
      anchorRect: rect,
      showsPreRecordToolbar: showsPreRecordToolbar
    )
    configureToolbarCallbacks(toolbar)
    applyToolbarConfiguration(configuration, to: toolbar)
    toolbar.captureMode = captureMode
    toolbarWindow = toolbar

    syncDesktopWallpaperShield(enabled: toolbar.state.hideDesktopIcons)
    showRegionOverlay(for: rect, interactionEnabled: showsPreRecordToolbar && captureMode != .application)
    if showsPreRecordToolbar {
      syncPreRecordCameraOverlay()
    }
    setupEscapeMonitors()
  }

  private func configureToolbarCallbacks(_ toolbar: RecordingToolbarWindow) {
    toolbar.onRecord = { [weak self] in
      self?.startRecording()
    }
    toolbar.onCapture = { [weak self] in
      self?.captureScreenshot()
    }
    toolbar.onCancel = { [weak self] in
      self?.cancel()
    }
    toolbar.onDelete = { [weak self] in
      self?.requestDeleteRecording()
    }
    toolbar.onRestart = { [weak self] in
      self?.requestRestartRecording()
    }
    toolbar.onStop = { [weak self] in
      self?.stopRecording()
    }
    toolbar.onCaptureModeChanged = { [weak self] mode in
      self?.handleCaptureModeChange(mode)
    }
    toolbar.state.onHideDesktopIconsChanged = { [weak self] isEnabled in
      self?.syncDesktopWallpaperShield(enabled: isEnabled)
    }
    toolbar.state.onCancelArmedDiscard = { [weak self] in
      self?.clearArmedDiscardConfirmation()
    }
    toolbar.state.onCameraConfigurationChanged = { [weak self] in
      self?.syncPreRecordCameraOverlay()
    }
  }

  func currentToolbarConfiguration() -> ToolbarConfiguration? {
    guard let toolbarWindow else { return nil }
    return ToolbarConfiguration(
      format: toolbarWindow.selectedFormat,
      quality: toolbarWindow.selectedQuality,
      gifQuality: toolbarWindow.selectedGIFQuality,
      maxResolution: toolbarWindow.selectedMaxResolution,
      captureAudio: toolbarWindow.captureAudio,
      captureMicrophone: toolbarWindow.captureMicrophone,
      microphoneDeviceID: toolbarWindow.microphoneDeviceID,
      captureCamera: toolbarWindow.captureCamera,
      cameraDeviceID: toolbarWindow.cameraDeviceID,
      outputMode: toolbarWindow.outputMode,
      showCursor: toolbarWindow.state.showCursor,
      studioRecording: toolbarWindow.state.studioRecording,
      highlightClicks: toolbarWindow.state.highlightClicks,
      showKeystrokes: toolbarWindow.state.showKeystrokes,
      dimNonSelectedArea: toolbarWindow.state.dimNonSelectedArea,
      countdownSeconds: toolbarWindow.state.countdownSeconds,
      hideDesktopIcons: toolbarWindow.state.hideDesktopIcons
    )
  }

  private func applyToolbarConfiguration(
    _ configuration: ToolbarConfiguration?,
    to toolbar: RecordingToolbarWindow
  ) {
    if let configuration {
      toolbar.selectedFormat = configuration.format
      toolbar.selectedQuality = configuration.quality
      toolbar.selectedGIFQuality = configuration.gifQuality
      toolbar.selectedMaxResolution = configuration.maxResolution
      toolbar.captureAudio = configuration.captureAudio
      toolbar.captureMicrophone = configuration.captureMicrophone
      toolbar.microphoneDeviceID = configuration.microphoneDeviceID
      toolbar.captureCamera = configuration.captureCamera
      toolbar.cameraDeviceID = configuration.cameraDeviceID
      toolbar.outputMode = configuration.outputMode
      toolbar.state.showCursor = configuration.showCursor
      toolbar.state.studioRecording = configuration.studioRecording
      toolbar.state.highlightClicks = configuration.highlightClicks
      toolbar.state.showKeystrokes = configuration.showKeystrokes
      toolbar.state.dimNonSelectedArea = configuration.dimNonSelectedArea
      toolbar.state.countdownSeconds = configuration.countdownSeconds
      toolbar.state.hideDesktopIcons = configuration.hideDesktopIcons
      return
    }

    if let formatString = UserDefaults.standard.string(forKey: PreferencesKeys.recordingFormat),
       let format = VideoFormat(rawValue: formatString) {
      toolbar.selectedFormat = format
    }
  }

  func updateSelectedTarget(
    rect: CGRect,
    captureMode: RecordingCaptureMode,
    windowTarget: WindowCaptureTarget?,
    syncToolbarMode: Bool = true
  ) {
    selectedRect = rect
    selectedWindowTarget = windowTarget
    if RecordingDisplaySelectionLogic.shouldSaveLastArea(for: captureMode) {
      saveLastAreaRect(rect)
    }

    let interactionEnabled = captureMode != .application
    for overlay in regionOverlayWindows {
      overlay.updateHighlightRect(rect)
      overlay.setInteractionEnabledIfNeeded(interactionEnabled)
    }

    if syncToolbarMode {
      if toolbarWindow?.captureMode != captureMode {
        toolbarWindow?.captureMode = captureMode
      }
      toolbarWindow?.updateAnchorRect(rect)
    }
    cameraOverlayWindow?.updateRecordingRect(rect)
  }

  func updateOverlayHighlightsOnly(_ rect: CGRect) {
    selectedRect = rect
    for overlay in regionOverlayWindows {
      overlay.updateHighlightRect(rect)
    }
    toolbarWindow?.updateAnchorRect(rect)
    cameraOverlayWindow?.updateRecordingRect(rect)
  }

  func finalizeDragOrResize() {
    guard let rect = selectedRect else { return }
    if RecordingDisplaySelectionLogic.shouldSaveLastArea(for: toolbarWindow?.captureMode ?? .area) {
      saveLastAreaRect(rect)
    }
    toolbarWindow?.updateAnchorRect(rect)
    cameraOverlayWindow?.updateRecordingRect(rect)
  }

  private func handleSelectionResult(
    _ selection: AreaSelectionResult?,
    configuration: ToolbarConfiguration?,
    cancellationLog: String
  ) {
    guard let selection else {
      DiagnosticLogger.shared.log(.info, .recording, cancellationLog)
      cleanup()
      return
    }

    let captureMode: RecordingCaptureMode
    let windowTarget: WindowCaptureTarget?
    switch selection.target {
    case .rect:
      captureMode = .area
      windowTarget = nil
    case .display:
      captureMode = .fullscreen
      windowTarget = nil
    case .window(let target):
      captureMode = .application
      windowTarget = target
    }

    presentToolbar(
      for: selection.rect,
      captureMode: captureMode,
      windowTarget: windowTarget,
      configuration: configuration
    )
  }

  func restartSelection(for mode: RecordingCaptureMode) {
    let configuration = currentToolbarConfiguration()
    DiagnosticLogger.shared.log(.info, .recording, "Recording selection restart requested", context: [
      "mode": mode.rawValue,
      "hasToolbar": "\(toolbarWindow != nil)",
    ])

    removeEscapeMonitors()
    closePreRecordUI()

    let applicationConfiguration = AreaSelectionApplicationConfiguration(
      prefetchedContentTask: captureManager.prefetchShareableContent(),
      excludeOwnApplication: !(includeOwnAppInRecordings || sessionForceIncludeOwnApp)
    )

    if mode == .fullscreen {
      let fullscreenRect = RecordingDisplaySelectionLogic.displayFrame(
        bestMatching: selectedRect,
        screenFrames: NSScreen.screens.map(\.frame)
      ) ?? ScreenUtility.activeScreen().frame
      presentToolbar(
        for: fullscreenRect,
        captureMode: .fullscreen,
        windowTarget: nil,
        configuration: configuration
      )
      return
    }

    // Hide the live camera preview while crosshair / window reselection is active.
    cleanupCameraOverlay()

    AreaSelectionController.shared.startSelection(
      mode: .recording,
      backdrops: [:],
      applicationConfiguration: applicationConfiguration,
      initialInteractionMode: mode == .application ? .applicationWindow : .manualRegion
    ) { [weak self] selection in
      guard let self else { return }
      handleSelectionResult(
        selection,
        configuration: configuration,
        cancellationLog: "Recording reselection cancelled"
      )
    }
  }

  func closePreRecordUI() {
    for overlay in regionOverlayWindows {
      overlay.close()
    }
    regionOverlayWindows.removeAll()

    toolbarWindow?.onRecord = nil
    toolbarWindow?.onCapture = nil
    toolbarWindow?.onCancel = nil
    toolbarWindow?.onDelete = nil
    toolbarWindow?.onRestart = nil
    toolbarWindow?.onStop = nil
    toolbarWindow?.onCaptureModeChanged = nil
    toolbarWindow?.onAnnotateButtonOffsetChanged = nil
    toolbarWindow?.state.onHideDesktopIconsChanged = nil
    toolbarWindow?.state.onCancelArmedDiscard = nil
    toolbarWindow?.state.onCameraConfigurationChanged = nil
    toolbarWindow?.close()
    toolbarWindow = nil
  }

  private func handleCaptureModeChange(_ mode: RecordingCaptureMode) {
    DiagnosticLogger.shared.log(.info, .recording, "Recording capture mode changed", context: [
      "mode": "\(mode)",
    ])
    restartSelection(for: mode)
  }

  // MARK: - Inline Discard / Redo-Take Confirmation

  func requestRestartRecording() {
    guard recorder.state == .recording || recorder.state == .paused else { return }
    let decision = discardGuard.registerTap(for: .restart, elapsedSeconds: recorder.elapsedSeconds)
    switch decision {
    case .executeImmediately, .executeConfirmed:
      clearArmedDiscardConfirmation()
      restartRecording()
    case .armedConfirmation(let action):
      armDiscardConfirmationChip(action)
    }
  }

  func requestDeleteRecording() {
    guard recorder.state == .recording || recorder.state == .paused else { return }
    let decision = discardGuard.registerTap(for: .delete, elapsedSeconds: recorder.elapsedSeconds)
    switch decision {
    case .executeImmediately, .executeConfirmed:
      clearArmedDiscardConfirmation()
      deleteRecording()
    case .armedConfirmation(let action):
      armDiscardConfirmationChip(action)
    }
  }

  private func armDiscardConfirmationChip(_ action: RecordingDiscardAction) {
    discardExpiryTask?.cancel()
    withAnimation(.easeInOut(duration: 0.16)) {
      toolbarWindow?.state.armedDiscardAction = action
    }
    let durationNanos = UInt64(RecordingInlineDiscardGuard.confirmationWindowDuration * 1_000_000_000)
    discardExpiryTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: durationNanos)
      guard let self, !Task.isCancelled else { return }
      self.clearArmedDiscardConfirmation()
    }
  }

  func clearArmedDiscardConfirmation() {
    discardExpiryTask?.cancel()
    discardExpiryTask = nil
    discardGuard.clear()
    if toolbarWindow?.state.armedDiscardAction != nil {
      withAnimation(.easeInOut(duration: 0.16)) {
        toolbarWindow?.state.armedDiscardAction = nil
      }
    }
  }

  func showRegionOverlay(for rect: CGRect, interactionEnabled: Bool) {
    for screen in NSScreen.screens {
      let overlay = RecordingRegionOverlayWindow(screen: screen, highlightRect: rect)
      overlay.interactionDelegate = self
      overlay.setInteractionEnabled(interactionEnabled)
      overlay.orderFrontRegardless()
      regionOverlayWindows.append(overlay)
    }
  }

  @objc private func dimPreferenceDidChange() {
    guard recorder.state.isPauseResumeEligible, !regionOverlayWindows.isEmpty else { return }
    let dimNonSelectedArea = RecordingToolbarPreferences.dimNonSelectedArea()
    let showAreaBorder = RecordingToolbarPreferences.showAreaBorder()
    for overlay in regionOverlayWindows {
      overlay.setDimEnabled(dimNonSelectedArea)
      overlay.setRecordingFrameEnabled(showAreaBorder)
    }
  }

  func applyRecordingOverlayAppearance() {
    let dimNonSelectedArea = RecordingToolbarPreferences.dimNonSelectedArea()
    let showAreaBorder = RecordingToolbarPreferences.showAreaBorder()
    for overlay in regionOverlayWindows {
      overlay.hideBorder()
      overlay.setInteractionEnabled(false)
      overlay.setDimEnabled(dimNonSelectedArea)
      overlay.setRecordingFrameEnabled(showAreaBorder)
    }
  }
}

//
//  RecordingCoordinator+Overlays.swift
//  Rockshot
//
/**
 * [INPUT]: Depends on AppKit, RecordingCameraOverlayWindow, RecordingAnnotationOverlayWindow, MouseClickHighlightWindow, KeystrokeOverlayWindow, and RecordingDesktopWallpaperShieldController.
 * [OUTPUT]: Extends RecordingCoordinator with camera/annotation/click/keystroke overlay management, full session cleanup, and RecordingRegionOverlayDelegate.
 * [POS]: Overlay & teardown extension of RecordingCoordinator; guarantees countdown, Clean-Stage wallpaper shield, and monitors tear down cleanly on stop/cancel.
 * [PROTOCOL]: Update this header on change, then check GEMINI.md
 */

import AppKit
import AVFoundation
import Foundation

@MainActor
extension RecordingCoordinator {
  // MARK: - Complete Start & Cleanup

  func completeRecordingStart(
    for rect: CGRect,
    registerWindow: (CGWindowID) async -> Void = {
      await ScreenRecordingManager.shared.addExceptedWindow(windowID: $0)
    }
  ) async -> Bool {
    guard isActive, let window = toolbarWindow else { return false }
    let generation = recordingGeneration
    if clickHighlightWindow == nil {
      setupClickHighlightOverlay(for: rect)
    }
    if keystrokeOverlayWindow == nil {
      setupKeystrokeOverlay(for: rect)
    }

    window.showRecordingStatusBar(recorder: recorder, visible: isHoverBarVisiblePreference)
    window.contentView?.layoutSubtreeIfNeeded()

    if annotationOverlayWindow == nil {
      setupAnnotationOverlay(for: rect)
    }

    let overlayWindowIDs = [
      annotationOverlayWindow?.overlayWindowID,
      clickHighlightWindow?.overlayWindowID,
      keystrokeOverlayWindow?.overlayWindowID,
    ].compactMap { $0 } + wallpaperShieldController.activeWindowIDs

    for windowID in overlayWindowIDs {
      await registerWindow(windowID)
      guard isCurrentRecordingStart(generation, window: window) else { return false }
    }
    finishRecordingStartAttempt()
    return true
  }

  func cleanup() {
    recordingGeneration = UUID()
    countdownController.close()
    clearArmedDiscardConfirmation()
    DiagnosticLogger.shared.log(.debug, .recording, "Recording cleanup", context: [
      "regionOverlays": "\(regionOverlayWindows.count)",
      "hasToolbar": "\(toolbarWindow != nil)",
      "hasAnnotationOverlay": "\(annotationOverlayWindow != nil)",
      "hasClickHighlight": "\(clickHighlightWindow != nil)",
      "hasKeystrokeOverlay": "\(keystrokeOverlayWindow != nil)",
      "hasCameraOverlay": "\(cameraOverlayWindow != nil)",
      "hasWallpaperShield": "\(wallpaperShieldController.isActive)",
    ])
    finishRecordingStartAttempt()
    removeEscapeMonitors()
    removeSessionShortcutMonitors()
    wallpaperShieldController.deactivate()

    cleanupClickHighlightOverlay()
    cleanupKeystrokeOverlay()
    cleanupAnnotationOverlay()
    cleanupCameraOverlay()

    closePreRecordUI()
    selectedRect = nil
    selectedWindowTarget = nil
    sessionForceIncludeOwnApp = false
    setActive(false)
    AutomationRunner.shared.abandon(routing: routing)
    routing = .standard
    let sessionEndHandler = onSessionEnded
    onSessionEnded = nil
    sessionEndHandler?()
  }

  // MARK: - Camera Overlay

  func syncPreRecordCameraOverlay() {
    guard NSClassFromString("XCTestCase") == nil else { return }
    guard isActive, recorder.state == .idle, !isStartingRecording else { return }
    guard let rect = selectedRect, let window = toolbarWindow else {
      cleanupCameraOverlay()
      return
    }
    guard window.captureCamera else {
      cleanupCameraOverlay()
      return
    }

    if let existing = cameraOverlayWindow {
      syncCameraOverlayProperties(existing, rect: rect, deviceID: window.cameraDeviceID)
      existing.orderFrontRegardless()
      return
    }

    let status = AVCaptureDevice.authorizationStatus(for: .video)
    switch status {
    case .authorized:
      startPreRecordCameraPreview(for: rect, window: window)
    case .notDetermined:
      Task { @MainActor [weak self, weak window] in
        let granted = await RecordingCameraDeviceProvider.requestAccessIfNeeded()
        guard let self, let window,
              self.isActive,
              self.recorder.state == .idle,
              !self.isStartingRecording,
              self.toolbarWindow === window,
              window.captureCamera,
              let currentRect = self.selectedRect else { return }
        if granted {
          self.startPreRecordCameraPreview(for: currentRect, window: window)
        } else {
          window.state.cameraPermissionDenied = true
          window.state.captureCamera = false
        }
      }
    case .denied, .restricted:
      window.state.cameraPermissionDenied = true
      window.state.captureCamera = false
    @unknown default:
      window.state.cameraPermissionDenied = true
      window.state.captureCamera = false
    }
  }

  private func startPreRecordCameraPreview(for rect: CGRect, window: RecordingToolbarWindow) {
    if let existing = cameraOverlayWindow {
      syncCameraOverlayProperties(existing, rect: rect, deviceID: window.cameraDeviceID)
      return
    }
    do {
      _ = try makeAndStartCameraOverlay(for: rect, deviceID: window.cameraDeviceID)
    } catch {
      DiagnosticLogger.shared.logError(.recording, error, "Pre-record camera preview setup failed")
      window.state.captureCamera = false
      showNonBlockingToast(L10n.Camera.unavailable, style: .warning)
    }
  }

  func setupCameraOverlay(
    for rect: CGRect,
    enabled: Bool,
    deviceID: String
  ) async throws {
    guard enabled else {
      cleanupCameraOverlay()
      return
    }

    guard await RecordingCameraDeviceProvider.requestAccessIfNeeded() else {
      throw RecordingError.cameraPermissionDenied
    }

    if let cameraOverlayWindow {
      syncCameraOverlayProperties(cameraOverlayWindow, rect: rect, deviceID: deviceID)
      await registerCameraOverlay(cameraOverlayWindow)
      return
    }

    do {
      let window = try makeAndStartCameraOverlay(for: rect, deviceID: deviceID)
      await registerCameraOverlay(window)
    } catch {
      DiagnosticLogger.shared.logError(.recording, error, "Camera overlay setup failed")
      throw RecordingError.setupFailed(L10n.Camera.unavailable)
    }
  }

  private func makeAndStartCameraOverlay(
    for rect: CGRect,
    deviceID: String
  ) throws -> RecordingCameraOverlayWindow {
    let shape = toolbarWindow?.cameraShape ?? RecordingCameraSettingsProvider.storedShape()
    let sizePreset = toolbarWindow?.cameraSize ?? RecordingCameraSettingsProvider.storedSize()
    let isMirrored = toolbarWindow?.cameraMirrored ?? RecordingCameraSettingsProvider.storedMirrored()

    let window = try RecordingCameraOverlayWindow(
      recordingRect: rect,
      deviceID: deviceID,
      shape: shape,
      sizePreset: sizePreset,
      isMirrored: isMirrored
    )
    window.onConfigurationChanged = { [weak self, weak window] newShape, newSize, newMirrored in
      self?.toolbarWindow?.cameraShape = newShape
      self?.toolbarWindow?.cameraSize = newSize
      self?.toolbarWindow?.cameraMirrored = newMirrored
      if let window { self?.recorder.updateStudioCameraLayout(window.studioLayout) }
    }
    window.onLayoutChanged = { [weak self, weak window] in
      if let window { self?.recorder.updateStudioCameraLayout(window.studioLayout) }
    }
    window.onCloseRequested = { [weak self] in
      self?.toolbarWindow?.state.captureCamera = false
      UserDefaults.standard.set(false, forKey: PreferencesKeys.recordingCaptureCamera)
      self?.cleanupCameraOverlay()
    }

    cameraOverlayWindow = window
    window.startPreview()
    return window
  }

  private func syncCameraOverlayProperties(
    _ window: RecordingCameraOverlayWindow,
    rect: CGRect,
    deviceID: String
  ) {
    window.updateRecordingRect(rect)
    if window.deviceID != deviceID {
      if !window.updateDevice(deviceID: deviceID) {
        DiagnosticLogger.shared.log(.warning, .recording, "Camera switch target unavailable", context: [
          "deviceID": deviceID,
        ])
      }
    }
    if let toolbar = toolbarWindow {
      window.updateShape(toolbar.cameraShape, animate: true, notify: false)
      window.updateSize(toolbar.cameraSize, animate: true, notify: false)
      window.setMirrored(toolbar.cameraMirrored, notify: false)
    }
  }

  private func registerCameraOverlay(_ window: RecordingCameraOverlayWindow) async {
    if let previous = studioCameraWriter {
      window.detachRecordingOutput(previous.output)
      studioCameraWriter = nil
    }
    if let toolbarWindow, isStudioRecordingActive(for: toolbarWindow),
       let writer = recorder.makeStudioCameraWriter(layout: window.studioLayout) {
      await recorder.addRuntimeExcludedWindow(windowID: window.overlayWindowID)
      window.attachRecordingOutput(writer.output)
      studioCameraWriter = writer
      DiagnosticLogger.shared.log(.info, .recording, "Studio camera sidecar attached")
    } else {
      await recorder.addExceptedWindow(windowID: window.overlayWindowID)
    }
  }

  func cleanupCameraOverlay() {
    if let window = cameraOverlayWindow, let writer = studioCameraWriter {
      recorder.updateStudioCameraLayout(window.studioLayout)
      window.detachRecordingOutput(writer.output)
    }
    studioCameraWriter = nil
    cameraOverlayWindow?.close()
    cameraOverlayWindow = nil
  }

  // MARK: - Annotation Overlay

  private func setupAnnotationOverlay(for rect: CGRect) {
    guard let window = toolbarWindow else {
      DiagnosticLogger.shared.log(.warning, .recording, "Annotation overlay setup skipped: toolbar missing")
      return
    }
    let annotationState = window.annotationState

    let overlayWindow = RecordingAnnotationOverlayWindow(
      recordingRect: rect,
      annotationState: annotationState
    )
    overlayWindow.orderFrontRegardless()
    annotationOverlayWindow = overlayWindow

    let toolbarWin = RecordingAnnotationToolbarWindow(annotationState: annotationState)
    toolbarWin.anchorWindow = window
    toolbarWin.anchorButtonCenterXOffset = window.annotateButtonCenterXOffset
    annotationToolbarWindow = toolbarWin

    window.onAnnotateButtonOffsetChanged = { [weak toolbarWin] offset in
      toolbarWin?.anchorButtonCenterXOffset = offset
      if annotationState.isAnnotationEnabled {
        if toolbarWin?.isVisible == true {
          toolbarWin?.positionRelativeToAnchor()
        } else {
          toolbarWin?.showPopover()
        }
      }
    }

    if annotationState.isAnnotationEnabled {
      toolbarWin.showPopover()
    }

    annotationState.startCleanupTimer()
  }

  private func cleanupAnnotationOverlay() {
    toolbarWindow?.annotationState.stopCleanupTimer()
    toolbarWindow?.annotationState.isAnnotationEnabled = false

    annotationToolbarWindow?.close()
    annotationToolbarWindow = nil

    annotationOverlayWindow?.close()
    annotationOverlayWindow = nil
  }

  // MARK: - Click Highlight Overlay

  private func setupClickHighlightOverlay(for rect: CGRect) {
    let isEnabled = UserDefaults.standard.object(forKey: PreferencesKeys.recordingHighlightClicks) as? Bool ?? false
    if isEnabled, let window = toolbarWindow, isStudioRecordingActive(for: window) {
      return
    }
    guard isEnabled else { return }

    let config = MouseHighlightConfiguration()
    let highlightWindow = MouseClickHighlightWindow(recordingRect: rect, configuration: config)
    highlightWindow.orderFrontRegardless()
    clickHighlightWindow = highlightWindow

    let service = MouseClickHighlightService()
    service.onMouseDown = { [weak highlightWindow] point in
      highlightWindow?.showClickEffect(at: point)
    }
    service.onMouseUp = { [weak highlightWindow] in
      highlightWindow?.dismissClickEffect()
    }
    service.onMouseDragged = { [weak highlightWindow] point in
      highlightWindow?.moveClickEffect(to: point)
    }
    service.start(recordingRect: rect)
    clickHighlightService = service
  }

  private func cleanupClickHighlightOverlay() {
    clickHighlightService?.stop()
    clickHighlightService = nil
    clickHighlightWindow?.close()
    clickHighlightWindow = nil
  }

  // MARK: - Keystroke Overlay

  private func setupKeystrokeOverlay(for rect: CGRect) {
    let isEnabled = UserDefaults.standard.object(forKey: PreferencesKeys.recordingShowKeystrokes) as? Bool ?? false
    guard isEnabled else { return }

    let config = KeystrokeOverlayConfiguration()
    let overlayWindow = KeystrokeOverlayWindow(recordingRect: rect, configuration: config)
    overlayWindow.orderFrontRegardless()
    keystrokeOverlayWindow = overlayWindow

    let service = KeystrokeMonitorService()
    service.onKeystroke = { [weak overlayWindow] text in
      overlayWindow?.showKeystroke(text)
    }
    service.start()
    keystrokeMonitorService = service
  }

  private func cleanupKeystrokeOverlay() {
    keystrokeMonitorService?.stop()
    keystrokeMonitorService = nil
    keystrokeOverlayWindow?.close()
    keystrokeOverlayWindow = nil
  }

  fileprivate func updateSelectedRect(_ rect: CGRect) {
    let captureMode = toolbarWindow?.captureMode == .application
      ? RecordingCaptureMode.area
      : (toolbarWindow?.captureMode ?? .area)
    updateSelectedTarget(rect: rect, captureMode: captureMode, windowTarget: nil)
  }
}

// MARK: - RecordingRegionOverlayDelegate

extension RecordingCoordinator: RecordingRegionOverlayDelegate {
  func overlayDidRequestReselection(_: RecordingRegionOverlayWindow) {
    restartSelection(for: .area)
  }

  func overlay(_: RecordingRegionOverlayWindow, didMoveRegionTo rect: CGRect) {
    updateOverlayHighlightsOnly(rect)
  }

  func overlayDidFinishMoving(_: RecordingRegionOverlayWindow) {
    finalizeDragOrResize()
  }

  func overlay(_: RecordingRegionOverlayWindow, didReselectWithRect rect: CGRect) {
    updateSelectedRect(rect)
  }

  func overlay(_: RecordingRegionOverlayWindow, didResizeRegionTo rect: CGRect) {
    updateOverlayHighlightsOnly(rect)
  }

  func overlayDidFinishResizing(_: RecordingRegionOverlayWindow) {
    finalizeDragOrResize()
  }
}

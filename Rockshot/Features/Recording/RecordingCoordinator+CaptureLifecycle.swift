//
//  RecordingCoordinator+CaptureLifecycle.swift
//  Rockshot
//
/**
 * [INPUT]: Depends on AppKit, ScreenRecordingManager, GIFConverter, RecordingStudioFlattenJob, PostCaptureActionHandler, and AppToastManager.
 * [OUTPUT]: Extends RecordingCoordinator with startRecording (with 3-2-1 countdown), 1-click restartRecording, deleteRecording, stopRecording, GIF/Studio post-processing, and screenshot capture.
 * [POS]: Media session lifecycle extension of RecordingCoordinator; routes all errors via non-blocking AppToastManager and inline status pills.
 * [PROTOCOL]: Update this header on change, then check GEMINI.md
 */

import AppKit
import Foundation

@MainActor
extension RecordingCoordinator {
  // MARK: - Start, Redo Take & Delete

  func startRecording() {
    guard let rect = selectedRect, let window = toolbarWindow else {
      DiagnosticLogger.shared.log(.warning, .recording, "Start recording ignored: missing selection or toolbar")
      return
    }
    guard beginRecordingStartAttempt(source: "toolbar") else { return }
    let generation = recordingGeneration

    // Stop the pre-record microphone preview tap immediately so there is zero capture contention.
    window.state.preRecordMicMonitor.stop()

    let format = window.selectedFormat
    UserDefaults.standard.set(format.rawValue, forKey: PreferencesKeys.recordingFormat)

    guard let saveDirectory = resolveSaveDirectoryForOperation() else {
      DiagnosticLogger.shared.log(.warning, .recording, "Recording start blocked: no save directory access")
      finishRecordingStartAttempt()
      showNonBlockingToast(L10n.Recording.saveLocationAccessRequiredMessage, style: .warning)
      return
    }

    // Interactive toolbar start uses the configured skippable countdown (default 3s);
    // automation runs and headless CLI start immediately.
    let shouldCountdown: Bool
    if case .automation = routing {
      shouldCountdown = false
    } else {
      shouldCountdown = window.state.countdownSeconds > 0
    }

    if shouldCountdown {
      let countdownSeconds = window.state.countdownSeconds
      window.orderOut(nil)
      countdownController.start(
        seconds: countdownSeconds,
        anchorRect: rect,
        outputMode: window.outputMode,
        onComplete: { [weak self, weak window] in
          guard let self, let window, self.isCurrentRecordingStart(generation, window: window) else {
            return
          }
          self.launchPreparedCaptureTask(
            generation: generation,
            window: window,
            rect: rect,
            saveDirectory: saveDirectory,
            playStartSound: false
          )
        },
        onCancel: { [weak self] in
          self?.cancel()
        }
      )
      return
    }

    launchPreparedCaptureTask(
      generation: generation,
      window: window,
      rect: rect,
      saveDirectory: saveDirectory,
      playStartSound: false
    )
  }

  /// Stops and discards the current recording file and immediately starts a fresh take
  /// with the exact same rect/window/audio/camera/studio/stage configuration.
  func restartRecording() {
    guard let rect = selectedRect, let window = toolbarWindow else {
      DiagnosticLogger.shared.log(.warning, .recording, "Recording restart ignored: missing selection or toolbar")
      return
    }

    recordingGeneration = UUID()
    let generation = recordingGeneration
    clearArmedDiscardConfirmation()
    window.annotationState.clearAll()
    DiagnosticLogger.shared.log(.info, .recording, "Recording restart requested", context: [
      "format": window.selectedFormat.rawValue,
      "outputMode": window.outputMode.rawValue,
      "rect": "\(Int(rect.width))x\(Int(rect.height))",
    ])

    Task {
      guard isCurrentRecordingStart(generation, window: window) else { return }
      await recorder.cancelRecording()
      guard isCurrentRecordingStart(generation, window: window) else { return }

      // Brief settle so SCStream/AVAssetWriter file handles release cleanly before re-preparing.
      try? await Task.sleep(nanoseconds: 80_000_000)
      guard isCurrentRecordingStart(generation, window: window) else { return }

      guard let saveDirectory = self.resolveSaveDirectoryForOperation() else {
        DiagnosticLogger.shared.log(.warning, .recording, "Recording restart blocked: no save directory access")
        self.showNonBlockingToast(L10n.Recording.saveLocationAccessRequiredMessage, style: .warning)
        self.cancel()
        return
      }

      self.isStartingRecording = true
      window.state.isPreparingToRecord = true
      self.launchPreparedCaptureTask(
        generation: generation,
        window: window,
        rect: rect,
        saveDirectory: saveDirectory,
        playStartSound: true
      )
    }
  }

  func deleteRecording() {
    recordingGeneration = UUID()
    clearArmedDiscardConfirmation()
    DiagnosticLogger.shared.log(.info, .recording, "Recording delete requested", context: [
      "recorderState": "\(recorder.state)",
    ])
    Task {
      await recorder.cancelRecording()
      SoundManager.play("Funk")
      cleanup()
    }
  }

  private func launchPreparedCaptureTask(
    generation: UUID,
    window: RecordingToolbarWindow,
    rect: CGRect,
    saveDirectory: URL,
    playStartSound: Bool
  ) {
    var fps = UserDefaults.standard.integer(forKey: PreferencesKeys.recordingFPS)
    if fps == 0 { fps = 30 }

    let format = window.selectedFormat
    let quality = window.selectedQuality
    let maxResolution = window.selectedMaxResolution
    let outputMode = window.outputMode
    let captureSystemAudio = RecordingToolbarPreferences.effectiveCaptureSystemAudio(
      outputMode: outputMode,
      captureAudio: window.captureAudio
    )
    let captureMicrophone = RecordingToolbarPreferences.effectiveCaptureMicrophone(
      outputMode: outputMode,
      captureMicrophone: window.captureMicrophone
    )
    let microphoneDeviceID = window.microphoneDeviceID
    let captureCamera = window.captureCamera
    let cameraDeviceID = window.cameraDeviceID
    let showCursor = window.state.showCursor
    let hideDesktopIconsForRecording = window.state.hideDesktopIcons

    syncDesktopWallpaperShield(enabled: hideDesktopIconsForRecording)
    let shieldWindowIDs = wallpaperShieldController.activeWindowIDs

    Task {
      guard isCurrentRecordingStart(generation, window: window) else { return }
      do {
        let exclusionConfig = self.recordingCaptureExclusionConfiguration()

        let savePlan = try self.tempCaptureManager.makeRecordingSavePlan(
          exportDirectory: saveDirectory,
          saveOverride: AutomationRunner.shared.saveToExportOverride(for: self.routing)
        )

        try await recorder.prepareRecording(
          rect: rect,
          windowTarget: self.selectedWindowTarget,
          format: format,
          quality: quality,
          fps: fps,
          maxResolution: maxResolution,
          captureSystemAudio: captureSystemAudio,
          captureMicrophone: captureMicrophone,
          microphoneDeviceID: microphoneDeviceID,
          showCursor: showCursor,
          studioRecording: self.isStudioRecordingActive(for: window),
          saveDirectory: savePlan.finalDirectory,
          processingDirectory: savePlan.processingDirectory,
          excludeDesktopIcons: DesktopIconManager.shared.isIconHidingEnabled || hideDesktopIconsForRecording,
          excludeDesktopWidgets: DesktopIconManager.shared.isWidgetHidingEnabled,
          excludeOwnApplication: exclusionConfig.excludeOwnApplication,
          excludedWindowIDs: exclusionConfig.excludedWindowIDs,
          additionalExceptedWindowIDs: shieldWindowIDs,
          context: self.selectedWindowTarget
            .map { CaptureContext.fromPID($0.ownerPID, windowTitle: $0.title) } ?? CaptureContext.fromFrontmostApp()
        )

        guard isCurrentRecordingStart(generation, window: window) else { return }
        do {
          try await self.setupCameraOverlay(
            for: rect,
            enabled: captureCamera,
            deviceID: cameraDeviceID
          )
        } catch RecordingError.cameraPermissionDenied {
          // Degrade camera cleanly instead of blocking screen recording with a modal alert!
          window.state.captureCamera = false
          window.state.cameraPermissionDenied = true
          self.showNonBlockingToast(L10n.RecordingUX.cameraPermissionFallbackBanner, style: .warning)
        }

        guard isCurrentRecordingStart(generation, window: window) else { return }
        try await recorder.startRecording()
        guard isCurrentRecordingStart(generation, window: window) else { return }
        removeEscapeMonitors()
        installSessionShortcutMonitors()
        applyRecordingOverlayAppearance()

        guard await completeRecordingStart(for: rect) else { return }
        if playStartSound {
          SoundManager.play("Purr")
        }
      } catch let error as RecordingError {
        guard isCurrentRecordingStart(generation, window: window) else { return }
        DiagnosticLogger.shared.logError(.recording, error, "Recording setup failed")
        finishRecordingStartAttempt()
        if case .alreadyActive = error {
          if recorder.state == .idle {
            cancel()
          }
          return
        }
        handleRecordingSetupFailure(error)
      } catch {
        guard isCurrentRecordingStart(generation, window: window) else { return }
        DiagnosticLogger.shared.logError(.recording, error, "Recording setup failed (generic)")
        finishRecordingStartAttempt()
        handleRecordingSetupFailure(.setupFailed(error.localizedDescription))
      }
    }
  }

  private func handleRecordingSetupFailure(_ error: RecordingError) {
    switch error {
    case .cameraPermissionDenied:
      toolbarWindow?.state.cameraPermissionDenied = true
      toolbarWindow?.showPreRecordToolbar()
      showNonBlockingToast(L10n.RecordingUX.cameraPermissionFallbackBanner, style: .warning)
    case .microphonePermissionDenied:
      toolbarWindow?.state.micFallbackReason = .permissionDenied
      toolbarWindow?.showPreRecordToolbar()
      showNonBlockingToast(L10n.RecordingUX.micPermissionFallbackBanner, style: .warning)
    default:
      showNonBlockingToast(error.localizedDescription, style: .error)
      cancel()
    }
  }

  func showNonBlockingToast(_ message: String, style: AppToastStyle) {
    _ = AppToastManager.shared.show(
      message: message,
      style: style,
      position: .topCenter,
      duration: 3.2
    )
  }

  // MARK: - Stop & Post-Capture Delivery

  func stopRecording() {
    recordingGeneration = UUID()
    clearArmedDiscardConfirmation()
    let outputMode = toolbarWindow?.state.outputMode ?? .video
    let gifQuality = toolbarWindow?.selectedGIFQuality ?? RecordingToolbarPreferences.selectedGIFQuality()
    let routing = self.routing
    self.routing = .standard

    if let window = cameraOverlayWindow {
      recorder.updateStudioCameraLayout(window.studioLayout)
    }

    // Hide recording chrome immediately on click so Stop feels instant while writer finalizes.
    for overlay in regionOverlayWindows {
      overlay.orderOut(nil)
    }
    toolbarWindow?.orderOut(nil)

    Task {
      let url = await recorder.stopRecording()
      DiagnosticLogger.shared.log(.info, .recording, "Recording stopped", context: [
        "hasOutput": "\(url != nil)",
        "outputMode": "\(outputMode)",
      ])
      if url == nil {
        DiagnosticLogger.shared.log(.warning, .recording, "Recording stop completed without output URL")
      }

      // Tear down recording HUDs and Clean-Stage desktop shield immediately.
      cleanup()

      guard let url else {
        AutomationRunner.shared.abandon(routing: routing)
        let failureMessage = recorder.lastStopFailureMessage ?? L10n.Recording.failedTitle
        showNonBlockingToast(failureMessage, style: .error)
        return
      }

      AutomationFileOriginTracker.shared.markWritten([url, url.deletingPathExtension().appendingPathExtension("gif")])
      SoundManager.play("Glass")

      if case .automation = routing {
        await completeAutomationRecording(
          videoURL: url,
          outputMode: outputMode,
          gifQuality: gifQuality,
          routing: routing
        )
      } else if outputMode == .gif {
        await handleGIFConversion(videoURL: url, gifQuality: gifQuality)
      } else if RecordingStudioFlattenJob.needsFlatten(RecordingMetadataStore.load(for: url)) {
        await handleStudioFlatten(videoURL: url)
      } else {
        await PostCaptureActionHandler.shared.handleVideoCapture(url: url)
      }
    }
  }

  private func completeAutomationRecording(
    videoURL: URL,
    outputMode: RecordingOutputMode,
    gifQuality: GIFQualityPreset,
    routing: PostCaptureRouting
  ) async {
    guard case .automation(let runID) = routing else { return }
    var output = videoURL
    if outputMode == .gif {
      do {
        output = try await GIFConverter.convert(
          videoURL: videoURL,
          options: GIFConverter.Options.preset(gifQuality),
          onProgress: { _ in }
        )
        SandboxFileAccessManager.shared.withScopedAccess(to: videoURL.deletingLastPathComponent()) {
          try? FileManager.default.removeItem(at: videoURL)
          try? RecordingMetadataStore.delete(for: videoURL)
        }
      } catch {
        DiagnosticLogger.shared.logError(.recording, error, "Automation GIF conversion failed; delivering video")
      }
    } else if RecordingStudioFlattenJob.needsFlatten(RecordingMetadataStore.load(for: videoURL)) {
      var fps = UserDefaults.standard.integer(forKey: PreferencesKeys.recordingFPS)
      if fps == 0 { fps = 30 }
      _ = await RecordingStudioFlattenJob.run(url: videoURL, frameRate: fps) { _ in }
    }
    await AutomationRunner.shared.complete(runID: runID, capturedURLs: [output])
  }

  private func handleStudioFlatten(videoURL: URL) async {
    let quickAccess = QuickAccessManager.shared
    let itemId = await quickAccess.addVideo(url: videoURL)?.id
    if let itemId {
      quickAccess.updateProcessingState(id: itemId, state: .processing(progress: 0))
    }
    var fps = UserDefaults.standard.integer(forKey: PreferencesKeys.recordingFPS)
    if fps == 0 { fps = 30 }

    let outcome = await RecordingStudioFlattenJob.run(url: videoURL, frameRate: fps) { progress in
      guard let itemId else { return }
      quickAccess.updateProcessingState(id: itemId, state: .processing(progress: progress))
    }

    if let itemId {
      switch outcome {
      case .flattened:
        let thumbnail = await ThumbnailGenerator.generate(from: videoURL).thumbnail
        quickAccess.updateItemURL(id: itemId, newURL: videoURL, newThumbnail: thumbnail)
        quickAccess.updateProcessingState(id: itemId, state: .idle)
      case .keptOriginal:
        quickAccess.updateProcessingState(id: itemId, state: .failed)
        Task {
          try? await Task.sleep(nanoseconds: 2_000_000_000)
          quickAccess.updateProcessingState(id: itemId, state: .idle)
        }
      }
    }
    let opensEditor = studioRecordingOpensEditorAfterCapture
    await PostCaptureActionHandler.shared.handleVideoCapture(
      url: videoURL,
      skipQuickAccess: true,
      skipOpenEditor: !opensEditor,
      forceOpenEditor: opensEditor
    )
  }

  var studioRecordingOpensEditorAfterCapture: Bool {
    (UserDefaults.standard.string(forKey: PreferencesKeys.recordingStudioAfterCapture) ?? "open_editor") != "auto_export"
  }

  func isStudioRecordingActive(for window: RecordingToolbarWindow) -> Bool {
    window.state.isStudioRecordingActive
  }

  private func handleGIFConversion(videoURL: URL, gifQuality: GIFQualityPreset) async {
    DiagnosticLogger.shared.log(
      .info,
      .recording,
      "GIF conversion started",
      context: [
        "file": videoURL.lastPathComponent,
        "gifQuality": gifQuality.rawValue,
      ]
    )
    let quickAccess = QuickAccessManager.shared
    let sourceAccess = SandboxFileAccessManager.shared.beginAccessingURL(videoURL)
    let outputDirectoryAccess = SandboxFileAccessManager.shared.beginAccessingURL(
      videoURL.deletingLastPathComponent()
    )
    defer {
      sourceAccess.stop()
      outputDirectoryAccess.stop()
    }

    let hadStudioMetadata = RecordingStudioFlattenJob.needsFlatten(RecordingMetadataStore.load(for: videoURL))
    let itemId = await quickAccess.addVideo(url: videoURL)?.id
    if let itemId {
      quickAccess.updateProcessingState(id: itemId, state: .processing(progress: 0))
    }

    do {
      if hadStudioMetadata {
        var fps = UserDefaults.standard.integer(forKey: PreferencesKeys.recordingFPS)
        if fps == 0 { fps = 30 }
        _ = await RecordingStudioFlattenJob.run(url: videoURL, frameRate: fps) { progress in
          guard let itemId else { return }
          quickAccess.updateProcessingState(id: itemId, state: .processing(progress: progress * 0.45))
        }
      }

      let gifURL = try await GIFConverter.convert(
        videoURL: videoURL,
        options: GIFConverter.Options.preset(gifQuality),
        onProgress: { progress in
          guard let itemId else { return }
          let mapped = hadStudioMetadata ? (0.45 + progress * 0.55) : progress
          quickAccess.updateProcessingState(id: itemId, state: .processing(progress: mapped))
        }
      )

      if hadStudioMetadata {
        do {
          try RecordingMetadataStore.moveAssociation(from: videoURL, to: gifURL)
        } catch {
          DiagnosticLogger.shared.logError(.recording, error, "Failed to transfer Studio metadata to GIF", context: [
            "file": gifURL.lastPathComponent,
          ])
        }
      }

      if let itemId {
        let thumbnail = SandboxFileAccessManager.shared.withScopedAccess(to: gifURL) {
          NSImage(contentsOf: gifURL)
        }
        quickAccess.updateItemURL(id: itemId, newURL: gifURL, newThumbnail: thumbnail)
        quickAccess.updateProcessingState(id: itemId, state: .idle)
      }

      let opensEditor = hadStudioMetadata && studioRecordingOpensEditorAfterCapture
      await PostCaptureActionHandler.shared.handleVideoCapture(
        url: gifURL,
        skipQuickAccess: true,
        skipOpenEditor: !opensEditor,
        forceOpenEditor: opensEditor
      )

      SandboxFileAccessManager.shared.withScopedAccess(to: videoURL.deletingLastPathComponent()) {
        do {
          try FileManager.default.removeItem(at: videoURL)
        } catch {
          DiagnosticLogger.shared.logError(.recording, error, "Failed to delete GIF source video", context: [
            "file": videoURL.lastPathComponent,
          ])
        }
        if !hadStudioMetadata {
          try? RecordingMetadataStore.delete(for: videoURL)
        }
      }
    } catch {
      DiagnosticLogger.shared.logError(.recording, error, "GIF conversion failed")
      guard let itemId else { return }
      quickAccess.updateProcessingState(id: itemId, state: .failed)
      Task {
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        quickAccess.updateProcessingState(id: itemId, state: .idle)
      }
    }
  }

  // MARK: - Quick Screenshot From Pre-Record Toolbar

  func captureScreenshot() {
    guard let rect = selectedRect else { return }
    DiagnosticLogger.shared.log(.info, .recording, "Screenshot during recording", context: [
      "rect": "\(Int(rect.width))x\(Int(rect.height))",
    ])

    guard let saveDirectory = resolveSaveDirectoryForOperation() else {
      DiagnosticLogger.shared.log(.warning, .recording, "Screenshot during recording blocked: no save directory access")
      showNonBlockingToast(L10n.Recording.saveLocationAccessRequiredMessage, style: .warning)
      return
    }

    for overlay in regionOverlayWindows {
      overlay.orderOut(nil)
    }
    cleanupCameraOverlay()
    toolbarWindow?.orderOut(nil)

    let captureManager = ScreenCaptureManager.shared
    let excludeDesktopIcons = DesktopIconManager.shared.isIconHidingEnabled
      || (toolbarWindow?.state.hideDesktopIcons ?? false)
    let excludeDesktopWidgets = DesktopIconManager.shared.isWidgetHidingEnabled
    let prefetchedContentTask = captureManager.prefetchShareableContent(
      includeDesktopWindows: excludeDesktopIcons || excludeDesktopWidgets
    )

    let actualSaveDirectory = tempCaptureManager.resolveSaveDirectory(
      for: .screenshot,
      exportDirectory: saveDirectory
    )

    Task {
      await Task.yield()

      let result: CaptureResult = if let selectedWindowTarget {
        await captureManager.captureWindow(
          target: selectedWindowTarget,
          saveDirectory: actualSaveDirectory,
          showCursor: showsCursorInScreenshots,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: !includeOwnAppInScreenshots,
          prefetchedContentTask: prefetchedContentTask
        )
      } else {
        await captureManager.captureArea(
          rect: rect,
          saveDirectory: actualSaveDirectory,
          showCursor: showsCursorInScreenshots,
          excludeDesktopIcons: excludeDesktopIcons,
          excludeDesktopWidgets: excludeDesktopWidgets,
          excludeOwnApplication: !includeOwnAppInScreenshots,
          prefetchedContentTask: prefetchedContentTask
        )
      }

      switch result {
      case .success:
        DiagnosticLogger.shared.log(.info, .recording, "Screenshot during recording captured")
        SoundManager.playScreenshotCapture()
      case .failure(let error):
        DiagnosticLogger.shared.logError(.recording, error, "Screenshot during recording failed")
        showNonBlockingToast(error.localizedDescription, style: .error)
      }

      cleanup()
    }
  }

  // MARK: - Attempt Guards & Save Location

  func beginRecordingStartAttempt(source: String) -> Bool {
    guard !isStartingRecording, recorder.state == .idle else {
      DiagnosticLogger.shared.log(.debug, .recording, "Recording start blocked: recorder busy", context: [
        "source": source,
        "state": "\(recorder.state)",
      ])
      return false
    }

    recordingGeneration = UUID()
    isStartingRecording = true
    toolbarWindow?.state.isPreparingToRecord = true
    return true
  }

  func finishRecordingStartAttempt() {
    isStartingRecording = false
    toolbarWindow?.state.isPreparingToRecord = false
  }

  func resolveSaveDirectoryForOperation() -> URL? {
    SandboxFileAccessManager.shared.ensureExportDirectoryForOperation(
      promptMessage: L10n.Recording.chooseSaveLocationMessage
    )
  }

  func isCurrentRecordingStart(_ generation: UUID, window: RecordingToolbarWindow) -> Bool {
    isActive && recordingGeneration == generation && toolbarWindow === window
  }
}

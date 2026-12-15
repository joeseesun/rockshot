//
//  ScrollingCaptureCoordinator.swift
//  Rockshot
//
//  Phase-01 coordinator for guided scrolling capture sessions.
//

import AppKit
import ApplicationServices
import Combine
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

@MainActor
final class ScrollingCaptureCoordinator {
  static let shared = ScrollingCaptureCoordinator()

  private let captureManager = ScreenCaptureManager.shared
  private let maxOutputHeight = ScrollingCaptureConfiguration.maxOutputHeight
  private let liveRefreshIntervalNanoseconds: UInt64 = 16_000_000
  private let defaultMinimumRefreshSpacing: TimeInterval = 0.035
  private let fastMinimumRefreshSpacing: TimeInterval = 0.025
  private let defaultScrollSettleDelay: TimeInterval = 0.05
  private let fastScrollSettleDelay: TimeInterval = 0.03
  /// Keep live refresh alive for 620ms after the last wheel event so macOS trackpad/mouse
  /// smooth-scroll inertia glides never outrun capture overlap (macshot burstTail pattern).
  private let scrollIdleTimeout: TimeInterval = 0.62
  private let defaultMinimumPendingScrollPoints: CGFloat = 10
  private let fastMinimumPendingScrollPoints: CGFloat = 8
  private let defaultForcedRefreshScrollPoints: CGFloat = 42
  private let fastForcedRefreshScrollPoints: CGFloat = 28
  private let previewTruthLagToleranceMs = 90
  private let liveFrameDebugSampleInterval = 30
  private let scrollHitSlop: CGFloat = 32
  private let previewRenderScale: CGFloat = 2
  private let processingQueue = DispatchQueue(
    label: "com.rockshot.scrolling-capture.processing",
    qos: .userInitiated
  )

  private var sessionModel: ScrollingCaptureSessionModel?
  private var hudWindow: ScrollingCaptureHUDWindow?
  private var previewWindow: ScrollingCapturePreviewWindow?
  private var regionOverlayWindows: [RecordingRegionOverlayWindow] = []
  private var sessionModelObservation: AnyCancellable?
  private var latestImage: CGImage?
  private var stitcher: ScrollingCaptureStitcher?
  private var unalignedFrameDumpCount = 0
  private var liveFrameSource: ScrollingCaptureFrameSource?
  private let liveFrameRing = ScrollingCaptureFrameRing(capacity: 18)
  private let speedGuard = ScrollingCaptureSpeedGuard()
  private var commitScheduler: ScrollingCaptureCommitScheduler?
  private var sessionMetrics = ScrollingCaptureSessionMetrics()
  private var didFlushSessionMetrics = false
  private var selectedRect: CGRect?
  private var saveDirectory: URL?
  private var format: ImageFormat = .png
  private var prefetchedContentTask: ShareableContentPrefetchTask?
  private var scrollMonitor: Any?
  private var localSessionKeyMonitor: Any?
  private var globalSessionKeyMonitor: Any?
  private var pendingRefreshTask: Task<Void, Never>?
  private var autoScrollTask: Task<Void, Never>?
  private var autoScrollTaskID: UUID?
  private let autoScrollController = ScrollingCaptureAutoScrollController()
  private var settledAutoScrollFrame: ScrollingCaptureFrame?
  private var settledAutoScrollStill: CGImage?
  /// Manual travel, in signed pixels, that happened after the last accepted
  /// frame and could not be locked before Auto Scroll took over. Until a step
  /// appends, the stitcher is comparing against a stale frame, so this distance
  /// is added to the step's expectation and only an offset that fits it may be
  /// committed.
  private var unlockedManualTravelPixels = 0
  private var prepareCaptureContextTask: Task<Void, Never>?
  private var preparedCaptureContext: ScreenCaptureManager.PreparedAreaCaptureContext?
  private var captureScaleFactor: CGFloat = 2
  private var pendingScrollDistancePoints: CGFloat = 0
  private var pendingScrollDirection: Int?
  private var pendingMixedDirections = false
  private var lockedScrollDirection: Int?
  private var lastScrollEventTime: TimeInterval?
  private var lastRefreshTime: TimeInterval?
  private var lastAcceptedDeltaPixels: Int?
  private var isRefreshingPreview = false
  private var sessionGeneration = 0
  private var livePreviewFrameSequence = 0
  private var lastScheduledCommitSequenceNumber = 0
  private var lastScheduledCommitUpdate: ScrollingCaptureStitchUpdate?
  private var lastLivePreviewPublishedAt: TimeInterval?
  private var lastCommittedObservationAt: TimeInterval?
  private var onSessionEnded: (@MainActor () -> Void)?
  /// `.automation` when an automation started this session; its run gets the stitched image.
  private var routing: PostCaptureRouting = .standard
  private var isFinishRequested = false
  private var hasUnalignedTail = false

  var isActive: Bool {
    sessionModel != nil
  }

  func beginSession(
    rect: CGRect,
    saveDirectory: URL,
    format: ImageFormat,
    prefetchedContentTask: ShareableContentPrefetchTask?,
    routing: PostCaptureRouting = .standard,
    autoStart: Bool = false,
    onSessionEnded: (@MainActor () -> Void)? = nil
  ) {
    cancel()
    sessionGeneration += 1
    unalignedFrameDumpCount = 0

    self.onSessionEnded = onSessionEnded
    self.routing = routing
    let model = ScrollingCaptureSessionModel(selectedRect: rect)
    self.sessionModel = model
    self.selectedRect = rect
    self.saveDirectory = saveDirectory
    self.format = format
    self.prefetchedContentTask = prefetchedContentTask
    self.captureScaleFactor = scaleFactor(for: rect)
    self.sessionModelObservation?.cancel()
    self.sessionModelObservation = nil
    self.pendingScrollDistancePoints = 0
    self.pendingScrollDirection = nil
    self.pendingMixedDirections = false
    self.lockedScrollDirection = nil
    self.lastScrollEventTime = nil
    self.lastRefreshTime = nil
    self.lastAcceptedDeltaPixels = nil
    self.isRefreshingPreview = false
    self.preparedCaptureContext = nil
    self.prepareCaptureContextTask = nil
    self.liveFrameSource = nil
    self.liveFrameRing.reset()
    self.commitScheduler = makeCommitScheduler()
    self.autoScrollController.start(generation: sessionGeneration)
    self.livePreviewFrameSequence = 0
    self.lastScheduledCommitSequenceNumber = 0
    self.lastScheduledCommitUpdate = nil
    self.lastLivePreviewPublishedAt = nil
    self.lastCommittedObservationAt = nil
    self.sessionMetrics = ScrollingCaptureSessionMetrics()
    self.didFlushSessionMetrics = false
    self.isFinishRequested = false
    self.hasUnalignedTail = false

    showRegionOverlay(for: rect, interactionEnabled: !autoStart)
    bindRegionOverlayGuidance(to: model)
    installSessionKeyMonitorsIfNeeded()
    prewarmCaptureContext(for: rect)
    updatePreviewTruthState()

    if autoStart {
      startCapture()
    }

    hudWindow = ScrollingCaptureHUDWindow(
      anchorRect: rect,
      model: model,
      onStart: { [weak self] in self?.startCapture() },
      onDone: { [weak self] in self?.finish() },
      onDoneAndAnnotate: { [weak self] in self?.finish(openAnnotate: true) },
      onCancel: { [weak self] in self?.cancel() },
      onToggleAutoScroll: { [weak self] in self?.toggleAutoScrolling() }
    )
    previewWindow = ScrollingCapturePreviewWindow(anchorRect: rect, model: model)

    hudWindow?.presentSmoothly()
    previewWindow?.orderFrontRegardless()

    DiagnosticLogger.shared.log(
      .info,
      .capture,
      autoStart ? "Scrolling capture session auto-started" : "Scrolling capture session ready",
      context: ["rect": "\(Int(rect.width))x\(Int(rect.height))"]
    )
  }

  func cancel() {
    speedGuard.stop()
    stopAutoScrolling(reason: .cancelRequested)
    flushSessionMetricsIfNeeded(reason: "cancelled")
    sessionGeneration += 1
    autoScrollController.invalidate(generation: sessionGeneration)
    pendingRefreshTask?.cancel()
    pendingRefreshTask = nil
    prepareCaptureContextTask?.cancel()
    prepareCaptureContextTask = nil
    commitScheduler?.cancel()
    commitScheduler = nil
    stopLivePreviewIfNeeded()
    removeSessionKeyMonitors()
    sessionModelObservation?.cancel()
    sessionModelObservation = nil

    if let scrollMonitor {
      NSEvent.removeMonitor(scrollMonitor)
      self.scrollMonitor = nil
    }

    for overlay in regionOverlayWindows {
      overlay.close()
    }
    regionOverlayWindows.removeAll()
    hudWindow?.orderOut(nil)
    previewWindow?.orderOut(nil)
    hudWindow = nil
    previewWindow = nil
    sessionModel = nil
    latestImage = nil
    stitcher = nil
    liveFrameRing.reset()
    settledAutoScrollFrame = nil
    settledAutoScrollStill = nil
    selectedRect = nil
    saveDirectory = nil
    prefetchedContentTask = nil
    preparedCaptureContext = nil
    pendingScrollDistancePoints = 0
    pendingScrollDirection = nil
    pendingMixedDirections = false
    lockedScrollDirection = nil
    lastScrollEventTime = nil
    lastRefreshTime = nil
    lastAcceptedDeltaPixels = nil
    isRefreshingPreview = false
    commitScheduler = nil
    livePreviewFrameSequence = 0
    lastScheduledCommitSequenceNumber = 0
    lastScheduledCommitUpdate = nil
    lastLivePreviewPublishedAt = nil
    lastCommittedObservationAt = nil
    sessionMetrics = ScrollingCaptureSessionMetrics()
    didFlushSessionMetrics = false
    isFinishRequested = false

    // Cancelled before the stitched image was saved (a saved run already took it).
    AutomationRunner.shared.abandon(routing: routing)
    routing = .standard

    let sessionEndHandler = onSessionEnded
    onSessionEnded = nil
    sessionEndHandler?()
  }

  private func startCapture() {
    guard let sessionModel else { return }
    guard sessionModel.phase == .ready else { return }

    setRegionOverlayInteractionEnabled(false)
    sessionModel.phase = .capturing
    sessionModel.runtimeState = .streaming
    sessionModel.setStatus(
      L10n.ScrollingCaptureStatus.capturingFirstFrame,
      guidance: .holdSteady
    )
    updatePreviewTruthState()
    installScrollMonitorIfNeeded()
    if let rect = selectedRect {
      let origin = quartzGlobalPoint(fromAppKitGlobalPoint: CGPoint(x: rect.minX, y: rect.maxY))
      speedGuard.start(region: CGRect(origin: origin, size: rect.size))
    }

    Task { @MainActor in
      await startLivePreviewIfPossible()
      _ = await refreshPreview(reason: "Initial frame captured")
    }
  }

  private func toggleAutoScrolling() {
    if sessionModel?.isAutoScrolling == true {
      stopAutoScrolling(reason: .userToggle)
    } else {
      startAutoScrolling()
    }
  }

  private func startAutoScrolling() {
    guard requestAccessibilityPermissionForAutoScrollIfNeeded() else { return }
    guard let sessionModel, sessionModel.phase == .capturing else { return }
    guard sessionModel.canToggleAutoScroll else { return }
    guard autoScrollTask == nil else { return }

    // Warp the cursor straight into the capture region's safe interior and activate the
    // underlying app so Auto Scroll starts immediately on click without asking the user to
    // manually move the pointer off the HUD and back inside the box (macshot best practice).
    if let rect = selectedRect {
      let safePoint = ScrollingCaptureAutoScrollPolicy.safeInteriorTargetPoint(in: rect)
      CGWarpMouseCursorPosition(quartzGlobalPoint(fromAppKitGlobalPoint: safePoint))
      activateTargetApplication(at: safePoint)
    }

    speedGuard.isAutomatic = true
    sessionModel.isAutoScrolling = true
    sessionModel.setStatus(
      L10n.ScrollingCaptureStatus.sessionActive(
        sessionModel.acceptedFrameCount,
        sessionModel.stitchedPixelHeight
      ),
      guidance: .autoScrolling
    )
    pendingRefreshTask?.cancel()
    pendingRefreshTask = nil
    commitScheduler?.discardPendingRequest()
    autoScrollController.start(generation: sessionGeneration)
    let taskID = UUID()
    autoScrollTaskID = taskID
    autoScrollTask = Task { @MainActor [weak self] in
      guard let self else { return }
      defer {
        if self.autoScrollTaskID == taskID {
          self.speedGuard.isAutomatic = false
          self.sessionModel?.isAutoScrolling = false
          self.sessionModel?.isAutoScrollStopping = false
          self.autoScrollTask = nil
          self.autoScrollTaskID = nil
          self.settledAutoScrollFrame = nil
          self.settledAutoScrollStill = nil
          self.unlockedManualTravelPixels = 0
        }
      }

      await self.waitForPendingPreviewRefresh()
      guard self.autoScrollTaskID == taskID, !Task.isCancelled else { return }
      // Give the newly activated target app a brief beat to accept synthetic wheel events.
      try? await Task.sleep(nanoseconds: 120_000_000)
      guard self.autoScrollTaskID == taskID, !Task.isCancelled else { return }
      self.unlockedManualTravelPixels = 0
      if abs(self.pendingScrollDistancePoints) > 2 {
        // Switching from manual scrolling must lock its last viewport before a
        // synthetic burst resets the distance and starts moving the page again.
        // A viewport that will not lock is no reason to refuse to scroll,
        // though: the steps that follow have their own frames to align, and
        // giving up here is what ended a session the moment it resumed. The
        // first step then has to explain the manual travel as well as its own.
        let manualTravelPixels = Int(round(self.pendingScrollDistancePoints * self.captureScaleFactor))
        let update = await self.scheduleCommitRefreshAndWait(reason: "Manual viewport before Auto Scroll")
        guard self.autoScrollTaskID == taskID, !Task.isCancelled else { return }
        switch update?.outcome {
        case .ignoredAlignmentFailed, nil:
          self.unlockedManualTravelPixels = manualTravelPixels
        default:
          break
        }
      }
      var isRetry = false

      while self.autoScrollTaskID == taskID && !Task.isCancelled {
        guard
          let sessionModel = self.sessionModel,
          sessionModel.phase == .capturing
        else {
          break
        }
        guard let rect = self.selectedRect else { break }

        if self.autoScrollController.stopReason != .none {
          if self.autoScrollController.isWaitingForCommitResult {
            await self.waitForPendingPreviewRefresh()
          }
          break
        }

        let mouseLocation = NSEvent.mouseLocation
        guard let scrollTargetPoint = ScrollingCaptureAutoScrollPolicy.scrollTargetPoint(
          mouseLocation: mouseLocation,
          selectedRect: rect
        ) else {
          _ = self.autoScrollController.abortActiveStepWithoutCommit(generation: self.sessionGeneration)
          sessionModel.setStatus(
            L10n.ScrollingCaptureStatus.autoScrollPausedMoveMouseInside,
            guidance: .placeMouseInsideSelection
          )
          try? await Task.sleep(
            nanoseconds: ScrollingCaptureAutoScrollPolicy.pausedIntervalNanoseconds
          )
          continue
        }

        if sessionModel.guidanceKind == .placeMouseInsideSelection {
          sessionModel.setStatus(
            L10n.ScrollingCaptureStatus.sessionActive(
              sessionModel.acceptedFrameCount,
              sessionModel.stitchedPixelHeight
            ),
            guidance: .autoScrolling
          )
        }

        await self.waitForPendingPreviewRefresh()
        self.pendingRefreshTask?.cancel()
        self.pendingRefreshTask = nil
        guard
          self.autoScrollTaskID == taskID,
          self.autoScrollController.stopReason == .none,
          self.sessionModel?.isAutoScrolling == true
        else {
          break
        }

        guard let step = self.autoScrollController.beginStep(
          generation: self.sessionGeneration,
          regionHeight: rect.height,
          isRetry: isRetry
        ) else {
          break
        }

        let didPostScroll = await self.postAutoScrollBurst(
          step: step,
          at: scrollTargetPoint,
          taskID: taskID
        )
        guard self.autoScrollTaskID == taskID else { break }

        if !didPostScroll {
          _ = self.autoScrollController.abortActiveStepWithoutCommit(generation: self.sessionGeneration)
          try? await Task.sleep(
            nanoseconds: ScrollingCaptureAutoScrollPolicy.pausedIntervalNanoseconds
          )
          continue
        }

        guard self.autoScrollController.finishEmitting(generation: self.sessionGeneration) else {
          continue
        }

        // Keep the prior fixed across capture/alignment retries: the page must not
        // move again until this viewport has been accepted.
        var expectedSignedDeltaPixels = self.autoScrollController.expectedSignedDeltaPixels(
          observedDistancePoints: self.pendingScrollDistancePoints,
          scaleFactor: self.captureScaleFactor
        )
        if
          let stepPixels = expectedSignedDeltaPixels,
          self.unlockedManualTravelPixels != 0,
          (stepPixels < 0) == (self.unlockedManualTravelPixels < 0)
        {
          expectedSignedDeltaPixels = stepPixels + self.unlockedManualTravelPixels
        }
        var update: ScrollingCaptureStitchUpdate?
        var action: ScrollingCaptureAutoScrollStitchAction
        repeat {
          try? await Task.sleep(nanoseconds: step.plan.settleNanoseconds)
          guard self.autoScrollTaskID == taskID, !Task.isCancelled else { return }

          guard await self.waitForSettledAutoScrollFrame(generation: self.sessionGeneration) else {
            // An animating or unavailable viewport is not evidence of a boundary.
            self.stopAutoScrolling(reason: .userToggle)
            _ = self.autoScrollController.abortActiveStepWithoutCommit(generation: self.sessionGeneration)
            self.sessionModel?.setStatus(L10n.ScrollingCaptureStatus.couldntAlignFrame, guidance: .keepSteadierPace)
            return
          }
          guard
            self.autoScrollTaskID == taskID,
            self.autoScrollController.markReadyToCommit(generation: self.sessionGeneration),
            self.autoScrollController.noteCommitRequested(
              generation: self.sessionGeneration,
              stepID: step.id
            )
          else { return }

          self.sessionMetrics.recordAutoScrollSettledCommit()
          update = await self.scheduleCommitRefreshAndWait(
            reason: "Auto-scroll step",
            expectedSignedDeltaPixelsOverride: expectedSignedDeltaPixels
          )
          if Self.advancedCapture(update) {
            self.unlockedManualTravelPixels = 0
          }
          guard
            self.autoScrollTaskID == taskID,
            self.sessionModel?.phase == .capturing,
            let nextAction = self.autoScrollController.handleCommitResult(
              generation: self.sessionGeneration,
              stepID: step.id,
              update: update
            )
          else { return }
          action = nextAction
        } while action == .retryCommit && self.autoScrollController.stopReason == .none

        isRetry = action == .retryStep
        if
          case .appended(let deltaY) = update?.outcome,
          ScrollingCaptureAutoScrollPolicy.shouldTakeSmallerFollowUpStep(
            acceptedDeltaPixels: deltaY,
            expectedSignedDeltaPixels: expectedSignedDeltaPixels
          )
        {
          isRetry = true
        }
        switch action {
        case .keepScrolling, .retryStep, .retryCommit:
          if self.autoScrollController.stopReason != .none {
            return
          }
          continue
        case .stopScrolling:
          self.stopAutoScrolling(reason: .userToggle)
          return
        case .finishCapture:
          self.finish(calledFromAutoScrollLoop: true)
          return
        }
      }
    }
  }

  private func stopAutoScrolling(reason: ScrollingCaptureAutoScrollStopReason = .userToggle) {
    autoScrollController.requestStop(reason)
    sessionModel?.isAutoScrollStopping = autoScrollTask != nil && reason != .cancelRequested
    if sessionModel?.isAutoScrollStopping != true {
      sessionModel?.isAutoScrolling = false
    }
    if reason == .cancelRequested {
      autoScrollTaskID = nil
      autoScrollTask?.cancel()
      autoScrollTask = nil
    }
  }

  private func waitForAutoScrollIdle() async {
    // Stop/Done seals any posted portion of the active step. A slow stitch must
    // not race a timeout and a second finalizing commit.
    await autoScrollTask?.value
    await waitForPendingPreviewRefresh()
  }

  private func postAutoScrollBurst(
    step: ScrollingCaptureAutoScrollStep,
    at point: CGPoint,
    taskID: UUID
  ) async -> Bool {
    pendingScrollDistancePoints = 0
    pendingScrollDirection = nil
    pendingMixedDirections = false

    var didPostScroll = false
    var scrollTargetPoint = point

    for _ in 0..<step.plan.tickCount {
      guard autoScrollTaskID == taskID, autoScrollController.stopReason == .none else {
        break
      }
      guard let selectedRect else { break }

      let mouseLocation = NSEvent.mouseLocation
      guard let currentTarget = ScrollingCaptureAutoScrollPolicy.scrollTargetPoint(
        mouseLocation: mouseLocation,
        selectedRect: selectedRect
      ) else {
        break
      }

      scrollTargetPoint = currentTarget
      guard postScrollEvent(
        deltaY: ScrollingCaptureAutoScrollPolicy.wheelDeltaY,
        at: scrollTargetPoint
      ) else { break }
      autoScrollController.noteSyntheticEvent(
        at: ProcessInfo.processInfo.systemUptime,
        generation: sessionGeneration
      )
      sessionMetrics.recordAutoScrollTick()
      didPostScroll = true
      try? await Task.sleep(nanoseconds: step.plan.tickIntervalNanoseconds)
    }

    return didPostScroll
  }

  private func waitForSettledAutoScrollFrame(generation: Int) async -> Bool {
    settledAutoScrollFrame = nil
    settledAutoScrollStill = nil
    let timeout = Double(ScrollingCaptureAutoScrollPolicy.freshFrameTimeoutNanoseconds) / 1_000_000_000
    // Counted from the last wheel tick, so a retry's longer settle is part of
    // the wait rather than added to it: at the end of a page no frame arrives,
    // and each of the end-of-page confirmations sat out both in full.
    let lastEventAt = autoScrollController.activeStep?.lastSyntheticEventAt
      ?? ProcessInfo.processInfo.systemUptime
    let deadline = liveFrameSource == nil
      ? ProcessInfo.processInfo.systemUptime
      : max(lastEventAt + timeout, ProcessInfo.processInfo.systemUptime + 0.1)
    var stability = ScrollingCaptureFrameStability()
    var lastCountedSequence: Int?
    var latestEligibleFrame: ScrollingCaptureFrame?
    while ProcessInfo.processInfo.systemUptime < deadline, !Task.isCancelled {
      guard autoScrollController.matchesGeneration(generation) else { return false }
      if let frame = liveFrameRing.latest,
         autoScrollController.isFrameEligible(capturedAt: frame.capturedAt, generation: generation) {
        latestEligibleFrame = frame
        if lastCountedSequence != frame.sequenceNumber {
          autoScrollController.notePostEventFrame(capturedAt: frame.capturedAt, generation: generation)
          lastCountedSequence = frame.sequenceNumber
        }
        if stability.observe(frame.image, at: ProcessInfo.processInfo.systemUptime) {
          settledAutoScrollFrame = frame
          return true
        }
      }
      try? await Task.sleep(nanoseconds: 16_000_000)
    }
    // Pages with blinking carets, live clocks, or subtle hover animations never hit 100%
    // pixel stillness. Accept the freshest post-event frame instead of aborting Auto Scroll.
    if let latestEligibleFrame {
      settledAutoScrollFrame = latestEligibleFrame
      return true
    }
    // A static desktop may produce no post-event stream frames at all. Verify
    // fresh stills too, rather than equating a stream timeout with a settled page.
    stability = ScrollingCaptureFrameStability()
    var latestStill: CGImage?
    for _ in 0..<4 {
      guard !Task.isCancelled, autoScrollController.matchesGeneration(generation),
            let image = try? await capturePreparedAreaForSession() else { return false }
      guard !Task.isCancelled, autoScrollController.matchesGeneration(generation) else { return false }
      latestStill = image
      if stability.observe(image, at: ProcessInfo.processInfo.systemUptime) {
        settledAutoScrollStill = image
        return true
      }
      try? await Task.sleep(nanoseconds: 120_000_000)
    }
    if let latestStill {
      settledAutoScrollStill = latestStill
      return true
    }
    return false
  }

  /// Activates the non-Rockshot window underneath `point` (AppKit coordinates) so synthetic
  /// scroll-wheel events land cleanly even if another window held focus before Auto Scroll.
  private func activateTargetApplication(at appKitPoint: CGPoint) {
    let cgPoint = quartzGlobalPoint(fromAppKitGlobalPoint: appKitPoint)
    guard let windowList = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements],
      kCGNullWindowID
    ) as? [[String: Any]] else { return }

    let excludedIDs = CaptureChromeWindowRegistry.shared.screenshotExcludedWindowIDs()
    let includeOwnApp = UserDefaults.standard.bool(forKey: PreferencesKeys.screenshotIncludeOwnApp)
    let ownPID = ProcessInfo.processInfo.processIdentifier
    for info in windowList {
      guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
            let winID = info[kCGWindowNumber as String] as? Int,
            !excludedIDs.contains(CGWindowID(winID)),
            let pid = info[kCGWindowOwnerPID as String] as? pid_t,
            (includeOwnApp || pid != ownPID),
            let boundsDict = info[kCGWindowBounds as String] as? [String: CGFloat],
            let x = boundsDict["X"], let y = boundsDict["Y"],
            let w = boundsDict["Width"], let h = boundsDict["Height"] else {
        continue
      }
      if CGRect(x: x, y: y, width: w, height: h).contains(cgPoint) {
        NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateIgnoringOtherApps])
        return
      }
    }
  }

  private func requestAccessibilityPermissionForAutoScrollIfNeeded() -> Bool {
    if AXIsProcessTrusted() {
      return true
    }

    let options = [
      kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
    ] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)

    sessionModel?.setStatus(
      L10n.ScrollingCaptureStatus.autoScrollNeedsAccessibility,
      guidance: .continueManually
    )
    AppToastManager.shared.show(
      message: L10n.ScrollingCaptureStatus.autoScrollNeedsAccessibility,
      style: .warning
    )
    DiagnosticLogger.shared.log(
      .warning,
      .capture,
      "Auto-scroll blocked by missing Accessibility permission"
    )
    return false
  }

  private func postScrollEvent(deltaY: Int32, at point: CGPoint) -> Bool {
    guard let source = CGEventSource(stateID: .combinedSessionState) else { return false }
    guard
      let scrollEvent = CGEvent(
        scrollWheelEvent2Source: source,
        units: .pixel,
        wheelCount: 1,
        wheel1: deltaY,
        wheel2: 0,
        wheel3: 0
      )
    else {
      return false
    }

    source.localEventsSuppressionInterval = 0
    scrollEvent.location = quartzGlobalPoint(fromAppKitGlobalPoint: point)
    scrollEvent.post(tap: .cgSessionEventTap)
    return true
  }

  private func quartzGlobalPoint(fromAppKitGlobalPoint point: CGPoint) -> CGPoint {
    let mainScreenHeight = NSScreen.screens.first(where: { $0.displayID == CGMainDisplayID() })?.frame.height
      ?? CGDisplayBounds(CGMainDisplayID()).height
    return CGPoint(x: point.x, y: mainScreenHeight - point.y)
  }

  private func finish(calledFromAutoScrollLoop: Bool = false, openAnnotate: Bool = false) {
    guard let sessionModel else { return }
    guard sessionModel.phase == .capturing else {
      if sessionModel.isInteractionLocked {
        sessionMetrics.recordFinalizingBlockedInput()
      }
      return
    }
    guard !isFinishRequested else {
      sessionMetrics.recordFinalizingBlockedInput()
      return
    }

    isFinishRequested = true
    pendingRefreshTask?.cancel()
    pendingRefreshTask = nil
    let generation = sessionGeneration
    stopAutoScrolling(reason: .finishRequested)

    Task { @MainActor in
      if !calledFromAutoScrollLoop {
        await waitForAutoScrollIdle()
      } else {
        await waitForPendingPreviewRefresh()
      }

      guard generation == sessionGeneration,
            let sessionModel = self.sessionModel, sessionModel.phase == .capturing else { return }
      // Give a recent wheel event one display settling interval. Leave
      // the stream running so the last movement and its bridges are retained.
      if !calledFromAutoScrollLoop, let lastScrollEventTime {
        let delay = 0.12 - (ProcessInfo.processInfo.systemUptime - lastScrollEventTime)
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        guard generation == sessionGeneration else { return }
      }
      beginFinalizing()

      // Always seal the current viewport. Auto Scroll zeros pending distance at
      // the start of each burst, so a pending-only check drops the last slice.
      var finalUpdate = await refreshPreview(reason: "Final visible frame captured before save")
      guard generation == sessionGeneration else { return }

      // One bounded retry covers a transient render or a failed still.
      // Never require another Done or invent missing rows to close a gap.
      if finalUpdate == nil || hasUnalignedTail {
        try? await Task.sleep(nanoseconds: 90_000_000)
        guard generation == sessionGeneration else { return }
        finalUpdate = await refreshPreview(reason: "Settled frame before save")
        guard generation == sessionGeneration else { return }
      }
      let savedPartial = hasUnalignedTail || finalUpdate == nil
      speedGuard.stop()
      stopLivePreviewIfNeeded()

      let current = stitcher
      let mergedImage: CGImage? = await withCheckedContinuation { continuation in
        processingQueue.async {
          continuation.resume(returning: current?.mergedImage())
        }
      }
      guard generation == sessionGeneration else { return }
      // Never fall back to an old preview when full-resolution rendering fails.
      if current != nil { latestImage = mergedImage }
      if let mergedImage { sessionModel.previewImage = mergedImage }

      guard let latestImage, let saveDirectory else {
        sessionMetrics.recordFinalizingCompleted(at: ProcessInfo.processInfo.systemUptime)
        isFinishRequested = false
        sessionModel.phase = .capturing
        sessionModel.runtimeState = .paused
        sessionModel.setStatus(
          L10n.ScrollingCaptureStatus.noSavableResultReady,
          guidance: .keepCapturing
        )
        sessionModel.previewCaption = L10n.ScrollingCapture.captionNoSavableResultReady
        updatePreviewTruthState()
        AppToastManager.shared.show(message: L10n.ScrollingCapture.toastNoStitchedFrameReady, style: .warning)
        return
      }

      sessionMetrics.recordFinalizingCompleted(at: ProcessInfo.processInfo.systemUptime)
      sessionModel.phase = .saving
      sessionModel.runtimeState = .saving
      sessionModel.setStatus(
        L10n.ScrollingCaptureStatus.savingStitchedImage,
        guidance: .savingLongScreenshot
      )
      sessionModel.previewCaption = L10n.ScrollingCapture.captionSavingStitchedResult
      updatePreviewTruthState()

      let routing = self.routing
      let result = await captureManager.saveProcessedImage(
        latestImage,
        to: saveDirectory,
        format: format,
        scaleFactor: captureScaleFactor,
        context: CaptureContext.empty.withRouting(routing)
      )

      switch result {
      case .success(let savedURL):
        // The completion event carries the routing; the run now owns the file.
        if self.routing == routing { self.routing = .standard }
        flushSessionMetricsIfNeeded(reason: "saved")
        SoundManager.playScreenshotCapture()
        AppToastManager.shared.show(
          message: savedPartial
            ? L10n.ScrollingCapture.toastSavedPartialStitchedImage
            : L10n.ScrollingCapture.toastSavedStitchedImage,
          style: savedPartial ? .warning : .info
        )
        cancel()
        if openAnnotate {
          AnnotateManager.shared.openAnnotation(url: savedURL)
        }
      case .failure(let error):
        isFinishRequested = false
        sessionModel.phase = .capturing
        sessionModel.runtimeState = .paused
        sessionModel.setStatus(
          L10n.ScrollingCaptureStatus.saveFailedResultStillReady,
          guidance: .tryDoneAgain
        )
        sessionModel.previewCaption = L10n.ScrollingCapture.captionSaveFailedResultStillReady
        updatePreviewTruthState()
        AppToastManager.shared.show(message: error.localizedDescription, style: .error)
      }
    }
  }

  private func installScrollMonitorIfNeeded() {
    guard scrollMonitor == nil else { return }

    scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
      DispatchQueue.main.async {
        self?.handleScrollEvent(event)
      }
    }
  }

  private func handleScrollEvent(_ event: NSEvent) {
    guard let selectedRect, let sessionModel else { return }
    guard sessionModel.phase == .capturing, !isFinishRequested else { return }
    guard abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) else { return }
    guard selectedRect.insetBy(dx: -scrollHitSlop, dy: -scrollHitSlop).contains(NSEvent.mouseLocation) else {
      return
    }

    let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 18
    let deltaY = CGFloat(event.scrollingDeltaY) * multiplier
    guard abs(deltaY) > 0.5 else { return }
    sessionMetrics.recordScrollEvent(deltaY: deltaY)

    let direction = deltaY > 0 ? 1 : -1
    if let lockedScrollDirection, direction != lockedScrollDirection {
      // Backtracking after a gap can bring the last proven page back into
      // view. Only a *downward* image displacement can ever be appended.
      if hasUnalignedTail || sessionModel.runtimeState == .paused || sessionModel.guidanceKind == .keepSteadierPace {
        lastScrollEventTime = ProcessInfo.processInfo.systemUptime
        pendingScrollDistancePoints = 0
        pendingScrollDirection = nil
        pendingMixedDirections = false
        startLiveRefreshLoopIfNeeded()
        return
      }
      sessionModel.setStatus(
        L10n.ScrollingCaptureStatus.directionChanged,
        guidance: .keepOneDirection
      )
      pendingRefreshTask?.cancel()
      pendingRefreshTask = nil
      commitScheduler?.discardPendingRequest()
      pendingScrollDistancePoints = 0
      pendingScrollDirection = nil
      pendingMixedDirections = false
      updatePreviewTruthState()
      return
    }

    if let pendingScrollDirection, pendingScrollDirection != direction {
      pendingMixedDirections = true
    } else {
      pendingScrollDirection = direction
    }

    pendingScrollDistancePoints += deltaY
    lastScrollEventTime = ProcessInfo.processInfo.systemUptime

    sessionModel.setStatus(
      L10n.ScrollingCaptureStatus.aligningLatestContent,
      guidance: .scrollDownSteadily
    )
    if sessionModel.isAutoScrolling || autoScrollController.suppressesManualCommitLoop {
      updatePreviewTruthState()
      return
    }
    startLiveRefreshLoopIfNeeded()
    updatePreviewTruthState()
  }

  private func refreshPreview(
    reason: String,
    expectedSignedDeltaPixelsOverride: Int? = nil
  ) async -> ScrollingCaptureStitchUpdate? {
    let generation = sessionGeneration
    guard let sessionModel else { return nil }
    guard sessionModel.phase == .capturing || sessionModel.phase == .finalizing else { return nil }
    guard !isRefreshingPreview else { return nil }
    let isFinalizingRefresh = sessionModel.phase == .finalizing

    sessionModel.runtimeState = isFinalizingRefresh ? .finalizing : .committing
    updatePreviewTruthState()
    let refreshStartedAt = CFAbsoluteTimeGetCurrent()
    isRefreshingPreview = true
    defer {
      isRefreshingPreview = false
      if generation == sessionGeneration {
        lastRefreshTime = ProcessInfo.processInfo.systemUptime
        updatePreviewTruthState()
      }
    }

    do {
      let expectedSignedDeltaPixels: Int?
      let batchScrollDirection = pendingScrollDirection
      let hadMixedDirections = pendingMixedDirections
      if let expectedSignedDeltaPixelsOverride {
        expectedSignedDeltaPixels = expectedSignedDeltaPixelsOverride
      } else if abs(pendingScrollDistancePoints) > 2 {
        expectedSignedDeltaPixels = Int(round(pendingScrollDistancePoints * captureScaleFactor))
      } else {
        expectedSignedDeltaPixels = nil
      }
      pendingScrollDistancePoints = 0
      pendingScrollDirection = nil
      pendingMixedDirections = false

      if hadMixedDirections {
        sessionModel.runtimeState = isFinalizingRefresh ? .finalizing : .paused
        sessionModel.setStatus(
          isFinalizingRefresh
            ? L10n.ScrollingCaptureStatus.mixedDirectionsFinalizing
            : L10n.ScrollingCaptureStatus.mixedDirectionsDetected,
          guidance: isFinalizingRefresh ? .lockingCurrentCapture : .keepOneDirection
        )
        let totalDurationMs = Self.elapsedMilliseconds(since: refreshStartedAt)
        sessionMetrics.recordRefreshFailure(
          reason: reason,
          captureDurationMs: 0,
          stitchDurationMs: 0,
          totalDurationMs: totalDurationMs
        )
        logScrollingCaptureRefreshFailure(
          reason: reason,
          stage: "mixed-directions",
          captureDurationMs: 0,
          stitchDurationMs: 0,
          totalDurationMs: totalDurationMs
        )
        updatePreviewTruthState()
        return nil
      }

      let captureStartedAt = CFAbsoluteTimeGetCurrent()
      guard let commitFrame = try await captureFrameForCommit() else {
        sessionModel.runtimeState = isFinalizingRefresh ? .finalizing : .paused
        sessionModel.setStatus(
          isFinalizingRefresh
            ? L10n.ScrollingCaptureStatus.couldntCaptureLastFrame
            : L10n.ScrollingCaptureStatus.unableToCaptureArea,
          guidance: isFinalizingRefresh ? .lockingCurrentCapture : .previewNeedsRecovery
        )
        let totalDurationMs = Self.elapsedMilliseconds(since: refreshStartedAt)
        let captureDurationMs = Self.elapsedMilliseconds(since: captureStartedAt)
        sessionMetrics.recordRefreshFailure(
          reason: reason,
          captureDurationMs: captureDurationMs,
          stitchDurationMs: 0,
          totalDurationMs: totalDurationMs
        )
        logScrollingCaptureRefreshFailure(
          reason: reason,
          stage: "capture-frame-missing",
          captureDurationMs: captureDurationMs,
          stitchDurationMs: 0,
          totalDurationMs: totalDurationMs
        )
        updatePreviewTruthState()
        return nil
      }
      let capturedImage = commitFrame.image
      let captureDurationMs = Self.elapsedMilliseconds(since: captureStartedAt)
      guard generation == sessionGeneration, self.sessionModel != nil else { return nil }

      let stitchStartedAt = CFAbsoluteTimeGetCurrent()
      let shouldRenderMergedImage = !(sessionModel.isUsingLivePreview && sessionModel.livePreviewImage != nil)
      let previewMaxWidth = Int((ScrollingCapturePreviewLayout.previewWidth * previewRenderScale).rounded())
      let previewMaxHeight = Int((ScrollingCapturePreviewLayout.maxRenderHeight * previewRenderScale).rounded())
      // Requests may coalesce, but every uninspected intermediate frame is
      // still available to repair a leap, including on the final still.
      let bridges = liveFrameRing.inspect(through: commitFrame.sequenceNumber)
      let isManual = autoScrollController.activeStep == nil
      let matchingFrames = isManual && stitcher != nil ? bridges : []
      let (update, processedStitcher, renderedPreviewImage, acceptedIndex) = await stitchCapturedImage(
        capturedImage,
        intermediateImages: matchingFrames.map(\.image),
        isManual: isManual,
        settled: isFinalizingRefresh || (lastScrollEventTime.map {
          ProcessInfo.processInfo.systemUptime - $0 > 0.12
        } ?? false),
        expectedSignedDeltaPixels: expectedSignedDeltaPixels,
        renderMergedImage: shouldRenderMergedImage,
        previewMaxPixelWidth: previewMaxWidth,
        previewMaxPixelHeight: previewMaxHeight
      )
      let stitchDurationMs = Self.elapsedMilliseconds(since: stitchStartedAt)
      guard generation == sessionGeneration, let sessionModel = self.sessionModel else { return nil }
      if let processedStitcher {
        self.stitcher = processedStitcher
      }

      guard let update else {
        sessionModel.runtimeState = isFinalizingRefresh ? .finalizing : .paused
        sessionModel.setStatus(
          isFinalizingRefresh
            ? L10n.ScrollingCaptureStatus.couldntRefreshLastFrame
            : L10n.ScrollingCaptureStatus.unableToRenderPreview,
          guidance: isFinalizingRefresh ? .lockingCurrentCapture : .previewNeedsRecovery
        )
        let totalDurationMs = Self.elapsedMilliseconds(since: refreshStartedAt)
        sessionMetrics.recordRefreshFailure(
          reason: reason,
          captureDurationMs: captureDurationMs,
          stitchDurationMs: stitchDurationMs,
          totalDurationMs: totalDurationMs
        )
        logScrollingCaptureRefreshFailure(
          reason: reason,
          stage: "stitch-update-missing",
          captureDurationMs: captureDurationMs,
          stitchDurationMs: stitchDurationMs,
          totalDurationMs: totalDurationMs,
          commitFrame: commitFrame
        )
        updatePreviewTruthState()
        return nil
      }

      switch update.outcome {
      case .initialized, .appended, .reachedHeightLimit:
        let sequence = acceptedIndex.flatMap {
          matchingFrames.indices.contains($0) ? matchingFrames[$0].sequenceNumber : nil
        } ?? commitFrame.sequenceNumber
        liveFrameRing.markCommitted(sequenceNumber: sequence)
      case .ignoredNoMovement, .ignoredAlignmentFailed: break
      }
      hasUnalignedTail = isManual && update.hasUnalignedTail
      let previewPublishStartedAt = CFAbsoluteTimeGetCurrent()
      if let mergedImage = update.mergedImage {
        latestImage = mergedImage
      }
      if processedStitcher != nil {
        sessionModel.previewImage =
          renderedPreviewImage
          ?? update.mergedImage
          ?? sessionModel.previewImage
      }
      if
        case .appended = update.outcome,
        lockedScrollDirection == nil,
        update.mergeDirection != .unresolved,
        let batchScrollDirection
      {
        lockedScrollDirection = batchScrollDirection
      }
      recordCommittedObservation(for: update.outcome)
      sessionModel.acceptedFrameCount = update.acceptedFrameCount
      sessionModel.stitchedPixelHeight = update.outputHeight
      let previewPublishDurationMs = Self.elapsedMilliseconds(since: previewPublishStartedAt)
      let totalDurationMs = Self.elapsedMilliseconds(since: refreshStartedAt)
      sessionMetrics.recordRefreshSuccess(
        reason: reason,
        captureDurationMs: captureDurationMs,
        stitchDurationMs: stitchDurationMs,
        previewPublishDurationMs: previewPublishDurationMs,
        totalDurationMs: totalDurationMs,
        outcome: update.outcome,
        alignmentDebug: update.alignmentDebug,
        safety: update.safety
      )
      logScrollingCaptureStitchUpdate(
        reason: reason,
        expectedSignedDeltaPixels: expectedSignedDeltaPixels,
        shouldRenderMergedImage: shouldRenderMergedImage,
        commitFrame: commitFrame,
        update: update,
        captureDurationMs: captureDurationMs,
        stitchDurationMs: stitchDurationMs,
        previewPublishDurationMs: previewPublishDurationMs,
        totalDurationMs: totalDurationMs
      )

      if isFinalizingRefresh {
        sessionModel.runtimeState = .finalizing
        sessionModel.previewCaption = finalizingPreviewCaption(for: update)
        sessionModel.setStatus(
          finalizingStatusText(for: update),
          guidance: finalizingGuidanceKind(for: update)
        )
        updatePreviewTruthState()
        return update
      }

      if hasUnalignedTail, !sessionModel.isAutoScrolling,
         update.matchFailureCount >= 2 || acceptedIndex != nil {
        sessionModel.runtimeState = .paused
        sessionModel.setStatus(L10n.ScrollingCaptureStatus.alignmentPaused, guidance: .slowDown)
        updatePreviewTruthState()
        return update
      }
      switch update.outcome {
      case .initialized:
        lastAcceptedDeltaPixels = nil
        sessionModel.runtimeState = previewRuntimeState()
        sessionModel.previewCaption = L10n.ScrollingCapture.captionFirstFrameLocked
        sessionModel.setStatus(
          L10n.ScrollingCaptureStatus.firstFrameLocked,
          guidance: .scrollDownSteadily
        )
      case .appended(let deltaY):
        lastAcceptedDeltaPixels = deltaY
        sessionModel.runtimeState = previewRuntimeState()
        sessionModel.previewCaption = L10n.ScrollingCapture.framesStitchedDelta(update.acceptedFrameCount, deltaY)
        sessionModel.setStatus(
          L10n.ScrollingCaptureStatus.sessionActive(update.acceptedFrameCount, update.outputHeight),
          guidance: sessionModel.isAutoScrolling ? .autoScrolling : .scrollDownSteadily
        )
      case .ignoredNoMovement:
        sessionModel.runtimeState = previewRuntimeState()
        if update.likelyReachedBoundary {
          sessionModel.previewCaption = L10n.ScrollingCapture.framesStitchedNoNewContent(update.acceptedFrameCount)
          sessionModel.setStatus(
            L10n.ScrollingCaptureStatus.endReachedNoNewContent,
            guidance: .pressDoneNoNewContent
          )
        } else {
          sessionModel.setStatus(
            L10n.ScrollingCaptureStatus.waitingForNewContent,
            guidance: .keepScrollingDown
          )
        }
      case .ignoredAlignmentFailed:
        sessionModel.runtimeState = previewRuntimeState()
        sessionModel.setStatus(
          L10n.ScrollingCaptureStatus.couldntAlignFrame,
          guidance: .keepSteadierPace
        )
      case .reachedHeightLimit:
        sessionModel.runtimeState = .paused
        sessionModel.previewCaption = L10n.ScrollingCapture.framesStitchedHeightLimitReached(update.acceptedFrameCount)
        sessionModel.setStatus(
          L10n.ScrollingCaptureStatus.heightLimitReached(maxOutputHeight),
          guidance: .heightLimitReached
        )
      }
      updatePreviewTruthState()
      return update
    } catch {
      let totalDurationMs = Self.elapsedMilliseconds(since: refreshStartedAt)
      sessionMetrics.recordRefreshFailure(
        reason: reason,
        captureDurationMs: 0,
        stitchDurationMs: 0,
        totalDurationMs: totalDurationMs
      )
      logScrollingCaptureRefreshFailure(
        reason: reason,
        stage: "thrown-error",
        captureDurationMs: 0,
        stitchDurationMs: 0,
        totalDurationMs: totalDurationMs,
        errorDescription: error.localizedDescription
      )
      sessionModel.runtimeState = isFinalizingRefresh ? .finalizing : .paused
      DiagnosticLogger.shared.log(
        .error,
        .capture,
        "Scrolling capture preview refresh failed",
        context: ["error": error.localizedDescription]
      )
      // Keep the capture error visible: scrolling cannot recover a permission
      // or app-identity failure, and the generic guidance hides its actual cause.
      sessionModel.previewCaption = error.localizedDescription
      sessionModel.setStatus(
        isFinalizingRefresh
          ? L10n.ScrollingCaptureStatus.finalizingCurrentCapture
          : L10n.ScrollingCaptureStatus.previewRefreshFailed,
        guidance: isFinalizingRefresh ? .lockingCurrentCapture : .previewNeedsRecovery
      )
      updatePreviewTruthState()
      return nil
    }
  }

  private func showRegionOverlay(for rect: CGRect, interactionEnabled: Bool = true) {
    for overlay in regionOverlayWindows {
      overlay.close()
    }
    regionOverlayWindows.removeAll()

    for screen in NSScreen.screens {
      let overlay = RecordingRegionOverlayWindow(
        screen: screen,
        highlightRect: rect,
        chromeRole: .captureOverlay
      )
      overlay.interactionDelegate = self
      overlay.setInteractionEnabled(interactionEnabled)
      overlay.updateGuidance(currentRegionOverlayGuidance())
      overlay.orderFrontRegardless()
      regionOverlayWindows.append(overlay)
    }
  }

  private func bindRegionOverlayGuidance(to model: ScrollingCaptureSessionModel) {
    sessionModelObservation?.cancel()
    // Only the guidance reaches the overlay. Following every published change
    // redrew the full-screen overlay for each live frame of the capture.
    sessionModelObservation = model.$guidanceKind.removeDuplicates().sink { [weak self] _ in
      DispatchQueue.main.async {
        self?.syncRegionOverlayGuidance()
      }
    }
    syncRegionOverlayGuidance()
  }

  private func syncRegionOverlayGuidance() {
    let guidance = currentRegionOverlayGuidance()
    for overlay in regionOverlayWindows {
      overlay.updateGuidance(guidance)
    }
  }

  private func currentRegionOverlayGuidance() -> RecordingRegionOverlayGuidance? {
    // Keep the capture viewport unobstructed during normal capture; only surface a compact
    // warning pill when actionable feedback is needed (reverse scroll, too fast, pointer outside).
    guard ScrollingCaptureConfiguration.showHints,
          let guidance = sessionModel?.selectionGuidance,
          guidance.tone == .warning
    else {
      return nil
    }

    return RecordingRegionOverlayGuidance(
      title: guidance.title,
      detail: nil,
      tone: .warning
    )
  }

  private func setRegionOverlayInteractionEnabled(_ enabled: Bool) {
    for overlay in regionOverlayWindows {
      overlay.setInteractionEnabled(enabled)
    }
  }

  private func updateSelectedRect(_ rect: CGRect, reprepareSession: Bool) {
    let normalizedRect = rect.standardized
    selectedRect = normalizedRect
    sessionModel?.selectedRect = normalizedRect
    captureScaleFactor = scaleFactor(for: normalizedRect)

    for overlay in regionOverlayWindows {
      overlay.updateHighlightRect(normalizedRect)
    }
    hudWindow?.updateAnchorRect(normalizedRect)
    previewWindow?.updateAnchorRect(normalizedRect)

    if reprepareSession {
      refreshSelectionPreparation()
    }
  }

  private func refreshSelectionPreparation() {
    guard let selectedRect, let sessionModel, sessionModel.phase == .ready else { return }

    preparedCaptureContext = nil
    prepareCaptureContextTask?.cancel()
    prepareCaptureContextTask = nil
    latestImage = nil
    stitcher = nil
    liveFrameRing.reset()
    lastAcceptedDeltaPixels = nil
    livePreviewFrameSequence = 0
    lastScheduledCommitSequenceNumber = 0
    lastScheduledCommitUpdate = nil
    lastLivePreviewPublishedAt = nil
    lastCommittedObservationAt = nil
    sessionModel.previewImage = nil
    sessionModel.livePreviewImage = nil
    sessionModel.isUsingLivePreview = false
    sessionModel.previewCaption = L10n.ScrollingCapture.captionStartCaptureToLockFirstFrame
    sessionModel.acceptedFrameCount = 0
    sessionModel.stitchedPixelHeight = 0
    sessionModel.runtimeState = .ready
    sessionModel.setStatus(
      L10n.ScrollingCaptureStatus.adjustRegion,
      guidance: .frameOnlyScrollingContent
    )

    prewarmCaptureContext(for: selectedRect)
    updatePreviewTruthState()
  }

  private func prewarmCaptureContext(for rect: CGRect) {
    prepareCaptureContextTask?.cancel()
    prepareCaptureContextTask = Task { @MainActor [weak self] in
      guard let self else { return }

      do {
        let includeOwnApp = UserDefaults.standard.bool(forKey: PreferencesKeys.screenshotIncludeOwnApp)
        let context = try await self.captureManager.prepareAreaCapture(
          rect: rect,
          excludeDesktopIcons: DesktopIconManager.shared.isIconHidingEnabled,
          excludeDesktopWidgets: DesktopIconManager.shared.isWidgetHidingEnabled,
          excludeOwnApplication: !includeOwnApp,
          prefetchedContentTask: self.prefetchedContentTask
        )

        guard !Task.isCancelled else { return }
        self.preparedCaptureContext = context
        self.captureScaleFactor = max(context.scaleFactor, context.minimumOutputScaleFactor)
      } catch {
        if error is CancellationError { return }
        DiagnosticLogger.shared.log(
          .warning,
          .capture,
          "Scrolling capture prewarm failed",
          context: ["error": error.localizedDescription]
        )
      }
    }
  }

  private func ensurePreparedCaptureContext() async throws -> ScreenCaptureManager.PreparedAreaCaptureContext {
    if let preparedCaptureContext {
      return preparedCaptureContext
    }

    if let prepareCaptureContextTask {
      await prepareCaptureContextTask.value
      self.prepareCaptureContextTask = nil
      if let preparedCaptureContext {
        return preparedCaptureContext
      }
    }

    guard let selectedRect else {
      throw CaptureError.cancelled
    }

    let includeOwnApp = UserDefaults.standard.bool(forKey: PreferencesKeys.screenshotIncludeOwnApp)
    let context = try await captureManager.prepareAreaCapture(
      rect: selectedRect,
      excludeDesktopIcons: DesktopIconManager.shared.isIconHidingEnabled,
      excludeDesktopWidgets: DesktopIconManager.shared.isWidgetHidingEnabled,
      excludeOwnApplication: !includeOwnApp,
      prefetchedContentTask: prefetchedContentTask
    )
    preparedCaptureContext = context
    captureScaleFactor = max(context.scaleFactor, context.minimumOutputScaleFactor)
    return context
  }

  private func capturePreparedAreaForSession() async throws -> CGImage? {
    do {
      let context = try await ensurePreparedCaptureContext()
      return try await captureManager.capturePreparedArea(context)?.image
    } catch {
      preparedCaptureContext = nil
      prepareCaptureContextTask?.cancel()
      prepareCaptureContextTask = nil
      throw error
    }
  }

  private struct CommitFrame {
    let image: CGImage
    let sequenceNumber: Int?
    let source: ScrollingCaptureCommitFrameSource
    let frameAgeMs: Int?
    let isDuplicateFrame: Bool
  }

  private func captureFrameForCommit() async throws -> CommitFrame? {
    let context = try await ensurePreparedCaptureContext()
    // Saving must seal the current viewport, even if the stream stopped publishing.
    let streamFrame = sessionModel?.phase == .finalizing ? nil : selectCommitStreamFrame()

    if let streamFrame,
       let normalizedImage = normalizeCommitFrame(streamFrame.image, context: context) {
      let now = ProcessInfo.processInfo.systemUptime
      let isDuplicate = liveFrameRing.lastCommittedSequenceNumber
        .map { streamFrame.sequenceNumber <= $0 } ?? false
      let frameAgeMs = max(0, Int(((now - streamFrame.capturedAt) * 1_000).rounded()))
      sessionMetrics.recordCommitFrameSelected(
        source: .stream,
        frameAgeMs: frameAgeMs,
        isDuplicateFrame: isDuplicate
      )
      let commitFrame = CommitFrame(
        image: normalizedImage,
        sequenceNumber: streamFrame.sequenceNumber,
        source: .stream,
        frameAgeMs: frameAgeMs,
        isDuplicateFrame: isDuplicate
      )
      logScrollingCaptureCommitFrameSelected(commitFrame)
      return commitFrame
    }

    if let streamFrame {
      logScrollingCaptureDebug(
        "commit-frame-normalization-failed",
        context: [
          "source": "stream",
          "inputSize": "\(streamFrame.image.width)x\(streamFrame.image.height)",
          "logicalSize": "\(Int(context.logicalCropSize.width))x\(Int(context.logicalCropSize.height))",
          "sourceScale": Self.formattedDebugDouble(Double(context.scaleFactor)),
          "outputScale": Self.formattedDebugDouble(Double(captureScaleFactor))
        ]
      )
    }

    let stillImage: CGImage?
    if autoScrollController.activeStep != nil, let settledAutoScrollStill, sessionModel?.phase != .finalizing {
      stillImage = settledAutoScrollStill
    } else {
      stillImage = try await capturePreparedAreaForSession()
    }
    guard let capturedImage = stillImage else {
      logScrollingCaptureDebug(
        "commit-frame-missing",
        context: [
          "reason": "prepared-capture-returned-nil",
          "ringFrames": "\(liveFrameRing.frames.count)",
          "lastCommittedSequence": optionalString(liveFrameRing.lastCommittedSequenceNumber)
        ]
      )
      return nil
    }
    guard let normalizedImage = normalizeCommitFrame(capturedImage, context: context) else {
      logScrollingCaptureDebug(
        "commit-frame-normalization-failed",
        context: [
          "source": "still-fallback",
          "inputSize": "\(capturedImage.width)x\(capturedImage.height)",
          "logicalSize": "\(Int(context.logicalCropSize.width))x\(Int(context.logicalCropSize.height))",
          "sourceScale": Self.formattedDebugDouble(Double(context.scaleFactor)),
          "outputScale": Self.formattedDebugDouble(Double(captureScaleFactor))
        ]
      )
      return nil
    }
    sessionMetrics.recordCommitFrameSelected(
      source: .stillFallback,
      frameAgeMs: nil,
      isDuplicateFrame: false
    )
    let commitFrame = CommitFrame(
      image: normalizedImage,
      sequenceNumber: nil,
      source: .stillFallback,
      frameAgeMs: nil,
      isDuplicateFrame: false
    )
    logScrollingCaptureCommitFrameSelected(commitFrame)
    return commitFrame
  }

  private func selectCommitStreamFrame() -> ScrollingCaptureFrame? {
    let lastCommittedSequenceNumber = liveFrameRing.lastCommittedSequenceNumber
    let candidate: ScrollingCaptureFrame?
    if autoScrollController.activeStep != nil {
      candidate = settledAutoScrollFrame
      if candidate == nil {
        autoScrollController.noteRejectedStaleFrame()
        sessionMetrics.recordAutoScrollRejectedStaleFrame()
      }
    } else if stitcher == nil {
      candidate = liveFrameRing.frames.first
    } else {
      candidate = liveFrameRing.latestFrame(after: liveFrameRing.lastInspectedSequenceNumber ?? lastCommittedSequenceNumber)
    }

    if let candidate, !autoScrollController.isFrameEligible(
      capturedAt: candidate.capturedAt,
      generation: sessionGeneration
    ), autoScrollController.activeStep != nil {
      autoScrollController.noteRejectedStaleFrame()
      sessionMetrics.recordAutoScrollRejectedStaleFrame()
      return nil
    }

    return candidate
  }

  private func normalizeCommitFrame(
    _ image: CGImage,
    context: ScreenCaptureManager.PreparedAreaCaptureContext
  ) -> CGImage? {
    ScrollingCaptureCommitFrameNormalizer.normalize(
      image,
      logicalSize: context.logicalCropSize,
      sourceScaleFactor: context.scaleFactor,
      minimumOutputScaleFactor: context.minimumOutputScaleFactor,
      colorSpaceName: context.configuration.colorSpaceName
    )
  }

  private func startLiveRefreshLoopIfNeeded() {
    guard pendingRefreshTask == nil else { return }

    pendingRefreshTask = Task { @MainActor [weak self] in
      guard let self else { return }
      defer { self.pendingRefreshTask = nil }

      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: self.liveRefreshIntervalNanoseconds)
        if Task.isCancelled { return }
        guard let sessionModel = self.sessionModel, sessionModel.phase == .capturing else { return }

        let now = ProcessInfo.processInfo.systemUptime
        let idleDuration = self.lastScrollEventTime.map { now - $0 } ?? .greatestFiniteMagnitude
        let pendingDistance = abs(self.pendingScrollDistancePoints)
        let hasPendingMotion = pendingDistance > 2
        let hasEnoughSettledMotion = pendingDistance >= self.minimumPendingScrollPoints()
          && idleDuration >= self.scrollSettleDelay()
        let shouldRefresh = hasPendingMotion
          && (hasEnoughSettledMotion || pendingDistance >= self.forcedRefreshScrollPoints())
          && self.canStartRefresh(at: now)

        // Wheel events can precede the displayed pixels or stop before
        // inertial scrolling does. Drain the display stream for one quiet
        // interval, even when another request consumed all wheel distance.
        let hasUnseenFrame = self.liveFrameRing.latestFrame(
          after: self.liveFrameRing.lastInspectedSequenceNumber
        ) != nil
        let canDrain = hasUnseenFrame && self.canStartRefresh(at: now)
          && idleDuration >= self.scrollSettleDelay()
        if shouldRefresh || canDrain {
          self.scheduleCommitRefresh(reason: "Live stitched preview")
          if idleDuration >= self.scrollIdleTimeout { return }
          continue
        }

        if idleDuration >= self.scrollIdleTimeout {
          if hasPendingMotion && self.canStartRefresh(at: now) {
            self.scheduleCommitRefresh(reason: "Latest visible frame")
          }
          return
        }
      }
    }
  }

  private func canStartRefresh(at now: TimeInterval) -> Bool {
    guard !isRefreshingPreview, !(commitScheduler?.hasPendingWork ?? false) else { return false }
    if liveFrameRing.latest != nil, abs(pendingScrollDistancePoints) >= (selectedRect?.height ?? 500) * 0.22 { return true }
    guard let lastRefreshTime else { return true }
    return now - lastRefreshTime >= minimumRefreshSpacing()
  }

  private func waitForPendingPreviewRefresh() async {
    await commitScheduler?.waitForIdle()
    while isRefreshingPreview {
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
  }

  private func startLivePreviewIfPossible() async {
    guard let sessionModel else { return }
    guard sessionModel.phase == .capturing else { return }

    do {
      let context = try await ensurePreparedCaptureContext()
      let frameSource = liveFrameSource ?? ScrollingCaptureFrameSource()
      liveFrameSource = frameSource

      try await frameSource.start(
        with: context,
        frameHandler: { [weak self] frame in
          self?.publishLivePreviewFrame(frame)
        },
        failureHandler: { [weak self] errorDescription in
          self?.handleLivePreviewFailure(errorDescription)
        }
      )
      sessionMetrics.recordLivePreviewStart(success: true)
      sessionModel.livePreviewImage = nil
      sessionModel.isUsingLivePreview = true
      sessionModel.runtimeState = .streaming
      sessionModel.previewCaption = L10n.ScrollingCapture.captionLivePreviewRunning
      updatePreviewTruthState()
      logScrollingCaptureDebug(
        "live-stream-started",
        context: [
          "sourceRect": "\(Int(context.sourceRect.width))x\(Int(context.sourceRect.height))",
          "outputSize": "\(context.outputWidth)x\(context.outputHeight)",
          "streamScale": Self.formattedDebugDouble(Double(context.scaleFactor)),
          "commitScale": Self.formattedDebugDouble(Double(captureScaleFactor)),
          "ringFrames": "\(liveFrameRing.frames.count)"
        ]
      )
    } catch {
      sessionMetrics.recordLivePreviewStart(success: false)
      sessionMetrics.recordLivePreviewFallbackActivation()
      sessionModel.isUsingLivePreview = false
      updatePreviewTruthState()
      logScrollingCaptureDebug(
        "live-stream-fallback",
        context: ["error": error.localizedDescription]
      )
      DiagnosticLogger.shared.log(
        .warning,
        .capture,
        "Scrolling capture live preview fallback to stitched preview",
        context: ["error": error.localizedDescription]
      )
    }
  }

  private func stopLivePreviewIfNeeded(clearImage: Bool = true) {
    liveFrameSource?.stop()
    liveFrameSource = nil
    liveFrameRing.reset()
    lastLivePreviewPublishedAt = nil
    if clearImage {
      sessionModel?.livePreviewImage = nil
    }
    sessionModel?.isUsingLivePreview = false
    updatePreviewTruthState()
  }

  private func publishLivePreviewFrame(_ frame: ScrollingCaptureFrame) {
    guard let sessionModel, sessionModel.phase == .capturing else { return }

    let publishStartedAt = CFAbsoluteTimeGetCurrent()
    let observedFrame = liveFrameRing.append(frame)
    speedGuard.observedFrame(at: frame.capturedAt)
    livePreviewFrameSequence = observedFrame.sequenceNumber
    // Once a stitched preview exists the live frame is not on screen, and
    // publishing it would redraw the HUD and preview up to 60 times a second while
    // Auto Scroll posts its wheel ticks from this same thread.
    if sessionModel.previewImage == nil || sessionModel.livePreviewImage == nil {
      sessionModel.livePreviewImage = observedFrame.image
    }
    if !sessionModel.isUsingLivePreview {
      sessionModel.isUsingLivePreview = true
    }
    if !(commitScheduler?.isRunning ?? false),
       sessionModel.runtimeState != .paused,
       sessionModel.runtimeState != .previewing {
      sessionModel.runtimeState = .previewing
    }
    lastLivePreviewPublishedAt = observedFrame.capturedAt
    let publishDurationMs = Self.elapsedMilliseconds(since: publishStartedAt)
    sessionMetrics.recordLivePreviewFramePublished(
      at: observedFrame.capturedAt,
      publishDurationMs: publishDurationMs
    )
    updatePreviewTruthState()
    if shouldLogLiveFrameSample(observedFrame) {
      logScrollingCaptureDebug(
        "live-frame-sample",
        context: [
          "sequence": "\(observedFrame.sequenceNumber)",
          "imageSize": imageSizeString(observedFrame.image),
          "ringFrames": "\(liveFrameRing.frames.count)",
          "lastCommittedSequence": optionalString(liveFrameRing.lastCommittedSequenceNumber),
          "publishMs": "\(publishDurationMs)",
          "previewTruth": previewTruthStateName(sessionModel.previewTruthState),
          "activePreview": sessionModel.previewImage == nil ? "live" : "stitched"
        ]
      )
    }
  }

  private func handleLivePreviewFailure(_ errorDescription: String) {
    sessionMetrics.recordLivePreviewFailure()
    DiagnosticLogger.shared.log(
      .warning,
      .capture,
      "Scrolling capture live preview stream stopped",
      context: ["error": errorDescription]
    )
    stopLivePreviewIfNeeded(clearImage: false)
    sessionModel?.runtimeState = .paused
    updatePreviewTruthState()
  }

  private func stitchCapturedImage(
    _ capturedImage: CGImage,
    intermediateImages: [CGImage], isManual: Bool, settled: Bool,
    expectedSignedDeltaPixels: Int?,
    renderMergedImage: Bool,
    previewMaxPixelWidth: Int,
    previewMaxPixelHeight: Int
  ) async -> (ScrollingCaptureStitchUpdate?, ScrollingCaptureStitcher?, CGImage?, Int?) {
    let currentStitcher = stitcher
    let context = preparedCaptureContext
    let maxOutputHeight = maxOutputHeight
    let requiresExpectedTravel = autoScrollController.activeStep != nil && unlockedManualTravelPixels != 0
    let allowsSettledPartialStep = autoScrollController.activeStep != nil
      && (settledAutoScrollFrame != nil || settledAutoScrollStill != nil)

    return await withCheckedContinuation { continuation in
      processingQueue.async {
        autoreleasepool {
          if let currentStitcher {
            let update: ScrollingCaptureStitchUpdate?
            let accepted: Int?
            if isManual {
              // A 1x display may produce 2x final stills. Apply the same
              // promotion to its bridge frames, off the main thread.
              let normalized = intermediateImages.map { frame in
                guard let context, frame.width != capturedImage.width || frame.height != capturedImage.height
                else { return frame }
                return ScrollingCaptureCommitFrameNormalizer.normalize(
                  frame, logicalSize: context.logicalCropSize, sourceScaleFactor: context.scaleFactor,
                  minimumOutputScaleFactor: context.minimumOutputScaleFactor,
                  colorSpaceName: context.configuration.colorSpaceName
                ) ?? frame
              }
              (update, accepted) = currentStitcher.appendBurst(
                normalized + [capturedImage], maxOutputHeight: maxOutputHeight,
                expectedSignedDeltaPixels: expectedSignedDeltaPixels,
                renderMergedImage: renderMergedImage, settled: settled
              )
            } else {
              accepted = nil
              update = currentStitcher.append(
                capturedImage, maxOutputHeight: maxOutputHeight,
                expectedSignedDeltaPixels: expectedSignedDeltaPixels,
                renderMergedImage: renderMergedImage,
                allowsSettledPartialStep: allowsSettledPartialStep,
                requiresExpectedTravel: requiresExpectedTravel
              )
            }
            let preview: CGImage?
            switch update?.outcome {
            case .appended, .reachedHeightLimit:
              preview = currentStitcher.previewImage(
                maxPixelWidth: previewMaxPixelWidth, maxPixelHeight: previewMaxPixelHeight
              )
            default: preview = nil
            }
            continuation.resume(returning: (update, currentStitcher, preview, accepted))
          } else {
            let newStitcher = ScrollingCaptureStitcher()
            let update = newStitcher.start(with: capturedImage)
            let preview = update != nil
              ? newStitcher.previewImage(
                  maxPixelWidth: previewMaxPixelWidth,
                  maxPixelHeight: previewMaxPixelHeight
                )
              : nil
            continuation.resume(returning: (update, newStitcher, preview, nil))
          }
        }
      }
    }
  }

  private func minimumRefreshSpacing() -> TimeInterval {
    lastAcceptedDeltaPixels == nil ? defaultMinimumRefreshSpacing : fastMinimumRefreshSpacing
  }

  private func scrollSettleDelay() -> TimeInterval {
    lastAcceptedDeltaPixels == nil ? defaultScrollSettleDelay : fastScrollSettleDelay
  }

  private func minimumPendingScrollPoints() -> CGFloat {
    lastAcceptedDeltaPixels == nil ? defaultMinimumPendingScrollPoints : fastMinimumPendingScrollPoints
  }

  private func forcedRefreshScrollPoints() -> CGFloat {
    guard let lastAcceptedDeltaPixels, lastAcceptedDeltaPixels > 0 else {
      return defaultForcedRefreshScrollPoints
    }

    let estimatedPoints = CGFloat(lastAcceptedDeltaPixels) / max(captureScaleFactor, 1)
    let adaptivePoints = estimatedPoints * 0.42
    return min(defaultForcedRefreshScrollPoints, max(fastForcedRefreshScrollPoints, adaptivePoints))
  }

  private func scaleFactor(for rect: CGRect) -> CGFloat {
    let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main
    return max(screen?.backingScaleFactor ?? 1, 1)
  }

  private func previewRuntimeState() -> ScrollingCaptureRuntimeState {
    guard let sessionModel, sessionModel.phase == .capturing else { return .ready }
    if sessionModel.isUsingLivePreview, sessionModel.livePreviewImage != nil {
      return .previewing
    }
    return .streaming
  }

  private func performScheduledCommit(_ request: ScrollingCaptureCommitScheduler.Request) async {
    guard sessionModel?.phase == .capturing else { return }
    let update = await refreshPreview(
      reason: request.reason,
      expectedSignedDeltaPixelsOverride: request.expectedSignedDeltaPixels
    )
    lastScheduledCommitSequenceNumber = request.sequenceNumber
    lastScheduledCommitUpdate = update
    updatePreviewTruthState()
  }

  private func makeCommitScheduler() -> ScrollingCaptureCommitScheduler {
    ScrollingCaptureCommitScheduler(
      onRequestCoalesced: { [weak self] in
        self?.sessionMetrics.recordCommitCoalesced()
      },
      operation: { [weak self] request in
        guard let self else { return }
        await self.performScheduledCommit(request)
      }
    )
  }

  @discardableResult
  private func scheduleCommitRefresh(
    reason: String,
    expectedSignedDeltaPixelsOverride: Int? = nil
  ) -> ScrollingCaptureCommitScheduler.Request? {
    guard let sessionModel, sessionModel.phase == .capturing else { return nil }
    sessionMetrics.recordCommitScheduled()
    let request = commitScheduler?.schedule(
      reason: reason,
      expectedSignedDeltaPixels: expectedSignedDeltaPixelsOverride
    )
    updatePreviewTruthState()
    return request
  }

  private func scheduleCommitRefreshAndWait(
    reason: String,
    expectedSignedDeltaPixelsOverride: Int? = nil
  ) async -> ScrollingCaptureStitchUpdate? {
    guard let commitScheduler else {
      return await refreshPreview(
        reason: reason,
        expectedSignedDeltaPixelsOverride: expectedSignedDeltaPixelsOverride
      )
    }

    guard let request = scheduleCommitRefresh(
      reason: reason,
      expectedSignedDeltaPixelsOverride: expectedSignedDeltaPixelsOverride
    ) else {
      return nil
    }

    await commitScheduler.waitForIdle()
    guard lastScheduledCommitSequenceNumber >= request.sequenceNumber else { return nil }
    return lastScheduledCommitUpdate
  }

  private func beginFinalizing() {
    guard let sessionModel else { return }

    pendingRefreshTask?.cancel()
    pendingRefreshTask = nil
    sessionModel.phase = .finalizing
    sessionModel.runtimeState = .finalizing
    sessionModel.setStatus(
      L10n.ScrollingCaptureStatus.finalizingCurrentCapture,
      guidance: .lockingCurrentCapture
    )
    sessionModel.previewCaption = L10n.ScrollingCapture.captionFinalizingStitchedResult
    sessionMetrics.recordFinalizingStarted(at: ProcessInfo.processInfo.systemUptime)
    updatePreviewTruthState()
  }

  private func installSessionKeyMonitorsIfNeeded() {
    guard localSessionKeyMonitor == nil else { return }

    localSessionKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard event.keyCode == 53 else { return event }
      guard let self else { return event }
      return self.handleSessionEscapeKey() ? nil : event
    }

    globalSessionKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard event.keyCode == 53 else { return }
      DispatchQueue.main.async {
        _ = self?.handleSessionEscapeKey()
      }
    }
  }

  private func removeSessionKeyMonitors() {
    if let localSessionKeyMonitor {
      NSEvent.removeMonitor(localSessionKeyMonitor)
      self.localSessionKeyMonitor = nil
    }

    if let globalSessionKeyMonitor {
      NSEvent.removeMonitor(globalSessionKeyMonitor)
      self.globalSessionKeyMonitor = nil
    }
  }

  @discardableResult
  private func handleSessionEscapeKey() -> Bool {
    guard let sessionModel else { return false }

    switch sessionModel.phase {
    case .ready:
      sessionMetrics.recordPreStartEscapeCancel()
      cancel()
      return true
    case .finalizing, .saving:
      sessionMetrics.recordFinalizingBlockedInput()
      return true
    case .capturing:
      return false
    }
  }

  private func recordCommittedObservation(for outcome: ScrollingCaptureStitchOutcome) {
    switch outcome {
    case .initialized, .appended, .ignoredNoMovement:
      lastCommittedObservationAt = ProcessInfo.processInfo.systemUptime
    case .ignoredAlignmentFailed, .reachedHeightLimit:
      break
    }
  }

  private func finalizingPreviewCaption(for update: ScrollingCaptureStitchUpdate) -> String {
    switch update.outcome {
    case .initialized:
      return L10n.ScrollingCapture.finalizingFramesLocked(update.acceptedFrameCount)
    case .ignoredNoMovement:
      return update.likelyReachedBoundary
        ? L10n.ScrollingCapture.captionFinalizingCurrentResultNoNewContent
        : L10n.ScrollingCapture.finalizingFramesLocked(update.acceptedFrameCount)
    case .appended(let deltaY):
      return L10n.ScrollingCapture.finalFrameLocked(update.acceptedFrameCount, deltaY)
    case .ignoredAlignmentFailed:
      return L10n.ScrollingCapture.captionFinalizingCurrentResultLastFrameSkipped
    case .reachedHeightLimit:
      return L10n.ScrollingCapture.framesStitchedHeightLimitReached(update.acceptedFrameCount)
    }
  }

  private func finalizingStatusText(for update: ScrollingCaptureStitchUpdate) -> String {
    switch update.outcome {
    case .initialized, .appended:
      return L10n.ScrollingCaptureStatus.finalizingFrames(update.acceptedFrameCount)
    case .ignoredNoMovement:
      return update.likelyReachedBoundary
        ? L10n.ScrollingCaptureStatus.finalizingNoNewContent
        : L10n.ScrollingCaptureStatus.finalizingFrames(update.acceptedFrameCount)
    case .ignoredAlignmentFailed:
      return L10n.ScrollingCaptureStatus.finalizingCouldntAlignLastFrame
    case .reachedHeightLimit:
      return L10n.ScrollingCaptureStatus.finalizingHeightLimitReached
    }
  }

  private func finalizingGuidanceKind(for update: ScrollingCaptureStitchUpdate) -> ScrollingCaptureSelectionGuidanceKind {
    switch update.outcome {
    case .reachedHeightLimit:
      return .savingCurrentResult
    case .initialized, .appended, .ignoredNoMovement, .ignoredAlignmentFailed:
      return .lockingCurrentCapture
    }
  }

  private func updatePreviewTruthState() {
    guard let sessionModel else { return }

    let schedulerPendingCount = commitScheduler?.activeRequestCount ?? 0
    let pendingCommitCount = max(schedulerPendingCount, isRefreshingPreview ? 1 : 0)

    let previewLagMs: Int
    if let lastLivePreviewPublishedAt {
      if let lastCommittedObservationAt {
        previewLagMs = max(
          0,
          Int(((lastLivePreviewPublishedAt - lastCommittedObservationAt) * 1_000).rounded())
        )
      } else if sessionModel.isUsingLivePreview {
        previewLagMs = previewTruthLagToleranceMs + 1
      } else {
        previewLagMs = 0
      }
    } else {
      previewLagMs = 0
    }

    let previewTruthState: ScrollingCapturePreviewTruthState
    switch sessionModel.phase {
    case .ready:
      previewTruthState = .ready
    case .capturing:
      if sessionModel.runtimeState == .paused {
        if sessionModel.livePreviewImage != nil || sessionModel.isUsingLivePreview {
          previewTruthState = .pausedRecovery
        } else if sessionModel.previewImage != nil || sessionModel.acceptedFrameCount > 0 {
          previewTruthState = .committedOnly
        } else {
          previewTruthState = .pausedRecovery
        }
      } else if sessionModel.isUsingLivePreview, sessionModel.livePreviewImage != nil {
        let hasCommittedTruth = lastCommittedObservationAt != nil || sessionModel.acceptedFrameCount > 0
        let hasCommittedPreview = sessionModel.previewImage != nil || sessionModel.acceptedFrameCount > 0
        let hasUncommittedScroll = abs(pendingScrollDistancePoints) > 2 || pendingCommitCount > 0

        if hasCommittedPreview {
          previewTruthState = hasUncommittedScroll ? .liveAhead : .committedOnly
        } else {
          let isLiveAhead = !hasCommittedTruth || previewLagMs > previewTruthLagToleranceMs
          previewTruthState = isLiveAhead ? .liveAhead : .liveSynced
        }
      } else if sessionModel.previewImage != nil || sessionModel.acceptedFrameCount > 0 {
        previewTruthState = .committedOnly
      } else {
        previewTruthState = .ready
      }
    case .finalizing:
      previewTruthState = .finalizing
    case .saving:
      previewTruthState = .saving
    }

    if sessionModel.previewTruthState != previewTruthState {
      sessionModel.previewTruthState = previewTruthState
    }
    if previewTruthState == .liveAhead {
      sessionMetrics.recordPreviewTruthLiveAhead(lagMs: previewLagMs)
    }
  }

  private func logScrollingCaptureCommitFrameSelected(_ commitFrame: CommitFrame) {
    logScrollingCaptureDebug(
      "commit-frame-selected",
      context: [
        "source": commitFrameSourceName(commitFrame.source),
        "sequence": optionalString(commitFrame.sequenceNumber),
        "lastCommittedSequence": optionalString(liveFrameRing.lastCommittedSequenceNumber),
        "ringFrames": "\(liveFrameRing.frames.count)",
        "frameAgeMs": optionalString(commitFrame.frameAgeMs),
        "duplicate": String(commitFrame.isDuplicateFrame),
        "inputSize": imageSizeString(commitFrame.image)
      ]
    )
  }

  /// Whether a commit moved the stitcher on to a new last frame.
  private static func advancedCapture(_ update: ScrollingCaptureStitchUpdate?) -> Bool {
    switch update?.outcome {
    case .appended, .reachedHeightLimit, .initialized:
      return true
    case .ignoredNoMovement, .ignoredAlignmentFailed, nil:
      return false
    }
  }

  /// Writes the two frames that would not align, so a capture that stalls on a
  /// real page can be worked on afterwards. The frames are raw screen content,
  /// so this needs a hidden developer switch on top of diagnostics, and it is
  /// bounded so a long session cannot fill the log folder.
  private func dumpUnalignedFrames(
    commitFrame: CommitFrame,
    update: ScrollingCaptureStitchUpdate
  ) -> String? {
    guard
      DiagnosticLogger.shared.isEnabled,
      UserDefaults.standard.bool(forKey: PreferencesKeys.diagnosticsDumpUnalignedScrollingFrames),
      unalignedFrameDumpCount < 3,
      let stitcher
    else { return nil }

    let directory = DiagnosticLogger.shared.unalignedScrollingFramesDirectoryURL
    let stamp = Self.unalignedFrameStampFormatter.string(from: Date())
    let base = "\(stamp)-g\(sessionGeneration)-f\(update.acceptedFrameCount)"
    let current = commitFrame.image
    unalignedFrameDumpCount += 1

    // The stitcher is confined to the processing queue, and encoding two
    // full-resolution PNGs is slow enough to stall the session UI, so neither
    // happens here.
    processingQueue.async {
      guard let previous = stitcher.lastAcceptedImage() else { return }
      DispatchQueue.global(qos: .utility).async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Self.write(image: previous, to: directory.appendingPathComponent("\(base)-previous.png"))
        Self.write(image: current, to: directory.appendingPathComponent("\(base)-current.png"))
      }
    }
    return base
  }

  @discardableResult
  private nonisolated static func write(image: CGImage, to url: URL) -> Bool {
    guard
      let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else {
      return false
    }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination)
  }

  private static let unalignedFrameStampFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "HHmmss"
    return formatter
  }()

  private func logScrollingCaptureStitchUpdate(
    reason: String,
    expectedSignedDeltaPixels: Int?,
    shouldRenderMergedImage: Bool,
    commitFrame: CommitFrame,
    update: ScrollingCaptureStitchUpdate,
    captureDurationMs: Int,
    stitchDurationMs: Int,
    previewPublishDurationMs: Int,
    totalDurationMs: Int
  ) {
    var context: [String: String] = [
      "reason": reason,
      "source": commitFrameSourceName(commitFrame.source),
      "sequence": optionalString(commitFrame.sequenceNumber),
      "frameAgeMs": optionalString(commitFrame.frameAgeMs),
      "duplicate": String(commitFrame.isDuplicateFrame),
      "inputSize": imageSizeString(commitFrame.image),
      "expectedDeltaPx": optionalString(expectedSignedDeltaPixels),
      "outcome": stitchOutcomeName(update.outcome),
      "safety": stitchSafetyName(update.safety),
      "acceptedFrames": "\(update.acceptedFrameCount)",
      "outputHeightPx": "\(update.outputHeight)",
      "matchFailures": "\(update.matchFailureCount)",
      "mergeDirection": mergeDirectionName(update.mergeDirection),
      "likelyBoundary": String(update.likelyReachedBoundary),
      "unresolvedTail": String(update.hasUnalignedTail),
      "captureMs": "\(captureDurationMs)",
      "stitchMs": "\(stitchDurationMs)",
      "previewPublishMs": "\(previewPublishDurationMs)",
      "totalMs": "\(totalDurationMs)",
      "renderMergedFullImage": String(shouldRenderMergedImage),
      "ringFrames": "\(liveFrameRing.frames.count)",
      "lastCommittedSequence": optionalString(liveFrameRing.lastCommittedSequenceNumber)
    ]

    addOutcomeDetails(update.outcome, to: &context)

    if
      case .ignoredAlignmentFailed = update.outcome,
      update.matchFailureCount >= 2,
      let dumped = dumpUnalignedFrames(commitFrame: commitFrame, update: update)
    {
      context["framesDumped"] = dumped
    }

    if sessionModel?.isAutoScrolling == true {
      context["autoScrollPhase"] = autoScrollPhaseName(autoScrollController.phase)
      context["autoScrollStep"] = autoScrollController.activeStep?.id.uuidString ?? "none"
      if let lastSyntheticEventAt = autoScrollController.activeStep?.lastSyntheticEventAt {
        context["lastSyntheticEventAgeMs"] = "\(max(0, Int(((ProcessInfo.processInfo.systemUptime - lastSyntheticEventAt) * 1_000).rounded())))"
      } else {
        context["lastSyntheticEventAgeMs"] = "none"
      }
      context["postEventFrames"] = "\(autoScrollController.activeStep?.postEventFrameCount ?? 0)"
    }

    if let alignmentDebug = update.alignmentDebug {
      context["alignmentPath"] = alignmentDebug.path.rawValue
      context["confidence"] = Self.formattedDebugDouble(alignmentDebug.confidence)
      context["pixelScore"] = optionalString(alignmentDebug.pixelScore)
      context["totalScore"] = optionalString(alignmentDebug.totalScore)
      context["appendDeltaY"] = optionalString(alignmentDebug.appendDeltaY)
      context["usedVisionEstimate"] = String(alignmentDebug.usedVisionEstimate)
      context["visionAgreementCount"] = "\(alignmentDebug.visionAgreementCount)"

      if let expectedSignedDeltaPixels, let appendDeltaY = alignmentDebug.appendDeltaY {
        context["deltaMagnitudeErrorPx"] = "\(abs(abs(expectedSignedDeltaPixels) - appendDeltaY))"
      }
    } else {
      context["alignmentPath"] = "none"
    }

    logScrollingCaptureDebug("stitch-update", context: context)
  }

  private func logScrollingCaptureRefreshFailure(
    reason: String,
    stage: String,
    captureDurationMs: Int,
    stitchDurationMs: Int,
    totalDurationMs: Int,
    commitFrame: CommitFrame? = nil,
    errorDescription: String? = nil
  ) {
    var context: [String: String] = [
      "reason": reason,
      "stage": stage,
      "captureMs": "\(captureDurationMs)",
      "stitchMs": "\(stitchDurationMs)",
      "totalMs": "\(totalDurationMs)",
      "ringFrames": "\(liveFrameRing.frames.count)",
      "lastCommittedSequence": optionalString(liveFrameRing.lastCommittedSequenceNumber)
    ]

    if let commitFrame {
      context["source"] = commitFrameSourceName(commitFrame.source)
      context["sequence"] = optionalString(commitFrame.sequenceNumber)
      context["frameAgeMs"] = optionalString(commitFrame.frameAgeMs)
      context["inputSize"] = imageSizeString(commitFrame.image)
    }

    if let errorDescription {
      context["error"] = errorDescription
    }

    logScrollingCaptureDebug("refresh-failure", context: context)
  }

  private func logScrollingCaptureDebug(_ event: String, context: [String: String]) {
    var context = context
    context["generation"] = "\(sessionGeneration)"
    DiagnosticLogger.shared.log(
      .debug,
      .capture,
      "ScrollingCaptureDebug \(event)",
      context: context
    )
  }

  private func shouldLogLiveFrameSample(_ frame: ScrollingCaptureFrame) -> Bool {
    frame.sequenceNumber == 1 || frame.sequenceNumber % liveFrameDebugSampleInterval == 0
  }

  private func flushSessionMetricsIfNeeded(reason: String) {
    guard !didFlushSessionMetrics else { return }
    guard sessionMetrics.hadActivity else { return }

    didFlushSessionMetrics = true
    logScrollingCaptureDebug(
      "session-summary",
      context: sessionMetrics.summaryContext(reason: reason)
    )
    DiagnosticLogger.shared.log(
      .info,
      .capture,
      "Scrolling capture session metrics",
      context: sessionMetrics.summaryContext(reason: reason)
    )
  }

  private static func elapsedMilliseconds(since startedAt: CFAbsoluteTime) -> Int {
    Int(((CFAbsoluteTimeGetCurrent() - startedAt) * 1_000).rounded())
  }

  private func commitFrameSourceName(_ source: ScrollingCaptureCommitFrameSource) -> String {
    switch source {
    case .stream:
      return "stream"
    case .stillFallback:
      return "still-fallback"
    }
  }

  private func stitchOutcomeName(_ outcome: ScrollingCaptureStitchOutcome) -> String {
    switch outcome {
    case .initialized:
      return "initialized"
    case .appended:
      return "appended"
    case .ignoredNoMovement:
      return "ignored-no-movement"
    case .ignoredAlignmentFailed:
      return "ignored-alignment-failed"
    case .reachedHeightLimit:
      return "reached-height-limit"
    }
  }

  private func addOutcomeDetails(
    _ outcome: ScrollingCaptureStitchOutcome,
    to context: inout [String: String]
  ) {
    if case .appended(let deltaY) = outcome {
      context["outcomeDeltaY"] = "\(deltaY)"
    }
  }

  private func stitchSafetyName(_ safety: ScrollingCaptureStitchSafety) -> String {
    switch safety {
    case .confirmed:
      return "confirmed"
    case .tentative(let reason):
      return "tentative:\(reason)"
    case .unsafe(let reason):
      return "unsafe:\(reason)"
    }
  }

  private func mergeDirectionName(_ direction: ScrollingCaptureMergeDirection) -> String {
    switch direction {
    case .unresolved:
      return "unresolved"
    case .appendFromBottom:
      return "append-from-bottom"
    case .appendFromTop:
      return "append-from-top"
    }
  }

  private func autoScrollPhaseName(_ phase: ScrollingCaptureAutoScrollPhase) -> String {
    switch phase {
    case .idle:
      return "idle"
    case .emittingBoundedStep:
      return "emitting-bounded-step"
    case .waitingForSettle:
      return "waiting-for-settle"
    case .requestingCommit:
      return "requesting-commit"
    case .waitingForCommitResult:
      return "waiting-for-commit-result"
    case .decidingNextAction:
      return "deciding-next-action"
    }
  }

  private func previewTruthStateName(_ state: ScrollingCapturePreviewTruthState) -> String {
    switch state {
    case .ready:
      return "ready"
    case .committedOnly:
      return "committed-only"
    case .liveSynced:
      return "live-synced"
    case .liveAhead:
      return "live-ahead"
    case .pausedRecovery:
      return "paused-recovery"
    case .finalizing:
      return "finalizing"
    case .saving:
      return "saving"
    }
  }

  private func imageSizeString(_ image: CGImage) -> String {
    "\(image.width)x\(image.height)"
  }

  private func optionalString(_ value: Int?) -> String {
    value.map(String.init) ?? "none"
  }

  private func optionalString(_ value: Double?) -> String {
    guard let value else { return "none" }
    return Self.formattedDebugDouble(value)
  }

  private static func formattedDebugDouble(_ value: Double) -> String {
    String(format: "%.3f", value)
  }
}

extension ScrollingCaptureCoordinator: RecordingRegionOverlayDelegate {
  func overlayDidRequestReselection(_ overlay: RecordingRegionOverlayWindow) {}

  func overlay(_ overlay: RecordingRegionOverlayWindow, didMoveRegionTo rect: CGRect) {
    guard let sessionModel, sessionModel.phase == .ready else { return }
    updateSelectedRect(rect, reprepareSession: false)
    sessionModel.setStatus(
      L10n.ScrollingCaptureStatus.releaseToLockUpdatedRegion,
      guidance: .releaseToLockArea
    )
  }

  func overlayDidFinishMoving(_ overlay: RecordingRegionOverlayWindow) {
    guard let sessionModel, sessionModel.phase == .ready else { return }
    refreshSelectionPreparation()
    sessionModel.setStatus(
      L10n.ScrollingCaptureStatus.regionUpdated,
      guidance: .areaUpdated
    )
  }

  func overlay(_ overlay: RecordingRegionOverlayWindow, didReselectWithRect rect: CGRect) {
    guard let sessionModel, sessionModel.phase == .ready else { return }
    updateSelectedRect(rect, reprepareSession: true)
    sessionModel.setStatus(
      L10n.ScrollingCaptureStatus.regionUpdated,
      guidance: .areaUpdated
    )
  }

  func overlay(_ overlay: RecordingRegionOverlayWindow, didResizeRegionTo rect: CGRect) {
    guard let sessionModel, sessionModel.phase == .ready else { return }
    updateSelectedRect(rect, reprepareSession: false)
    sessionModel.setStatus(
      L10n.ScrollingCaptureStatus.releaseToLockUpdatedRegion,
      guidance: .releaseToLockArea
    )
  }

  func overlayDidFinishResizing(_ overlay: RecordingRegionOverlayWindow) {
    guard let sessionModel, sessionModel.phase == .ready else { return }
    refreshSelectionPreparation()
    sessionModel.setStatus(
      L10n.ScrollingCaptureStatus.regionUpdated,
      guidance: .areaUpdated
    )
  }
}

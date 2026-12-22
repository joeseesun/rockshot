//
//  InlineAreaAnnotateSession.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit、SwiftUI、Combine、CoreGraphics、AnnotateState、OCRService、QRCodeService、TranslationCardManager 与 WindowSelectionQueryService。
 * [OUTPUT]: 提供 InlineAreaAnnotateDisplay、InlineAreaCrop 与 InlineAreaAnnotateSession（选区内即时标注会话、合并态发布、非交集屏幕裁剪门控、同步首帧窗口吸附、OCR 提取、截图翻译与录屏/编辑器接力入口）。
 * [POS]: 截图后选区内直接标注的会话编排层，结束或取消时负责释放后台推理与隐私扫描任务；录屏与桌面美化编辑器接力见 InlineAreaAnnotateSession+Handoffs.swift。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI
import Combine
import CoreGraphics
import Foundation
import IOSurface

struct InlineAreaAnnotateDisplay: Identifiable {
  let displayID: CGDirectDisplayID
  let screenFrame: CGRect
  let localFrame: CGRect
  let controlInsets: InlineAreaControlInsets
  /// Kept as a `CGImage` for the magnifier (raw pixel reads) and fallback rendering, alongside
  /// an optional zero-copy `IOSurface` for GPU-composited `CALayer` backdrop presentation.
  let backdropCGImage: CGImage
  let backdropSurface: IOSurface?
  let backdropScaleFactor: CGFloat

  init(
    displayID: CGDirectDisplayID,
    screenFrame: CGRect,
    localFrame: CGRect,
    controlInsets: InlineAreaControlInsets,
    backdropCGImage: CGImage,
    backdropSurface: IOSurface? = nil,
    backdropScaleFactor: CGFloat = 1.0
  ) {
    self.displayID = displayID
    self.screenFrame = screenFrame
    self.localFrame = localFrame
    self.controlInsets = controlInsets
    self.backdropCGImage = backdropCGImage
    self.backdropSurface = backdropSurface
    self.backdropScaleFactor = backdropScaleFactor
  }

  var id: CGDirectDisplayID { displayID }
}

nonisolated enum InlineAreaAnnotatePhase {
  case selecting
  case annotating
}

nonisolated enum InlineAreaKeyEventSource {
  case local
  case global
}

nonisolated enum InlineAreaKeyAction: Equatable {
  case passThrough
  case cancel
  case finish
  case finishAndPin
  case copyCurrentImage
  case copyCurrentImageWithoutHistory
  case fitSelectionToContent
  case copyMagnifierColor
  case toggleMagnifierColorFormat
  case setMoveModifierActive(Bool)
  case resetMoveModifierAndPassThrough
}

/// Weakly holds a per-display magnifier host view so the session can reach it for
/// scroll-wheel zoom and the "C" copy shortcut without retaining the view.
private final class InlineAreaMagnifierHostViewBox {
  weak var view: InlineAreaMagnifierHostView?
  init(_ view: InlineAreaMagnifierHostView) {
    self.view = view
  }
}

@MainActor
final class InlineAreaAnnotateSession: ObservableObject {
  struct InlineAreaCrop {
    let image: NSImage
    let localRect: CGRect
  }

  @Published var phase: InlineAreaAnnotatePhase = .selecting
  @Published var selectionRect: CGRect?
  /// Authoritative pointer position in desktop-local coordinates for the `.selecting` phase.
  /// Fed by every input path — SwiftUI hover/drag callbacks *and* the drag local monitor
  /// (`installSelectionMonitorIfNeeded`), which consumes `.leftMouseDragged` before AppKit
  /// dispatches it to the hosting view, starving gesture-driven state for the rest of the
  /// drag. Pointer-positioned chrome (drawn crosshair, magnifier, coordinate bubble) must
  /// read this instead of gesture-only state, or it freezes at the drag-start point.
  @Published var selectionPointerLocation: CGPoint?
  @Published var isMoveModifierActive = false
  /// The window currently under the cursor while "automatically detect window under cursor"
  /// is on (see `autoDetectWindowUnderCursor`) — mirrors plain area screenshot's
  /// `hoveredWindowCandidate`, but shared at the session level since any of the per-display
  /// views may need to render the highlight for a window on another display.
  @Published var hoveredWindowCandidate: WindowSelectionCandidate?
  /// The AX element under the cursor (`SmartElementQueryService`), in AppKit global screen
  /// coordinates — same space as `hoveredWindowCandidate.target.frame`. When present it takes
  /// priority over the whole-window highlight, mirroring plain area screenshot's
  /// `hoveredSmartElementRect`. Arrives asynchronously — see `subscribeToSmartElementHighlights`.
  @Published var hoveredSmartElementRect: CGRect?

  let state: AnnotateState
  let desktopFrame: CGRect
  let displays: [InlineAreaAnnotateDisplay]
  let selectingShortcutTips: [CaptureShortcutTip]
  let annotatingShortcutTips: [CaptureShortcutTip]

  private let primaryDisplayID: CGDirectDisplayID
  private let screenFramesByDisplayID: [CGDirectDisplayID: CGRect]
  private let frozenSession: FrozenAreaCaptureSession
  let saveDirectory: URL
  let outputFormat: ImageFormat
  private let defaults: UserDefaults
  let context: CaptureContext
  private let onComplete: (CaptureResult) -> Void
  private let onStartScrollingCapture: ((CGRect) -> Void)?
  let onStartRecording: ((CGRect, RecordingOutputMode, Bool) -> Void)?
  let windows = NSHashTable<NSWindow>.weakObjects()
  private var localKeyMonitor: Any?
  private var globalKeyMonitor: Any?
  private var selectionLocalMonitor: Any?
  private var selectionGlobalMonitor: Any?
  private var magnifierScrollMonitor: Any?
  private let wheelStepper = AnnotateWheelStepper()
  private var magnifierHostViewBoxes: [CGDirectDisplayID: InlineAreaMagnifierHostViewBox] = [:]
  private var selectionStartPoint: CGPoint?
  private var stateChangeCancellable: AnyCancellable?
  private var pendingStateChangeForward = false
  private weak var lastBackdropCropImage: NSImage?
  private var agentBusyCancellable: AnyCancellable?
  private var settingsObserver: NSObjectProtocol?
  private var clipboardPanelObserver: NSObjectProtocol?
  private var keyWindowObserver: NSObjectProtocol?
  private var didComplete = false
  /// Populated asynchronously in `init` (see `startWindowSelectionQuery`) — nil until the
  /// query resolves, so hover hit-testing simply has nothing to match until then.
  private var windowSelectionSnapshot: WindowSelectionSnapshot?
  private var windowSelectionTask: Task<Void, Never>?
  private var smartElementCancellable: AnyCancellable?
  /// The system cursor is hidden for the whole `.selecting` phase — `InlineAreaAnnotateWindow`
  /// draws the crosshair itself (the same image/positioning as plain area screenshot's
  /// `cursorProxyLayer`) instead of relying on a native `NSCursor.set()`, which this
  /// `.nonactivatingPanel` configuration can silently stop rendering after roughly a second of
  /// no new mouse events even though the app's own cursor bookkeeping stays correct throughout
  /// (confirmed by direct instrumentation) — a WindowServer-level quirk, not a state bug, so
  /// no amount of re-asserting the same `NSCursor` fixes it. `CGDisplayHideCursor`/`Show` are a
  /// different, lower-level mechanism unaffected by that quirk. Session activates the app via
  /// `NSApp.activate` at start, so — unlike live-passthrough capture — this doesn't need
  /// `BackgroundCursorControl`'s background-cursor-control workaround.
  var cursorHider = LivePassthroughCursorHider()
  /// Polls the real pointer during `.selecting` so the drawn crosshair, magnifier, coordinate
  /// bubble and window hover keep tracking even when AppKit stops delivering hover/mouse-moved
  /// events to the overlay panels. On macOS 27 `onContinuousHover` was observed to report only
  /// the seeded position, freezing all pointer chrome at the trigger point while the (hidden)
  /// real cursor kept moving. Same approach as plain area screenshot's `pointerTrackingTimer`.
  /// The SwiftUI hover/drag paths still run; this only fills in what they fail to report.
  private var pointerTrackingTimer: Timer?
  private var lastTrackedScreenPoint: CGPoint?
  private var hoverEventCount = 0
  private var polledPointerMoveCount = 0
  private var preFitSelectionRect: CGRect?
  private var fitTask: Task<Void, Never>?

  init(
    primaryDisplayID: CGDirectDisplayID,
    desktopFrame: CGRect,
    displays: [InlineAreaAnnotateDisplay],
    frozenSession: FrozenAreaCaptureSession,
    saveDirectory: URL,
    outputFormat: ImageFormat,
    defaults: UserDefaults = .standard,
    context: CaptureContext = .empty,
    prefetchedContentTask: ShareableContentPrefetchTask? = nil,
    initialWindowSnapshot: WindowSelectionSnapshot? = nil,
    excludeOwnApplication: Bool = false,
    onStartScrollingCapture: ((CGRect) -> Void)? = nil,
    onStartRecording: ((CGRect, RecordingOutputMode, Bool) -> Void)? = nil,
    onComplete: @escaping (CaptureResult) -> Void
  ) {
    self.primaryDisplayID = primaryDisplayID
    self.desktopFrame = desktopFrame
    self.displays = displays
    self.screenFramesByDisplayID = Dictionary(uniqueKeysWithValues: displays.map {
      ($0.displayID, $0.screenFrame)
    })
    self.frozenSession = frozenSession
    self.saveDirectory = saveDirectory
    self.outputFormat = outputFormat
    self.defaults = defaults
    self.context = context
    self.onStartScrollingCapture = onStartScrollingCapture
    self.onStartRecording = onStartRecording
    self.onComplete = onComplete
    let autoDetectWindow = defaults.object(forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor) as? Bool ?? true
    self.selectingShortcutTips = CaptureShortcutTipsStore.nextTips(
      for: .selecting,
      autoDetectWindow: autoDetectWindow,
      includesDirectPin: false
    )
    self.annotatingShortcutTips = CaptureShortcutTipsStore.nextTips(
      for: .annotating,
      autoDetectWindow: autoDetectWindow,
      includesDirectPin: false
    )
    self.state = AnnotateState(
      defaults: defaults,
      appliesDefaultCanvasPresetOnNewImages: false
    )
    // Capture Markup has no canvas styling (background, padding, shadow) to preview.
    self.state.allowsAgentCanvasChanges = false
    // The canvas is the selected screen area; annotations stay inside it.
    self.state.allowsCanvasAutoExpand = false
    self.state.onToolActivated = { tool in
      AnnotateToolPreference.remember(tool, userDefaults: defaults)
    }
    self.state.onSelectionCanvasDoubleClick = { [weak self] in
      guard let self, !self.isIntelligenceBusy else { return }
      self.copyCurrentImage(forceClose: true)
    }
    self.stateChangeCancellable = state.objectWillChange.sink { [weak self] _ in
      guard let self, !self.pendingStateChangeForward else { return }
      self.pendingStateChangeForward = true
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.pendingStateChangeForward = false
        self.objectWillChange.send()
      }
    }
    // The agent publishes on its own object; the overlay only needs to know when a run
    // starts or ends (move/resize are held while it works).
    self.agentBusyCancellable = state.agent.$phase
      .map { $0 != .idle }
      .removeDuplicates()
      .dropFirst()
      .sink { [weak self] _ in
        Task { @MainActor in
          self?.objectWillChange.send()
        }
      }
    self.windowSelectionSnapshot = initialWindowSnapshot
    // Session always starts in `.selecting` — hide the real cursor for every display up
    // front; `beginAnnotating(with:)` shows it again once selection ends.
    cursorHider.hide(displayIDs: Set(displays.map(\.displayID)))
    startPointerTracking()
    if autoDetectElementUnderCursor {
      SmartElementQueryService.shared.ensureAccessibilityPermission()
      SmartElementQueryService.shared.cancelPendingQueries()
    }
    subscribeToSmartElementHighlights()
    startWindowSelectionQuery(prefetchedContentTask: prefetchedContentTask, excludeOwnApplication: excludeOwnApplication)
  }

  deinit {
    windowSelectionTask?.cancel()
    fitTask?.cancel()
  }

  private func subscribeToSmartElementHighlights() {
    smartElementCancellable = SmartElementQueryService.shared.elementDetectedPublisher
      .receive(on: DispatchQueue.main)
      .sink { [weak self] rect in
        guard let self, autoDetectElementUnderCursor, phase == .selecting else { return }
        if let rect, let windowFrame = hoveredWindowCandidate?.target.frame {
          guard windowFrame.insetBy(dx: -24, dy: -24).intersects(rect) else {
            return
          }
        }
        hoveredSmartElementRect = rect
      }
  }

  /// The "automatically detect window under cursor" preference (see
  /// `PreferencesCaptureSettingsView`) — shares its key with plain area screenshot capture so
  /// both entry points behave identically.
  var autoDetectWindowUnderCursor: Bool {
    defaults.object(forKey: PreferencesKeys.screenshotAutoDetectWindowUnderCursor) as? Bool ?? true
  }

  /// The "also detect specific elements" preference, layered on top of the window-level one —
  /// only meaningful (and only exposed as enabled in Preferences) once that one is also on.
  var autoDetectElementUnderCursor: Bool {
    autoDetectWindowUnderCursor
      && (defaults.object(forKey: PreferencesKeys.screenshotAutoDetectElementUnderCursor) as? Bool ?? false)
  }

  /// Kicks off the same window enumeration plain area screenshot uses for its "A" toggle mode
  /// (`WindowSelectionQueryService`), reusing the shareable-content prefetch already started
  /// for the frozen backdrop capture rather than issuing a second query. Defers the WindowServer
  /// scan by one main-loop turn so `InlineAreaAnnotateCoordinator.start` orders the overlay
  /// onto the screen before enumerating windows, then refreshes with ScreenCaptureKit metadata.
  private func startWindowSelectionQuery(
    prefetchedContentTask: ShareableContentPrefetchTask?,
    excludeOwnApplication: Bool
  ) {
    guard autoDetectWindowUnderCursor else { return }
    let hasInitialSnapshot = windowSelectionSnapshot != nil
    windowSelectionTask = Task { [weak self] in
      await Task.yield()
      guard !Task.isCancelled, let self else { return }
      if hasInitialSnapshot {
        self.applyWindowSelectionSnapshot(self.windowSelectionSnapshot)
      } else {
        let immediate = WindowSelectionQueryService.prepareImmediateSnapshot(
          excludeOwnApplication: excludeOwnApplication
        )
        self.applyWindowSelectionSnapshot(immediate)
      }
      let snapshot = await WindowSelectionQueryService.prepareSnapshot(
        prefetchedContentTask: prefetchedContentTask,
        excludeOwnApplication: excludeOwnApplication
      )
      guard !Task.isCancelled else { return }
      self.applyWindowSelectionSnapshot(snapshot)
    }
  }

  func applyWindowSelectionSnapshot(
    _ snapshot: WindowSelectionSnapshot?,
    screenPoint: CGPoint? = nil
  ) {
    if let snapshot {
      let resolved = snapshot.preservingMissingDisplays(from: windowSelectionSnapshot)
      if !resolved.orderedCandidates.isEmpty || windowSelectionSnapshot == nil {
        windowSelectionSnapshot = resolved
      }
      var perDisplayCounts: [CGDirectDisplayID: Int] = [:]
      for candidate in resolved.orderedCandidates {
        perDisplayCounts[candidate.target.displayID, default: 0] += 1
      }
      let summary = perDisplayCounts
        .sorted { $0.key < $1.key }
        .map { "\($0.key):\($0.value)" }
        .joined(separator: ",")
      DiagnosticLogger.shared.log(
        .debug,
        .capture,
        "Inline area annotate window snapshot applied",
        context: [
          "total": "\(resolved.orderedCandidates.count)",
          "byDisplay": summary,
        ]
      )
    } else if windowSelectionSnapshot == nil {
      windowSelectionSnapshot = nil
    }
    guard phase == .selecting, selectionStartPoint == nil, autoDetectWindowUnderCursor else { return }
    let point = screenPoint ?? lastTrackedScreenPoint ?? NSEvent.mouseLocation
    guard displays.contains(where: { $0.screenFrame.contains(point) }) else { return }
    updateHoveredWindow(atScreenPoint: point)
  }

  /// Clears session-wide hover state only when the real pointer has actually left every
  /// overlay display. Prevents late `.ended` events from another display (or stray SwiftUI
  /// hover exits) from wiping an active window/element snap highlight.
  func handleHoverEnded(
    onDisplay _: CGDirectDisplayID,
    currentMouseLocation: CGPoint = NSEvent.mouseLocation
  ) {
    guard phase == .selecting, selectionStartPoint == nil else { return }
    guard !displays.contains(where: { $0.screenFrame.contains(currentMouseLocation) }) else {
      return
    }
    selectionPointerLocation = nil
    hoveredWindowCandidate = nil
    hoveredSmartElementRect = nil
    if autoDetectElementUnderCursor {
      SmartElementQueryService.shared.cancelPendingQueries()
    }
  }

  /// Hit-tests the hovered window at a real screen point, mirroring plain area screenshot's
  /// `updateWindowHover`. `point` is in the same coordinate space as `WindowCaptureTarget.frame`
  /// (AppKit global screen coordinates, bottom-left origin).
  func updateHoveredWindow(atScreenPoint point: CGPoint) {
    guard autoDetectWindowUnderCursor else {
      hoveredWindowCandidate = nil
      hoveredSmartElementRect = nil
      return
    }
    let previousWindowID = hoveredWindowCandidate?.target.windowID
    hoveredWindowCandidate = windowSelectionSnapshot?.hitTest(at: point)
    // Also layers in element-level detection (a button, a popup, an element inside a browser
    // page) on top of the whole-window highlight, when that's separately turned on — the
    // result arrives later via `subscribeToSmartElementHighlights` and updates
    // `hoveredSmartElementRect` once it does.
    guard autoDetectElementUnderCursor else { return }
    let currentWindowID = hoveredWindowCandidate?.target.windowID
    if currentWindowID != previousWindowID {
      hoveredSmartElementRect = nil
      SmartElementQueryService.shared.resetForWindowChange()
    }
    guard let ownerPID = hoveredWindowCandidate?.target.ownerPID else {
      hoveredSmartElementRect = nil
      SmartElementQueryService.shared.cancelPendingQueries()
      return
    }
    // `updateLocation(_:pid:)`, not `updateMouseLocation(pid:)`: the latter internally
    // re-reads `CGEvent(source: nil)?.location`, which can go stale if anything else is
    // consuming mouse-moved events system-wide — `point` above is already a live, correct
    // position, just in AppKit's bottom-left origin instead of the top-left origin
    // `CGEvent.location` uses.
    let mainScreenHeight = NSScreen.screens.first(where: { $0.displayID == CGMainDisplayID() })?.frame.height
      ?? CGDisplayBounds(CGMainDisplayID()).height
    let quartzPoint = CGPoint(x: point.x, y: mainScreenHeight - point.y)
    SmartElementQueryService.shared.updateLocation(quartzPoint, pid: ownerPID)
  }

  /// Crops the backdrop to the selected window and jumps straight to `.annotating`, the same
  /// end state a manual drag reaches via `endSelection(at:)`.
  func selectWindow(_ candidate: WindowSelectionCandidate) {
    guard phase == .selecting else { return }
    hoveredWindowCandidate = nil
    hoveredSmartElementRect = nil
    beginAnnotating(with: Self.localFrame(for: candidate.target.frame, in: desktopFrame))
  }

  /// Crops the backdrop to the detected AX element rect and jumps straight to `.annotating` —
  /// same idea as `selectWindow(_:)`, but for the finer-grained element-level highlight.
  /// `screenRect` is in the same coordinate space as `WindowCaptureTarget.frame`.
  func selectElement(atScreenRect screenRect: CGRect) {
    guard phase == .selecting else { return }
    hoveredWindowCandidate = nil
    hoveredSmartElementRect = nil
    beginAnnotating(with: Self.localFrame(for: screenRect, in: desktopFrame))
  }

  func attach(window: NSWindow) {
    windows.add(window)
    if localKeyMonitor == nil, globalKeyMonitor == nil {
      installKeyMonitors()
    }
    installMagnifierScrollMonitorIfNeeded()
  }

  /// The "show magnifier by default" preference (see `PreferencesCaptureSettingsView`) —
  /// shared with plain area screenshot capture so both entry points behave identically.
  var showsMagnifierByDefault: Bool {
    defaults.object(forKey: PreferencesKeys.screenshotShowMagnifierByDefault) as? Bool ?? true
  }

  /// The "show color picker panel" preference — same sharing rationale as above.
  var showsMagnifierColorPanel: Bool {
    defaults.object(forKey: PreferencesKeys.screenshotShowMagnifierColorPanel) as? Bool ?? true
  }

  /// The "magnifier size" preference — same sharing rationale as above.
  var magnifierSize: MagnifierSizeOption {
    MagnifierSizeOption.current(defaults: defaults)
  }

  /// Registers the per-display magnifier host view created by `InlineAreaMagnifierOverlay` so
  /// scroll-wheel zoom and the "C" copy shortcut (handled at the session level, since key
  /// events arrive via `handleKeyEvent`, not through the host view itself) can reach it.
  func registerMagnifierHostView(_ view: InlineAreaMagnifierHostView, for displayID: CGDirectDisplayID) {
    magnifierHostViewBoxes[displayID] = InlineAreaMagnifierHostViewBox(view)
  }

  func beginSelection(at localPoint: CGPoint) {
    guard phase == .selecting else { return }
    guard selectionStartPoint == nil else { return }
    selectionStartPoint = localPoint
    installSelectionMonitorIfNeeded()
    updateSelection(to: localPoint)
  }

  func updateSelection(to localPoint: CGPoint) {
    guard phase == .selecting, let start = selectionStartPoint else { return }
    selectionPointerLocation = localPoint
    selectionRect = clampedSelectionRect(CGRect(
      x: min(start.x, localPoint.x),
      y: min(start.y, localPoint.y),
      width: abs(localPoint.x - start.x),
      height: abs(localPoint.y - start.y)
    ).standardized)
  }

  func endSelection(at localPoint: CGPoint) {
    guard phase == .selecting, selectionStartPoint != nil else { return }
    updateSelection(to: localPoint)
    removeSelectionMonitor()
    selectionStartPoint = nil
    selectionPointerLocation = nil

    guard let rect = selectionRect, rect.width > 5, rect.height > 5 else {
      selectionRect = nil
      return
    }
    beginAnnotating(with: rect)
  }

  func beginAnnotating(with localRect: CGRect) {
    let startedAt = CFAbsoluteTimeGetCurrent()
    let clampedRect = clampedSelectionRect(localRect.standardized)
    guard clampedRect.width > 5, clampedRect.height > 5,
          let crop = cropImage(for: clampedRect) else { return }

    selectionRect = crop.localRect
    lastBackdropCropImage = crop.image
    state.loadImage(crop.image, url: nil)
    state.selectedTool = AnnotateToolPreference.initialTool(userDefaults: defaults)
    phase = .annotating
    stopPointerTracking()
    cursorHider.showAll()
    let durationMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
    DiagnosticLogger.shared.log(
      .debug,
      .capture,
      "Inline area annotate entered annotating phase",
      context: [
        "duration_ms": "\(durationMs)",
        "rect": "\(Int(crop.localRect.width))x\(Int(crop.localRect.height))",
      ]
    )
  }

  /// Called by `InlineAreaAnnotateRootView` for every SwiftUI hover update; only feeds the
  /// diagnostics logged by `stopPointerTracking()`.
  func recordHoverEvent() {
    hoverEventCount += 1
  }

  private func startPointerTracking() {
    guard pointerTrackingTimer == nil else { return }
    let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.handlePointerTrackingTick()
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    pointerTrackingTimer = timer
  }

  private func stopPointerTracking() {
    guard let timer = pointerTrackingTimer else { return }
    timer.invalidate()
    pointerTrackingTimer = nil
    DiagnosticLogger.shared.log(.debug, .capture, "Inline area annotate pointer tracking stopped", context: [
      "hoverEvents": "\(hoverEventCount)",
      "polledMoves": "\(polledPointerMoveCount)",
      "appActive": "\(NSApp.isActive)",
      "hasKeyPanel": "\(windows.allObjects.contains { $0.isKeyWindow })",
    ])
  }

  func handlePointerTrackingTick(screenPoint: CGPoint = NSEvent.mouseLocation) {
    guard phase == .selecting, !didComplete else {
      stopPointerTracking()
      return
    }
    let localPoint = localDesktopPoint(for: screenPoint)
    let didMove = screenPoint != lastTrackedScreenPoint
    lastTrackedScreenPoint = screenPoint

    if selectionStartPoint != nil {
      // Mid-drag: the drag monitor normally drives this; only fill in if it fell behind.
      if didMove, selectionPointerLocation != localPoint {
        updateSelection(to: localPoint)
      }
      return
    }

    // Re-publish even without movement so a stray hover `.ended` (which clears it) can't
    // leave the chrome hidden while the pointer is still over a display.
    if selectionPointerLocation != localPoint {
      selectionPointerLocation = localPoint
    }
    if didMove {
      polledPointerMoveCount += 1
      updateHoveredWindow(atScreenPoint: screenPoint)
    } else if autoDetectWindowUnderCursor,
              hoveredWindowCandidate == nil,
              windowSelectionSnapshot?.hitTest(at: screenPoint) != nil {
      updateHoveredWindow(atScreenPoint: screenPoint)
    }
  }

  /// True only when the annotated image diverges from the frozen full-screen backdrop
  /// (e.g. cutout, image adjustments, or a transformed source image). When false, the
  /// transparent cutout in the dim layer reveals the native CALayer backdrop directly.
  var showsEffectiveSourceImageOverlay: Bool {
    guard let effective = state.effectiveSourceImage else { return false }
    if state.isCutoutApplied || state.imageAdjustments != .identity {
      return true
    }
    guard let lastBackdropCropImage else { return true }
    return effective !== lastBackdropCropImage
  }

  /// An AI prompt or a translation is working on the current image: the selection stays
  /// put until it ends, so its coordinates keep pointing at the same pixels.
  var isIntelligenceBusy: Bool {
    state.agent.isRunning || state.isAutoTranslateRunning
  }

  func moveSelection(to localRect: CGRect, refreshImage: Bool) {
    guard !isIntelligenceBusy else { return }
    clearSelectionFitState()
    let clampedRect = clampedSelectionRect(localRect.standardized)
    guard refreshImage else {
      selectionRect = clampedRect
      return
    }
    guard let crop = cropImage(for: clampedRect) else { return }
    selectionRect = crop.localRect
    lastBackdropCropImage = crop.image
    state.replaceSourceImagePreservingAnnotations(crop.image)
  }

  func resizeSelection(to localRect: CGRect, previousRect: CGRect) {
    resizeSelection(to: localRect, previousRect: previousRect, clearFitState: true)
  }

  private func resizeSelection(to localRect: CGRect, previousRect: CGRect, clearFitState: Bool) {
    guard !isIntelligenceBusy else { return }
    if clearFitState {
      clearSelectionFitState()
    }
    let clampedRect = clampedSelectionRect(localRect.standardized)
    guard clampedRect.width > 5,
          clampedRect.height > 5,
          let crop = cropImage(for: clampedRect) else { return }

    let standardizedPreviousRect = previousRect.standardized
    // Local rects are top-down; annotation space is bottom-up from the image's
    // bottom edge, so vertical anchoring follows the rect's bottom (maxY).
    let annotationOffset = CGPoint(
      x: standardizedPreviousRect.minX - crop.localRect.minX,
      y: crop.localRect.maxY - standardizedPreviousRect.maxY
    )

    selectionRect = crop.localRect
    lastBackdropCropImage = crop.image
    state.replaceSourceImagePreservingAnnotations(crop.image, annotationOffset: annotationOffset)
  }

  private func clearSelectionFitState() {
    fitTask?.cancel()
    fitTask = nil
    preFitSelectionRect = nil
  }

  func toggleFitSelectionToContent() {
    guard phase == .annotating, !isIntelligenceBusy, let currentRect = selectionRect else { return }
    let decision = SelectionEdgeFitService.resolveToggle(currentRect: currentRect, preFitRect: preFitSelectionRect)
    if let restoreRect = decision.restoreRect {
      preFitSelectionRect = nil
      fitTask?.cancel()
      fitTask = nil
      resizeSelection(to: restoreRect, previousRect: currentRect, clearFitState: false)
      AppToastManager.shared.show(
        message: AreaSelectionStyleOption.prefersChinese ? "已恢复原选区" : "Restored original selection",
        style: .info,
        duration: 1.2,
        variant: .compact
      )
      return
    }
    guard decision.shouldScan else { return }
    let screenRect = self.screenRect(for: currentRect)
    guard let displayID = Self.primaryDisplayID(
      for: screenRect,
      screenFramesByDisplayID: screenFramesByDisplayID,
      fallback: primaryDisplayID
    ),
    let display = displays.first(where: { $0.displayID == displayID }) else {
      return
    }

    let image = display.backdropCGImage
    let displayLocalFrame = display.localFrame
    let backingScale = display.backdropScaleFactor
    let tolerance = ScreenRulerPreferences().edgeTolerance

    fitTask?.cancel()
    let applyFitted: @MainActor (CGRect?) -> Void = { [weak self] fittedRect in
      guard let self, self.phase == .annotating, self.selectionRect == currentRect else { return }
      guard let fittedRect else {
        AppToastManager.shared.show(
          message: AreaSelectionStyleOption.prefersChinese ? "未检测到清晰内容边缘" : "No clear content edges found",
          style: .info,
          duration: 1.3,
          variant: .compact
        )
        return
      }
      self.preFitSelectionRect = currentRect
      self.resizeSelection(to: fittedRect, previousRect: currentRect, clearFitState: false)
      AppToastManager.shared.show(
        message: AreaSelectionStyleOption.prefersChinese ? "已贴合内容边缘（再按 B 还原）" : "Fitted to content edges (B to restore)",
        style: .success,
        duration: 1.4,
        variant: .compact
      )
    }

    if SelectionEdgeFitService.pixelCount(of: currentRect, backingScale: backingScale) > SelectionEdgeFitService.backgroundThresholdPixels {
      fitTask = Task { @MainActor [weak self] in
        let fitted = await Task.detached(priority: .userInitiated) {
          SelectionEdgeFitService.fit(
            selectionRect: currentRect,
            in: image,
            imageFrameInLocalCoords: displayLocalFrame,
            tolerance: tolerance
          )
        }.value
        guard !Task.isCancelled else { return }
        self?.fitTask = nil
        applyFitted(fitted)
      }
    } else {
      let fitted = SelectionEdgeFitService.fit(
        selectionRect: currentRect,
        in: image,
        imageFrameInLocalCoords: displayLocalFrame,
        tolerance: tolerance
      )
      applyFitted(fitted)
    }
  }

  func clampedSelectionPreview(for localRect: CGRect) -> CGRect {
    clampedSelectionRect(localRect.standardized)
  }

  func handleKeyEvent(_ event: NSEvent, source: InlineAreaKeyEventSource = .local) -> Bool {
    if let handled = handleIntelligenceKeyEvent(event, source: source) {
      return handled
    }

    let action = Self.keyAction(
      for: event,
      source: source,
      phase: phase,
      hasTextResponder: NSApp.isActive && windows.allObjects.contains { $0.isKeyWindow && ($0.firstResponder is NSTextView) },
      hasKeyWindow: NSApp.isActive && windows.allObjects.contains { $0.isKeyWindow }
    )

    if phase != .annotating {
      isMoveModifierActive = false
    }

    switch action {
    case .passThrough:
      return false
    case .cancel:
      cancel()
      return true
    case .finish:
      // Return right after sending a prompt must not save a half-finished run.
      guard !isIntelligenceBusy else { return true }
      Task { await finish() }
      return true
    case .finishAndPin:
      guard !isIntelligenceBusy else { return true }
      Task { await finishAndPin() }
      return true
    case .copyCurrentImage:
      copyCurrentImage()
      return true
    case .copyCurrentImageWithoutHistory:
      copyCurrentImageWithoutHistory()
      return true
    case .fitSelectionToContent:
      toggleFitSelectionToContent()
      return true
    case .copyMagnifierColor:
      // Only claim the key when the magnifier was actually active — otherwise this falls
      // through as `.passThrough` would have, so plain "C" typing elsewhere is unaffected.
      return copyMagnifierColorForKeyWindow(event)
    case .toggleMagnifierColorFormat:
      return toggleMagnifierColorFormatForKeyWindow(event)
    case .setMoveModifierActive(let active):
      isMoveModifierActive = active
      return true
    case .resetMoveModifierAndPassThrough:
      isMoveModifierActive = false
      return false
    }
  }

  /// AI dock keys, ahead of the capture's own: Esc unwinds one layer at a time (run →
  /// translation → area pick → prompt → dock tools) before it cancels the capture, and
  /// the Annotate shortcuts for Ask / Translate / Translate Area work here too.
  /// Returns nil when the key is not for the dock.
  private func handleIntelligenceKeyEvent(_ event: NSEvent, source: InlineAreaKeyEventSource) -> Bool? {
    guard phase == .annotating, event.type == .keyDown else { return nil }
    let agent = state.agent
    let isEditingAnnotationText = state.editingTextAnnotationId != nil
    let hasTextResponder = windows.allObjects.contains { $0.firstResponder is NSTextView }
    let isPromptEditing = windows.allObjects.contains { PromptTextField.isEditing(in: $0) }

    if Self.matchesCancelShortcut(event) {
      // Editing an annotation's text: Esc belongs to that edit.
      if isEditingAnnotationText { return nil }
      if agent.isRunning {
        agent.stop()
        return true
      }
      // The prompt field closes itself on Esc.
      if isPromptEditing { return nil }
      if state.isAutoTranslateRunning {
        state.cancelAutoTranslate()
        return true
      }
      if state.isTranslateAreaSelecting {
        state.endTranslateAreaSelection()
        return true
      }
      if agent.isPromptPresented {
        withAnimation(Self.dockAnimation) { agent.dismissPrompt() }
        return true
      }
      if agent.isDockExpanded {
        withAnimation(Self.dockAnimation) { agent.collapseDock() }
        return true
      }
      return nil
    }

    guard source == .local else { return nil }
    let shortcuts = AnnotateShortcutManager.shared

    if AnnotateAgentProviderResolver.isFeatureAvailable,
       shortcuts.matchesAIPrompt(event),
       !isEditingAnnotationText,
       agent.isAvailable || agent.isPromptPresented {
      // On an open prompt that lost the caret, bring the caret back instead of closing it.
      if agent.isPromptPresented, !agent.isRunning, !isPromptEditing {
        agent.focusPrompt()
      } else {
        withAnimation(Self.dockAnimation) { agent.togglePrompt() }
      }
      return true
    }

    guard !hasTextResponder else { return nil }
    if shortcuts.matchesAutoTranslate(event) {
      state.toggleAutoTranslate()
      return true
    }
    if shortcuts.matchesTranslateArea(event) {
      state.toggleTranslateAreaSelection()
      return true
    }
    return nil
  }

  private static let dockAnimation: Animation = .spring(response: 0.42, dampingFraction: 0.86)

  /// Hold ⌥ alone to peek at the text under Auto Translate overlays; any click or key ends
  /// the peek so ⌥-drag duplication keeps working.
  private func updateTranslationPeek(for event: NSEvent) {
    guard phase == .annotating else { return }
    switch event.type {
    case .flagsChanged:
      let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
      let hasTextResponder = windows.allObjects.contains { $0.firstResponder is NSTextView }
      state.setPeekingOriginalTranslations(
        flags == .option && NSEvent.pressedMouseButtons == 0 && !hasTextResponder
      )
    case .leftMouseDown, .rightMouseDown, .keyDown:
      state.setPeekingOriginalTranslations(false)
    default:
      break
    }
  }

  /// Settings opens behind a `.screenSaver` overlay. Step down to a normal window so it
  /// can come forward; the overlay returns to its level when it is clicked again.
  private func yieldToSettingsWindow() {
    guard !didComplete else { return }
    if phase == .selecting {
      cancel()
      return
    }
    for window in windows.allObjects {
      window.level = .normal
    }
  }

  private func restoreOverlayLevelIfNeeded(for window: NSWindow) {
    guard !didComplete, windows.contains(window), window.level != .screenSaver else { return }
    for window in windows.allObjects {
      window.level = .screenSaver
      window.orderFrontRegardless()
    }
  }

  private func installWindowObservers() {
    settingsObserver = NotificationCenter.default.addObserver(
      forName: .annotateAgentWillOpenSettings,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.yieldToSettingsWindow()
      }
    }
    clipboardPanelObserver = NotificationCenter.default.addObserver(
      forName: .clipboardPanelWillShow,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.yieldToSettingsWindow()
      }
    }
    keyWindowObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didBecomeKeyNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      MainActor.assumeIsolated {
        guard let window = notification.object as? NSWindow else { return }
        self?.restoreOverlayLevelIfNeeded(for: window)
      }
    }
  }

  private func removeWindowObservers() {
    if let settingsObserver {
      NotificationCenter.default.removeObserver(settingsObserver)
      self.settingsObserver = nil
    }
    if let clipboardPanelObserver {
      NotificationCenter.default.removeObserver(clipboardPanelObserver)
      self.clipboardPanelObserver = nil
    }
    if let keyWindowObserver {
      NotificationCenter.default.removeObserver(keyWindowObserver)
      self.keyWindowObserver = nil
    }
  }

  var hasScrollingCaptureHandoff: Bool {
    onStartScrollingCapture != nil
  }

  var canStartScrollingCapture: Bool {
    phase == .annotating
      && selectionRect != nil
      && state.annotations.isEmpty
      && !isIntelligenceBusy
      && onStartScrollingCapture != nil
  }

  func startScrollingCapture() {
    guard canStartScrollingCapture,
          let localRect = selectionRect,
          let handoff = onStartScrollingCapture else { return }
    let targetScreenRect = screenRect(for: localRect)
    teardownSession(closeWindow: true)
    handoff(targetScreenRect)
  }

  func cancel() {
    clearSelectionFitState()
    state.flushPendingWheelTransaction()
    complete(.failure(.cancelled))
  }

  func windowDidClose() {
    clearSelectionFitState()
    complete(.failure(.cancelled), closeWindow: false)
  }

  func controlDisplayID(for localRect: CGRect) -> CGDirectDisplayID {
    let bestMatch = displays
      .compactMap { display -> (displayID: CGDirectDisplayID, area: CGFloat)? in
        let intersection = display.localFrame.intersection(localRect)
        guard !intersection.isEmpty else { return nil }
        return (display.displayID, intersection.width * intersection.height)
      }
      .max { $0.area < $1.area }

    return bestMatch?.displayID ?? primaryDisplayID
  }

  /// The one display whose panel hosts the inline text editor. Every display's panel renders
  /// the annotate surface; if each also built an editor, both would claim key focus and typing
  /// would land in the editor on the display the user is not looking at.
  func textEditorDisplayID(for localRect: CGRect) -> CGDirectDisplayID {
    guard let editingID = state.editingTextAnnotationId,
          let annotation = state.annotations.first(where: { $0.id == editingID }),
          let imageSize = state.sourceImage?.size else {
      return controlDisplayID(for: localRect)
    }
    return Self.displayID(
      containing: annotation.bounds,
      imageSize: imageSize,
      selectionRect: localRect,
      displayFrames: displays.map { ($0.displayID, $0.localFrame) }
    ) ?? controlDisplayID(for: localRect)
  }

  /// Maps the centre of `imageBounds` (image space, bottom-left origin) into the desktop-local
  /// selection rect (top-left origin) and returns the display whose local frame contains it.
  nonisolated static func displayID(
    containing imageBounds: CGRect,
    imageSize: CGSize,
    selectionRect: CGRect,
    displayFrames: [(CGDirectDisplayID, CGRect)]
  ) -> CGDirectDisplayID? {
    guard imageSize.width > 0, imageSize.height > 0 else { return nil }
    let point = CGPoint(
      x: selectionRect.minX + imageBounds.midX / imageSize.width * selectionRect.width,
      y: selectionRect.minY + (imageSize.height - imageBounds.midY) / imageSize.height * selectionRect.height
    )
    return displayFrames.first { $0.1.contains(point) }?.0
  }

  func finish() async {
    await finish(pinToScreen: false)
  }

  func finishAndPin() async {
    await finish(pinToScreen: true)
  }

  private func finish(pinToScreen: Bool) async {
    guard phase == .annotating else { return }
    clearSelectionFitState()
    state.flushPendingWheelTransaction()
    state.commitTextEditing()
    stopIntelligence()
    if let selectionRect, let crop = cropImage(for: selectionRect) {
      self.selectionRect = crop.localRect
      state.replaceSourceImagePreservingAnnotations(crop.image)
    }

    guard let renderedImage = AnnotateExporter.renderFinalImage(state: state),
          let cgImage = AnnotateExporter.bestCGImage(from: renderedImage) else {
      complete(.failure(.captureFailed(L10n.ScreenCapture.failedToCropCapturedImage)))
      return
    }

    let snapshotSourceImage = state.sourceImage
    let snapshotAnnotations = state.annotations
    let snapshotEffects = state.canvasEffectsSnapshot
    let snapshotSelectedPresetID = state.selectedCanvasPresetId
    let snapshotIsPresetDirty = state.isSelectedCanvasPresetDirty
    let snapshotCropRect = state.cropRect
    let snapshotIsCutoutApplied = state.isCutoutApplied
    let snapshotExcludesTranslations = !state.includesTranslationsInExport
    let snapshotImageAdjustments = state.imageAdjustments
    let snapshotCropFootprints = state.cropBaselineFootprints

    // Hide the fullscreen overlay and restore the cursor immediately so finishing feels 0ms
    // instead of freezing on screen while PNG encoding and disk I/O run.
    cursorHider.showAll()
    NSCursor.arrow.set()
    for window in windows.allObjects {
      window.orderOut(nil)
    }

    let result = await ScreenCaptureManager.shared.saveProcessedImage(
      cgImage,
      to: saveDirectory,
      format: outputFormat,
      scaleFactor: Self.imageScale(renderedImage),
      emitCompletion: !pinToScreen,
      context: context
    )

    if case .success = result {
      SoundManager.playScreenshotCapture()
    }
    complete(result)
    if case .success(let url) = result,
       AnnotationSessionStore.shared.shouldPersist(for: url),
       let snapshotSourceImage {
      Task.detached(priority: .utility) {
        guard let originalImageData = AnnotateExporter.imageData(from: snapshotSourceImage, for: "png") else {
          return
        }
        let sessionData = await MainActor.run {
          AnnotationSessionData(
            originalImageData: originalImageData,
            annotations: snapshotAnnotations,
            canvasEffects: snapshotEffects,
            selectedCanvasPresetId: snapshotSelectedPresetID,
            isSelectedCanvasPresetDirty: snapshotIsPresetDirty,
            cropRect: snapshotCropRect,
            isCutoutApplied: snapshotIsCutoutApplied,
            sourceLogicalSize: snapshotSourceImage.size,
            excludesTranslationsFromExport: snapshotExcludesTranslations,
            cropBaselineFootprints: snapshotCropFootprints,
            imageAdjustments: snapshotImageAdjustments
          )
        }
        _ = await AnnotationSessionStore.shared.persistOffMain(sessionData, for: url)
      }
    }
    if pinToScreen, case .success(let url) = result {
      await PostCaptureActionHandler.shared.handleScreenshotCapture(url: url, pinToScreen: true)
    }
  }

  nonisolated static func closesAfterCopy(defaults: UserDefaults = .standard) -> Bool {
    defaults.object(forKey: PreferencesKeys.annotateCloseAfterInlineCopy) as? Bool ?? true
  }

  func copyCurrentImage(keepOpen: Bool = false, forceClose: Bool = false) {
    guard phase == .annotating else { return }
    state.commitTextEditing()
    guard let image = AnnotateExporter.renderFinalImage(state: state) else { return }
    let shouldClose = forceClose || (!keepOpen && Self.closesAfterCopy(defaults: defaults))
    if shouldClose {
      cursorHider.showAll()
      NSCursor.arrow.set()
      for window in windows.allObjects {
        window.orderOut(nil)
      }
    }
    ClipboardHelper.copyImage(image)
    SoundManager.playCopy()
    if shouldClose {
      complete(.failure(.cancelled))
    }
    _ = AppToastManager.shared.show(
      message: L10n.Common.copiedToClipboard,
      style: .success,
      duration: 1.5,
      variant: .compact
    )
  }

  func copyCurrentImageWithoutHistory() {
    guard phase == .annotating else { return }
    clearSelectionFitState()
    state.commitTextEditing()
    guard let image = AnnotateExporter.renderFinalImage(state: state) else { return }
    cursorHider.showAll()
    NSCursor.arrow.set()
    for window in windows.allObjects {
      window.orderOut(nil)
    }
    ClipboardHelper.copyImageConcealed(image)
    SoundManager.playCopy()
    complete(.failure(.cancelled))
    _ = AppToastManager.shared.show(
      message: AreaSelectionStyleOption.prefersChinese ? "已无痕复制（未保存历史）" : "Copied without history",
      style: .success,
      duration: 1.6,
      variant: .compact
    )
  }

  func recognizeTextAndCopy() {
    guard phase == .annotating, !isIntelligenceBusy else { return }
    guard let payload = renderedCapturePayload() else { return }
    complete(.failure(.cancelled))
    Self.performOCRAndCopy(image: payload.cgImage)
  }

  func recognizeTextAndTranslate() {
    guard phase == .annotating, !isIntelligenceBusy else { return }
    guard let payload = renderedCapturePayload() else { return }
    complete(.failure(.cancelled))
    TranslationCardManager.shared.presentImage(
      NSImage(cgImage: payload.cgImage, size: payload.anchorScreenRect.size),
      anchorRect: payload.anchorScreenRect,
      sourceAppName: payload.sourceAppName,
      atSelection: true
    )
  }

  private func renderedCapturePayload() -> (cgImage: CGImage, anchorScreenRect: CGRect, sourceAppName: String?)? {
    state.commitTextEditing()
    guard let renderedImage = AnnotateExporter.renderFinalImage(state: state),
          let cgImage = AnnotateExporter.bestCGImage(from: renderedImage) else {
      return nil
    }
    let anchorRect = selectionRect.map(screenRect(for:))
      ?? CGRect(origin: NSEvent.mouseLocation, size: CGSize(width: 1, height: 1))
    return (cgImage, anchorRect, context.appName)
  }

  private static func performOCRAndCopy(image: CGImage) {
    Task { @MainActor in
      AppStatusBarController.shared.setProcessing(true)
      let progressToast = AppToastManager.shared.show(
        message: L10n.OCR.extractingContent,
        style: .info,
        duration: nil,
        variant: .compact,
        iconMode: .spinner
      )
      defer {
        AppStatusBarController.shared.setProcessing(false)
      }

      async let qrTask: QRCodeDetectionResult = {
        (try? await QRCodeService.shared.detect(in: image)) ?? .empty
      }()

      let recognizedText: String?
      let failure: Error?
      do {
        recognizedText = try await OCRService.shared.recognizeText(
          from: image,
          preferredLanguageIdentifier: AppLanguageManager.shared.activeOCRLanguageIdentifier,
          contentType: .interfaceText
        )
        failure = nil
      } catch OCRError.noTextFound {
        recognizedText = nil
        failure = nil
      } catch {
        recognizedText = nil
        failure = error
      }

      let qrResult = await qrTask
      let clipboardText = OCRQRPayloadComposer.compose(
        recognizedText: recognizedText,
        qrDetections: qrResult.detections,
        qrSectionTitle: L10n.OCR.qrCodesLabel
      )

      guard let clipboardText else {
        if let failure {
          if let progressToast {
            AppToastManager.shared.update(
              progressToast,
              message: failure.localizedDescription,
              style: .error,
              duration: 4,
              variant: .compact
            )
          } else {
            AppToastManager.shared.show(message: failure.localizedDescription, style: .error, duration: 4, variant: .compact)
          }
          OCRResultNotifier.shared.report(.failure(for: failure))
        } else if qrResult.unsupportedPayloadCount > 0 {
          if let progressToast {
            AppToastManager.shared.update(
              progressToast,
              message: L10n.OCR.qrTextOnlyUnsupported,
              style: .warning,
              duration: 2.5,
              variant: .compact
            )
          } else {
            AppToastManager.shared.show(message: L10n.OCR.qrTextOnlyUnsupported, style: .warning, duration: 2.5, variant: .compact)
          }
          OCRResultNotifier.shared.report(.qrTextOnlyUnsupported)
        } else {
          if let progressToast {
            AppToastManager.shared.update(
              progressToast,
              message: L10n.OCR.noTextFound,
              style: .warning,
              duration: 2.5,
              variant: .compact
            )
          } else {
            AppToastManager.shared.show(message: L10n.OCR.noTextFound, style: .warning, duration: 2.5, variant: .compact)
          }
          OCRResultNotifier.shared.report(.noText)
        }
        QuickAccessSound.failed.play()
        return
      }

      ClipboardHelper.copyText(clipboardText)
      if let progressToast {
        AppToastManager.shared.update(
          progressToast,
          message: L10n.Common.copiedToClipboard,
          style: .success,
          duration: 2.0,
          variant: .compact
        )
      } else {
        AppToastManager.shared.show(
          message: L10n.Common.copiedToClipboard,
          style: .success,
          duration: 2.0,
          variant: .compact
        )
      }
      OCRResultNotifier.shared.report(.copied(clipboardText))
      if OCRResultNotifier.isEnabled() {
        QuickAccessSound.complete.play()
      }

      let entityPromptEnabled = UserDefaults.standard
        .object(forKey: PreferencesKeys.ocrLinkDetectionEnabled) as? Bool ?? true
      if entityPromptEnabled {
        let entities = OCRLinkDetector.detectEntities(
          in: clipboardText,
          qrPayloads: qrResult.detections.map(\.payload),
          options: OCREntityDetectionOptions.load()
        )
        if !entities.isEmpty {
          OCRLinkPromptManager.shared.show(entities: entities)
        }
      }
    }
  }

  func cropImage(for localRect: CGRect) -> InlineAreaCrop? {
    do {
      let screenRect = screenRect(for: localRect)
      let displayIDs = Self.displayIDsIntersecting(
        screenRect,
        screenFramesByDisplayID: screenFramesByDisplayID
      )
      guard let displayID = Self.primaryDisplayID(
        for: screenRect,
        screenFramesByDisplayID: screenFramesByDisplayID,
        fallback: primaryDisplayID
      ) else {
        throw CaptureError.captureFailed(L10n.ScreenCapture.selectionOutsideDisplayBounds)
      }

      let selection = AreaSelectionResult(
        target: .rect(screenRect),
        displayID: displayID,
        mode: .screenshot,
        displayIDs: displayIDs.isEmpty ? [displayID] : displayIDs
      )
      let outputScaleFactor = Self.preferredOutputScaleFactor
      let result = selection.spansMultipleDisplays
        ? try frozenSession.cropCompositeImage(
          for: selection,
          minimumOutputScaleFactor: outputScaleFactor
        )
        : try frozenSession.cropImage(
          for: selection,
          minimumOutputScaleFactor: outputScaleFactor
        )
      let image = NSImage(cgImage: result.image, size: result.screenRect.size)
      let localRect = Self.localRect(for: result.screenRect, in: desktopFrame)
      return InlineAreaCrop(image: image, localRect: clampedSelectionRect(localRect))
    } catch {
      DiagnosticLogger.shared.logError(.capture, error, "Inline area annotate crop failed")
      return nil
    }
  }

  func screenRect(for localRect: CGRect) -> CGRect {
    Self.screenRect(for: localRect, in: desktopFrame)
  }

  private func clampedSelectionRect(_ rect: CGRect) -> CGRect {
    var result = rect
    result.size.width = min(max(result.width, 1), desktopFrame.width)
    result.size.height = min(max(result.height, 1), desktopFrame.height)
    result.origin.x = min(max(result.minX, 0), max(0, desktopFrame.width - result.width))
    result.origin.y = min(max(result.minY, 0), max(0, desktopFrame.height - result.height))
    return result
  }

  /// A provider (process, network) or a translation must not outlive the capture.
  func stopIntelligence() {
    state.agent.stop()
    state.cancelAutoTranslate()
    state.cancelChatRedactionScan()
    state.endTranslateAreaSelection()
    state.setPeekingOriginalTranslations(false)
  }

  private func installKeyMonitors() {
    installWindowObservers()
    localKeyMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown]
    ) { [weak self] event in
      self?.updateTranslationPeek(for: event)
      guard event.type == .keyDown || event.type == .keyUp else {
        // The panels only become key for text input, so a click is what brings them back.
        if event.type == .leftMouseDown || event.type == .rightMouseDown, let window = event.window {
          self?.restoreOverlayLevelIfNeeded(for: window)
        }
        return event
      }
      guard self?.handleKeyEvent(event) == true else { return event }
      return nil
    }
    globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
      Task { @MainActor in
        _ = self?.handleKeyEvent(event, source: .global)
      }
    }
  }

  private func removeKeyMonitors() {
    removeWindowObservers()
    if let localKeyMonitor {
      NSEvent.removeMonitor(localKeyMonitor)
      self.localKeyMonitor = nil
    }
    if let globalKeyMonitor {
      NSEvent.removeMonitor(globalKeyMonitor)
      self.globalKeyMonitor = nil
    }
    removeMagnifierScrollMonitor()
  }

  /// Scroll routing across both inline phases:
  /// - `.selecting`: ⌘+scroll zooms the selection magnifier on that display.
  /// - `.annotating`: routes canvas-surface wheel events through the shared `AnnotateWheelStepper`
  ///   while passing events over floating toolbars, quick-properties scroll views, and text editors through untouched.
  private func installMagnifierScrollMonitorIfNeeded() {
    guard magnifierScrollMonitor == nil else { return }
    magnifierScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel]) { [weak self] event in
      guard let self,
            let panel = event.window as? InlineAreaAnnotatePanel else {
        return event
      }

      if self.phase == .selecting {
        guard event.modifierFlags.contains(.command),
              let hostView = self.magnifierHostViewBoxes[panel.displayID]?.view else {
          return event
        }
        let delta = event.scrollingDeltaY != 0 ? event.scrollingDeltaY : event.deltaY
        guard delta != 0 else { return event }
        hostView.applyScroll(delta: delta, hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas)
        return nil
      }

      guard self.phase == .annotating,
            let contentView = panel.contentView else {
        return event
      }

      let point = contentView.convert(event.locationInWindow, from: nil)
      guard let hitView = contentView.hitTest(point),
            let canvasView = hitView as? DrawingCanvasNSView else {
        return event
      }
      if panel.firstResponder is NSTextView || panel.firstResponder is NSTextField {
        return event
      }

      canvasView.updatePointerLocation(fromWindowPoint: event.locationInWindow)
      let flags = event.modifierFlags
      if flags.contains(.command) {
        return event
      }

      let input = self.state.makeWheelInput(
        deltaX: event.scrollingDeltaX,
        deltaY: event.scrollingDeltaY,
        hasPreciseDeltas: event.hasPreciseScrollingDeltas,
        isMomentum: !event.momentumPhase.isEmpty,
        phaseBegan: event.phase == .began,
        phaseEndedOrCancelled: event.phase == .ended || event.phase == .cancelled,
        isCommandDown: false,
        isOptionDown: flags.contains(.option),
        isShiftDown: flags.contains(.shift)
      )
      switch self.wheelStepper.route(input) {
      case .adjust(let parameter, let steps, let isPreDraw):
        self.state.applyWheelStep(parameter: parameter, steps: steps, isPreDraw: isPreDraw)
        return nil
      case .consumed:
        return nil
      case .zoom, .pan, .passThrough:
        return event
      }
    }
  }

  private func removeMagnifierScrollMonitor() {
    if let magnifierScrollMonitor {
      NSEvent.removeMonitor(magnifierScrollMonitor)
      self.magnifierScrollMonitor = nil
    }
  }

  /// Copies the sampled color from whichever display's magnifier is under the key window.
  /// Falls back to the first key window when the triggering event carries no window (e.g. a
  /// global-monitor event from another app).
  @discardableResult
  private func copyMagnifierColorForKeyWindow(_ event: NSEvent) -> Bool {
    let displayID = (event.window as? InlineAreaAnnotatePanel)?.displayID
      ?? windows.allObjects.compactMap { $0 as? InlineAreaAnnotatePanel }.first(where: \.isKeyWindow)?.displayID
    guard let displayID, let hostView = magnifierHostViewBoxes[displayID]?.view else { return false }
    guard hostView.magnifier.copyColorToClipboard() else { return false }
    if selectionRect == nil {
      let copied = hostView.magnifier.currentFormattedColor ?? ""
      AppToastManager.shared.show(
        message: copied.isEmpty
          ? L10n.ScreenCapture.magnifierColorCopiedFeedback
          : "\(L10n.ScreenCapture.magnifierColorCopiedFeedback) \(copied)",
        style: .success,
        duration: 1.5,
        variant: .compact
      )
      cancel()
    }
    return true
  }

  @discardableResult
  private func toggleMagnifierColorFormatForKeyWindow(_ event: NSEvent) -> Bool {
    let displayID = (event.window as? InlineAreaAnnotatePanel)?.displayID
      ?? windows.allObjects.compactMap { $0 as? InlineAreaAnnotatePanel }.first(where: \.isKeyWindow)?.displayID
    guard let displayID, let hostView = magnifierHostViewBoxes[displayID]?.view else { return false }
    guard hostView.magnifier.toggleColorFormat() else { return false }
    ColorPickerPreferences().copyFormat = hostView.magnifier.colorFormat == .rgb ? .rgb : .hex
    return true
  }

  private func installSelectionMonitorIfNeeded() {
    guard selectionLocalMonitor == nil else { return }
    selectionLocalMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDragged, .leftMouseUp]
    ) { [weak self] event in
      switch event.type {
      case .leftMouseDragged:
        MainActor.assumeIsolated {
          guard let self else { return }
          self.updateSelection(to: self.localDesktopPoint(for: NSEvent.mouseLocation))
        }
        return nil
      case .leftMouseUp:
        MainActor.assumeIsolated {
          guard let self else { return }
          self.endSelection(at: self.localDesktopPoint(for: NSEvent.mouseLocation))
        }
        return nil
      default:
        return event
      }
    }
    selectionGlobalMonitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDragged, .leftMouseUp]
    ) { [weak self] event in
      let eventType = event.type
      let point = NSEvent.mouseLocation
      MainActor.assumeIsolated {
        guard let self, self.phase == .selecting, self.selectionStartPoint != nil else { return }
        switch eventType {
        case .leftMouseDragged:
          self.updateSelection(to: self.localDesktopPoint(for: point))
        case .leftMouseUp:
          self.endSelection(at: self.localDesktopPoint(for: point))
        default:
          break
        }
      }
    }
  }

  private func removeSelectionMonitor() {
    if let selectionLocalMonitor {
      NSEvent.removeMonitor(selectionLocalMonitor)
      self.selectionLocalMonitor = nil
    }
    if let selectionGlobalMonitor {
      NSEvent.removeMonitor(selectionGlobalMonitor)
      self.selectionGlobalMonitor = nil
    }
  }

  private func localDesktopPoint(for screenPoint: CGPoint) -> CGPoint {
    CGPoint(
      x: screenPoint.x - desktopFrame.minX,
      y: desktopFrame.maxY - screenPoint.y
    )
  }

  /// The real system mouse location, in this session's desktop coordinate space. Used to seed
  /// `InlineAreaAnnotateRootView`'s pointer position (`cursorIndicatorPoint` and
  /// `selectionPointerLocation`) on first appearance: SwiftUI's `onContinuousHover` only
  /// reports a position once it observes an actual hover event, which is not guaranteed to
  /// fire immediately for a window that just appeared under an already-stationary pointer —
  /// without seeding, the magnifier/crosshair can stay invisible until the user moves the
  /// mouse.
  var currentDesktopMouseLocation: CGPoint {
    localDesktopPoint(for: NSEvent.mouseLocation)
  }

  func teardownSession(closeWindow: Bool) {
    didComplete = true
    windowSelectionTask?.cancel()
    windowSelectionTask = nil
    smartElementCancellable?.cancel()
    smartElementCancellable = nil
    if autoDetectElementUnderCursor {
      SmartElementQueryService.shared.cancelPendingQueries()
    }
    isMoveModifierActive = false
    selectionPointerLocation = nil
    lastBackdropCropImage = nil
    stopIntelligence()
    removeKeyMonitors()
    removeSelectionMonitor()
    stopPointerTracking()
    frozenSession.invalidate()

    // Restore cursor before closing windows — the inline overlay uses a
    // transparent 1×1 cursor that could persist if window closure does not
    // trigger cursor rect re-evaluation. `showAll()` is a no-op if
    // `beginAnnotating(with:)` already restored it.
    cursorHider.showAll()
    NSCursor.arrow.set()

    if closeWindow {
      for window in windows.allObjects {
        window.close()
      }
    }
  }

  func complete(_ result: CaptureResult, closeWindow: Bool = true) {
    guard !didComplete else { return }
    teardownSession(closeWindow: closeWindow)
    onComplete(result)
  }

  static func imageScale(_ image: NSImage) -> CGFloat {
    guard let rep = image.representations.first as? NSBitmapImageRep,
          image.size.width > 0,
          image.size.height > 0 else { return 1 }
    return max(CGFloat(rep.pixelsWide) / image.size.width, CGFloat(rep.pixelsHigh) / image.size.height, 1)
  }

  private static var preferredOutputScaleFactor: CGFloat {
    // Native density per display; mixed composites promote to the highest native scale.
    1.0
  }

  nonisolated static func matchesCommandSaveShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown else { return false }
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    guard flags.contains(.command),
          !flags.contains(.control),
          !flags.contains(.option) else { return false }
    return event.keyCode == 1 || event.charactersIgnoringModifiers?.lowercased() == "s"
  }

  nonisolated static func matchesCommandCopyShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown else { return false }
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    guard flags.contains(.command),
          !flags.contains(.control),
          !flags.contains(.option),
          !flags.contains(.shift) else { return false }
    return event.keyCode == 8 || event.charactersIgnoringModifiers?.lowercased() == "c"
  }

  nonisolated static func shouldHandleCommandCopyShortcut(
    _ event: NSEvent,
    isLocalEvent: Bool,
    hasTextResponder: Bool,
    hasKeyWindow: Bool
  ) -> Bool {
    matchesCommandCopyShortcut(event) && !hasTextResponder && (isLocalEvent || hasKeyWindow)
  }

  nonisolated static func keyAction(
    for event: NSEvent,
    source: InlineAreaKeyEventSource,
    phase: InlineAreaAnnotatePhase,
    hasTextResponder: Bool,
    hasKeyWindow: Bool
  ) -> InlineAreaKeyAction {
    guard phase == .annotating else {
      if matchesCancelShortcut(event) {
        return .cancel
      }
      if matchesMagnifierToggleFormatShortcut(event) {
        return .toggleMagnifierColorFormat
      }
      return matchesMagnifierCopyColorShortcut(event) ? .copyMagnifierColor : .passThrough
    }

    if matchesCommandSaveShortcut(event) {
      return .finish
    }

    let activeLocalTextResponder = hasTextResponder && hasKeyWindow && source == .local

    if !activeLocalTextResponder, matchesCommandPinShortcut(event) {
      return .finishAndPin
    }

    if activeLocalTextResponder {
      return matchesMoveModifierKey(event) ? .resetMoveModifierAndPassThrough : .passThrough
    }

    if shouldHandleCommandCopyShortcut(
      event,
      isLocalEvent: source == .local,
      hasTextResponder: hasTextResponder,
      hasKeyWindow: hasKeyWindow
    ) {
      return .copyCurrentImage
    }

    if !activeLocalTextResponder, matchesCopyWithoutHistoryShortcut(event) {
      return .copyCurrentImageWithoutHistory
    }

    if !activeLocalTextResponder, matchesFitSelectionShortcut(event) {
      return .fitSelectionToContent
    }

    if matchesMoveModifierKey(event) {
      return .setMoveModifierActive(event.type == .keyDown)
    }

    if matchesFinishShortcut(event) {
      return .finish
    }

    if matchesCancelShortcut(event) {
      return .cancel
    }

    return .passThrough
  }

  nonisolated static func matchesFinishShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown else { return false }
    return event.keyCode == 36 || event.keyCode == 76
  }

  nonisolated static func matchesCancelShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown else { return false }
    return event.keyCode == 53
  }

  /// ⌥⇧⌘C copies the current annotated selection as concealed/transient without saving history.
  nonisolated static func matchesCopyWithoutHistoryShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown else { return false }
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    guard flags.contains(.command),
          flags.contains(.shift),
          flags.contains(.option),
          !flags.contains(.control) else { return false }
    return event.keyCode == 8 || event.charactersIgnoringModifiers?.lowercased() == "c"
  }

  /// Plain "B" (no modifiers) fits the selection inward to sharp content edges, or restores it.
  nonisolated static func matchesFitSelectionShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown, event.keyCode == 11 else { return false } // kVK_ANSI_B
    return event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
  }

  /// Plain "C" (no modifiers), matching `AreaSelectionOverlayView.copyMagnifierColorIfActive`.
  nonisolated static func matchesMagnifierCopyColorShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown, event.keyCode == 8 else { return false } // kVK_ANSI_C
    return event.modifierFlags.intersection([.command, .option, .control]).isEmpty
  }

  /// Plain "X" (no modifiers), toggling RGB / HEX in the magnifier HUD.
  nonisolated static func matchesMagnifierToggleFormatShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown, event.keyCode == 7 else { return false } // kVK_ANSI_X
    return event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
  }

  /// ⌘T pins the annotated selection directly to the desktop (PixPin / Snipaste muscle memory).
  nonisolated static func matchesCommandPinShortcut(_ event: NSEvent) -> Bool {
    guard event.type == .keyDown, event.keyCode == 17 else { return false } // kVK_ANSI_T
    return event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command]
  }

  nonisolated static func matchesMoveModifierKey(_ event: NSEvent) -> Bool {
    event.keyCode == 49 && (event.type == .keyDown || event.type == .keyUp)
  }

  nonisolated static func desktopFrame(for screenFrames: [CGRect]) -> CGRect {
    screenFrames.reduce(CGRect.null) { partialResult, frame in
      partialResult.union(frame)
    }
  }

  nonisolated static func localFrame(for screenFrame: CGRect, in desktopFrame: CGRect) -> CGRect {
    CGRect(
      x: screenFrame.minX - desktopFrame.minX,
      y: desktopFrame.maxY - screenFrame.maxY,
      width: screenFrame.width,
      height: screenFrame.height
    )
  }

  nonisolated static func screenRect(for localRect: CGRect, in desktopFrame: CGRect) -> CGRect {
    CGRect(
      x: desktopFrame.minX + localRect.minX,
      y: desktopFrame.maxY - localRect.maxY,
      width: localRect.width,
      height: localRect.height
    )
  }

  nonisolated static func localRect(for screenRect: CGRect, in desktopFrame: CGRect) -> CGRect {
    CGRect(
      x: screenRect.minX - desktopFrame.minX,
      y: desktopFrame.maxY - screenRect.maxY,
      width: screenRect.width,
      height: screenRect.height
    )
  }

  nonisolated static func shouldRenderAnnotateSurface(
    displayLocalFrame: CGRect,
    selectionDesktopRect: CGRect
  ) -> Bool {
    displayLocalFrame.intersects(selectionDesktopRect)
  }

  nonisolated static func shouldRenderResizeHandles(
    displayLocalFrame: CGRect,
    selectionDesktopRect: CGRect,
    handleMargin: CGFloat = 24
  ) -> Bool {
    displayLocalFrame.insetBy(dx: -handleMargin, dy: -handleMargin).intersects(selectionDesktopRect)
  }

  nonisolated static func displayIDsIntersecting(
    _ screenRect: CGRect,
    screenFramesByDisplayID: [CGDirectDisplayID: CGRect]
  ) -> Set<CGDirectDisplayID> {
    Set(screenFramesByDisplayID.compactMap { displayID, frame in
      frame.intersects(screenRect) ? displayID : nil
    })
  }

  nonisolated static func primaryDisplayID(
    for screenRect: CGRect,
    screenFramesByDisplayID: [CGDirectDisplayID: CGRect],
    fallback: CGDirectDisplayID?
  ) -> CGDirectDisplayID? {
    let bestMatch = screenFramesByDisplayID
      .compactMap { displayID, frame -> (displayID: CGDirectDisplayID, area: CGFloat)? in
        let intersection = frame.intersection(screenRect)
        guard !intersection.isEmpty else { return nil }
        return (displayID, intersection.width * intersection.height)
      }
      .max { $0.area < $1.area }

    return bestMatch?.displayID ?? fallback
  }
}

//
//  InlineAreaAnnotateWindow.swift
//  Rockshot
//
//  Per-display overlays for selecting and annotating a screenshot region.
//
//  [INPUT]: 依赖 AnnotateState（与编辑器共用的标注状态与 quickProperties 绑定）、InlineAreaAnnotateSession、
//           InlineAnnotateToolbarLayout、InlineAreaUnifiedFloatingBar、InlineAreaSelectionResizeOverlay、
//           AnnotateTextFontMenu、BlurStyleGlyphView、BlurOverflowMenuButton 与 ChatPrivacyGlyphView
//  [OUTPUT]: 提供 InlineAreaAnnotateCoordinator（含屏幕/Space/内存压力淘汰的暖面板复用池）、基于原生 CALayer 底图的选区容器与选区内标注面板（含单行悬浮胶囊控制条、属性条、AI 停靠区及避让碰撞几何）
//  [POS]: 截图选区内直接标注的界面层。全屏冻结底图由 AppKit 原生 CALayer 直接承载，避免 SwiftUI _SwiftUIProxyImage 同步主线程 CPU 色域转换；属性条与编辑器浮动检查器读同一组 state 绑定，行为一致。
//         单行悬浮工具条默认位于选区下方（annotateInlineToolbarSide），集成标注工具、同区录视频/GIF、贴图、长截图、OCR、翻译、美化编辑器入口与复制/完成按钮
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit
import Darwin
import IOSurface
import QuartzCore
import SwiftUI

@MainActor
final class InlineAreaAnnotateCoordinator {
  static let shared = InlineAreaAnnotateCoordinator()
  private var activeWindows: [InlineAreaAnnotatePanel] = []
  private var windowPool: [CGDirectDisplayID: InlineAreaAnnotatePanel] = [:]
  private var idlePoolTrimTask: Task<Void, Never>?
  private var idlePoolRebuildTask: Task<Void, Never>?
  private var screenChangeObserver: NSObjectProtocol?
  private var spaceChurnObservers: [NSObjectProtocol] = []
  private var previouslyActiveApplication: NSRunningApplication?

  private init() {
    screenChangeObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.handleScreenParametersChanged()
      }
    }

    let workspaceCenter = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didWakeNotification] {
      let observer = workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.scheduleIdlePoolEviction()
        }
      }
      spaceChurnObservers.append(observer)
    }
  }

  var isActive: Bool {
    !activeWindows.isEmpty
  }

  func cancelActiveSession() {
    guard isActive else { return }
    closeActiveWindows()
  }

  /// Releases idle pooled panels and their WindowServer backing stores. Safe no-op while a session is active.
  func trimIdleWindowPool() {
    guard !isActive, !windowPool.isEmpty else { return }
    idlePoolTrimTask?.cancel()
    idlePoolTrimTask = nil
    idlePoolRebuildTask?.cancel()
    idlePoolRebuildTask = nil
    for (_, panel) in windowPool {
      panel.closeForTeardown()
    }
    windowPool.removeAll()
    malloc_zone_pressure_relief(nil, 0)
  }

  private func scheduleIdlePoolTrim() {
    guard !DatabaseManager.isRunningUnderXCTest else { return }
    idlePoolTrimTask?.cancel()
    idlePoolTrimTask = Task { @MainActor [weak self] in
      do {
        try await Task.sleep(for: .seconds(45))
      } catch {
        return
      }
      guard let self, !self.isActive else { return }
      self.trimIdleWindowPool()
    }
  }

  private func scheduleIdlePoolEviction() {
    guard !windowPool.isEmpty else { return }
    idlePoolRebuildTask?.cancel()
    idlePoolRebuildTask = Task { @MainActor [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(500))
      } catch {
        return
      }
      guard let self, !self.isActive else { return }
      self.trimIdleWindowPool()
    }
  }

  private func handleScreenParametersChanged() {
    if !isActive {
      trimIdleWindowPool()
      return
    }
    let currentDisplayIDs = Set(NSScreen.screens.compactMap(\.displayID))
    if activeWindows.contains(where: { !currentDisplayIDs.contains($0.displayID) }) {
      cancelActiveSession()
      trimIdleWindowPool()
      return
    }
    for displayID in Set(windowPool.keys).subtracting(currentDisplayIDs) {
      guard let panel = windowPool[displayID],
            !activeWindows.contains(where: { $0 === panel }) else { continue }
      panel.closeForTeardown()
      windowPool.removeValue(forKey: displayID)
    }
  }

  func start(
    screens: [NSScreen],
    primaryDisplayID: CGDirectDisplayID,
    backdrops: [CGDirectDisplayID: AreaSelectionBackdrop],
    frozenSession: FrozenAreaCaptureSession,
    saveDirectory: URL,
    outputFormat: ImageFormat,
    context: CaptureContext = .empty,
    prefetchedContentTask: ShareableContentPrefetchTask? = nil,
    initialWindowSnapshot: WindowSelectionSnapshot? = nil,
    excludeOwnApplication: Bool = false,
    onStartScrollingCapture: ((CGRect) -> Void)? = nil,
    onStartRecording: ((CGRect, RecordingOutputMode, Bool) -> Void)? = nil,
    onComplete: @escaping (CaptureResult) -> Void
  ) {
    let startTimestamp = CFAbsoluteTimeGetCurrent()
    closeActiveWindows()
    idlePoolTrimTask?.cancel()
    idlePoolTrimTask = nil
    idlePoolRebuildTask?.cancel()
    idlePoolRebuildTask = nil
    let availableScreens = screens.filter { screen in
      guard let displayID = screen.displayID else { return false }
      return backdrops[displayID] != nil
    }
    guard !availableScreens.isEmpty else {
      onComplete(.failure(.noDisplayFound))
      return
    }

    previouslyActiveApplication = NSWorkspace.shared.frontmostApplication
    NSApp.activate(ignoringOtherApps: true)

    let wrappedOnComplete: (CaptureResult) -> Void = { [weak self] result in
      guard let self else {
        onComplete(result)
        return
      }
      self.previouslyActiveApplication?.activate(options: [])
      self.previouslyActiveApplication = nil
      onComplete(result)
    }

    let wrappedOnStartScrollingCapture: ((CGRect) -> Void)? = onStartScrollingCapture.map { handler in
      { [weak self] rect in
        guard let self else {
          handler(rect)
          return
        }
        self.previouslyActiveApplication?.activate(options: [])
        self.previouslyActiveApplication = nil
        handler(rect)
      }
    }

    let wrappedOnStartRecording: ((CGRect, RecordingOutputMode, Bool) -> Void)? = onStartRecording.map { handler in
      { [weak self] rect, outputMode, autoStart in
        guard let self else {
          handler(rect, outputMode, autoStart)
          return
        }
        self.previouslyActiveApplication?.activate(options: [])
        self.previouslyActiveApplication = nil
        handler(rect, outputMode, autoStart)
      }
    }

    let desktopFrame = InlineAreaAnnotateSession.desktopFrame(for: availableScreens.map(\.frame))
    let rawDisplays = availableScreens.compactMap { screen -> InlineAreaAnnotateDisplay? in
      guard let displayID = screen.displayID,
            let backdrop = backdrops[displayID] else { return nil }
      return InlineAreaAnnotateDisplay(
        displayID: displayID,
        screenFrame: screen.frame,
        localFrame: InlineAreaAnnotateSession.localFrame(for: screen.frame, in: desktopFrame),
        controlInsets: InlineAreaControlInsets(screen: screen),
        backdropCGImage: backdrop.image,
        backdropSurface: backdrop.surface,
        backdropScaleFactor: backdrop.scaleFactor
      )
    }
    // Present the primary display first so the pointer's screen paints and becomes key immediately.
    let displays = rawDisplays.sorted { lhs, rhs in
      (lhs.displayID == primaryDisplayID) && (rhs.displayID != primaryDisplayID)
    }
    guard !displays.isEmpty else {
      wrappedOnComplete(.failure(.noDisplayFound))
      return
    }

    let session = InlineAreaAnnotateSession(
      primaryDisplayID: primaryDisplayID,
      desktopFrame: desktopFrame,
      displays: displays,
      frozenSession: frozenSession,
      saveDirectory: saveDirectory,
      outputFormat: outputFormat,
      context: context,
      prefetchedContentTask: prefetchedContentTask,
      initialWindowSnapshot: initialWindowSnapshot,
      excludeOwnApplication: excludeOwnApplication,
      onStartScrollingCapture: wrappedOnStartScrollingCapture,
      onStartRecording: wrappedOnStartRecording,
      onComplete: wrappedOnComplete
    )

    var reusedCount = 0
    let windows = displays.map { display -> InlineAreaAnnotatePanel in
      if let pooled = windowPool[display.displayID] {
        reusedCount += 1
        pooled.isPooled = true
        pooled.configure(display: display, session: session)
        return pooled
      }
      let panel = InlineAreaAnnotatePanel(display: display, session: session, pooled: true)
      windowPool[display.displayID] = panel
      return panel
    }
    activeWindows = windows

    for window in windows {
      window.onClose = { [weak self, weak window] in
        guard let self, let window else { return }
        self.activeWindows.removeAll { $0 === window }
        if self.activeWindows.isEmpty {
          self.scheduleIdlePoolTrim()
        }
      }
      session.attach(window: window)
      window.orderFrontRegardless()
      if window.displayID == primaryDisplayID {
        window.makeKey()
      }
    }
    if !windows.contains(where: { $0.displayID == primaryDisplayID }) {
      windows.first?.makeKey()
    }
    let durationMs = Int((CFAbsoluteTimeGetCurrent() - startTimestamp) * 1000)
    DiagnosticLogger.shared.log(
      .info,
      .capture,
      "Inline area annotate overlay activated",
      context: [
        "displayCount": "\(windows.count)",
        "reusedPanels": "\(reusedCount)",
        "duration_ms": "\(durationMs)",
      ]
    )
  }

  private func closeActiveWindows() {
    let windows = activeWindows
    activeWindows.removeAll()
    for window in windows {
      window.close()
    }
    previouslyActiveApplication?.activate(options: [])
    previouslyActiveApplication = nil
  }
}

final class InlineAreaAnnotatePanel: NSPanel {
  var onClose: (() -> Void)?
  let displayID: CGDirectDisplayID
  var isPooled: Bool

  private weak var session: InlineAreaAnnotateSession?
  private var didNotifyClose = false
  private let containerView: InlineAreaBackdropContainerView

  var hasBackdropContents: Bool {
    containerView.hasBackdropContents
  }

  init(display: InlineAreaAnnotateDisplay, session: InlineAreaAnnotateSession, pooled: Bool = false) {
    displayID = display.displayID
    self.isPooled = pooled
    self.session = session
    self.containerView = InlineAreaBackdropContainerView(
      frame: CGRect(origin: .zero, size: display.screenFrame.size)
    )
    super.init(
      contentRect: display.screenFrame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )

    isFloatingPanel = true
    isOpaque = false
    backgroundColor = .clear
    CaptureChromeWindowRegistry.configure(self, role: .captureOverlay)
    level = .screenSaver
    ignoresMouseEvents = false
    acceptsMouseMovedEvents = true
    isReleasedWhenClosed = false
    hasShadow = false
    hidesOnDeactivate = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    animationBehavior = .none
    becomesKeyOnlyIfNeeded = true

    isMovable = false
    isMovableByWindowBackground = false
    contentView = containerView
    configure(display: display, session: session)
  }

  func configure(display: InlineAreaAnnotateDisplay, session: InlineAreaAnnotateSession) {
    self.session = session
    self.didNotifyClose = false

    if frame != display.screenFrame {
      setFrame(display.screenFrame, display: false)
    } else {
      minSize = display.screenFrame.size
      maxSize = display.screenFrame.size
    }
    level = .screenSaver
    if let nsAppearance = ThemeManager.shared.nsAppearance {
      appearance = nsAppearance
    } else {
      let isDark = ThemeManager.shared.systemAppearance == .dark
      appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    containerView.applyBackdrop(
      display.backdropCGImage,
      surface: display.backdropSurface,
      scaleFactor: display.backdropScaleFactor
    )
    let rootView = InlineAreaAnnotateRootView(
      session: session,
      display: display
    )
    .preferredColorScheme(ThemeManager.shared.systemAppearance)
    containerView.updateRootView(rootView, session: session)
  }

  override var canBecomeKey: Bool {
    true
  }

  override var canBecomeMain: Bool {
    false
  }

  override func setFrame(_ frameRect: NSRect, display displayFlag: Bool) {
    self.minSize = frameRect.size
    self.maxSize = frameRect.size
    super.setFrame(frameRect, display: displayFlag)
  }

  override func keyDown(with event: NSEvent) {
    if session?.handleKeyEvent(event) == true { return }
    super.keyDown(with: event)
  }

  override func keyUp(with event: NSEvent) {
    if session?.handleKeyEvent(event) == true { return }
    super.keyUp(with: event)
  }

  override func close() {
    let activeSession = session
    let closeCallback = onClose
    session = nil
    onClose = nil
    containerView.clearBackdrop()
    containerView.clearRootView()

    if isPooled {
      orderOut(nil)
    } else {
      super.close()
    }

    guard !didNotifyClose else { return }
    didNotifyClose = true
    activeSession?.windowDidClose()
    closeCallback?()
  }

  func closeForTeardown() {
    isPooled = false
    session = nil
    onClose = nil
    containerView.clearBackdrop()
    containerView.clearRootView()
    super.close()
  }
}

private final class InlineAreaBackdropContainerView: NSView {
  private static let disabledLayerActions: [String: CAAction] = [
    "bounds": NSNull(),
    "position": NSNull(),
    "frame": NSNull(),
    "contents": NSNull(),
    "contentsScale": NSNull(),
    "hidden": NSNull(),
    "backgroundColor": NSNull(),
  ]

  private let backdropView: NSView
  private let backdropLayer: CALayer
  private let hostingView: InlineAreaHostingView

  var hasBackdropContents: Bool {
    backdropLayer.contents != nil
  }

  override init(frame frameRect: NSRect) {
    let localBounds = CGRect(origin: .zero, size: frameRect.size)
    let backdropView = NSView(frame: localBounds)
    backdropView.wantsLayer = true
    backdropView.autoresizingMask = [.width, .height]

    let backdropLayer = CALayer()
    backdropLayer.frame = localBounds
    backdropLayer.contentsGravity = .resize
    backdropLayer.actions = Self.disabledLayerActions
    backdropLayer.isOpaque = true
    backdropLayer.backgroundColor = NSColor.black.cgColor
    backdropLayer.isHidden = true
    backdropView.layer?.addSublayer(backdropLayer)

    let hostingView = InlineAreaHostingView(rootView: AnyView(EmptyView()))
    hostingView.frame = localBounds
    hostingView.autoresizingMask = [.width, .height]

    self.backdropView = backdropView
    self.backdropLayer = backdropLayer
    self.hostingView = hostingView
    super.init(frame: frameRect)
    autoresizesSubviews = true
    addSubview(backdropView)
    addSubview(hostingView)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
    true
  }

  override func layout() {
    super.layout()
    backdropView.frame = bounds
    hostingView.frame = bounds
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    backdropLayer.frame = backdropView.bounds
    CATransaction.commit()
  }

  func applyBackdrop(_ image: CGImage, surface: IOSurface?, scaleFactor: CGFloat) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    backdropLayer.frame = backdropView.bounds
    backdropLayer.contentsScale = max(scaleFactor, 1.0)
    backdropLayer.contents = surface ?? image
    backdropLayer.isHidden = false
    CATransaction.commit()
  }

  func clearBackdrop() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    backdropLayer.contents = nil
    backdropLayer.contentsScale = 1.0
    backdropLayer.isHidden = true
    CATransaction.commit()
  }

  func updateRootView<Content: View>(_ rootView: Content, session: InlineAreaAnnotateSession) {
    hostingView.session = session
    hostingView.resetForwardedMouseTarget()
    hostingView.rootView = AnyView(rootView)
  }

  func clearRootView() {
    hostingView.session = nil
    hostingView.resetForwardedMouseTarget()
    hostingView.rootView = AnyView(EmptyView())
  }
}

final class InlineAreaHostingView: NSHostingView<AnyView> {
  weak var session: InlineAreaAnnotateSession?
  private weak var forwardedMouseTarget: NSView?

  convenience init<Content: View>(rootView: Content) {
    self.init(rootView: AnyView(rootView))
  }

  required init(rootView: AnyView) {
    super.init(rootView: rootView)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func resetForwardedMouseTarget() {
    forwardedMouseTarget = nil
  }

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
    true
  }

  override func mouseDown(with event: NSEvent) {
    forwardedMouseTarget = nil
    // When click #1 transitions from `.selecting` to `.annotating`, AppKit caches this
    // hosting view as the multi-click recipient (`_lastLeftHit`) and sends the immediately
    // following double/triple click here instead of hit-testing the newly mounted annotating
    // subviews. Re-hit-test and forward directly so immediate double-click confirm works.
    if session?.phase == .annotating, event.clickCount >= 2 {
      layoutSubtreeIfNeeded()
      let pointInSuperview = superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
      if let target = hitTest(pointInSuperview), target !== self {
        forwardedMouseTarget = target
        target.mouseDown(with: event)
        return
      }
    }
    super.mouseDown(with: event)
  }

  override func mouseDragged(with event: NSEvent) {
    if let target = forwardedMouseTarget {
      target.mouseDragged(with: event)
      return
    }
    super.mouseDragged(with: event)
  }

  override func mouseUp(with event: NSEvent) {
    if let target = forwardedMouseTarget {
      forwardedMouseTarget = nil
      target.mouseUp(with: event)
      return
    }
    super.mouseUp(with: event)
  }
}

private struct InlineAreaAnnotateRootView: View {
  @ObservedObject var session: InlineAreaAnnotateSession
  let display: InlineAreaAnnotateDisplay

  @State private var movingStartRect: CGRect?
  @State private var movingPreviewRect: CGRect?
  @State private var resizePreviewRect: CGRect?
  @State private var activeResizeHandle: InlineAreaResizeHandle?
  @State private var cursorIndicatorPoint: CGPoint?
  @State private var isHidingNativeCursorForMoveIndicator = false
  @State private var propertiesContentWidth: CGFloat = 0
  @State private var intelligenceDockWidth: CGFloat = 0
  /// Viewport point where a gesture began on a hovered window, while it's still ambiguous
  /// whether this will resolve as a click (select the window) or a drag (manual region
  /// selection) — mirrors plain area screenshot's `pendingWindowDetectionStartPoint`.
  @State private var pendingWindowSelectionStart: CGPoint?
  @AppStorage(PreferencesKeys.annotateInlineToolbarSide)
  private var preferredToolbarSide = InlineAreaVerticalSide.below
  @AppStorage(PreferencesKeys.annotateInlineToolbarLayout)
  private var toolbarLayout = InlineAnnotateToolbarLayout.default
  @AppStorage(PreferencesKeys.screenshotShowShortcutTips)
  private var showShortcutTips = true
  private let windowDetectionDragThreshold: CGFloat = 4.0

  var body: some View {
    GeometryReader { geometry in
      // The finer-grained AX element highlight (a button, a popup, an element inside a browser
      // page) takes priority over the whole-window highlight when both are present.
      let hoveredHighlightScreenRect = session.hoveredSmartElementRect ?? session.hoveredWindowCandidate?.target.frame
      let hoveredWindowDesktopRect = hoveredHighlightScreenRect.map {
        InlineAreaAnnotateSession.localFrame(for: $0, in: session.desktopFrame)
      }
      let desktopRect = resizePreviewRect ?? movingPreviewRect ?? session.selectionRect ?? hoveredWindowDesktopRect
      let viewportRect = desktopRect.map(rectInViewport)
      let isSelectionPreviewing = resizePreviewRect != nil || movingPreviewRect != nil
      let showsCursorIndicator = movingPreviewRect != nil
      // Pointer position for the drawn crosshair / magnifier during `.selecting`. Prefer the
      // session-published desktop point, which the drag local monitor keeps fresh while it
      // consumes `.leftMouseDragged` (starving the SwiftUI gesture that feeds
      // `cursorIndicatorPoint`) — otherwise this chrome freezes at the drag-start point.
      // Gated to this display's bounds: each per-display panel only renders the pointer
      // chrome while the pointer is actually on that display.
      let viewportBounds = CGRect(origin: .zero, size: display.localFrame.size)
      let selectingPointerPoint = (session.selectionPointerLocation.map(viewportPoint(for:)) ?? cursorIndicatorPoint)
        .flatMap { viewportBounds.contains($0) ? $0 : nil }

      ZStack(alignment: .topLeading) {
        selectionDimLayer(size: geometry.size, rect: viewportRect)

        if let desktopRect, let viewportRect {
          if session.phase == .annotating {
            if InlineAreaAnnotateSession.shouldRenderAnnotateSurface(
              displayLocalFrame: display.localFrame,
              selectionDesktopRect: desktopRect
            ) {
              annotateSurface(
                rect: viewportRect,
                usesBackdropPreview: isSelectionPreviewing,
                hostsTextEditor: session.textEditorDisplayID(for: desktopRect) == display.displayID
              )
            }
            if !session.isIntelligenceBusy,
               InlineAreaAnnotateSession.shouldRenderResizeHandles(
                 displayLocalFrame: display.localFrame,
                 selectionDesktopRect: desktopRect
               ) {
              resizeHandles(
                rect: viewportRect,
                desktopRect: desktopRect,
                containerSize: geometry.size
              )
            }
            if session.controlDisplayID(for: desktopRect) == display.displayID {
              controls(rect: viewportRect, desktopRect: desktopRect, containerSize: geometry.size)
            }
          } else if InlineAreaAnnotateSession.shouldRenderResizeHandles(
            displayLocalFrame: display.localFrame,
            selectionDesktopRect: desktopRect,
            handleMargin: 8
          ) {
            selectionBorder(rect: viewportRect)
          }
        }

        if showsCursorIndicator, let cursorIndicatorPoint {
          InlineAreaCursorIndicator(point: cursorIndicatorPoint)
        }

        if session.phase == .selecting {
          InlineAreaMagnifierOverlay(
            backdropImage: display.backdropCGImage,
            backdropSurface: display.backdropSurface,
            point: selectingPointerPoint.map { appKitLocalPoint(fromViewportPoint: $0) },
            hostSize: display.localFrame.size,
            showsByDefault: session.showsMagnifierByDefault,
            showsColorPanel: session.showsMagnifierColorPanel,
            size: session.magnifierSize,
            onHostViewReady: { hostView in
              session.registerMagnifierHostView(hostView, for: display.displayID)
            }
          )
          // `display.localFrame.size`, not `geometry.size` — the latter isn't reliably
          // settled on the first frame this view appears (see `appKitLocalPoint`), and this
          // display's true size is already known without needing SwiftUI to measure it.
          .frame(width: display.localFrame.width, height: display.localFrame.height)
          .allowsHitTesting(false)
          // The real system cursor is hidden for the whole `.selecting` phase
          // (`InlineAreaAnnotateSession.cursorHider`). The replacement crosshair is drawn by
          // `InlineAreaMagnifierHostView` as a CALayer (`crosshairProxyLayer`), in the same
          // update as the coordinate bubble — not as a SwiftUI view here.
        }

        shortcutTipsOverlay(
          viewportRect: viewportRect,
          desktopRect: desktopRect,
          selectingPointerPoint: selectingPointerPoint,
          isSelectionPreviewing: isSelectionPreviewing,
          containerSize: geometry.size
        )
      }
      .contentShape(Rectangle())
      .coordinateSpace(name: InlineAreaCoordinateSpace.root)
      .onContinuousHover(coordinateSpace: .named(InlineAreaCoordinateSpace.root)) { phase in
        switch phase {
        case let .active(location):
          cursorIndicatorPoint = location
          if session.phase == .selecting {
            session.recordHoverEvent()
            session.selectionPointerLocation = desktopPoint(for: location)
          }
          updateNativeCursorForIndicator(showsCursorIndicator)
          if session.phase == .selecting {
            session.updateHoveredWindow(atScreenPoint: screenPoint(fromDesktopPoint: desktopPoint(for: location)))
          }
        case .ended:
          cursorIndicatorPoint = nil
          InlineAreaNativeCursor.restoreArrow()
          session.handleHoverEnded(onDisplay: display.displayID)
        }
      }
      .inlineAreaSelectionGesture(selectionGesture, isEnabled: session.phase == .selecting)
    }
    .ignoresSafeArea()
    .environment(\.usesNonActivatingHoverTracking, true)
    // One host per session: Apple's translation task must not run once per display.
    .modifier(InlineAreaTranslationHost(
      state: session.state,
      isEnabled: session.displays.first?.displayID == display.displayID
    ))
    .onAppear {
      guard session.phase == .selecting, cursorIndicatorPoint == nil else { return }
      // `onContinuousHover` only reports a position once AppKit delivers an actual hover
      // event, which isn't guaranteed to happen immediately for a window that just appeared
      // under an already-stationary pointer — without this, the magnifier/drawn crosshair can
      // stay invisible until the user moves the mouse. Seed it from the real system location
      // instead, same as a real hover would report.
      let candidate = viewportPoint(for: session.currentDesktopMouseLocation)
      let inBounds = (0 ... display.localFrame.width).contains(candidate.x)
        && (0 ... display.localFrame.height).contains(candidate.y)
      if inBounds {
        cursorIndicatorPoint = candidate
        session.selectionPointerLocation = desktopPoint(for: candidate)
        session.updateHoveredWindow(atScreenPoint: screenPoint(fromDesktopPoint: session.currentDesktopMouseLocation))
      }
    }
  }

  private var selectionGesture: some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .named(InlineAreaCoordinateSpace.root))
      .onChanged { value in
        guard session.phase == .selecting else { return }

        if pendingWindowSelectionStart == nil, session.selectionRect == nil {
          if session.hoveredWindowCandidate == nil, session.hoveredSmartElementRect == nil {
            session.updateHoveredWindow(
              atScreenPoint: screenPoint(fromDesktopPoint: desktopPoint(for: value.startLocation))
            )
          }
          if session.hoveredWindowCandidate != nil || session.hoveredSmartElementRect != nil {
            // Don't commit to a manual drag yet — the gesture might resolve as a click on the
            // hovered window/element instead; crossing the threshold below promotes it to a real drag.
            pendingWindowSelectionStart = value.startLocation
          }
        }

        if let pendingStart = pendingWindowSelectionStart {
          let distance = hypot(value.location.x - pendingStart.x, value.location.y - pendingStart.y)
          guard distance >= windowDetectionDragThreshold else {
            // Still within the click/drag ambiguity window — keep tracking whatever window is
            // under the (still not-yet-a-drag) pointer.
            cursorIndicatorPoint = value.location
            session.updateHoveredWindow(atScreenPoint: screenPoint(fromDesktopPoint: desktopPoint(for: value.location)))
            return
          }
          // Crossed the threshold: this is a drag, not a click. Replay it as a manual selection
          // starting from the original point so the drawn rect matches what was dragged.
          pendingWindowSelectionStart = nil
          session.hoveredWindowCandidate = nil
          session.hoveredSmartElementRect = nil
          cursorIndicatorPoint = value.location
          updateNativeCursorForIndicator(true)
          session.beginSelection(at: desktopPoint(for: pendingStart))
          session.updateSelection(to: desktopPoint(for: value.location))
          return
        }

        let currentLocation = desktopPoint(for: value.location)
        cursorIndicatorPoint = value.location
        updateNativeCursorForIndicator(true)
        session.beginSelection(at: desktopPoint(for: value.startLocation))
        session.updateSelection(to: currentLocation)
      }
      .onEnded { value in
        guard session.phase == .selecting else { return }

        if pendingWindowSelectionStart != nil {
          // Released before crossing the drag threshold: treat it as a click on the hovered
          // window (or, if a finer element was detected, that element) rather than an (empty,
          // sub-threshold) manual region.
          pendingWindowSelectionStart = nil
          if let smartElementRect = session.hoveredSmartElementRect {
            session.selectElement(atScreenRect: smartElementRect)
          } else if let candidate = session.hoveredWindowCandidate {
            session.selectWindow(candidate)
          }
          cursorIndicatorPoint = nil
          InlineAreaNativeCursor.restoreArrow()
          return
        }

        session.endSelection(at: desktopPoint(for: value.location))
        cursorIndicatorPoint = nil
        InlineAreaNativeCursor.restoreArrow()
      }
  }

  private func rectInViewport(_ desktopRect: CGRect) -> CGRect {
    desktopRect.offsetBy(dx: -display.localFrame.minX, dy: -display.localFrame.minY)
  }

  private func desktopPoint(for viewportPoint: CGPoint) -> CGPoint {
    CGPoint(
      x: viewportPoint.x + display.localFrame.minX,
      y: viewportPoint.y + display.localFrame.minY
    )
  }

  /// Inverse of `desktopPoint(for:)` — converts the session-published desktop point into
  /// this display's viewport space for the selection chrome in `body` (crosshair proxy,
  /// magnifier), and seeds the initial pointer position in `.onAppear`.
  private func viewportPoint(for desktopPoint: CGPoint) -> CGPoint {
    CGPoint(
      x: desktopPoint.x - display.localFrame.minX,
      y: desktopPoint.y - display.localFrame.minY
    )
  }

  /// Inverse of `InlineAreaAnnotateSession.localDesktopPoint(for:)` — converts this session's
  /// desktop coordinate space back to real AppKit global screen coordinates, the space
  /// `WindowCaptureTarget.frame` (and so `WindowSelectionSnapshot.hitTest(at:)`) uses.
  private func screenPoint(fromDesktopPoint point: CGPoint) -> CGPoint {
    CGPoint(x: point.x + session.desktopFrame.minX, y: session.desktopFrame.maxY - point.y)
  }

  /// `AreaSelectionMagnifier` expects AppKit-convention points (bottom-left origin, matching
  /// the `NSView` it was built for); SwiftUI's viewport coordinate space is top-left origin.
  /// Flips against `display.localFrame.height` — the display's actual, already-known size —
  /// rather than a `GeometryReader` measurement, which isn't reliably settled on the very
  /// first frame this view appears and previously produced a wrong (bottom-left-of-screen)
  /// position for the magnifier until the first real pointer move corrected it.
  private func appKitLocalPoint(fromViewportPoint point: CGPoint) -> CGPoint {
    CGPoint(x: point.x, y: display.localFrame.height - point.y)
  }

  private func selectionDimLayer(size: CGSize, rect: CGRect?) -> some View {
    InlineAreaDimCutoutShape(cutoutRect: rect)
      .fill(Color.black.opacity(0.42), style: FillStyle(eoFill: true))
      .frame(width: size.width, height: size.height)
  }

  private func annotateSurface(rect: CGRect, usesBackdropPreview: Bool, hostsTextEditor: Bool) -> some View {
    let imageSize = session.state.sourceImage?.size ?? rect.size
    let displayScale = max(rect.width / max(imageSize.width, 1), 0.0001)

    return ZStack {
      if !usesBackdropPreview,
         session.showsEffectiveSourceImageOverlay,
         let image = session.state.effectiveSourceImage,
         let cgImage = AnnotateExporter.bestCGImage(from: image) {
        InlineAreaCGImageOverlayView(
          image: cgImage,
          scaleFactor: InlineAreaAnnotateSession.imageScale(image)
        )
        .frame(width: rect.width, height: rect.height)
        .allowsHitTesting(false)
      }

      CanvasDrawingView(
        state: session.state,
        displayScale: displayScale,
        canvasBounds: CGRect(origin: .zero, size: imageSize),
        acceptsFirstMouse: true
      )
      .frame(width: rect.width, height: rect.height)

      if hostsTextEditor, session.state.editingTextAnnotationId != nil {
        TextEditOverlay(
          state: session.state,
          scale: displayScale,
          canvasBounds: CGRect(origin: .zero, size: imageSize)
        )
        .frame(width: rect.width, height: rect.height)
        .clipped()
      }

      // Translate Area marquee while picking the area to translate.
      if session.state.isTranslateAreaSelecting {
        AnnotateTranslateAreaSelectionView(
          state: session.state,
          scale: displayScale,
          canvasBounds: CGRect(origin: .zero, size: imageSize)
        )
        .frame(width: rect.width, height: rect.height)
        .clipped()
        .transition(.opacity.animation(.easeOut(duration: 0.15)))
      }

      // AI prompt: reading veil, target marks and the agent cursor.
      AnnotateAgentOverlayView(
        agent: session.state.agent,
        scale: displayScale,
        canvasBounds: CGRect(origin: .zero, size: imageSize)
      )
      .frame(width: rect.width, height: rect.height)
      .clipped()

      // Auto Translate loading overlay (reading → translating → resolving).
      if session.state.isAutoTranslateRunning {
        AnnotateAutoTranslateOverlayView(
          state: session.state,
          scale: displayScale,
          canvasBounds: CGRect(origin: .zero, size: imageSize)
        )
        .frame(width: rect.width, height: rect.height)
        .clipped()
        .transition(.opacity.animation(.easeOut(duration: 0.18)))
      }
    }
    .frame(width: rect.width, height: rect.height)
    .overlay(
      selectionBorder(rect: CGRect(origin: .zero, size: rect.size))
        .allowsHitTesting(false)
    )
    .overlay(alignment: .top) {
      AnnotateWheelHudView(hud: session.state.wheelHud)
        .padding(.top, 12)
    }
    .position(x: rect.midX, y: rect.midY)
  }

  @ViewBuilder
  private func shortcutTipsOverlay(
    viewportRect: CGRect?,
    desktopRect: CGRect?,
    selectingPointerPoint: CGPoint?,
    isSelectionPreviewing: Bool,
    containerSize: CGSize
  ) -> some View {
    if showShortcutTips {
      let tips = session.phase == .selecting ? session.selectingShortcutTips : session.annotatingShortcutTips
      let belongsToThisDisplay: Bool = {
        if session.phase == .selecting {
          if selectingPointerPoint != nil { return true }
          return session.selectionPointerLocation == nil
            && session.displays.first?.displayID == display.displayID
        }
        guard let desktopRect else { return false }
        return session.controlDisplayID(for: desktopRect) == display.displayID
      }()

      let isActivelyInteracting = session.phase == .selecting
        ? session.selectionRect != nil
        : (session.state.isCanvasPointerActive || isSelectionPreviewing || session.isIntelligenceBusy)

      if belongsToThisDisplay, !tips.isEmpty {
        let insets = display.controlInsets
        let leadingX = insets.controlLeadingPadding
        let bottomY = containerSize.height - insets.controlBottomPadding
        let topY = insets.controlTopPadding
        let estimatedSize = CGSize(width: 340, height: 32)
        let bottomLeftRect = CGRect(
          x: leadingX,
          y: bottomY - estimatedSize.height,
          width: estimatedSize.width,
          height: estimatedSize.height
        )
        let topLeftRect = CGRect(
          x: leadingX,
          y: topY,
          width: estimatedSize.width,
          height: estimatedSize.height
        )
        let avoidsBottomLeft = session.phase == .annotating
          && (viewportRect?.intersects(bottomLeftRect) == true)
        let avoidsTopLeft = session.phase == .annotating
          && (viewportRect?.intersects(topLeftRect) == true)
        let usesTopLeft = avoidsBottomLeft && !avoidsTopLeft
        let hidesForCollision = avoidsBottomLeft && avoidsTopLeft
        let isVisible = !isActivelyInteracting && !hidesForCollision

        Color.clear
          .frame(width: 0, height: 0)
          .overlay(alignment: usesTopLeft ? .topLeading : .bottomLeading) {
            CaptureShortcutTipsPillView(
              tips: tips,
              onDismiss: session.phase == .annotating ? {
                showShortcutTips = false
              } : nil
            )
          }
          .position(x: leadingX, y: usesTopLeft ? topY : bottomY)
          .opacity(isVisible ? 1 : 0)
          .allowsHitTesting(isVisible && session.phase == .annotating)
          .animation(.easeOut(duration: 0.14), value: isVisible)
      }
    }
  }

  @ViewBuilder
  private func controls(rect: CGRect, desktopRect: CGRect, containerSize: CGSize) -> some View {
    let placement = controlPlacement(
      for: rect,
      containerSize: containerSize,
      showsProperties: session.state.showsQuickPropertiesBar,
      propertiesContentWidth: propertiesContentWidth,
      controlInsets: display.controlInsets
    )

    InlineAreaUnifiedFloatingBar(
      session: session,
      toolbarLayout: $toolbarLayout,
      popoverEdge: placement.toolbarPopoverEdge,
      maxWidth: placement.toolbarWidth,
      moveGesture: moveGesture(for: desktopRect)
    )
    .frame(width: placement.toolbarWidth, height: InlineAreaLayout.toolbarHeight)
    .position(placement.toolbarCenter)
    .transaction { transaction in
      transaction.animation = nil
    }

    InlineAreaPropertiesBar(
      state: session.state,
      maxWidth: placement.propertiesWidth,
      popoverEdge: placement.propertiesPopoverEdge,
      onContentWidthChange: { width in
        let roundedWidth = ceil(width)
        guard abs(propertiesContentWidth - roundedWidth) > 0.5 else { return }
        propertiesContentWidth = roundedWidth
      }
    )
    .frame(width: placement.propertiesWidth, height: InlineAreaLayout.propertiesHeight)
    .opacity(session.state.showsQuickPropertiesBar ? 1 : 0)
    .allowsHitTesting(session.state.showsQuickPropertiesBar)
    .position(placement.propertiesCenter)
    .transaction { transaction in
      transaction.animation = nil
    }

    intelligenceDock(placement: placement, containerSize: containerSize)
  }

  /// AI dock (Ask, Translate, Translate Area) with its result pills. It hangs off a
  /// zero-size anchor so only the glass itself takes clicks, and grows away from the
  /// selection edge it sits on.
  private func intelligenceDock(placement: InlineAreaControlPlacement, containerSize: CGSize) -> some View {
    let insets = display.controlInsets
    let availableWidth = max(
      0,
      containerSize.width - insets.controlLeadingPadding - insets.controlTrailingPadding
    )
    let halfWidth = min(intelligenceDockWidth, availableWidth) / 2
    let centerX = clamped(
      placement.intelligenceDockAnchor.x,
      min: insets.controlLeadingPadding + halfWidth,
      max: containerSize.width - insets.controlTrailingPadding - halfWidth
    )

    return Color.clear
      .frame(width: 0, height: 0)
      .overlay(alignment: placement.intelligenceDockGrowsDown ? .top : .bottom) {
        InlineAreaIntelligenceDock(
          state: session.state,
          growsDown: placement.intelligenceDockGrowsDown,
          maxWidth: min(InlineAreaLayout.intelligenceDockMaxWidth, availableWidth)
        )
        .fixedSize()
        .background(
          GeometryReader { proxy in
            Color.clear.preference(key: InlineAreaIntelligenceDockWidthKey.self, value: proxy.size.width)
          }
        )
      }
      .position(x: centerX, y: placement.intelligenceDockAnchor.y)
      .onPreferenceChange(InlineAreaIntelligenceDockWidthKey.self) { width in
        let roundedWidth = ceil(width)
        guard abs(intelligenceDockWidth - roundedWidth) > 0.5 else { return }
        intelligenceDockWidth = roundedWidth
      }
  }

  private func moveGesture(for desktopRect: CGRect) -> some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .named(InlineAreaCoordinateSpace.root))
      .onChanged { value in
        guard activeResizeHandle == nil, !session.isIntelligenceBusy else { return }
        if movingStartRect == nil {
          movingStartRect = desktopRect
        }
        guard let start = movingStartRect else { return }
        let previewRect = session.clampedSelectionPreview(
          for: start.offsetBy(dx: value.translation.width, dy: value.translation.height)
        )
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
          cursorIndicatorPoint = value.location
          movingPreviewRect = previewRect
        }
        updateNativeCursorForIndicator(true)
      }
      .onEnded { value in
        guard movingStartRect != nil else { return }
        let start = movingStartRect ?? desktopRect
        let finalRect = session.clampedSelectionPreview(
          for: start.offsetBy(dx: value.translation.width, dy: value.translation.height)
        )
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
          session.moveSelection(to: finalRect, refreshImage: true)
          movingPreviewRect = nil
          movingStartRect = nil
        }
        cursorIndicatorPoint = nil
        InlineAreaNativeCursor.restoreOpenHand()
      }
  }

  @ViewBuilder
  private func resizeHandles(
    rect: CGRect,
    desktopRect: CGRect,
    containerSize: CGSize
  ) -> some View {
    InlineAreaResizeHandlesOverlay()
      .frame(width: rect.width, height: rect.height)
      .position(x: rect.midX, y: rect.midY)
      .allowsHitTesting(false)

    InlineAreaSelectionResizeOverlay(
      viewportRect: rect,
      desktopRect: desktopRect,
      containerSize: session.desktopFrame.size,
      isEnabled: session.phase == .annotating && !session.isIntelligenceBusy,
      allowsInteriorMove: session.isMoveModifierActive
        || (session.state.selectedTool == .selection
          && session.state.annotations.isEmpty
          && session.state.editingTextAnnotationId == nil),
      clampMoveRect: { session.clampedSelectionPreview(for: $0) },
      onMovePreview: { previewRect, indicatorPoint in
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
          resizePreviewRect = nil
          activeResizeHandle = nil
          movingPreviewRect = previewRect
          cursorIndicatorPoint = indicatorPoint
        }
        updateNativeCursorForIndicator(previewRect != nil)
      },
      onMoveCommit: { finalRect in
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
          session.moveSelection(to: finalRect, refreshImage: true)
          movingPreviewRect = nil
          cursorIndicatorPoint = nil
        }
        updateNativeCursorForIndicator(false)
      },
      onResizePreview: { previewRect, handle in
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
          movingPreviewRect = nil
          activeResizeHandle = handle
          resizePreviewRect = previewRect
        }
      },
      onResizeCommit: { finalRect, startRect in
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
          session.resizeSelection(to: finalRect, previousRect: startRect)
          resizePreviewRect = nil
          activeResizeHandle = nil
        }
      },
      onDoubleClickFinish: {
        guard !session.isIntelligenceBusy else { return }
        session.copyCurrentImage(forceClose: true)
      }
    )
    .frame(width: containerSize.width, height: containerSize.height)
  }

  private func selectionBorder(rect: CGRect) -> some View {
    Rectangle()
      .strokeBorder(Color.white.opacity(0.95), lineWidth: InlineAreaResizeHandleChrome.borderWidth)
      .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
      .frame(width: rect.width, height: rect.height)
      .position(x: rect.midX, y: rect.midY)
  }

  private func controlPlacement(
    for rect: CGRect,
    containerSize: CGSize,
    showsProperties: Bool,
    propertiesContentWidth: CGFloat,
    controlInsets: InlineAreaControlInsets
  ) -> InlineAreaControlPlacement {
    InlineAreaControlGeometry.placement(
      for: rect,
      containerSize: containerSize,
      showsProperties: showsProperties,
      propertiesContentWidth: propertiesContentWidth,
      controlInsets: controlInsets,
      preferredSide: preferredToolbarSide,
      toolbarLayout: toolbarLayout
    )
  }

  private func clamped(_ value: CGFloat, min minValue: CGFloat, max maxValue: CGFloat) -> CGFloat {
    guard minValue <= maxValue else { return value }
    return min(max(value, minValue), maxValue)
  }

  /// Only relevant to `.annotating`-phase moving (`InlineAreaCursorIndicator`) — during
  /// `.selecting` the real cursor is already hidden for the whole phase
  /// (`InlineAreaAnnotateSession.cursorHider`) and `InlineAreaMagnifierHostView` draws the
  /// crosshair instead, so there's nothing for this to do there.
  private func updateNativeCursorForIndicator(_ isIndicatorVisible: Bool) {
    guard session.phase != .selecting else { return }
    guard isHidingNativeCursorForMoveIndicator != isIndicatorVisible else { return }
    isHidingNativeCursorForMoveIndicator = isIndicatorVisible
    if isIndicatorVisible {
      InlineAreaNativeCursor.hide()
    } else {
      InlineAreaNativeCursor.restoreArrow()
    }
  }
}

private enum InlineAreaCoordinateSpace {
  static let root = "inline-area-annotate-root"
}

private struct InlineAreaDimCutoutShape: Shape {
  var cutoutRect: CGRect?

  func path(in rect: CGRect) -> Path {
    var path = Path(rect)
    if let cutoutRect, !cutoutRect.isEmpty {
      path.addRect(cutoutRect.standardized)
    }
    return path
  }
}

private struct InlineAreaCGImageOverlayView: NSViewRepresentable {
  let image: CGImage
  let scaleFactor: CGFloat

  func makeNSView(context _: Context) -> InlineAreaCGImageLayerView {
    let view = InlineAreaCGImageLayerView()
    view.updateImage(image, scaleFactor: scaleFactor)
    return view
  }

  func updateNSView(_ nsView: InlineAreaCGImageLayerView, context _: Context) {
    nsView.updateImage(image, scaleFactor: scaleFactor)
  }
}

private final class InlineAreaCGImageLayerView: NSView {
  private static let disabledActions: [String: CAAction] = [
    "bounds": NSNull(),
    "position": NSNull(),
    "frame": NSNull(),
    "contents": NSNull(),
    "contentsScale": NSNull(),
  ]

  private let imageLayer = CALayer()
  private var currentImage: CGImage?
  private var currentScaleFactor: CGFloat = 0

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    imageLayer.frame = bounds
    imageLayer.contentsGravity = .resize
    imageLayer.actions = Self.disabledActions
    layer?.addSublayer(imageLayer)
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    imageLayer.frame = bounds
    CATransaction.commit()
  }

  func updateImage(_ image: CGImage, scaleFactor: CGFloat) {
    let normalizedScale = max(scaleFactor, 1.0)
    guard currentImage !== image || currentScaleFactor != normalizedScale else { return }
    currentImage = image
    currentScaleFactor = normalizedScale
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    imageLayer.frame = bounds
    imageLayer.contentsScale = normalizedScale
    imageLayer.contents = image
    CATransaction.commit()
  }
}

/// Bridges the shared `AreaSelectionMagnifier` (an AppKit/CALayer component) into this
/// SwiftUI-based selection view so screenshot-and-annotate shows the identical magnifier used
/// by plain area screenshot capture, instead of a second reimplementation. `point` is already
/// converted to AppKit-local coordinates by the caller; nil hides the magnifier without
/// tearing down the host view (which would drop the session's registration of it).
private struct InlineAreaMagnifierOverlay: NSViewRepresentable {
  let backdropImage: CGImage?
  let backdropSurface: IOSurface?
  let point: CGPoint?
  let hostSize: CGSize
  let showsByDefault: Bool
  let showsColorPanel: Bool
  let size: MagnifierSizeOption
  let onHostViewReady: (InlineAreaMagnifierHostView) -> Void

  func makeNSView(context: Context) -> InlineAreaMagnifierHostView {
    let view = InlineAreaMagnifierHostView(frame: CGRect(origin: .zero, size: hostSize))
    view.displayBounds = CGRect(origin: .zero, size: hostSize)
    view.magnifier.showsColorPanel = showsColorPanel
    view.magnifier.size = size
    // Mirrors plain area screenshot capture: coordinates live in the magnifier panel while
    // it's active, and in `InlineAreaMagnifierHostView`'s own bubble (its equivalent of
    // `updateCoordinateIndicator`) while it's inactive — never both at once.
    view.magnifier.showsCoordinatesInPanel = true
    view.magnifier.colorFormat = ColorPickerPreferences().copyFormat == .rgb ? .rgb : .hex
    view.magnifier.resetZoom(showByDefault: showsByDefault)
    onHostViewReady(view)
    return view
  }

  func updateNSView(_ nsView: InlineAreaMagnifierHostView, context: Context) {
    // Set explicitly rather than read off `nsView.bounds`: AppKit only applies the frame from
    // this view's `.frame(width:height:)` SwiftUI modifier once its own layout pass runs, which
    // isn't guaranteed to have happened by the time `update(at:)` first fires — see
    // `InlineAreaMagnifierHostView.displayBounds`.
    nsView.displayBounds = CGRect(origin: .zero, size: hostSize)
    nsView.backdropImage = backdropImage
    nsView.backdropSurface = backdropSurface
    if let point {
      nsView.update(at: point)
    } else {
      nsView.hide()
    }
  }
}

private struct InlineAreaCursorIndicator: View {
  let point: CGPoint

  private let frameSize: CGFloat = 28
  private let lineLength: CGFloat = 10

  var body: some View {
    Canvas { context, size in
      let center = CGPoint(x: size.width / 2, y: size.height / 2)
      var path = Path()
      path.move(to: CGPoint(x: center.x, y: center.y - lineLength))
      path.addLine(to: CGPoint(x: center.x, y: center.y + lineLength))
      path.move(to: CGPoint(x: center.x - lineLength, y: center.y))
      path.addLine(to: CGPoint(x: center.x + lineLength, y: center.y))

      context.stroke(path, with: .color(.black.opacity(0.5)), lineWidth: 4)
      context.stroke(path, with: .color(.white), lineWidth: 1.5)
    }
    .frame(width: frameSize, height: frameSize)
    .position(point)
    .allowsHitTesting(false)
  }
}

private enum InlineAreaNativeCursor {
  private static let hiddenCursor: NSCursor = {
    let image = NSImage(size: NSSize(width: 1, height: 1))
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: 1,
      pixelsHigh: 1,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 4,
      bitsPerPixel: 32
    )
    if let rep {
      if let bitmapData = rep.bitmapData {
        for offset in 0 ..< (rep.bytesPerRow * rep.pixelsHigh) {
          bitmapData[offset] = 0
        }
      }
      image.addRepresentation(rep)
    }
    return NSCursor(image: image, hotSpot: .zero)
  }()

  static func hide() {
    hiddenCursor.set()
  }

  static func restoreArrow() {
    NSCursor.arrow.set()
  }

  static func restoreOpenHand() {
    NSCursor.openHand.set()
  }
}

private struct InlineAreaSelectionGestureModifier<SelectionGesture: Gesture>: ViewModifier {
  let selectionGesture: SelectionGesture
  let isEnabled: Bool

  func body(content: Content) -> some View {
    content
      .contentShape(Rectangle())
      .gesture(selectionGesture, isEnabled: isEnabled)
  }
}

private extension View {
  func inlineAreaSelectionGesture<SelectionGesture: Gesture>(
    _ selectionGesture: SelectionGesture,
    isEnabled: Bool
  ) -> some View {
    modifier(InlineAreaSelectionGestureModifier(
      selectionGesture: selectionGesture,
      isEnabled: isEnabled
    ))
  }
}

struct InlineAreaControlInsets: Equatable {
  var top: CGFloat
  var leading: CGFloat
  var bottom: CGFloat
  var trailing: CGFloat

  static let zero = InlineAreaControlInsets()

  init(
    top: CGFloat = 0,
    leading: CGFloat = 0,
    bottom: CGFloat = 0,
    trailing: CGFloat = 0
  ) {
    self.top = max(0, top)
    self.leading = max(0, leading)
    self.bottom = max(0, bottom)
    self.trailing = max(0, trailing)
  }

  init(screen: NSScreen) {
    self.init(
      screenFrame: screen.frame,
      visibleFrame: screen.visibleFrame,
      safeAreaInsets: screen.safeAreaInsets
    )
  }

  init(
    screenFrame: CGRect,
    visibleFrame: CGRect,
    safeAreaInsets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
  ) {
    let visibleTop = max(0, screenFrame.maxY - visibleFrame.maxY)
    let visibleLeading = max(0, visibleFrame.minX - screenFrame.minX)
    let visibleBottom = max(0, visibleFrame.minY - screenFrame.minY)
    let visibleTrailing = max(0, screenFrame.maxX - visibleFrame.maxX)

    self.init(
      top: max(visibleTop, safeAreaInsets.top),
      leading: max(visibleLeading, safeAreaInsets.left),
      bottom: max(visibleBottom, safeAreaInsets.bottom),
      trailing: max(visibleTrailing, safeAreaInsets.right)
    )
  }

  var controlTopPadding: CGFloat {
    top + InlineAreaLayout.screenPadding
  }

  var controlLeadingPadding: CGFloat {
    leading + InlineAreaLayout.screenPadding
  }

  var controlBottomPadding: CGFloat {
    bottom + InlineAreaLayout.screenPadding
  }

  var controlTrailingPadding: CGFloat {
    trailing + InlineAreaLayout.screenPadding
  }
}

/// Side of the selection the controls sit on. Raw values persist the user's preferred side.
enum InlineAreaVerticalSide: String, CaseIterable {
  case above
  case below

  var opposite: InlineAreaVerticalSide { self == .above ? .below : .above }
}

nonisolated enum InlineAreaResizeHandle: CaseIterable, Identifiable, Equatable, Sendable {
  case topLeft
  case top
  case topRight
  case right
  case bottomRight
  case bottom
  case bottomLeft
  case left

  var id: Self {
    self
  }

  var adjustsLeft: Bool {
    switch self {
    case .topLeft, .bottomLeft, .left:
      return true
    default:
      return false
    }
  }

  var adjustsRight: Bool {
    switch self {
    case .topRight, .right, .bottomRight:
      return true
    default:
      return false
    }
  }

  var adjustsTop: Bool {
    switch self {
    case .topLeft, .top, .topRight:
      return true
    default:
      return false
    }
  }

  var adjustsBottom: Bool {
    switch self {
    case .bottomLeft, .bottom, .bottomRight:
      return true
    default:
      return false
    }
  }

  func position(in rect: CGRect) -> CGPoint {
    switch self {
    case .topLeft:
      return CGPoint(x: rect.minX, y: rect.minY)
    case .top:
      return CGPoint(x: rect.midX, y: rect.minY)
    case .topRight:
      return CGPoint(x: rect.maxX, y: rect.minY)
    case .right:
      return CGPoint(x: rect.maxX, y: rect.midY)
    case .bottomRight:
      return CGPoint(x: rect.maxX, y: rect.maxY)
    case .bottom:
      return CGPoint(x: rect.midX, y: rect.maxY)
    case .bottomLeft:
      return CGPoint(x: rect.minX, y: rect.maxY)
    case .left:
      return CGPoint(x: rect.minX, y: rect.midY)
    }
  }
}

@MainActor
extension InlineAreaResizeHandle {
  var cursor: NSCursor {
    switch self {
    case .top, .bottom:
      return .resizeUpDown
    case .left, .right:
      return .resizeLeftRight
    case .topLeft, .bottomRight:
      return InlineAreaResizeCursor.diagonal(nwse: true)
    case .topRight, .bottomLeft:
      return InlineAreaResizeCursor.diagonal(nwse: false)
    }
  }
}

private enum InlineAreaResizeHandleChrome {
  static let borderWidth: CGFloat = 1
  static let hitSize: CGFloat = 24
  static let cornerLength: CGFloat = 18
  static let edgeLength: CGFloat = 22
  static let thickness: CGFloat = 3.5
}

private struct InlineAreaResizeHandlesOverlay: View {
  var body: some View {
    Canvas { context, size in
      let rect = CGRect(origin: .zero, size: size)
      let shortestSide = min(rect.width, rect.height)
      let cornerLength = min(
        InlineAreaResizeHandleChrome.cornerLength,
        max(10, shortestSide * 0.38)
      )

      drawCornerHandles(in: rect, length: cornerLength, context: &context)
      drawEdgeHandles(in: rect, cornerLength: cornerLength, context: &context)
    }
  }

  private func drawCornerHandles(
    in rect: CGRect,
    length: CGFloat,
    context: inout GraphicsContext
  ) {
    drawCorner(
      at: CGPoint(x: rect.minX, y: rect.minY),
      corner: .topLeft,
      length: length,
      context: &context
    )
    drawCorner(
      at: CGPoint(x: rect.maxX, y: rect.minY),
      corner: .topRight,
      length: length,
      context: &context
    )
    drawCorner(
      at: CGPoint(x: rect.minX, y: rect.maxY),
      corner: .bottomLeft,
      length: length,
      context: &context
    )
    drawCorner(
      at: CGPoint(x: rect.maxX, y: rect.maxY),
      corner: .bottomRight,
      length: length,
      context: &context
    )
  }

  private func drawCorner(
    at point: CGPoint,
    corner: InlineAreaResizeHandle,
    length: CGFloat,
    context: inout GraphicsContext
  ) {
    let thickness = InlineAreaResizeHandleChrome.thickness

    let horizontalRect: CGRect
    let verticalRect: CGRect

    switch corner {
    case .topLeft:
      horizontalRect = CGRect(x: point.x, y: point.y, width: length, height: thickness)
      verticalRect = CGRect(x: point.x, y: point.y, width: thickness, height: length)
    case .topRight:
      horizontalRect = CGRect(x: point.x - length, y: point.y, width: length, height: thickness)
      verticalRect = CGRect(x: point.x - thickness, y: point.y, width: thickness, height: length)
    case .bottomLeft:
      horizontalRect = CGRect(x: point.x, y: point.y - thickness, width: length, height: thickness)
      verticalRect = CGRect(x: point.x, y: point.y - length, width: thickness, height: length)
    case .bottomRight:
      horizontalRect = CGRect(x: point.x - length, y: point.y - thickness, width: length, height: thickness)
      verticalRect = CGRect(x: point.x - thickness, y: point.y - length, width: thickness, height: length)
    default:
      return
    }

    drawHandleBar(horizontalRect, context: &context)
    drawHandleBar(verticalRect, context: &context)
  }

  private func drawEdgeHandles(
    in rect: CGRect,
    cornerLength: CGFloat,
    context: inout GraphicsContext
  ) {
    let thickness = InlineAreaResizeHandleChrome.thickness
    let minimumGap: CGFloat = 12

    if rect.width >= cornerLength * 2 + minimumGap {
      let length = min(
        InlineAreaResizeHandleChrome.edgeLength,
        max(10, rect.width - cornerLength * 2 - 8)
      )
      let halfLength = length / 2
      drawHandleBar(
        CGRect(x: rect.midX - halfLength, y: rect.minY, width: length, height: thickness),
        context: &context
      )
      drawHandleBar(
        CGRect(x: rect.midX - halfLength, y: rect.maxY - thickness, width: length, height: thickness),
        context: &context
      )
    }

    if rect.height >= cornerLength * 2 + minimumGap {
      let length = min(
        InlineAreaResizeHandleChrome.edgeLength,
        max(10, rect.height - cornerLength * 2 - 8)
      )
      let halfLength = length / 2
      drawHandleBar(
        CGRect(x: rect.minX, y: rect.midY - halfLength, width: thickness, height: length),
        context: &context
      )
      drawHandleBar(
        CGRect(x: rect.maxX - thickness, y: rect.midY - halfLength, width: thickness, height: length),
        context: &context
      )
    }
  }

  /// Rounded bars with a soft drop, so the grips read as physical handles on any backdrop.
  private func drawHandleBar(_ rect: CGRect, context: inout GraphicsContext) {
    let radius = min(rect.width, rect.height) / 2
    let bar = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
    var shadowed = context
    shadowed.addFilter(.shadow(color: .black.opacity(0.4), radius: 2, x: 0, y: 1))
    shadowed.fill(bar, with: .color(.white))
  }
}

struct InlineAreaControlPlacement {
  let toolbarWidth: CGFloat
  let propertiesWidth: CGFloat
  let toolbarCenter: CGPoint
  let toolbarPopoverEdge: Edge
  let propertiesCenter: CGPoint
  let propertiesPopoverEdge: Edge
  let actionRailCenter: CGPoint
  /// Point on the AI dock's near edge (centered horizontally on the selection).
  let intelligenceDockAnchor: CGPoint
  /// The dock hangs below its anchor (true) or sits on top of it (false).
  let intelligenceDockGrowsDown: Bool

  var toolbarRect: CGRect {
    CGRect(
      x: toolbarCenter.x - toolbarWidth / 2,
      y: toolbarCenter.y - InlineAreaLayout.toolbarHeight / 2,
      width: toolbarWidth,
      height: InlineAreaLayout.toolbarHeight
    )
  }

  var propertiesRect: CGRect {
    CGRect(
      x: propertiesCenter.x - propertiesWidth / 2,
      y: propertiesCenter.y - InlineAreaLayout.propertiesHeight / 2,
      width: propertiesWidth,
      height: InlineAreaLayout.propertiesHeight
    )
  }

  var actionRailRect: CGRect {
    CGRect(
      x: actionRailCenter.x - InlineAreaLayout.actionRailWidth / 2,
      y: actionRailCenter.y - InlineAreaLayout.actionRailHeight / 2,
      width: InlineAreaLayout.actionRailWidth,
      height: InlineAreaLayout.actionRailHeight
    )
  }
}

enum InlineAreaToolbarMetrics {
  static let iconButtonSize: CGFloat = ToolbarConstants.iconButtonSize
  static let iconSize: CGFloat = ToolbarConstants.iconSize
  static let buttonCornerRadius: CGFloat = ToolbarConstants.buttonCornerRadius
  static let toolbarCornerRadius: CGFloat = ToolbarConstants.toolbarCornerRadius
  static let dividerHeight: CGFloat = ToolbarConstants.dividerHeight
  static let itemSpacing: CGFloat = ToolbarConstants.itemSpacing
  static let groupSpacing: CGFloat = ToolbarConstants.groupSpacing
  /// Equal to the vertical padding, so the round end buttons sit concentric in the capsule.
  static let horizontalPadding: CGFloat = ToolbarConstants.verticalPadding
  static let verticalPadding: CGFloat = ToolbarConstants.verticalPadding
  static let dividerWidth: CGFloat = 9
  static let actionRailSpacing: CGFloat = ToolbarConstants.itemSpacing
  static let actionRailPadding: CGFloat = ToolbarConstants.verticalPadding
  static let actionRailDividerWidth: CGFloat = 24
  static let actionRailDividerHeight: CGFloat = 1
  static let actionRailDividerVerticalPadding: CGFloat = 4
  static let hoverAnimation: Animation = ToolbarConstants.hoverAnimation
}

enum InlineAreaLayout {
  static let toolbarHeight: CGFloat = InlineAreaToolbarMetrics.iconButtonSize + InlineAreaToolbarMetrics.verticalPadding * 2
  static let propertiesHeight: CGFloat = 38
  static let controlStackSpacing: CGFloat = 8
  static let selectionGap: CGFloat = 12
  static let screenPadding: CGFloat = 16
  static let controlPanelOuterHorizontalInset: CGFloat = 24
  /// Resting height of the AI dock (one-line prompt).
  static let intelligenceDockHeight: CGFloat = 40
  static let intelligenceDockMaxWidth: CGFloat = 640
  /// Distance from the selection edge when the dock has to sit inside it.
  static let intelligenceDockInnerInset: CGFloat = 12

  /// Width that fits every item in the unified single-line capsule:
  /// move grip, pinned tool groups, overflow (`...`), undo/redo, recording (MP4/GIF),
  /// scrolling capture, OCR, translate, pin, beautify studio, cancel, copy, and done.
  static func toolbarPreferredWidth(for layout: InlineAnnotateToolbarLayout = .default) -> CGFloat {
    // Same slots the bar renders (variants folded into family buttons).
    let groups = layout.displaySlotGroups
    let button = InlineAreaToolbarMetrics.iconButtonSize
    let toolCount = groups.reduce(0) { $0 + $1.count }
    let groupSpacing = groups.reduce(CGFloat(0)) {
      $0 + CGFloat(max($1.count - 1, 0)) * InlineAreaToolbarMetrics.groupSpacing
    }
    let dividerCount = max(groups.count - 1, 0) + InlineAreaUnifiedFloatingBarLayout.dividerCount(for: layout)
    let buttonCount = toolCount + InlineAreaUnifiedFloatingBarLayout.buttonCount(for: layout)
    let itemCount = buttonCount + dividerCount
    return CGFloat(buttonCount) * button
      + groupSpacing
      + CGFloat(dividerCount) * InlineAreaToolbarMetrics.dividerWidth
      + CGFloat(itemCount - 1) * InlineAreaToolbarMetrics.itemSpacing
      + InlineAreaToolbarMetrics.horizontalPadding * 2
  }

  static var toolbarPreferredWidth: CGFloat {
    toolbarPreferredWidth(for: .default)
  }
  static let minimumSelectionSize: CGFloat = 24
  /// Done, Copy, Pin, Scrolling Capture, OCR, Translate, plus Cancel below the divider.
  static let actionRailButtonCount: CGFloat = 7
  static let actionRailWidth: CGFloat = InlineAreaToolbarMetrics.iconButtonSize + InlineAreaToolbarMetrics.actionRailPadding * 2
  static let actionRailHeight: CGFloat = InlineAreaToolbarMetrics.iconButtonSize * actionRailButtonCount
    + InlineAreaToolbarMetrics.actionRailSpacing * actionRailButtonCount
    + InlineAreaToolbarMetrics.actionRailDividerHeight
    + InlineAreaToolbarMetrics.actionRailDividerVerticalPadding * 2
    + InlineAreaToolbarMetrics.actionRailPadding * 2

  static func reservedControlHeight(showsProperties: Bool) -> CGFloat {
    if showsProperties {
      return toolbarHeight + controlStackSpacing + propertiesHeight
    }
    return toolbarHeight
  }
}

enum InlineAreaControlGeometry {
  static func placement(
    for rect: CGRect,
    containerSize: CGSize,
    showsProperties: Bool,
    propertiesContentWidth: CGFloat,
    controlInsets: InlineAreaControlInsets,
    preferredSide: InlineAreaVerticalSide = .above,
    toolbarLayout: InlineAnnotateToolbarLayout = .default
  ) -> InlineAreaControlPlacement {
    let toolbarWidth = controlDeckWidth(
      for: containerSize,
      controlInsets: controlInsets,
      toolbarLayout: toolbarLayout
    )
    let propertiesWidth = propertiesBarWidth(
      for: containerSize,
      toolbarWidth: toolbarWidth,
      showsProperties: showsProperties,
      contentWidth: propertiesContentWidth,
      controlInsets: controlInsets
    )
    let toolbarX = clampedControlCenterX(
      rect.midX,
      width: toolbarWidth,
      containerSize: containerSize,
      controlInsets: controlInsets
    )
    let propertiesX = clampedControlCenterX(
      rect.midX,
      width: propertiesWidth,
      containerSize: containerSize,
      controlInsets: controlInsets
    )
    let verticalSide = preferredVerticalSide(
      for: rect,
      preferredSide: preferredSide,
      containerSize: containerSize,
      showsProperties: showsProperties,
      controlInsets: controlInsets
    )
    let centers = controlCenters(
      for: rect,
      side: verticalSide,
      containerSize: containerSize,
      showsProperties: showsProperties,
      controlInsets: controlInsets
    )
    let splitSides = splitControlSides(
      for: rect,
      preferredSide: verticalSide,
      containerSize: containerSize,
      showsProperties: showsProperties,
      controlInsets: controlInsets
    )
    let toolbarCenterY = splitSides == nil
      ? centers.toolbar
      : singleControlCenter(
        for: rect,
        height: InlineAreaLayout.toolbarHeight,
        side: splitSides?.toolbar ?? verticalSide,
        containerSize: containerSize,
        controlInsets: controlInsets
      )
    let propertiesCenterY = splitSides == nil
      ? centers.properties
      : singleControlCenter(
        for: rect,
        height: InlineAreaLayout.propertiesHeight,
        side: splitSides?.properties ?? verticalSide,
        containerSize: containerSize,
        controlInsets: controlInsets
      )
    let toolbarSide = splitSides?.toolbar ?? verticalSide
    let propertiesSide = splitSides?.properties ?? verticalSide
    let dock = intelligenceDockPlacement(
      for: rect,
      occupiedSides: [toolbarSide, propertiesSide],
      controlsCenterY: showsProperties ? (toolbarCenterY + propertiesCenterY) / 2 : toolbarCenterY,
      containerSize: containerSize,
      controlInsets: controlInsets
    )

    let toolbarRect = CGRect(
      x: toolbarX - toolbarWidth / 2,
      y: toolbarCenterY - InlineAreaLayout.toolbarHeight / 2,
      width: toolbarWidth,
      height: InlineAreaLayout.toolbarHeight
    )
    var horizontalObstacles = [toolbarRect]
    if showsProperties {
      horizontalObstacles.append(
        CGRect(
          x: propertiesX - propertiesWidth / 2,
          y: propertiesCenterY - InlineAreaLayout.propertiesHeight / 2,
          width: propertiesWidth,
          height: InlineAreaLayout.propertiesHeight
        )
      )
    }

    return InlineAreaControlPlacement(
      toolbarWidth: toolbarWidth,
      propertiesWidth: propertiesWidth,
      toolbarCenter: CGPoint(x: toolbarX, y: toolbarCenterY),
      toolbarPopoverEdge: toolbarSide == .above ? .bottom : .top,
      propertiesCenter: CGPoint(x: propertiesX, y: propertiesCenterY),
      propertiesPopoverEdge: propertiesSide == .above ? .bottom : .top,
      actionRailCenter: actionRailPosition(
        for: rect,
        containerSize: containerSize,
        controlInsets: controlInsets,
        horizontalObstacles: horizontalObstacles
      ),
      intelligenceDockAnchor: dock.anchor,
      intelligenceDockGrowsDown: dock.growsDown
    )
  }

  /// The AI dock takes the free side of the selection, opposite the toolbar. With no room
  /// outside it moves inside, on the edge away from wherever the toolbar ended up.
  private static func intelligenceDockPlacement(
    for rect: CGRect,
    occupiedSides: [InlineAreaVerticalSide],
    controlsCenterY: CGFloat,
    containerSize: CGSize,
    controlInsets: InlineAreaControlInsets
  ) -> (anchor: CGPoint, growsDown: Bool) {
    let height = InlineAreaLayout.intelligenceDockHeight
    let gap = InlineAreaLayout.selectionGap
    let inset = InlineAreaLayout.intelligenceDockInnerInset

    if !occupiedSides.contains(.below),
       spaceBelow(rect, containerSize: containerSize, controlInsets: controlInsets) >= height {
      return (CGPoint(x: rect.midX, y: rect.maxY + gap), true)
    }
    if !occupiedSides.contains(.above),
       spaceAbove(rect, controlInsets: controlInsets) >= height {
      return (CGPoint(x: rect.midX, y: rect.minY - gap), false)
    }

    let visibleTop = max(rect.minY, controlInsets.controlTopPadding - inset)
    let visibleBottom = min(rect.maxY, containerSize.height - controlInsets.controlBottomPadding + inset)
    if controlsCenterY > rect.midY {
      return (CGPoint(x: rect.midX, y: visibleTop + inset), true)
    }
    return (CGPoint(x: rect.midX, y: visibleBottom - inset), false)
  }

  private static func controlDeckWidth(
    for containerSize: CGSize,
    controlInsets: InlineAreaControlInsets,
    toolbarLayout: InlineAnnotateToolbarLayout = .default
  ) -> CGFloat {
    min(
      InlineAreaLayout.toolbarPreferredWidth(for: toolbarLayout),
      availableControlWidth(for: containerSize, controlInsets: controlInsets)
    )
  }

  private static func propertiesBarWidth(
    for containerSize: CGSize,
    toolbarWidth: CGFloat,
    showsProperties: Bool,
    contentWidth: CGFloat,
    controlInsets: InlineAreaControlInsets
  ) -> CGFloat {
    let availableWidth = availableControlWidth(for: containerSize, controlInsets: controlInsets)
    guard showsProperties else {
      return min(toolbarWidth, availableWidth)
    }

    let measuredContentWidth = contentWidth + InlineAreaLayout.controlPanelOuterHorizontalInset
    let measuredWidth = contentWidth > 0 ? measuredContentWidth : toolbarWidth
    return min(availableWidth, max(toolbarWidth, measuredWidth))
  }

  private static func availableControlWidth(
    for containerSize: CGSize,
    controlInsets: InlineAreaControlInsets
  ) -> CGFloat {
    max(
      0,
      containerSize.width - controlInsets.controlLeadingPadding - controlInsets.controlTrailingPadding
    )
  }

  private static func clampedControlCenterX(
    _ preferredX: CGFloat,
    width: CGFloat,
    containerSize: CGSize,
    controlInsets: InlineAreaControlInsets
  ) -> CGFloat {
    let minX = width / 2 + controlInsets.controlLeadingPadding
    let maxX = containerSize.width - width / 2 - controlInsets.controlTrailingPadding
    guard minX <= maxX else {
      return containerSize.width / 2
    }
    return clamped(preferredX, min: minX, max: maxX)
  }

  /// The user's preferred side wins when the controls fit there, then the other side; with no
  /// room on either, fall back to whichever side has more space.
  private static func preferredVerticalSide(
    for rect: CGRect,
    preferredSide: InlineAreaVerticalSide,
    containerSize: CGSize,
    showsProperties: Bool,
    controlInsets: InlineAreaControlInsets
  ) -> InlineAreaVerticalSide {
    let reservedHeight = InlineAreaLayout.reservedControlHeight(showsProperties: showsProperties)
    let aboveSpace = spaceAbove(rect, controlInsets: controlInsets)
    let belowSpace = spaceBelow(rect, containerSize: containerSize, controlInsets: controlInsets)
    let fits = { (side: InlineAreaVerticalSide) in
      (side == .above ? aboveSpace : belowSpace) >= reservedHeight
    }

    if fits(preferredSide) {
      return preferredSide
    }
    if fits(preferredSide.opposite) {
      return preferredSide.opposite
    }
    if rect.minY <= controlInsets.controlTopPadding + InlineAreaLayout.selectionGap {
      return .below
    }
    return aboveSpace >= belowSpace ? .above : .below
  }

  private static func splitControlSides(
    for rect: CGRect,
    preferredSide: InlineAreaVerticalSide,
    containerSize: CGSize,
    showsProperties: Bool,
    controlInsets: InlineAreaControlInsets
  ) -> (toolbar: InlineAreaVerticalSide, properties: InlineAreaVerticalSide)? {
    guard showsProperties else { return nil }

    let aboveSpace = spaceAbove(rect, controlInsets: controlInsets)
    let belowSpace = spaceBelow(rect, containerSize: containerSize, controlInsets: controlInsets)

    if aboveSpace >= InlineAreaLayout.reservedControlHeight(showsProperties: true)
      || belowSpace >= InlineAreaLayout.reservedControlHeight(showsProperties: true)
    {
      return nil
    }

    switch preferredSide {
    case .above:
      if aboveSpace >= InlineAreaLayout.toolbarHeight,
         belowSpace >= InlineAreaLayout.propertiesHeight
      {
        return (.above, .below)
      }
      if aboveSpace >= InlineAreaLayout.propertiesHeight,
         belowSpace >= InlineAreaLayout.toolbarHeight
      {
        return (.below, .above)
      }
    case .below:
      if belowSpace >= InlineAreaLayout.toolbarHeight,
         aboveSpace >= InlineAreaLayout.propertiesHeight
      {
        return (.below, .above)
      }
      if belowSpace >= InlineAreaLayout.propertiesHeight,
         aboveSpace >= InlineAreaLayout.toolbarHeight
      {
        return (.above, .below)
      }
    }

    return nil
  }

  private static func controlCenters(
    for rect: CGRect,
    side: InlineAreaVerticalSide,
    containerSize: CGSize,
    showsProperties: Bool,
    controlInsets: InlineAreaControlInsets
  ) -> (toolbar: CGFloat, properties: CGFloat) {
    let reservedHeight = InlineAreaLayout.reservedControlHeight(showsProperties: showsProperties)
    let minGroupCenter = controlInsets.controlTopPadding + reservedHeight / 2
    let maxGroupCenter = containerSize.height - controlInsets.controlBottomPadding - reservedHeight / 2
    let rawGroupCenter: CGFloat

    switch side {
    case .above:
      rawGroupCenter = rect.minY - InlineAreaLayout.selectionGap - reservedHeight / 2
    case .below:
      rawGroupCenter = rect.maxY + InlineAreaLayout.selectionGap + reservedHeight / 2
    }

    let groupCenter = clamped(rawGroupCenter, min: minGroupCenter, max: maxGroupCenter)
    let groupTop = groupCenter - reservedHeight / 2
    let toolbarCenter = groupTop + InlineAreaLayout.toolbarHeight / 2
    let propertiesCenter = showsProperties
      ? groupTop + InlineAreaLayout.toolbarHeight + InlineAreaLayout.controlStackSpacing
      + InlineAreaLayout.propertiesHeight / 2
      : toolbarCenter

    return (toolbarCenter, propertiesCenter)
  }

  private static func singleControlCenter(
    for rect: CGRect,
    height: CGFloat,
    side: InlineAreaVerticalSide,
    containerSize: CGSize,
    controlInsets: InlineAreaControlInsets
  ) -> CGFloat {
    let rawCenter: CGFloat

    switch side {
    case .above:
      rawCenter = rect.minY - InlineAreaLayout.selectionGap - height / 2
    case .below:
      rawCenter = rect.maxY + InlineAreaLayout.selectionGap + height / 2
    }

    return clamped(
      rawCenter,
      min: controlInsets.controlTopPadding + height / 2,
      max: containerSize.height - controlInsets.controlBottomPadding - height / 2
    )
  }

  private static func actionRailPosition(
    for rect: CGRect,
    containerSize: CGSize,
    controlInsets: InlineAreaControlInsets,
    horizontalObstacles: [CGRect]
  ) -> CGPoint {
    let railWidth = InlineAreaLayout.actionRailWidth
    let railHeight = InlineAreaLayout.actionRailHeight
    let gap = InlineAreaLayout.controlStackSpacing
    let rightX = rect.maxX + railWidth / 2 + InlineAreaLayout.selectionGap
    let leftX = rect.minX - railWidth / 2 - InlineAreaLayout.selectionGap
    let minimumX = railWidth / 2 + controlInsets.controlLeadingPadding
    let maximumX = containerSize.width - railWidth / 2 - controlInsets.controlTrailingPadding
    let preferredX: CGFloat
    let isInsideFallback: Bool
    if rightX <= maximumX {
      preferredX = rightX
      isInsideFallback = false
    } else if leftX >= minimumX {
      preferredX = leftX
      isInsideFallback = false
    } else {
      preferredX = clamped(
        rect.maxX - railWidth / 2 - InlineAreaLayout.selectionGap,
        min: minimumX,
        max: maximumX
      )
      isInsideFallback = true
    }

    let safeMinY = controlInsets.controlTopPadding
    let safeMaxY = containerSize.height - controlInsets.controlBottomPadding
    let defaultY = clamped(
      rect.midY,
      min: safeMinY + railHeight / 2,
      max: safeMaxY - railHeight / 2
    )

    let blockingObstacles = obstaclesOverlappingHorizontally(
      horizontalObstacles,
      centerX: preferredX,
      width: railWidth,
      gap: gap
    )
    guard !blockingObstacles.isEmpty else {
      return CGPoint(x: preferredX, y: defaultY)
    }

    let defaultMinY = defaultY - railHeight / 2
    let defaultMaxY = defaultY + railHeight / 2
    let defaultCollides = blockingObstacles.contains { obstacle in
      defaultMinY < obstacle.maxY + gap && defaultMaxY > obstacle.minY - gap
    }
    if !defaultCollides {
      return CGPoint(x: preferredX, y: defaultY)
    }

    let freeBands = freeVerticalBands(
      safeMinY: safeMinY,
      safeMaxY: safeMaxY,
      excluding: blockingObstacles,
      gap: gap
    )
    let fittingBands = freeBands.filter { ($0.upperBound - $0.lowerBound) >= railHeight }
    if let bestY = fittingBands
      .map({ clamped(rect.midY, min: $0.lowerBound + railHeight / 2, max: $0.upperBound - railHeight / 2) })
      .min(by: { abs($0 - rect.midY) < abs($1 - rect.midY) })
    {
      return CGPoint(x: preferredX, y: bestY)
    }

    if !isInsideFallback,
       let obstacleMinX = blockingObstacles.map(\.minX).min(),
       let obstacleMaxX = blockingObstacles.map(\.maxX).max()
    {
      let clearRightX = obstacleMaxX + gap + railWidth / 2
      let clearLeftX = obstacleMinX - gap - railWidth / 2
      if preferredX >= rect.midX {
        if clearRightX <= maximumX {
          return CGPoint(x: clearRightX, y: defaultY)
        }
        if clearLeftX >= minimumX {
          return CGPoint(x: clearLeftX, y: defaultY)
        }
      } else {
        if clearLeftX >= minimumX {
          return CGPoint(x: clearLeftX, y: defaultY)
        }
        if clearRightX <= maximumX {
          return CGPoint(x: clearRightX, y: defaultY)
        }
      }
    }

    return CGPoint(x: preferredX, y: defaultY)
  }

  private static func obstaclesOverlappingHorizontally(
    _ obstacles: [CGRect],
    centerX: CGFloat,
    width: CGFloat,
    gap: CGFloat
  ) -> [CGRect] {
    let minX = centerX - width / 2 - gap
    let maxX = centerX + width / 2 + gap
    return obstacles.filter { $0.maxX > minX && $0.minX < maxX }
  }

  private static func freeVerticalBands(
    safeMinY: CGFloat,
    safeMaxY: CGFloat,
    excluding obstacles: [CGRect],
    gap: CGFloat
  ) -> [ClosedRange<CGFloat>] {
    guard safeMinY < safeMaxY else { return [] }
    let forbidden: [ClosedRange<CGFloat>] = obstacles
      .compactMap { obstacle in
        let lower = max(safeMinY, obstacle.minY - gap)
        let upper = min(safeMaxY, obstacle.maxY + gap)
        return lower < upper ? lower ... upper : nil
      }
      .sorted { $0.lowerBound < $1.lowerBound }

    var merged: [ClosedRange<CGFloat>] = []
    for interval in forbidden {
      if let last = merged.last, interval.lowerBound <= last.upperBound {
        merged[merged.count - 1] = last.lowerBound ... max(last.upperBound, interval.upperBound)
      } else {
        merged.append(interval)
      }
    }

    var bands: [ClosedRange<CGFloat>] = []
    var cursor = safeMinY
    for interval in merged {
      if interval.lowerBound > cursor {
        bands.append(cursor ... interval.lowerBound)
      }
      cursor = max(cursor, interval.upperBound)
    }
    if safeMaxY > cursor {
      bands.append(cursor ... safeMaxY)
    }
    return bands
  }

  private static func spaceAbove(
    _ rect: CGRect,
    controlInsets: InlineAreaControlInsets
  ) -> CGFloat {
    rect.minY - controlInsets.controlTopPadding - InlineAreaLayout.selectionGap
  }

  private static func spaceBelow(
    _ rect: CGRect,
    containerSize: CGSize,
    controlInsets: InlineAreaControlInsets
  ) -> CGFloat {
    containerSize.height - rect.maxY - controlInsets.controlBottomPadding - InlineAreaLayout.selectionGap
  }

  private static func clamped(_ value: CGFloat, min minValue: CGFloat, max maxValue: CGFloat) -> CGFloat {
    guard minValue <= maxValue else { return value }
    return min(max(value, minValue), maxValue)
  }
}

enum InlineAreaChrome {
  static let controlCornerRadius: CGFloat = InlineAreaToolbarMetrics.buttonCornerRadius
  static let controlSize: CGFloat = InlineAreaToolbarMetrics.iconButtonSize
  static let propertyControlHeight: CGFloat = 24
  static let itemBackground = Color.primary.opacity(0.06)
  static let divider = Color.primary.opacity(0.15)
  static let primaryText = Color.primary.opacity(0.86)
  static let secondaryText = Color.secondary.opacity(0.88)
  static let toolbarIconForeground = Color.primary.opacity(0.85)
  static let toolbarIconSelectedForeground = Color.primary
  static let toolbarIconInactiveToggleForeground = Color.primary.opacity(0.5)
  static let toolbarHoverBackground = Color.primary.opacity(0.10)
}

private struct InlineAreaPanelBackgroundTint: View {
  @Environment(\.colorScheme) var colorScheme

  var body: some View {
    if colorScheme == .dark {
      Color.black.opacity(0.25)
    } else {
      Color.white.opacity(0.15)
    }
  }
}

/// Backdrop for the capture controls, the overlay's counterpart of the Annotate window's
/// toolbar backdrop: an in-window blur, deliberately not Liquid Glass. The glass belongs to the
/// controls on top (hovered and selected tools, Done) — glass laid on a glass panel has nothing
/// to refract and renders as a flat dark slab with no tint. The blur is in-window because the
/// overlay's backdrop is a frozen image inside this window.
private struct InlineAreaPanelChrome: ViewModifier {
  let cornerRadius: CGFloat

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
  }

  func body(content: Content) -> some View {
    content
      .background(InlineAreaPanelBackgroundTint())
      .background(InlineAreaHudMaterialBackground(cornerRadius: cornerRadius))
      .clipShape(shape)
      .overlay(
        shape.strokeBorder(
          LinearGradient(
            colors: [LiquidGlassTokens.specularTopColor, LiquidGlassTokens.specularBottomColor],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          ),
          lineWidth: 1
        )
        .allowsHitTesting(false)
      )
      .shadow(color: Color.black.opacity(0.22), radius: 16, x: 0, y: 8)
      .shadow(color: Color.black.opacity(0.12), radius: 2, x: 0, y: 1)
  }
}

extension View {
  /// `cornerRadius` is half the panel's short side, so every control panel is a capsule.
  func inlineAreaPanelChrome(cornerRadius: CGFloat) -> some View {
    modifier(InlineAreaPanelChrome(cornerRadius: cornerRadius))
  }
}

private struct InlineAreaHudMaterialBackground: NSViewRepresentable {
  let cornerRadius: CGFloat

  func makeNSView(context _: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    configure(view)
    return view
  }

  func updateNSView(_ nsView: NSVisualEffectView, context _: Context) {
    configure(nsView)
  }

  private func configure(_ view: NSVisualEffectView) {
    view.material = .hudWindow
    view.state = .active
    view.blendingMode = .withinWindow
    view.wantsLayer = true
    view.layer?.cornerRadius = cornerRadius
    view.layer?.cornerCurve = .continuous
    view.layer?.masksToBounds = true

    // Explicitly set vibrancy appearance to match color scheme
    let isDark = ThemeManager.shared.systemAppearance == .dark
    view.appearance = NSAppearance(named: isDark ? .vibrantDark : .vibrantLight)
  }
}

private enum InlineAreaResizeCursor {
  static func diagonal(nwse: Bool) -> NSCursor {
    let size = NSSize(width: 16, height: 16)
    let image = NSImage(size: size)
    image.lockFocus()

    NSColor.clear.setFill()
    NSRect(origin: .zero, size: size).fill()
    NSColor.labelColor.setStroke()

    let path = NSBezierPath()
    path.lineWidth = 1.8
    path.lineCapStyle = .round

    if nwse {
      path.move(to: NSPoint(x: 3, y: 13))
      path.line(to: NSPoint(x: 13, y: 3))
      path.move(to: NSPoint(x: 3, y: 9))
      path.line(to: NSPoint(x: 3, y: 13))
      path.line(to: NSPoint(x: 7, y: 13))
      path.move(to: NSPoint(x: 9, y: 3))
      path.line(to: NSPoint(x: 13, y: 3))
      path.line(to: NSPoint(x: 13, y: 7))
    } else {
      path.move(to: NSPoint(x: 3, y: 3))
      path.line(to: NSPoint(x: 13, y: 13))
      path.move(to: NSPoint(x: 3, y: 7))
      path.line(to: NSPoint(x: 3, y: 3))
      path.line(to: NSPoint(x: 7, y: 3))
      path.move(to: NSPoint(x: 9, y: 13))
      path.line(to: NSPoint(x: 13, y: 13))
      path.line(to: NSPoint(x: 13, y: 9))
    }

    path.stroke()
    image.unlockFocus()
    return NSCursor(image: image, hotSpot: NSPoint(x: 8, y: 8))
  }
}

struct InlineAreaOverflowButton: View {
  @ObservedObject var session: InlineAreaAnnotateSession
  @Binding var toolbarLayout: InlineAnnotateToolbarLayout
  let popoverEdge: Edge
  @Binding var showsPopover: Bool
  @Binding var isCustomizing: Bool

  private var activeOverflowTool: AnnotationToolType? {
    toolbarLayout.overflow.contains(session.state.selectedTool) ? session.state.selectedTool : nil
  }

  private var tooltipText: String {
    if let active = activeOverflowTool {
      return AnnotateToolbarHelp.text(active.displayName, tool: active)
    }
    return L10n.Common.more
  }

  var body: some View {
    ToolbarButton(
      icon: activeOverflowTool?.icon ?? "lucide.ellipsis",
      isSelected: activeOverflowTool != nil || showsPopover,
      activeGlassTint: nil
    ) {
      if !showsPopover {
        isCustomizing = false
      }
      showsPopover.toggle()
    }
    .frame(width: InlineAreaChrome.controlSize, height: InlineAreaChrome.controlSize)
    .tip(tooltipText)
    .accessibilityLabel(activeOverflowTool?.displayName ?? L10n.Common.more)
    .popover(isPresented: $showsPopover, arrowEdge: popoverEdge) {
      InlineAreaOverflowPopoverContent(
        session: session,
        toolbarLayout: $toolbarLayout,
        isCustomizing: $isCustomizing,
        onDismiss: { showsPopover = false }
      )
    }
    .onChange(of: showsPopover) { isOpen in
      if !isOpen {
        isCustomizing = false
      }
    }
  }
}

private struct InlineAreaOverflowPopoverContent: View {
  @ObservedObject var session: InlineAreaAnnotateSession
  @Binding var toolbarLayout: InlineAnnotateToolbarLayout
  @Binding var isCustomizing: Bool
  let onDismiss: () -> Void

  var body: some View {
    if isCustomizing {
      customizeContent
    } else {
      overflowMenuContent
    }
  }

  private var overflowMenuContent: some View {
    VStack(alignment: .leading, spacing: 2) {
      if !toolbarLayout.overflow.isEmpty {
        ForEach(toolbarLayout.overflow) { tool in
          InlineAreaOverflowToolRow(
            tool: tool,
            isSelected: session.state.selectedTool == tool,
            shortcutKey: AnnotateToolbarHelp.menuKey(for: tool).uppercased()
          ) {
            session.state.activateTool(tool)
            onDismiss()
          }
        }

        Divider()
          .padding(.vertical, 4)
      }

      if !toolbarLayout.overflowActions.isEmpty {
        captureActionRows

        Divider()
          .padding(.vertical, 4)
      }

      InlineAreaOverflowActionRow(
        icon: "slider.horizontal.3",
        title: L10n.AnnotateUI.customizeToolbarEllipsis
      ) {
        isCustomizing = true
      }
    }
    .padding(6)
    .frame(width: 212)
  }

  /// 未钉住的动作，图标与菜单栏 / 录屏工具条 / 编辑器同源。
  @ViewBuilder
  private var captureActionRows: some View {
    ForEach(toolbarLayout.overflowActions) { action in
      InlineAreaOverflowActionRow(
        icon: action.icon,
        title: session.tooltip(for: action),
        isEnabled: session.isEnabled(action)
      ) {
        onDismiss()
        session.perform(action)
      }
    }
  }

  private var customizeContent: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 6) {
        if !toolbarLayout.overflow.isEmpty || !toolbarLayout.overflowActions.isEmpty {
          Button {
            isCustomizing = false
          } label: {
            Image(systemName: "chevron.left")
              .font(.system(size: 11, weight: .semibold))
              .frame(width: 22, height: 22)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .foregroundStyle(.secondary)
        }

        Text(L10n.AnnotateUI.customizeInlineToolbarTitle)
          .font(.system(size: 12.5, weight: .semibold))
          .lineLimit(1)

        Spacer(minLength: 0)
      }

      ScrollView(.vertical, showsIndicators: true) {
        VStack(alignment: .leading, spacing: 2) {
          ForEach(Array(toolbarLayout.pinned.enumerated()), id: \.element.id) { index, tool in
            customizeRow(
              tool: tool,
              isPinned: true,
              canMoveUp: index > 0,
              canMoveDown: index < toolbarLayout.pinned.count - 1,
              onMoveUp: { movePinned(from: index, to: index - 1) },
              onMoveDown: { movePinned(from: index, to: index + 1) }
            )
          }

          HStack(spacing: 6) {
            Image(systemName: "ellipsis.circle")
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(.secondary)
            Text(L10n.Common.more)
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(.secondary)
            Rectangle()
              .fill(Color.secondary.opacity(0.22))
              .frame(height: 1)
          }
          .padding(.horizontal, 6)
          .padding(.vertical, 6)

          ForEach(toolbarLayout.overflow) { tool in
            customizeRow(
              tool: tool,
              isPinned: false,
              canMoveUp: false,
              canMoveDown: false,
              onMoveUp: {},
              onMoveDown: {}
            )
          }

          sectionHeader(AreaSelectionStyleOption.prefersChinese ? "操作" : "Actions", icon: "bolt")

          ForEach(Array(toolbarLayout.pinnedActions.enumerated()), id: \.element.id) { index, action in
            actionCustomizeRow(
              action,
              canMoveUp: index > 0,
              canMoveDown: index < toolbarLayout.pinnedActions.count - 1,
              onMoveUp: { movePinnedAction(from: index, to: index - 1) },
              onMoveDown: { movePinnedAction(from: index, to: index + 1) }
            )
          }
          ForEach(toolbarLayout.overflowActions) { action in
            actionCustomizeRow(action, canMoveUp: false, canMoveDown: false, onMoveUp: {}, onMoveDown: {})
          }
        }
      }
      .frame(minHeight: 280, idealHeight: 340, maxHeight: 380)

      Divider()

      HStack {
        Button(L10n.AnnotateUI.restoreDefaultToolbar) {
          UserDefaults.standard.removeObject(forKey: PreferencesKeys.annotateInlineToolbarLayout)
        }
        .buttonStyle(.borderless)
        .font(.system(size: 11.5))
        .foregroundStyle(toolbarLayout == .default ? .tertiary : .secondary)
        .disabled(toolbarLayout == .default)

        Spacer()

        Button(L10n.Common.done) {
          onDismiss()
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
      }
    }
    .padding(12)
    .frame(width: 264)
  }

  private func customizeRow(
    tool: AnnotationToolType,
    isPinned: Bool,
    canMoveUp: Bool,
    canMoveDown: Bool,
    onMoveUp: @escaping () -> Void,
    onMoveDown: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 8) {
      Toggle("", isOn: pinnedBinding(tool))
        .toggleStyle(.checkbox)
        .labelsHidden()
        .disabled(isPinned && toolbarLayout.pinned.count == 1)

      Image.glyph(tool.icon)
        .frame(width: 15, height: 15)
        .foregroundStyle(isPinned ? .primary : .secondary)

      Text(tool.displayName)
        .font(.system(size: 12))
        .foregroundStyle(isPinned ? .primary : .secondary)
        .lineLimit(1)

      Spacer(minLength: 0)

      if isPinned {
        HStack(spacing: 2) {
          Button(action: onMoveUp) {
            Image(systemName: "chevron.up")
              .font(.system(size: 9.5, weight: .semibold))
              .frame(width: 18, height: 18)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .foregroundStyle(canMoveUp ? .secondary : .quaternary)
          .disabled(!canMoveUp)

          Button(action: onMoveDown) {
            Image(systemName: "chevron.down")
              .font(.system(size: 9.5, weight: .semibold))
              .frame(width: 18, height: 18)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .foregroundStyle(canMoveDown ? .secondary : .quaternary)
          .disabled(!canMoveDown)
        }
      }
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 4)
  }

  private func pinnedBinding(_ tool: AnnotationToolType) -> Binding<Bool> {
    Binding(
      get: { toolbarLayout.pinned.contains(tool) },
      set: { isOn in
        var pinned = toolbarLayout.pinned
        if isOn {
          if !pinned.contains(tool) { pinned.append(tool) }
        } else if pinned.count > 1 {
          pinned.removeAll { $0 == tool }
        }
        toolbarLayout = toolbarLayout.withPinned(pinned)
      }
    )
  }

  private func sectionHeader(_ title: String, icon: String) -> some View {
    HStack(spacing: 6) {
      Image(systemName: icon)
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.secondary)
      Text(title)
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(.secondary)
      Rectangle()
        .fill(Color.secondary.opacity(0.22))
        .frame(height: 1)
    }
    .padding(.horizontal, 6)
    .padding(.top, 10)
    .padding(.bottom, 4)
  }

  /// 勾选即钉到工具条；未勾选的留在「更多」里。
  private func actionCustomizeRow(
    _ action: InlineAnnotateAction,
    canMoveUp: Bool,
    canMoveDown: Bool,
    onMoveUp: @escaping () -> Void,
    onMoveDown: @escaping () -> Void
  ) -> some View {
    let isPinned = toolbarLayout.pinnedActions.contains(action)
    return HStack(spacing: 8) {
      Toggle("", isOn: Binding(
        get: { toolbarLayout.pinnedActions.contains(action) },
        set: { isOn in
          var actions = toolbarLayout.pinnedActions
          if isOn {
            if !actions.contains(action) { actions.append(action) }
          } else {
            actions.removeAll { $0 == action }
          }
          toolbarLayout = toolbarLayout.withPinnedActions(actions)
        }
      ))
      .toggleStyle(.checkbox)
      .labelsHidden()

      Image.glyph(action.icon)
        .frame(width: 15, height: 15)
        .foregroundStyle(isPinned ? .primary : .secondary)

      Text(action.title)
        .font(.system(size: 12))
        .foregroundStyle(isPinned ? .primary : .secondary)
        .lineLimit(1)

      Spacer(minLength: 0)

      if isPinned {
        HStack(spacing: 2) {
          Button(action: onMoveUp) {
            Image(systemName: "chevron.up")
              .font(.system(size: 9.5, weight: .semibold))
              .frame(width: 18, height: 18)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .foregroundStyle(canMoveUp ? .secondary : .quaternary)
          .disabled(!canMoveUp)

          Button(action: onMoveDown) {
            Image(systemName: "chevron.down")
              .font(.system(size: 9.5, weight: .semibold))
              .frame(width: 18, height: 18)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .foregroundStyle(canMoveDown ? .secondary : .quaternary)
          .disabled(!canMoveDown)
        }
      }
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 4)
  }

  private func movePinnedAction(from sourceIndex: Int, to targetIndex: Int) {
    var actions = toolbarLayout.pinnedActions
    guard actions.indices.contains(sourceIndex), actions.indices.contains(targetIndex) else { return }
    let item = actions.remove(at: sourceIndex)
    actions.insert(item, at: targetIndex)
    toolbarLayout = toolbarLayout.withPinnedActions(actions)
  }

  private func movePinned(from sourceIndex: Int, to targetIndex: Int) {
    var pinned = toolbarLayout.pinned
    guard pinned.indices.contains(sourceIndex), pinned.indices.contains(targetIndex) else { return }
    let item = pinned.remove(at: sourceIndex)
    pinned.insert(item, at: targetIndex)
    toolbarLayout = toolbarLayout.withPinned(pinned)
  }
}

private struct InlineAreaOverflowToolRow: View {
  let tool: AnnotationToolType
  let isSelected: Bool
  let shortcutKey: String
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image.glyph(tool.icon)
          .frame(width: 16, height: 16)
          .foregroundStyle(isSelected ? Color.accentColor : Color.primary)

        Text(tool.displayName)
          .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
          .foregroundStyle(Color.primary)
          .lineLimit(1)

        Spacer(minLength: 8)

        if isSelected {
          Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.accentColor)
        }

        if !shortcutKey.isEmpty {
          Text(shortcutKey)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
              RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.primary.opacity(0.07))
            )
        }
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(isHovering ? Color.primary.opacity(0.08) : (isSelected ? Color.accentColor.opacity(0.10) : Color.clear))
      )
      .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
    .onHover { hovering in
      isHovering = hovering
    }
  }
}

private struct InlineAreaOverflowActionRow: View {
  let icon: String
  let title: String
  var isEnabled: Bool = true
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image.glyph(icon)
          .font(.system(size: 12, weight: .medium))
          .frame(width: 16, height: 16)
          .foregroundStyle(.secondary)

        Text(title)
          .font(.system(size: 12.5))
          .foregroundStyle(Color.primary)
          .lineLimit(1)

        Spacer(minLength: 0)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(isHovering ? Color.primary.opacity(0.08) : Color.clear)
      )
      .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
    .buttonStyle(.plain)
    .disabled(!isEnabled)
    .opacity(isEnabled ? 1 : 0.4)
    .onHover { hovering in
      isHovering = hovering && isEnabled
    }
  }
}

struct InlineAreaToolGroup: View {
  let tools: [AnnotationToolType]
  let selectedTool: AnnotationToolType
  let action: (AnnotationToolType) -> Void

  var body: some View {
    HStack(spacing: InlineAreaToolbarMetrics.groupSpacing) {
      ForEach(tools, id: \.self) { tool in
        InlineAreaToolButton(tool: tool, selectedTool: selectedTool) {
          action(tool)
        }
      }
    }
  }
}

/// The Annotate window's toolbar button: bare at rest, neutral Liquid Glass under the pointer
/// and on the selected tool. No tint — the lit glass is the state.
private struct InlineAreaToolButton: View {
  let tool: AnnotationToolType
  let selectedTool: AnnotationToolType
  let action: () -> Void

  var body: some View {
    ToolbarButton(
      icon: tool.icon,
      isSelected: selectedTool == tool,
      activeGlassTint: nil,
      action: action
    )
    .frame(width: InlineAreaChrome.controlSize, height: InlineAreaChrome.controlSize)
    .tip(AnnotateToolbarHelp.text(tool.displayName, tool: tool))
    .accessibilityLabel(tool.displayName)
    .accessibilityAddTraits(selectedTool == tool ? .isSelected : [])
  }
}

/// Drag grip for the whole selection (Space-drag does the same from the canvas).
struct InlineAreaMoveHandle: View {
  @State private var isHovering = false

  var body: some View {
    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
      .font(.system(size: 13, weight: .medium))
      .foregroundStyle(Color.primary)
      .frame(width: ControlMetrics.toolbarButton, height: ControlMetrics.toolbarButton)
      .liquidGlassChrome(
        shape: Radius.controlRect(forHeight: ControlMetrics.toolbarButton),
        isVisible: isHovering
      )
      .frame(width: InlineAreaChrome.controlSize, height: InlineAreaChrome.controlSize)
      .tip(L10n.Common.withShortcut(L10n.AnnotateUI.moveSelection, "Space"))
      .accessibilityLabel(L10n.AnnotateUI.moveSelection)
      .alwaysHover { hovering in
        withAnimation(LiquidGlassTokens.hoverSpring) { isHovering = hovering }
        if hovering {
          NSCursor.openHand.set()
        } else {
          NSCursor.arrow.set()
        }
      }
  }
}

struct InlineAreaIconButton: View {
  let icon: String
  let tooltip: String
  var isEnabled: Bool = true
  /// The capture's primary action: accent-tinted glass, the same emphasis as the Annotate
  /// window's Done.
  var isProminent: Bool = false
  let action: () -> Void

  var body: some View {
    ToolbarButton(
      icon: icon,
      isSelected: isProminent,
      activeGlassTint: isProminent ? .accentColor : nil,
      action: action
    )
    .disabled(!isEnabled)
    .frame(width: InlineAreaChrome.controlSize, height: InlineAreaChrome.controlSize)
    .tip(tooltip)
    .accessibilityLabel(tooltip)
  }
}

struct InlineAreaDivider: View {
  var body: some View {
    RecordingToolbarDivider()
  }
}

struct InlineAreaPropertiesBar: View {
  @ObservedObject var state: AnnotateState
  @ObservedObject private var stampStore = AnnotateStampStore.shared
  let maxWidth: CGFloat
  let popoverEdge: Edge
  let onContentWidthChange: (CGFloat) -> Void

  private let strokeColors: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .white, .black]
  private let fillColors: [Color] = [.clear, .red, .orange, .yellow, .green, .blue, .purple, .white, .black]
  private let textBackgroundColors: [Color] = [.clear, .white, .black, .yellow, .blue]

  private var strokeColorsForActiveTool: [Color] {
    state.quickPropertiesTool == .spotlight ? [.clear] + strokeColors : strokeColors
  }

  /// Display order for inline Capture Markup properties. Every kind with
  /// `isSupportedInInlineAreaBar == true` is rendered through an exhaustive switch below.
  static let inlinePropertyDisplayOrder: [AnnotateQuickPropertyKind] = [
    .strokeColor,
    .fill,
    .textBackground,
    .blurType,
    .spotlightOpacity,
    .arrowStyle,
    .strokeWidth,
    .textFont,
    .textFontSize,
    .cornerRadius,
    .lineStyle,
    .stamp,
    .watermark,
  ]

  var body: some View {
    ZStack(alignment: .leading) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          contextPill

          ForEach(Self.inlinePropertyDisplayOrder, id: \.self) { kind in
            if state.isQuickPropertyVisible(kind) {
              inlinePropertyControl(for: kind)
            }
          }
        }
        .fixedSize(horizontal: true, vertical: false)
        .liquidGlassGroup(spacing: Spacing.xs)
        .padding(.horizontal, InlineAreaLayout.controlPanelOuterHorizontalInset / 2)
        .padding(.vertical, 5)
        .background(
          GeometryReader { proxy in
            Color.clear.preference(
              key: InlineAreaPropertiesContentWidthKey.self,
              value: proxy.size.width
            )
          }
        )
      }
      .frame(maxWidth: max(0, maxWidth - InlineAreaLayout.controlPanelOuterHorizontalInset))
    }
    .frame(width: maxWidth, height: InlineAreaLayout.propertiesHeight, alignment: .leading)
    .inlineAreaPanelChrome(cornerRadius: InlineAreaLayout.propertiesHeight / 2)
    .onPreferenceChange(InlineAreaPropertiesContentWidthKey.self) { width in
      onContentWidthChange(max(0, width))
    }
  }

  @ViewBuilder
  private func inlinePropertyControl(for kind: AnnotateQuickPropertyKind) -> some View {
    switch kind {
    case .strokeColor:
      InlineAreaColorControl(
        title: colorTitle,
        selectedColor: state.quickStrokeColorBinding,
        colors: strokeColorsForActiveTool,
        role: .annotationStroke,
        popoverEdge: popoverEdge
      )

    case .fill:
      InlineAreaColorControl(
        title: L10n.Common.fill,
        selectedColor: state.quickFillColorBinding,
        colors: fillColors,
        role: .annotationFill,
        popoverEdge: popoverEdge
      )

    case .textBackground:
      // 不提供文本样式切换：选了背景色即自动切为标签样式（与编辑器检查器一致）。
      InlineAreaColorControl(
        title: L10n.Common.background,
        selectedColor: state.quickTextBackgroundBinding,
        colors: textBackgroundColors,
        role: .textBackground,
        popoverEdge: popoverEdge
      )

    case .blurType:
      InlineAreaBlurTypePicker(selection: state.quickBlurTypeBinding)
      InlineAreaAutoRedactControl(state: state)

    case .spotlightOpacity:
      InlineAreaSliderControl(
        title: L10n.AnnotateUI.spotlightOpacity,
        icon: "circle.lefthalf.filled",
        value: state.quickSpotlightOpacityBinding,
        range: 0.1 ... 0.9,
        step: 0.01,
        displayText: "\(Int((state.quickSpotlightOpacityBinding.wrappedValue * 100).rounded()))%",
        onEditingChanged: state.setQuickPropertiesControlEditing
      )

    case .arrowStyle:
      InlineAreaArrowStyleControls(
        selectedStyle: state.quickArrowStyleBinding,
        selectedType: state.quickArrowTypeBinding,
        hasOutline: state.quickArrowOutlineBinding,
        startHead: state.quickArrowStartHeadBinding,
        endHead: state.quickArrowEndHeadBinding,
        showsEndpoints: state.quickPropertiesSupportsArrowEndpoints
      )

    case .strokeWidth:
      InlineAreaSliderControl(
        title: state.quickStrokeWidthLabel,
        icon: state.quickStrokeWidthIcon,
        value: state.quickStrokeWidthBinding,
        range: AnnotationProperties.controlValueRange,
        step: 1,
        displayText: state.quickStrokeWidthDisplayText,
        onEditingChanged: state.setQuickPropertiesControlEditing
      )

    case .textFont:
      InlineAreaPropertyGroup(title: L10n.AnnotateUI.textFont) {
        AnnotateTextFontMenu(
          selectedFontName: state.quickTextFontName,
          width: 88,
          height: InlineAreaChrome.propertyControlHeight,
          onSelect: state.setTextFont
        )
      }

    case .textFontSize:
      InlineAreaSliderControl(
        title: L10n.Common.size,
        icon: "lucide.type",
        value: state.quickTextFontSizeBinding,
        range: 12 ... 72,
        step: 1,
        displayText: "\(Int(state.quickTextFontSizeBinding.wrappedValue.rounded()))",
        onEditingChanged: state.setQuickPropertiesControlEditing
      )

    case .cornerRadius:
      InlineAreaSliderControl(
        title: L10n.Common.corners,
        icon: "app.dashed",
        value: state.quickCornerRadiusBinding,
        range: 0 ... 60,
        step: 1,
        displayText: "\(Int(state.quickCornerRadiusBinding.wrappedValue.rounded()))",
        onEditingChanged: state.setQuickPropertiesControlEditing
      )

    case .lineStyle:
      InlineAreaLineStylePicker(selection: state.quickLineStyleBinding)

    case .stamp:
      InlineAreaPropertyGroup(title: L10n.Annotate.stampTool) {
        AnnotateStampPickerButton(
          state: state,
          height: InlineAreaChrome.propertyControlHeight,
          openPanelLevel: NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1),
          popoverEdge: popoverEdge,
          usesGlassChrome: false
        )
      }

      InlineAreaSliderControl(
        title: L10n.Common.size,
        icon: "arrow.up.left.and.arrow.down.right",
        value: state.quickStampSizeBinding,
        range: AnnotateStampStore.sizeRange,
        step: 1,
        displayText: "\(Int(state.quickStampSize.rounded()))",
        onEditingChanged: state.setQuickStampSliderEditing
      )

      InlineAreaSliderControl(
        title: L10n.AnnotateStamp.opacity,
        icon: "circle.lefthalf.filled",
        value: state.quickStampOpacityBinding,
        range: AnnotateStampStore.opacityRange,
        step: 0.01,
        displayText: "\(Int((state.quickStampOpacity * 100).rounded()))%",
        onEditingChanged: state.setQuickStampSliderEditing
      )

      AnnotateStampStyleToggle(state: state)

    case .watermark:
      InlineAreaTextFieldControl(title: L10n.Common.text, text: state.quickWatermarkTextBinding)

      InlineAreaSegmentedPicker(
        title: L10n.Common.style,
        items: WatermarkStyle.allCases,
        selection: state.quickWatermarkStyleBinding,
        icon: { $0.icon },
        tooltip: \.displayName
      )

      InlineAreaSliderControl(
        title: L10n.AnnotateUI.watermarkOpacity,
        icon: "circle.lefthalf.filled",
        value: state.quickWatermarkOpacityBinding,
        range: 0.05 ... 0.65,
        step: 0.01,
        displayText: "\(Int((state.quickWatermarkOpacityBinding.wrappedValue * 100).rounded()))%",
        onEditingChanged: state.setQuickPropertiesControlEditing
      )

      InlineAreaSliderControl(
        title: L10n.Common.rotation,
        icon: "rotate.right",
        value: state.quickWatermarkRotationBinding,
        range: -45 ... 45,
        step: 1,
        displayText: "\(Int(state.quickWatermarkRotationBinding.wrappedValue.rounded()))deg",
        onEditingChanged: state.setQuickPropertiesControlEditing
      )

    case .translation, .annotationRotation, .highlighterTextSnapping,
         .measureAxis, .measureUnit, .magnifier:
      EmptyView()
    }
  }

  private var colorTitle: String {
    state.quickPropertiesTool == .text ? L10n.Common.text : L10n.Common.color
  }

  private var contextPill: some View {
    HStack(spacing: 6) {
      GlyphView(name: state.quickPropertiesTool?.icon ?? "slider.horizontal.3", pointSize: 11, weight: .bold)

      Text(state.quickPropertiesContextTitle)
        .font(.system(size: 11, weight: .semibold))
        .lineLimit(1)
        .truncationMode(.tail)
    }
    .foregroundColor(InlineAreaChrome.primaryText)
    .padding(.horizontal, 8)
    .frame(height: InlineAreaChrome.propertyControlHeight)
    .frame(maxWidth: 142)
    .background(
      Capsule()
        .fill(InlineAreaChrome.itemBackground)
    )
  }
}

private struct InlineAreaPropertiesContentWidthKey: PreferenceKey {
  static var defaultValue: CGFloat = 0

  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

private struct InlineAreaColorControl: View {
  let title: String
  @Binding var selectedColor: Color
  let colors: [Color]
  let role: AnnotateColorPaletteRole
  let popoverEdge: Edge

  @ObservedObject private var paletteStore = AnnotateColorPaletteStore.shared
  @State private var showsPopover = false

  var body: some View {
    InlineAreaPropertyGroup(title: title) {
      HStack(spacing: 5) {
        Button {
          showsPopover.toggle()
        } label: {
          HStack(spacing: 5) {
            InlineAreaColorSwatch(color: selectedColor, isSelected: false, size: 15)
            Image(systemName: "chevron.down")
              .font(.system(size: 8, weight: .bold))
              .foregroundColor(InlineAreaChrome.secondaryText)
          }
          .frame(width: 40, height: InlineAreaChrome.propertyControlHeight)
          .background(
            RoundedRectangle(cornerRadius: InlineAreaChrome.controlCornerRadius, style: .continuous)
              .fill(InlineAreaChrome.itemBackground)
          )
        }
        .buttonStyle(.plain)
        .tip(title)
        .popover(isPresented: $showsPopover, arrowEdge: popoverEdge) {
          InlineAreaColorPopover(
            title: title,
            selectedColor: $selectedColor,
            colors: colors,
            role: role
          ) {
            showsPopover = false
          }
        }

        ForEach(Array(paletteStore.favoriteColors(for: role).prefix(3)), id: \.self) { color in
          Button {
            selectedColor = color
          } label: {
            InlineAreaColorSwatch(
              color: color,
              isSelected: AnnotateColorPaletteStore.colorsMatch(selectedColor, color),
              size: 15
            )
            .frame(width: 20, height: InlineAreaChrome.propertyControlHeight)
          }
          .buttonStyle(.plain)
          .tip(L10n.Common.favorite)
          .annotateColorDraggable(color, sourceFavoriteRole: role)
        }
      }
    }
  }
}

private struct InlineAreaColorPopover: View {
  let title: String
  @Binding var selectedColor: Color
  let colors: [Color]
  let role: AnnotateColorPaletteRole
  let dismiss: () -> Void

  @ObservedObject private var paletteStore = AnnotateColorPaletteStore.shared
  @State private var draftCustomColor = Color.red
  @State private var activeDraftTarget: ColorDraftTarget?
  @State private var originalSelectedColor: Color?
  @State private var showsFavoriteSelectionPopover = false

  private enum ColorDraftTarget {
    case customPalette
    case favorite
  }

  private let columns = Array(repeating: GridItem(.fixed(24), spacing: 8), count: 5)

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title)
        .font(Typography.labelMedium)
        .foregroundColor(.secondary)
        .lineLimit(1)

      let favorites = favoriteColors
      if !favorites.isEmpty {
        Text(L10n.Common.favorite)
          .font(Typography.labelSmall)
          .foregroundColor(.secondary)

        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
          ForEach(favorites, id: \.self) { color in
            favoriteColorButton(color)
          }

          if canAddFavorite {
            favoriteDropSlot
          }
        }
      } else {
        Text(L10n.Common.favorite)
          .font(Typography.labelSmall)
          .foregroundColor(.secondary)

        favoriteEmptyDropTarget
      }

      Divider()

      Text(L10n.Common.colors)
        .font(Typography.labelSmall)
        .foregroundColor(.secondary)

      LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
        ForEach(colors, id: \.self) { color in
          paletteColorButton(color, overlayAction: nil, overlayHelp: "")
        }

        ForEach(paletteStore.customColors, id: \.self) { color in
          paletteColorButton(
            color,
            overlayAction: {
              paletteStore.removeColor(color)
            },
            overlayHelp: L10n.Common.deleteAction
          )
        }

        if activeDraftTarget == .customPalette {
          draftCustomColorButton
        }

        if activeDraftTarget != .customPalette {
          Button {
            beginCustomColorDraft()
          } label: {
            AnnotateAddColorSwatch(size: 22)
          }
          .buttonStyle(.plain)
          .tip(L10n.Common.custom)
          .accessibilityLabel(L10n.Common.custom)
        }
      }

      if activeDraftTarget == .customPalette {
        colorPickerPanel
          .padding(.top, 2)
      }
    }
    .padding(12)
    .frame(width: 196, alignment: .leading)
    .onAppear {
      syncDraftColor(with: selectedColor)
    }
    .onChange(of: selectedColor) { color in
      syncDraftColor(with: color)
    }
    .onChange(of: favoriteColors.count) { count in
      if count >= AnnotateColorPaletteStore.maximumFavoriteColorCount {
        closeFavoriteSelectionPopover()
      }
    }
    .onDisappear {
      showsFavoriteSelectionPopover = false
      cancelCustomColorDraftIfNeeded(keepFavoriteSelectionPopoverOpen: false)
    }
  }

  private var favoriteColors: [Color] {
    paletteStore.favoriteColors(for: role)
  }

  private var canAddFavorite: Bool {
    favoriteColors.count < AnnotateColorPaletteStore.maximumFavoriteColorCount
  }

  private var favoriteVaultColors: [Color] {
    guard canAddFavorite else { return [] }

    return (colors + paletteStore.customColors).reduce(into: [Color]()) { result, color in
      guard !AnnotateColorPaletteStore.isClear(color),
            !paletteStore.isFavorite(color, for: role),
            !result.contains(where: { AnnotateColorPaletteStore.colorsMatch($0, color) })
      else {
        return
      }

      result.append(color)
    }
  }

  private var favoriteDropSlot: some View {
    InlineAreaFavoriteDropSlot(
      onTap: showFavoriteSelectionPopover
    ) { payload in
      handleFavoriteDrop(payload)
    }
    .popover(isPresented: $showsFavoriteSelectionPopover, arrowEdge: .trailing) {
      favoriteSelectionPopover
    }
  }

  private var favoriteEmptyDropTarget: some View {
    InlineAreaFavoriteEmptyDropTarget(
      onTap: showFavoriteSelectionPopover
    ) { payload in
      handleFavoriteDrop(payload)
    }
    .popover(isPresented: $showsFavoriteSelectionPopover, arrowEdge: .trailing) {
      favoriteSelectionPopover
    }
  }

  private var favoriteSelectionPopover: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(L10n.Common.colors)
        .font(Typography.labelSmall)
        .foregroundColor(.secondary)

      LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
        ForEach(favoriteVaultColors, id: \.self) { color in
          favoriteVaultColorButton(color)
        }

        if activeDraftTarget == .favorite {
          draftFavoriteColorButton
        }

        if activeDraftTarget != .favorite && canAddFavorite {
          Button {
            beginFavoriteColorDraft()
          } label: {
            AnnotateAddColorSwatch(size: 22)
          }
          .buttonStyle(.plain)
          .tip(L10n.Common.custom)
          .accessibilityLabel(L10n.Common.custom)
        }
      }

      if activeDraftTarget == .favorite {
        colorPickerPanel
          .padding(.top, 2)
      }
    }
    .padding(12)
    .frame(width: 196, alignment: .leading)
    .onDisappear {
      if activeDraftTarget == .favorite {
        cancelColorDraft(keepFavoriteSelectionPopoverOpen: false)
      }
    }
  }

  private var draftFavoriteColorButton: some View {
    InlineAreaColorSwatch(
      color: draftCustomColor,
      isSelected: true,
      size: 22
    )
    .contentShape(Circle())
    .onTapGesture {
      selectedColor = draftCustomColor
    }
    .frame(width: 24, height: 24)
    .tip(L10n.Common.custom)
  }

  private var draftCustomColorButton: some View {
    InlineAreaColorSwatch(
      color: draftCustomColor,
      isSelected: AnnotateColorPaletteStore.colorsMatch(selectedColor, draftCustomColor),
      size: 22
    )
    .contentShape(Circle())
    .onTapGesture {
      selectedColor = draftCustomColor
    }
    .frame(width: 24, height: 24)
    .tip(L10n.Common.custom)
  }

  private var colorPickerPanel: some View {
    AnnotateCustomColorPickerPanel(
      selectedColor: $selectedColor,
      draftColor: $draftCustomColor,
      onCancel: {
        cancelColorDraft()
      },
      onApply: applyColorDraft
    )
  }

  private func favoriteVaultColorButton(_ color: Color) -> some View {
    InlineAreaPaletteColorButton(
      color: color,
      title: AnnotateColorPaletteStore.isClear(color) ? L10n.Common.none : title,
      isSelected: AnnotateColorPaletteStore.colorsMatch(selectedColor, color),
      sourceFavoriteRole: nil,
      overlayAction: nil,
      overlayHelp: "",
      onSelect: {
        addVaultColorToFavorites(color)
      }
    )
  }

  private func syncDraftColor(with color: Color) {
    guard !AnnotateColorPaletteStore.isClear(color) else { return }
    draftCustomColor = color
  }

  private func selectColorAndDismiss(_ color: Color) {
    originalSelectedColor = nil
    activeDraftTarget = nil
    showsFavoriteSelectionPopover = false
    selectedColor = color
    dismiss()
  }

  private func beginCustomColorDraft() {
    showsFavoriteSelectionPopover = false
    beginColorDraft(target: .customPalette)
  }

  private func showFavoriteSelectionPopover() {
    guard canAddFavorite else {
      closeFavoriteSelectionPopover()
      return
    }

    if activeDraftTarget == .customPalette {
      cancelColorDraft()
    }

    showsFavoriteSelectionPopover = true
  }

  private func beginFavoriteColorDraft() {
    guard canAddFavorite else {
      closeFavoriteSelectionPopover()
      return
    }

    beginColorDraft(target: .favorite)
  }

  private func beginColorDraft(target: ColorDraftTarget) {
    if activeDraftTarget != nil {
      cancelColorDraft()
    }

    originalSelectedColor = selectedColor
    syncDraftColor(with: selectedColor)
    selectedColor = draftCustomColor
    activeDraftTarget = target
  }

  private func applyColorDraft() {
    guard !AnnotateColorPaletteStore.isClear(draftCustomColor) else { return }

    let target = activeDraftTarget

    switch target {
    case .customPalette:
      paletteStore.addColor(draftCustomColor)
    case .favorite:
      guard canAddFavorite else {
        cancelColorDraft(keepFavoriteSelectionPopoverOpen: false)
        return
      }

      paletteStore.addColor(draftCustomColor)
      paletteStore.addFavorite(draftCustomColor, for: role)
    case nil:
      return
    }

    selectedColor = draftCustomColor
    originalSelectedColor = nil
    activeDraftTarget = nil
    if target == .favorite {
      showsFavoriteSelectionPopover = false
    }
  }

  private func cancelColorDraft(keepFavoriteSelectionPopoverOpen: Bool = true) {
    let target = activeDraftTarget
    let shouldKeepFavoriteSelectionPopover = target == .favorite && keepFavoriteSelectionPopoverOpen

    guard let originalSelectedColor else {
      activeDraftTarget = nil
      if target == .favorite {
        showsFavoriteSelectionPopover = shouldKeepFavoriteSelectionPopover
      }
      return
    }

    selectedColor = originalSelectedColor
    draftCustomColor = originalSelectedColor
    self.originalSelectedColor = nil
    activeDraftTarget = nil
    if target == .favorite {
      showsFavoriteSelectionPopover = shouldKeepFavoriteSelectionPopover
    }
  }

  private func cancelCustomColorDraftIfNeeded(keepFavoriteSelectionPopoverOpen: Bool = true) {
    guard activeDraftTarget != nil else { return }
    cancelColorDraft(keepFavoriteSelectionPopoverOpen: keepFavoriteSelectionPopoverOpen)
  }

  private func closeFavoriteSelectionPopover() {
    showsFavoriteSelectionPopover = false
    if activeDraftTarget == .favorite {
      cancelColorDraft(keepFavoriteSelectionPopoverOpen: false)
    }
  }

  private func addVaultColorToFavorites(_ color: Color) {
    guard canAddFavorite else {
      closeFavoriteSelectionPopover()
      return
    }

    originalSelectedColor = nil
    activeDraftTarget = nil
    paletteStore.addFavorite(color, for: role)
    selectedColor = color
    showsFavoriteSelectionPopover = false
  }

  private func favoriteColorButton(_ color: Color) -> some View {
    InlineAreaPaletteColorButton(
      color: color,
      title: AnnotateColorPaletteStore.isClear(color) ? L10n.Common.none : title,
      isSelected: AnnotateColorPaletteStore.colorsMatch(selectedColor, color),
      sourceFavoriteRole: role,
      overlayAction: {
        paletteStore.removeFavorite(color, for: role)
      },
      overlayHelp: L10n.Common.deleteAction,
      onDropPayload: { payload in
        handleFavoriteDrop(payload, targetColor: color)
      },
      onSelect: {
        selectColorAndDismiss(color)
      }
    )
  }

  private func paletteColorButton(
    _ color: Color,
    overlayAction: (() -> Void)?,
    overlayHelp: String
  ) -> some View {
    InlineAreaPaletteColorButton(
      color: color,
      title: AnnotateColorPaletteStore.isClear(color) ? L10n.Common.none : title,
      isSelected: AnnotateColorPaletteStore.colorsMatch(selectedColor, color),
      sourceFavoriteRole: nil,
      overlayAction: overlayAction,
      overlayHelp: overlayHelp,
      onSelect: {
        selectColorAndDismiss(color)
      }
    )
  }

  private func handleFavoriteDrop(_ payload: AnnotateColorDragPayload) {
    guard canAcceptFavoriteDrop(payload) else { return }

    paletteStore.acceptFavoriteDrop(
      payload,
      for: role
    )
    if !canAddFavorite {
      closeFavoriteSelectionPopover()
    }
  }

  private func handleFavoriteDrop(
    _ payload: AnnotateColorDragPayload,
    targetColor: Color
  ) {
    guard canAcceptFavoriteDrop(payload) else { return }

    paletteStore.acceptFavoriteDrop(
      payload,
      for: role,
      targetColor: targetColor
    )
    if !canAddFavorite {
      closeFavoriteSelectionPopover()
    }
  }

  private func canAcceptFavoriteDrop(_ payload: AnnotateColorDragPayload) -> Bool {
    paletteStore.isFavorite(payload.color, for: role) || canAddFavorite
  }
}

private struct InlineAreaPaletteColorButton: View {
  let color: Color
  let title: String
  let isSelected: Bool
  let sourceFavoriteRole: AnnotateColorPaletteRole?
  let overlayAction: (() -> Void)?
  let overlayHelp: String
  var onDropPayload: ((AnnotateColorDragPayload) -> Void)? = nil
  let onSelect: () -> Void

  var body: some View {
    if let onDropPayload {
      content
        .onDrop(of: AnnotateColorDragPayload.supportedContentTypes, isTargeted: $isDropTargeted) { providers in
          AnnotateColorDragPayload.load(from: providers) { payload in
            guard let payload else { return }
            onDropPayload(payload)
          }
        }
    } else {
      content
    }
  }

  @State private var isDropTargeted = false

  private var content: some View {
    ZStack(alignment: .topTrailing) {
      InlineAreaColorSwatch(
        color: color,
        isSelected: isSelected,
        size: 22
      )
      .contentShape(Circle())
      .onTapGesture(perform: onSelect)
      .tip(title)
      .annotateColorDraggable(color, sourceFavoriteRole: sourceFavoriteRole)

      if let overlayAction {
        Button(action: overlayAction) {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 11, weight: .semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(Color.white, Color.secondary.opacity(0.9))
            .background(
              Circle()
                .fill(InlineAreaChrome.itemBackground)
                .frame(width: 8, height: 8)
            )
        }
        .buttonStyle(.plain)
        .offset(x: 5, y: -5)
        .tip(overlayHelp)
      }

      if isDropTargeted {
        Circle()
          .stroke(Color.accentColor.opacity(0.75), lineWidth: 2)
          .frame(width: 28, height: 28)
      }
    }
    .frame(width: 24, height: 24)
  }
}

private struct InlineAreaFavoriteEmptyDropTarget: View {
  let onTap: () -> Void
  let onDropPayload: (AnnotateColorDragPayload) -> Void

  @State private var isTargeted = false

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: isTargeted ? "arrow.down" : "plus")
        .font(.system(size: 10, weight: .semibold))
        .foregroundColor(isTargeted ? .accentColor : .secondary)
        .frame(width: 24, height: 24)
        .background(Circle().fill(isTargeted ? Color.accentColor.opacity(0.1) : InlineAreaChrome.itemBackground.opacity(0.75)))
        .overlay(
          Circle()
            .stroke(
              isTargeted ? Color.accentColor.opacity(0.65) : Color.secondary.opacity(0.35),
              style: StrokeStyle(lineWidth: 1, dash: [3, 2])
            )
        )

      Text(L10n.Common.dragColorsHere)
        .font(Typography.labelSmall)
        .lineLimit(1)
    }
    .foregroundColor(isTargeted ? .accentColor : .secondary)
    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
    .contentShape(Rectangle())
    .tip(L10n.Common.custom)
    .accessibilityLabel(L10n.Common.custom)
    .onTapGesture(perform: onTap)
    .accessibilityAddTraits(.isButton)
    .onDrop(of: AnnotateColorDragPayload.supportedContentTypes, isTargeted: $isTargeted) { providers in
      AnnotateColorDragPayload.load(from: providers) { payload in
        guard let payload else { return }
        onDropPayload(payload)
      }
    }
  }
}

private struct InlineAreaFavoriteDropSlot: View {
  let onTap: () -> Void
  let onDropPayload: (AnnotateColorDragPayload) -> Void

  @State private var isTargeted = false

  var body: some View {
    Image(systemName: isTargeted ? "arrow.down" : "plus")
      .font(.system(size: 9, weight: .semibold))
      .foregroundColor(isTargeted ? .accentColor : .secondary)
      .frame(width: 22, height: 22)
      .background(Circle().fill(InlineAreaChrome.itemBackground.opacity(0.75)))
      .overlay(
        Circle()
          .stroke(
            isTargeted ? Color.accentColor.opacity(0.65) : Color.secondary.opacity(0.35),
            style: StrokeStyle(lineWidth: 1, dash: [3, 2])
          )
      )
      .frame(width: 24, height: 24)
      .tip(L10n.Common.custom)
      .contentShape(Circle())
      .onTapGesture(perform: onTap)
      .accessibilityLabel(L10n.Common.custom)
      .accessibilityAddTraits(.isButton)
      .onDrop(of: AnnotateColorDragPayload.supportedContentTypes, isTargeted: $isTargeted) { providers in
        AnnotateColorDragPayload.load(from: providers) { payload in
          guard let payload else { return }
          onDropPayload(payload)
        }
      }
  }
}

private struct InlineAreaColorSwatch: View {
  let color: Color
  let isSelected: Bool
  let size: CGFloat

  var body: some View {
    ZStack {
      Circle()
        .fill(AnnotateColorPaletteStore.isClear(color) ? Color.clear : color)
        .frame(width: size, height: size)
        .overlay(
          Circle()
            .strokeBorder(
              isSelected ? Color.accentColor : Color.primary.opacity(0.32),
              lineWidth: isSelected ? 2 : 1
            )
        )

      if AnnotateColorPaletteStore.isClear(color) {
        Image(systemName: "slash.circle")
          .font(.system(size: max(9, size * 0.5), weight: .semibold))
          .foregroundColor(InlineAreaChrome.secondaryText)
      }
    }
  }
}
private struct InlineAreaSegmentedPicker<Item: Identifiable & Equatable>: View {
  let title: String
  let items: [Item]
  @Binding var selection: Item
  let icon: (Item) -> String
  var isFlipped: ((Item) -> Bool)? = nil
  let tooltip: KeyPath<Item, String>

  var body: some View {
    InlineAreaPropertyGroup(title: title) {
      HStack(spacing: 4) {
        ForEach(items) { item in
          Button {
            selection = item
          } label: {
            GlyphView(name: icon(item), pointSize: 12, weight: .medium)
              .scaleEffect(x: 1, y: isFlipped?(item) == true ? -1 : 1)
              .foregroundColor(selection == item ? Color.primary : InlineAreaChrome.secondaryText)
              .frame(width: 25, height: InlineAreaChrome.propertyControlHeight)
              .liquidGlassControl(isActive: selection == item, activeGlassTint: nil)
          }
          .buttonStyle(.plain)
          .tip(item[keyPath: tooltip])
        }
      }
    }
  }
}


private struct InlineAreaBlurTypePicker: View {
  @Binding var selection: BlurType

  var body: some View {
    InlineAreaPropertyGroup(title: L10n.AnnotateUI.blurType) {
      HStack(spacing: 4) {
        ForEach(BlurType.primaryCases) { blurType in
          Button {
            selection = blurType
          } label: {
            BlurStyleGlyphView(blurType: blurType, size: 13)
              .foregroundColor(selection == blurType ? Color.primary : InlineAreaChrome.secondaryText)
              .frame(width: 25, height: InlineAreaChrome.propertyControlHeight)
              .liquidGlassControl(isActive: selection == blurType, activeGlassTint: nil)
          }
          .buttonStyle(.plain)
          .tip(blurType.displayName)
          .accessibilityLabel(blurType.displayName)
        }
      }
    }
  }
}

private struct InlineAreaAutoRedactControl: View {
  @ObservedObject var state: AnnotateState

  var body: some View {
    InlineAreaPropertyGroup(title: L10n.AnnotateUI.autoRedact) {
      HStack(spacing: 4) {
        button(
          icon: state.isSensitiveRedactionScanning ? "hourglass" : "shield.lefthalf.filled",
          help: state.isSensitiveRedactionScanning
            ? L10n.AnnotateUI.autoRedactionScanning
            : L10n.AnnotateUI.autoRedactSensitiveData
        ) {
          state.autoRedactSensitiveData()
        }

        Button {
          state.autoRedactChat()
        } label: {
          Group {
            if state.isChatRedactionScanning {
              GlyphView(name: "hourglass", pointSize: 12, weight: .medium)
            } else {
              ChatPrivacyGlyphView(size: 13)
            }
          }
          .foregroundColor(InlineAreaChrome.secondaryText)
          .frame(width: 25, height: InlineAreaChrome.propertyControlHeight)
          .liquidGlassControl(isActive: false, activeGlassTint: nil)
        }
        .buttonStyle(.plain)
        .tip(state.isChatRedactionScanning ? L10n.SuperAnnotate.chatRedactScanning : L10n.SuperAnnotate.chatRedact)
        .accessibilityLabel(L10n.SuperAnnotate.chatRedact)

        ForEach(AnnotateVisualRedactionTarget.allCases, id: \.self) { target in
          button(icon: target.quickPropertiesIcon, help: L10n.AnnotateUI.autoRedact(target)) {
            state.autoRedactVisual(target)
          }
        }
      }
      .disabled(!state.hasImage || state.isAnyAutoRedactionScanning)
      .opacity(!state.hasImage || state.isAnyAutoRedactionScanning ? 0.4 : 1)
    }
  }

  private func button(icon: String, help: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      GlyphView(name: icon, pointSize: 12, weight: .medium)
        .foregroundColor(InlineAreaChrome.secondaryText)
        .frame(width: 25, height: InlineAreaChrome.propertyControlHeight)
        .liquidGlassControl(isActive: false, activeGlassTint: nil)
    }
    .buttonStyle(.plain)
    .tip(help)
    .accessibilityLabel(help)
  }
}

private struct InlineAreaArrowStyleControls: View {
  @Binding var selectedStyle: ArrowStyle
  @Binding var selectedType: ArrowType
  @Binding var hasOutline: Bool
  @Binding var startHead: ArrowEndpointStyle
  @Binding var endHead: ArrowEndpointStyle
  let showsEndpoints: Bool

  var body: some View {
    InlineAreaPropertyGroup(title: L10n.AnnotateUI.arrowPath) {
      HStack(spacing: 4) {
        ForEach(ArrowStyle.allCases) { style in
          Button {
            selectedStyle = style
          } label: {
            ArrowPathIcon(style: style)
              .foregroundColor(selectedStyle == style ? Color.primary : InlineAreaChrome.secondaryText)
              .frame(width: 25, height: InlineAreaChrome.propertyControlHeight)
              .liquidGlassControl(isActive: selectedStyle == style, activeGlassTint: nil)
          }
          .buttonStyle(.plain)
          .tip(style.displayName)
        }
      }
    }

    InlineAreaPropertyGroup(title: L10n.Common.style) {
      HStack(spacing: 4) {
        ForEach(ArrowType.allCases) { type in
          Button {
            selectedType = type
          } label: {
            ArrowBodyIcon(type: type)
              .foregroundColor(selectedType == type ? Color.primary : InlineAreaChrome.secondaryText)
              .frame(width: 25, height: InlineAreaChrome.propertyControlHeight)
              .liquidGlassControl(isActive: selectedType == type, activeGlassTint: nil)
          }
          .buttonStyle(.plain)
          .tip(type.displayName)
        }
      }
    }

    InlineAreaPropertyGroup(title: L10n.SuperAnnotate.arrowOutline) {
      Button {
        hasOutline.toggle()
      } label: {
        ArrowOutlineIcon(isActive: hasOutline)
          .foregroundColor(hasOutline ? Color.primary : InlineAreaChrome.secondaryText)
          .frame(width: 25, height: InlineAreaChrome.propertyControlHeight)
          .liquidGlassControl(isActive: hasOutline, activeGlassTint: nil)
      }
      .buttonStyle(.plain)
      .tip(L10n.SuperAnnotate.arrowOutlineHelp)
      .accessibilityLabel(L10n.SuperAnnotate.arrowOutline)
      .accessibilityValue(hasOutline ? L10n.Common.on : L10n.Common.off)
    }

    if showsEndpoints {
      InlineAreaPropertyGroup(title: L10n.AnnotateUI.arrowEndpoints) {
        HStack(spacing: 4) {
          ArrowEndpointPopoverButton(
            title: L10n.AnnotateUI.arrowStartHead,
            selection: $startHead,
            isStart: true,
            height: InlineAreaChrome.propertyControlHeight
          )
          ArrowEndpointPopoverButton(
            title: L10n.AnnotateUI.arrowEndHead,
            selection: $endHead,
            isStart: false,
            height: InlineAreaChrome.propertyControlHeight
          )
        }
      }
    }
  }
}

private struct InlineAreaLineStylePicker: View {
  @Binding var selection: LineDashStyle

  var body: some View {
    InlineAreaPropertyGroup(title: L10n.AnnotateUI.lineStyle) {
      HStack(spacing: 4) {
        ForEach(LineDashStyle.allCases) { style in
          Button {
            selection = style
          } label: {
            LineStyleIcon(style: style)
              .foregroundColor(selection == style ? Color.primary : InlineAreaChrome.secondaryText)
              .frame(width: 25, height: InlineAreaChrome.propertyControlHeight)
              .liquidGlassControl(isActive: selection == style, activeGlassTint: nil)
          }
          .buttonStyle(.plain)
          .tip(style.displayName)
        }
      }
    }
  }
}

struct InlineAreaSliderControl: View {
  static let valueReadoutMinWidth: CGFloat = 44

  let title: String
  let icon: String
  @Binding var value: CGFloat
  let range: ClosedRange<CGFloat>
  let step: CGFloat
  let displayText: String
  let onEditingChanged: (Bool) -> Void

  var body: some View {
    InlineAreaPropertyGroup(title: title) {
      HStack(spacing: 6) {
        GlyphView(name: icon, pointSize: 10, weight: .semibold)
          .foregroundColor(InlineAreaChrome.secondaryText)

        Slider(
          value: $value.stepped(by: step, in: range),
          in: range,
          onEditingChanged: onEditingChanged
        )
        .frame(width: 58)
        .controlSize(.small)

        Text(displayText)
          .font(.system(size: 10, weight: .medium))
          .foregroundColor(InlineAreaChrome.secondaryText)
          .lineLimit(1)
          .monospacedDigit()
          .frame(minWidth: Self.valueReadoutMinWidth, alignment: .trailing)
      }
    }
  }
}

private struct InlineAreaTextFieldControl: View {
  let title: String
  @Binding var text: String

  var body: some View {
    InlineAreaPropertyGroup(title: title) {
      TextField("", text: $text)
        .textFieldStyle(.plain)
        .font(.system(size: 11, weight: .medium))
        .foregroundColor(InlineAreaChrome.primaryText)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(width: 112, height: InlineAreaChrome.propertyControlHeight)
        .background(
          RoundedRectangle(cornerRadius: InlineAreaChrome.controlCornerRadius, style: .continuous)
            .fill(InlineAreaChrome.itemBackground)
        )
    }
  }
}

private struct InlineAreaPropertyGroup<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content

  var body: some View {
    HStack(spacing: 6) {
      Text(title)
        .font(.system(size: 10, weight: .semibold))
        .foregroundColor(InlineAreaChrome.secondaryText)
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .fixedSize(horizontal: true, vertical: false)

      content
    }
  }
}

/// The AI dock with its result pills, stacked away from the selection edge it sits on.
private struct InlineAreaIntelligenceDock: View {
  @ObservedObject var state: AnnotateState
  let growsDown: Bool
  let maxWidth: CGFloat

  var body: some View {
    VStack(spacing: 10) {
      if growsDown {
        AnnotateAIDockView(state: state, maxWidth: maxWidth)
        AnnotateAutoTranslatePill(state: state)
        AnnotateAgentNoticePill(agent: state.agent, state: state)
      } else {
        AnnotateAgentNoticePill(agent: state.agent, state: state)
        AnnotateAutoTranslatePill(state: state)
        AnnotateAIDockView(state: state, maxWidth: maxWidth)
      }
    }
  }
}

private struct InlineAreaIntelligenceDockWidthKey: PreferenceKey {
  static var defaultValue: CGFloat = 0

  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
    value = max(value, nextValue())
  }
}

/// Hosts Apple's translation task for Auto Translate on exactly one of the session's panels.
private struct InlineAreaTranslationHost: ViewModifier {
  let state: AnnotateState
  let isEnabled: Bool

  func body(content: Content) -> some View {
    if isEnabled {
      content.modifier(AnnotateAppleTranslationHost(state: state))
    } else {
      content
    }
  }
}

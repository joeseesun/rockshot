/**
 * [INPUT]: 依赖 QuickAccessPinWindowState 的锁定/穿透状态；依赖 QuickAccessSuperPinModels 的
 *          QuickAccessPinKeyCommand 与 QuickAccessPinGhostMetrics；依赖 DiagnosticLogger 记录拖拽归属。
 * [OUTPUT]: 提供 PinWindowDragDecider（背景拖拽归属判定）与 QuickAccessPinWindow（无边框钉图面板）。
 * [POS]: 钉图的窗口层。它决定鼠标何时放行（锁定、穿透、⌥ 临时可交互），把键盘命令与背景拖拽
 *        交给 QuickAccessPinWindowManager 里的控制器与 QuickAccessSuperPinController，自己不持有业务状态。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import Combine

/// Per-gesture decision logic for pin-window background dragging.
///
/// The policy is native-first: every eligible drag starts as `.tracking`,
/// events keep flowing to AppKit untouched, and only when the frame stays put
/// past a small movement threshold does the decider step in. It first asks
/// the window server to run the drag (`performDrag(with:)`), which keeps
/// cross-display moves, Spaces and menu-bar constraints native. If the frame
/// still stays put, the manual path takes ownership for the rest of the
/// gesture. If the system moves the frame before the manual path owns it,
/// the gesture is ceded back so exactly one mode owns it.
struct PinWindowDragDecider: Equatable {
  enum Mode: Equatable {
    case idle
    case tracking(startScreenPoint: NSPoint, grabOffset: NSPoint, initialFrameOrigin: NSPoint)
    case systemDragRequested(requestTimestamp: TimeInterval, grabOffset: NSPoint, frameOrigin: NSPoint)
    case manual(grabOffset: NSPoint)
    case native
  }

  enum Action: Equatable {
    /// Let AppKit handle the event untouched.
    case forward
    /// Hand the gesture to the window server via `performDrag(with:)`.
    case beginSystemDrag
    /// Move the window to this screen origin and consume the event.
    case move(to: NSPoint)
  }

  static let movementThreshold: CGFloat = 4

  /// How long the frame may stay put after the system-drag request before
  /// the manual path takes over. Dragged events are coalesced, so distance
  /// alone would fall back before the window server reports the first move
  /// of a drag it accepted, and the two would fight over the frame.
  static let systemDragFallbackDelay: TimeInterval = 0.1

  /// How far the frame may deviate from the recorded origin before it counts
  /// as "the system moved the window". Live drags can be subject to
  /// point/pixel snapping, so exact equality would false-trigger the
  /// native-first backoff.
  static let systemMoveTolerance: CGFloat = 2

  private(set) var mode: Mode = .idle

  var isManual: Bool {
    if case .manual = mode { return true }
    return false
  }

  /// Whether this window moves the frame itself (or may start to), so its
  /// event handling must stay attached to the gesture. A drag the window
  /// server owns follows the cursor on its own and may never send a mouse-up.
  var isWindowDriven: Bool {
    switch mode {
    case .tracking, .manual:
      return true
    case .idle, .systemDragRequested, .native:
      return false
    }
  }

  /// Whether the decider took the gesture away from the click path, so the
  /// trailing mouse-up must not reach the content underneath.
  var ownsGesture: Bool {
    switch mode {
    case .systemDragRequested, .manual:
      return true
    case .idle, .tracking, .native:
      return false
    }
  }

  /// Starts tracking a new eligible background drag. Always resets first so
  /// stale state can never leak into the next gesture.
  mutating func begin(startScreenPoint: NSPoint, grabOffset: NSPoint, initialFrameOrigin: NSPoint) {
    mode = .tracking(
      startScreenPoint: startScreenPoint,
      grabOffset: grabOffset,
      initialFrameOrigin: initialFrameOrigin
    )
  }

  /// Evaluates a drag update and returns what the window should do with it.
  /// `timestamp` is the event's system-uptime timestamp.
  mutating func dragged(
    screenPoint: NSPoint,
    currentFrameOrigin: NSPoint,
    timestamp: TimeInterval
  ) -> Action {
    switch mode {
    case .idle, .native:
      return .forward
    case let .tracking(start, offset, initialOrigin):
      // The system moved the frame: native background dragging owns this
      // gesture.
      guard !frameMoved(currentFrameOrigin, from: initialOrigin) else {
        mode = .native
        return .forward
      }
      guard distance(from: start, to: screenPoint) >= Self.movementThreshold else {
        return .forward
      }
      mode = .systemDragRequested(
        requestTimestamp: timestamp,
        grabOffset: offset,
        frameOrigin: currentFrameOrigin
      )
      return .beginSystemDrag
    case let .systemDragRequested(requestTimestamp, offset, origin):
      // The frame moved: the window server accepted the drag.
      guard !frameMoved(currentFrameOrigin, from: origin) else {
        mode = .native
        return .forward
      }
      guard timestamp - requestTimestamp >= Self.systemDragFallbackDelay else {
        return .forward
      }
      return applyingManualMove(screenPoint: screenPoint, grabOffset: offset)
    case let .manual(offset):
      // Once manual, keep ownership until mouse-up. Native dragging already
      // had its chance while tracking; a frame the system adjusted mid-drag
      // (crossing displays, backing-scale changes) must not strand the
      // gesture with nobody moving the window.
      return applyingManualMove(screenPoint: screenPoint, grabOffset: offset)
    }
  }

  /// Ends the gesture: mouse-up, cancellation, or the left button found
  /// released mid-gesture.
  mutating func end() {
    mode = .idle
  }

  private func distance(from start: NSPoint, to end: NSPoint) -> CGFloat {
    hypot(end.x - start.x, end.y - start.y)
  }

  private func frameMoved(_ origin: NSPoint, from reference: NSPoint) -> Bool {
    abs(origin.x - reference.x) > Self.systemMoveTolerance
      || abs(origin.y - reference.y) > Self.systemMoveTolerance
  }

  private mutating func applyingManualMove(screenPoint: NSPoint, grabOffset: NSPoint) -> Action {
    mode = .manual(grabOffset: grabOffset)
    return .move(to: NSPoint(x: screenPoint.x - grabOffset.x, y: screenPoint.y - grabOffset.y))
  }
}

@MainActor
final class QuickAccessPinWindow: NSPanel {
  private static let pinnedWindowLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)

  var onEscapeRequested: (() -> Void)?
  /// 超级钉图键盘命令。返回 true 表示已处理，事件不再下发。
  var onSuperPinCommand: ((QuickAccessPinKeyCommand) -> Bool)?
  /// 标准 macOS 快捷键动作（⌘C 复制图像、⌘S 另存为、⌘E 在标注编辑器中打开）。
  var onCopyImage: (() -> Void)?
  var onSaveImage: (() -> Void)?
  var onOpenInAnnotate: (() -> Void)?
  /// 一次合格的背景拖拽刚按下。边缘磁吸从这里开始跟踪本次手势。
  var onBackgroundDragBegan: (() -> Void)?
  /// 用户拖动钉图四边/四角时回调目标等比窗口框。
  var onManualResize: ((NSRect) -> Void)?

  /// While a flight runs, the window is a transparent frame around content that is being scaled along
  /// its path. It must not take the mouse, become key, or light hover chrome from a cursor that is
  /// nowhere near where the pin will end up.
  var isInFlight = false

  private struct ManualResizeSession {
    let edge: QuickAccessPinResizeEdge
    let initialFrame: NSRect
    let startScreenPoint: NSPoint
    let widthRange: ClosedRange<CGFloat>
  }

  private weak var pinState: QuickAccessPinWindowState?
  private var localMouseMonitor: Any?
  private var globalMouseMonitor: Any?
  private var localKeyMonitor: Any?
  private var globalKeyMonitor: Any?

  // Native-first background drag ownership: the manual path in
  // `PinWindowDragDecider` only takes over when the native path does not
  // move the frame.
  private var backgroundDrag = PinWindowDragDecider()
  // `performDrag(with:)` expects the gesture's original mouse-down.
  private var backgroundDragMouseDown: NSEvent?
  private var manualResizeSession: ManualResizeSession?
  private var hoveredResizeEdge: QuickAccessPinResizeEdge?
  private var isShowingHandCursor = false
  private var isSpaceHeldForDrag = false

  init(contentRect: NSRect, state: QuickAccessPinWindowState) {
    pinState = state
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    configure()
    installMouseMonitors()
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func keyDown(with event: NSEvent) {
    if handleSpaceDragKey(event, isDown: true) {
      return
    }
    if handleEscapeIfNeeded(event)
      || handleQuickAnnotateKey(event)
      || handleSuperPinKey(event, isGlobal: false) {
      return
    }

    super.keyDown(with: event)
  }

  override func keyUp(with event: NSEvent) {
    if handleSpaceDragKey(event, isDown: false) {
      return
    }
    super.keyUp(with: event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard event.type == .keyDown else {
      return super.performKeyEquivalent(with: event)
    }
    guard let pinState, !pinState.isLocked, !pinState.isCollapsed, !isInFlight else {
      return super.performKeyEquivalent(with: event)
    }

    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])

    if pinState.isQuickAnnotating {
      if isEditingPinAnnotationText {
        return super.performKeyEquivalent(with: event)
      }
      if let annotateState = pinState.annotateState {
        // ⌘Z — Undo
        if event.keyCode == 6 && flags == .command {
          annotateState.undo()
          return true
        }
        // ⇧⌘Z — Redo
        if event.keyCode == 6 && flags == [.command, .shift] {
          annotateState.redo()
          return true
        }
      }
      // ⌘C — Commit & Copy
      if event.keyCode == 8 && flags == .command {
        pinState.onQuickAnnotateCopy?()
        return true
      }
      // ⌘E — Commit & Open in Full Annotate Editor
      if event.keyCode == 14 && flags == .command {
        onOpenInAnnotate?()
        return true
      }
      // Return / Enter — Commit annotations
      if (event.keyCode == 36 || event.keyCode == 76) && flags.isEmpty {
        pinState.onQuickAnnotateCommit?()
        return true
      }
      // Delete / ForwardDelete — Delete selected annotation
      if (event.keyCode == 51 || event.keyCode == 117) && flags.isEmpty {
        if let annotateState = pinState.annotateState, !annotateState.selectedAnnotationIds.isEmpty {
          annotateState.deleteSelectedAnnotation()
          return true
        }
      }
      return super.performKeyEquivalent(with: event)
    }

    // ⌘C — Copy pin image (defer to Live Text when text is selected)
    if event.keyCode == 8 && flags == .command {
      if let docView = findPinImageDocumentView(), docView.hasActiveLiveTextSelection {
        return super.performKeyEquivalent(with: event)
      }
      onCopyImage?()
      return true
    }

    // ⌘S — Save / Export pin image
    if event.keyCode == 1 && flags == .command {
      onSaveImage?()
      return true
    }

    // ⌘W — Close pin window
    if event.keyCode == 13 && flags == .command {
      onEscapeRequested?()
      return true
    }

    // ⌘= / ⌘+ — Zoom in
    if (event.keyCode == 24 || event.charactersIgnoringModifiers == "+" || event.charactersIgnoringModifiers == "=")
      && (flags == .command || flags == [.command, .shift]) {
      pinState.updateZoomFactor(pinState.zoomFactor * 1.25)
      return true
    }

    // ⌘- — Zoom out
    if event.keyCode == 27 && flags == .command {
      pinState.updateZoomFactor(pinState.zoomFactor / 1.25)
      return true
    }

    // ⌘0 — Reset zoom
    if event.keyCode == 29 && flags == .command {
      pinState.resetZoom()
      return true
    }

    // ⌘E — Open in Annotate
    if event.keyCode == 14 && flags == .command {
      onOpenInAnnotate?()
      return true
    }

    return super.performKeyEquivalent(with: event)
  }

  override func sendEvent(_ event: NSEvent) {
    switch event.type {
    case .magnify:
      if !routeMagnifyToImageScrollView(event) {
        super.sendEvent(event)
      }
    case .scrollWheel:
      if !routeScrollWheelToImageScrollView(event) {
        super.sendEvent(event)
      }
    case .leftMouseDown:
      if beginManualResizeIfEligible(with: event) {
        return
      }
      if event.clickCount == 2,
         let pinState,
         !pinState.isLocked,
         !pinState.isCollapsed,
         !pinState.isQuickAnnotating,
         !isSpaceHeldForDrag,
         !isPointOverMoveHandle(event.locationInWindow),
         !isPointOverLiveTextItem(event.locationInWindow),
         !isOverInteractiveControl(event) {
        backgroundDrag.end()
        backgroundDragMouseDown = nil
        onEscapeRequested?()
        return
      }
      if beginBackgroundDragIfEligible(with: event) {
        return
      }
      super.sendEvent(event)
    case .leftMouseDragged where continueManualResize(with: event):
      return
    case .leftMouseDragged where continueBackgroundDrag(with: event):
      return
    case .leftMouseUp:
      if endManualResizeIfNeeded() {
        return
      }
      // The decider consumed the gesture: swallow the mouse-up so the click
      // underneath does not fire (same behavior as a native window drag).
      let ownedGesture = backgroundDrag.ownsGesture
      backgroundDrag.end()
      backgroundDragMouseDown = nil
      updateResizeHoverCursor(at: NSEvent.mouseLocation)
      if ownedGesture {
        return
      }
      super.sendEvent(event)
    default:
      super.sendEvent(event)
    }
  }

  override func resignKey() {
    if isSpaceHeldForDrag {
      isSpaceHeldForDrag = false
      updateResizeHoverCursor(at: NSEvent.mouseLocation)
    }
    // Key status can move mid-gesture (the hover path keying another window,
    // or the system reassigning displays). Keep a live drag alive; the
    // pressed-button check in `continueBackgroundDrag` ends it once released.
    if !isBackgroundDragInProgress {
      backgroundDrag.end()
    }
    super.resignKey()
  }

  @discardableResult
  private func routeMagnifyToImageScrollView(_ event: NSEvent) -> Bool {
    guard let contentView, let pinState, !pinState.isLocked else { return false }
    let hitView = contentView.hitTest(event.locationInWindow)
    var responder: NSResponder? = hitView
    while let current = responder {
      if let scrollView = current as? QuickAccessPinImageScrollView {
        scrollView.magnify(with: event)
        return true
      }
      responder = current.nextResponder
    }
    return false
  }

  /// 把滚轮事件直接路由到钉图滚动视口，防止 Live Text 浮层或边缘工具栏吞掉滚轮导致窗口不缩放。
  @discardableResult
  private func routeScrollWheelToImageScrollView(_ event: NSEvent) -> Bool {
    guard let pinState,
          !pinState.isLocked,
          !pinState.isCollapsed,
          !pinState.isQuickAnnotating,
          !isInFlight,
          attachedSheet == nil,
          let scrollView = findPinImageScrollView()
    else { return false }
    scrollView.scrollWheel(with: event)
    return true
  }

  private func findPinImageScrollView() -> QuickAccessPinImageScrollView? {
    guard let contentView else { return nil }
    var stack: [NSView] = [contentView]
    while let view = stack.popLast() {
      if let scrollView = view as? QuickAccessPinImageScrollView {
        return scrollView
      }
      stack.append(contentsOf: view.subviews)
    }
    return nil
  }

  private var isMouseMonitorsSuspended = false

  override func close() {
    manualResizeSession = nil
    clearResizeHoverCursorIfNeeded()
    if !isMouseMonitorsSuspended {
      removeMouseMonitorsOnly()
    }
    if let localKeyMonitor {
      NSEvent.removeMonitor(localKeyMonitor)
      self.localKeyMonitor = nil
    }
    if let globalKeyMonitor {
      NSEvent.removeMonitor(globalKeyMonitor)
      self.globalKeyMonitor = nil
    }
    isMouseMonitorsSuspended = false
    super.close()
  }

  func updateMousePassthrough() {
    updateMousePassthrough(at: NSEvent.mouseLocation)
  }

  func updateMousePassthrough(at mouseLocation: NSPoint) {
    if isInFlight {
      ignoresMouseEvents = true
      return
    }

    guard let pinState else {
      ignoresMouseEvents = false
      return
    }

    if pinState.isCollapsed {
      ignoresMouseEvents = true
      if pinState.isMouseInside { pinState.isMouseInside = false }
      return
    }

    let isInsidePin = frame.contains(mouseLocation)
    let isInsideChildPanel = childWindows?.contains(where: { $0.isVisible && $0.frame.contains(mouseLocation) }) ?? false
    let isInside = isInsidePin || isInsideChildPanel
    pinState.isMouseInside = isInsidePin

    // 按住 ⌘ 临时进入划词取字（Live Text）模式，松开立即恢复背景拖拽。
    let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
    let commandLiveText = isInsidePin && !pinState.isLocked && !pinState.isQuickAnnotating && flags == .command
    if pinState.isCommandHeldForLiveText != commandLiveText {
      pinState.isCommandHeldForLiveText = commandLiveText
    }
    isMovableByWindowBackground = !pinState.isLiveTextInteractive && !pinState.isQuickAnnotating

    guard pinState.isLocked else {
      ignoresMouseEvents = false
      if pinState.isQuickAnnotating {
        clearResizeHoverCursorIfNeeded()
        return
      }
      // 实时拖拽窗口或拖拽边缘缩放期间跳过每帧的子视图树 hitTest 与焦点切换，消除卡顿。
      guard !isBackgroundDragInProgress, !isManualResizeInProgress else { return }
      updateResizeHoverCursor(at: mouseLocation)
      if isInside {
        if !isKeyWindow {
          makeKey()
        }
      } else {
        if isKeyWindow {
          if let otherWindow = NSApp.windows.first(where: { $0 != self && $0.canBecomeKey && $0.isVisible }) {
            otherWindow.makeKey()
          }
        }
      }
      return
    }

    clearResizeHoverCursorIfNeeded()
    ignoresMouseEvents = isInside && !lockButtonScreenRect.contains(mouseLocation)
  }

  private func configure() {
    isFloatingPanel = true
    hidesOnDeactivate = false
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isMovableByWindowBackground = true
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    acceptsMouseMovedEvents = true
    ignoresMouseEvents = false
    applyCornerRadius()
    level = Self.pinnedWindowLevel
    // AppKit may key the panel from a hit-tested view only when that view opts
    // in. The existing pointer-hover path can also key this nonactivating pin
    // directly, without activating the Rockshot application.
    becomesKeyOnlyIfNeeded = true
  }

  private var lockButtonScreenRect: NSRect {
    NSRect(x: frame.maxX - 48, y: frame.maxY - 48, width: 48, height: 48)
  }

  private func installMouseMonitors() {
    let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]

    if localMouseMonitor == nil {
      localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
        MainActor.assumeIsolated {
          self?.updateMousePassthrough()
        }
        return event
      }
    }

    if globalMouseMonitor == nil {
      globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
        Task { @MainActor in
          self?.updateMousePassthrough()
        }
      }
    }

    if localKeyMonitor == nil {
      localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
        let didHandle = MainActor.assumeIsolated {
          guard let self else { return false }
          if event.type == .keyUp {
            return self.handleSpaceDragKey(event, isDown: false)
          }
          return self.handleSpaceDragKey(event, isDown: true)
            || self.handleEscapeIfNeeded(event)
            || self.handleQuickAnnotateKey(event)
            || self.handleSuperPinKey(event, isGlobal: false)
        }
        return didHandle ? nil : event
      }
    }

    if globalKeyMonitor == nil {
      globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
        Task { @MainActor in
          _ = self?.handleEscapeIfNeeded(event)
        }
      }
    }
  }

  private func removeEventMonitors() {
    removeMouseMonitorsOnly()
    if let localKeyMonitor {
      NSEvent.removeMonitor(localKeyMonitor)
      self.localKeyMonitor = nil
    }
    if let globalKeyMonitor {
      NSEvent.removeMonitor(globalKeyMonitor)
      self.globalKeyMonitor = nil
    }
  }

  private func removeMouseMonitorsOnly() {
    if let localMouseMonitor {
      NSEvent.removeMonitor(localMouseMonitor)
      self.localMouseMonitor = nil
    }
    if let globalMouseMonitor {
      NSEvent.removeMonitor(globalMouseMonitor)
      self.globalMouseMonitor = nil
    }
  }

  func suspendMouseMonitors() {
    guard !isMouseMonitorsSuspended else { return }
    isMouseMonitorsSuspended = true
    removeMouseMonitorsOnly()
  }

  func resumeMouseMonitors() {
    guard isMouseMonitorsSuspended else { return }
    isMouseMonitorsSuspended = false
    installMouseMonitors()
  }

  // MARK: - Manual Edge / Corner Resize

  private var isManualResizeInProgress: Bool {
    manualResizeSession != nil && NSEvent.pressedMouseButtons & 0x1 != 0
  }

  private func resizeEdge(atWindowPoint windowPoint: NSPoint) -> QuickAccessPinResizeEdge? {
    guard let pinState,
          !pinState.isLocked,
          !pinState.isCollapsed,
          !pinState.isQuickAnnotating,
          !isInFlight
    else { return nil }
    let bounds = NSRect(origin: .zero, size: frame.size)
    guard let edge = QuickAccessPinResizeGeometry.hitTest(pointInWindow: windowPoint, bounds: bounds) else {
      return nil
    }
    if isPointOverInteractiveControl(windowPoint) { return nil }
    return edge
  }

  private func beginManualResizeIfEligible(with event: NSEvent) -> Bool {
    guard let pinState, let edge = resizeEdge(atWindowPoint: event.locationInWindow) else {
      return false
    }
    backgroundDrag.end()
    backgroundDragMouseDown = nil
    let widthRange = pinState.manualResizeWidthRange
    manualResizeSession = ManualResizeSession(
      edge: edge,
      initialFrame: frame,
      startScreenPoint: NSEvent.mouseLocation,
      widthRange: widthRange
    )
    hoveredResizeEdge = edge
    Self.resizeCursor(for: edge).set()
    return true
  }

  private func continueManualResize(with _: NSEvent) -> Bool {
    guard let session = manualResizeSession else { return false }
    guard NSEvent.pressedMouseButtons & 0x1 != 0 else {
      manualResizeSession = nil
      clearResizeHoverCursorIfNeeded()
      return false
    }
    let currentMouse = NSEvent.mouseLocation
    let delta = CGSize(
      width: currentMouse.x - session.startScreenPoint.x,
      height: currentMouse.y - session.startScreenPoint.y
    )
    let nextFrame = QuickAccessPinResizeGeometry.resizedFrame(
      initialFrame: session.initialFrame,
      edge: session.edge,
      dragDelta: delta,
      minWidth: session.widthRange.lowerBound,
      maxWidth: session.widthRange.upperBound
    )
    Self.resizeCursor(for: session.edge).set()
    onManualResize?(nextFrame)
    return true
  }

  private func endManualResizeIfNeeded() -> Bool {
    guard manualResizeSession != nil else { return false }
    manualResizeSession = nil
    updateResizeHoverCursor(at: NSEvent.mouseLocation)
    return true
  }

  private func updateResizeHoverCursor(at screenPoint: NSPoint) {
    if let session = manualResizeSession {
      Self.resizeCursor(for: session.edge).set()
      return
    }
    guard frame.contains(screenPoint) else {
      clearResizeHoverCursorIfNeeded()
      return
    }
    let windowPoint = convertPoint(fromScreen: screenPoint)
    if let edge = resizeEdge(atWindowPoint: windowPoint) {
      hoveredResizeEdge = edge
      isShowingHandCursor = false
      Self.resizeCursor(for: edge).set()
      return
    }
    let wantsHandCursor = (pinState.map { !$0.isLocked && !$0.isCollapsed && !$0.isQuickAnnotating } ?? false)
      && (isSpaceHeldForDrag
        || (!isPointOverInteractiveControl(windowPoint)
          && (isPointOverMoveHandle(windowPoint) || pinState?.chromeDensity == .micro)))
    if wantsHandCursor {
      hoveredResizeEdge = nil
      isShowingHandCursor = true
      let isLeftPressed = (NSEvent.pressedMouseButtons & 0x1) != 0
      (isLeftPressed ? NSCursor.closedHand : NSCursor.openHand).set()
    } else {
      clearResizeHoverCursorIfNeeded()
    }
  }

  private func clearResizeHoverCursorIfNeeded() {
    guard hoveredResizeEdge != nil || isShowingHandCursor else { return }
    hoveredResizeEdge = nil
    isShowingHandCursor = false
    NSCursor.arrow.set()
  }

  private static func resizeCursor(for edge: QuickAccessPinResizeEdge) -> NSCursor {
    if #available(macOS 15.0, *) {
      switch edge {
      case .left: return .frameResize(position: .left, directions: .all)
      case .right: return .frameResize(position: .right, directions: .all)
      case .top: return .frameResize(position: .top, directions: .all)
      case .bottom: return .frameResize(position: .bottom, directions: .all)
      case .topLeft: return .frameResize(position: .topLeft, directions: .all)
      case .topRight: return .frameResize(position: .topRight, directions: .all)
      case .bottomLeft: return .frameResize(position: .bottomLeft, directions: .all)
      case .bottomRight: return .frameResize(position: .bottomRight, directions: .all)
      }
    }
    switch edge {
    case .left, .right: return .resizeLeftRight
    case .top, .bottom: return .resizeUpDown
    case .topLeft, .bottomRight: return diagonalResizeCursor(nwse: true)
    case .topRight, .bottomLeft: return diagonalResizeCursor(nwse: false)
    }
  }

  private static func diagonalResizeCursor(nwse: Bool) -> NSCursor {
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

  // MARK: - Background Drag Ownership

  /// 返回 `true` 表示本次按下属于强制拖窗手势（顶部移动条 / 按住空格 / 微缩档），调用方应直接消费 mouseDown
  /// 避免底层的 VisionKit Live Text 浮层抢走事件开始划词。
  @discardableResult
  private func beginBackgroundDragIfEligible(with event: NSEvent) -> Bool {
    // A fresh mouse-down always resets first, so stale state from a missed
    // mouse-up or a cancelled gesture can never leak into this one.
    backgroundDrag.end()
    backgroundDragMouseDown = nil
    guard let pinState, !pinState.isLocked, !pinState.isQuickAnnotating else { return false }
    guard !isOverInteractiveControl(event) else { return false }

    let forcedMove = isSpaceHeldForDrag
      || isPointOverMoveHandle(event.locationInWindow)
      || pinState.chromeDensity == .micro

    // 默认开启划词取字时：非强制移动区且点在文字/链接上交由 VisionKit 划选，其余区域照常拖移窗口。
    if !forcedMove, pinState.isLiveTextInteractive, isPointOverLiveTextItem(event.locationInWindow) {
      return false
    }

    backgroundDragMouseDown = event
    backgroundDrag.begin(
      startScreenPoint: NSEvent.mouseLocation,
      grabOffset: event.locationInWindow,
      initialFrameOrigin: frame.origin
    )
    onBackgroundDragBegan?()

    if forcedMove {
      isShowingHandCursor = true
      NSCursor.closedHand.set()
      performDrag(with: event)
      backgroundDrag.end()
      backgroundDragMouseDown = nil
      updateResizeHoverCursor(at: NSEvent.mouseLocation)
      return true
    }
    return false
  }

  private func isPointOverMoveHandle(_ windowPoint: NSPoint) -> Bool {
    guard let contentView else { return false }
    let point = contentView.convert(windowPoint, from: nil)
    var stack: [NSView] = [contentView]
    while let view = stack.popLast() {
      if let handle = view as? PinWindowMoveHandleView, !handle.isHidden {
        let handleRect = handle.convert(handle.bounds, to: contentView)
        if NSPointInRect(point, handleRect) {
          return true
        }
      }
      stack.append(contentsOf: view.subviews)
    }
    return false
  }

  private func handleSpaceDragKey(_ event: NSEvent, isDown: Bool) -> Bool {
    guard event.keyCode == 49 else { return false }
    if !isDown {
      guard isSpaceHeldForDrag else { return false }
      isSpaceHeldForDrag = false
      updateResizeHoverCursor(at: NSEvent.mouseLocation)
      return true
    }
    guard isKeyWindow,
          let pinState,
          !pinState.isLocked,
          !pinState.isCollapsed,
          !pinState.isQuickAnnotating,
          !isInFlight
    else { return false }
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    guard flags.isEmpty else { return false }
    if !isSpaceHeldForDrag {
      isSpaceHeldForDrag = true
      updateResizeHoverCursor(at: NSEvent.mouseLocation)
    }
    return true
  }

  private func findPinImageDocumentView() -> QuickAccessPinImageDocumentView? {
    guard let contentView else { return nil }
    var stack: [NSView] = [contentView]
    while let view = stack.popLast() {
      if let docView = view as? QuickAccessPinImageDocumentView {
        return docView
      }
      stack.append(contentsOf: view.subviews)
    }
    return nil
  }

  private func isPointOverLiveTextItem(_ windowPoint: NSPoint) -> Bool {
    guard let pinState, pinState.isLiveTextInteractive else { return false }
    return findPinImageDocumentView()?.hasLiveTextInteractiveItem(atWindowPoint: windowPoint) ?? false
  }

  private var isBackgroundDragInProgress: Bool {
    backgroundDrag.isWindowDriven && NSEvent.pressedMouseButtons & 0x1 != 0
  }

  private func continueBackgroundDrag(with event: NSEvent) -> Bool {
    // Missed mouse-up (the window resigned key or the event was lost
    // mid-gesture): the left button is no longer pressed, so the gesture is
    // over.
    guard NSEvent.pressedMouseButtons & 0x1 != 0 else {
      logDragTransition("missedMouseUp", from: backgroundDrag.mode, to: .idle)
      backgroundDrag.end()
      return false
    }

    let modeBefore = backgroundDrag.mode
    let frameBefore = frame.origin
    let action = backgroundDrag.dragged(
      screenPoint: NSEvent.mouseLocation,
      currentFrameOrigin: frame.origin,
      timestamp: event.timestamp
    )
    logDragTransition("dragged", from: modeBefore, to: backgroundDrag.mode, context: [
      "frame": "\(frameBefore)",
      "action": "\(action)",
    ])

    switch action {
    case .forward:
      // While tracking we deliberately forward events untouched so AppKit
      // keeps its chance to own the gesture.
      return false
    case .beginSystemDrag:
      // Returns right away; the window server drives the drag if it accepts.
      performDrag(with: backgroundDragMouseDown ?? event)
      return true
    case let .move(target):
      setFrameOrigin(target)
      return true
    }
  }

  private func logDragTransition(
    _ event: String,
    from: PinWindowDragDecider.Mode,
    to: PinWindowDragDecider.Mode,
    context: [String: String] = [:]
  ) {
    guard from != to else { return }
    var context = context
    context["event"] = event
    context["from"] = "\(from)"
    context["to"] = "\(to)"
    DiagnosticLogger.shared.log(
      .info,
      .ui,
      "Pin drag ownership changed",
      context: context
    )
  }

  private func isOverInteractiveControl(_ event: NSEvent) -> Bool {
    isPointOverInteractiveControl(event.locationInWindow)
  }

  private func isPointOverInteractiveControl(_ windowPoint: NSPoint) -> Bool {
    guard let contentView else { return false }
    // `locationInWindow` is in the window's base (unflipped) coordinate
    // system; the SwiftUI hosting contentView is flipped, so convert before
    // any geometry math or the y axis comes out upside down.
    let point = contentView.convert(windowPoint, from: nil)

    // Marker views are realized behind their controls as sibling subviews
    // (SwiftUI `.background`), so ancestor hit-testing never reaches them —
    // test their bounds directly.
    var stack: [NSView] = [contentView]
    while let view = stack.popLast() {
      if let exclusion = view as? PinWindowDragExclusionView, !exclusion.isHidden {
        let exclusionRect = exclusion.convert(exclusion.bounds, to: contentView)
        if NSPointInRect(point, exclusionRect) {
          return true
        }
      }
      stack.append(contentsOf: view.subviews)
    }

    // The bottom file-drag handle owns its own NSDraggingSession. hitTest
    // expects the point in the receiver's superview coordinate system.
    let superPoint = contentView.superview?.convert(windowPoint, from: nil) ?? windowPoint
    guard let hitView = contentView.hitTest(superPoint) else { return false }
    var current: NSView? = hitView
    while let view = current {
      if view is QuickAccessPinDragHandleNSView || view is PinWindowDragExclusionView {
        return true
      }
      current = view.superview
    }
    return false
  }

  private var isEditingPinAnnotationText: Bool {
    (firstResponder is NSTextView) || (pinState?.annotateState?.editingTextAnnotationId != nil)
  }

  private func handleEscapeIfNeeded(_ event: NSEvent) -> Bool {
    guard event.keyCode == 53 else { return false }
    guard let pinState, !pinState.isLocked, !pinState.isCollapsed else { return false }
    guard isKeyWindow || frame.contains(NSEvent.mouseLocation) else { return false }

    // 阶梯 Esc：文字编辑交回 NSTextView → 清除选中标注 → 退出标注 → 清除划词选区 → 关闭钉图。
    if pinState.isQuickAnnotating {
      if isEditingPinAnnotationText {
        return false
      }
      if let annotateState = pinState.annotateState, !annotateState.selectedAnnotationIds.isEmpty {
        annotateState.deselectAnnotation()
        return true
      }
      pinState.onQuickAnnotateCancel?()
      return true
    }
    if let docView = findPinImageDocumentView(), docView.hasActiveLiveTextSelection {
      docView.clearLiveTextSelection()
      return true
    }
    onEscapeRequested?()
    return true
  }

  private func handleQuickAnnotateKey(_ event: NSEvent) -> Bool {
    guard isKeyWindow, let pinState, pinState.isQuickAnnotating, !pinState.isLocked, !pinState.isCollapsed, !isInFlight else {
      return false
    }
    if isEditingPinAnnotationText {
      return false
    }
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    if let annotateState = pinState.annotateState {
      if event.keyCode == 6 && flags == .command {
        annotateState.undo()
        return true
      }
      if event.keyCode == 6 && flags == [.command, .shift] {
        annotateState.redo()
        return true
      }
      if (event.keyCode == 51 || event.keyCode == 117) && flags.isEmpty,
         !annotateState.selectedAnnotationIds.isEmpty {
        annotateState.deleteSelectedAnnotation()
        return true
      }
      if flags.isEmpty,
         let chars = event.charactersIgnoringModifiers?.lowercased(),
         chars.count == 1,
         let ch = chars.first,
         let tool = AnnotateShortcutManager.shared.tool(for: ch),
         QuickAccessPinAnnotateTools.supportedTools.contains(tool) {
        annotateState.activateTool(tool)
        return true
      }
    }
    if (event.keyCode == 36 || event.keyCode == 76) && flags.isEmpty {
      pinState.onQuickAnnotateCommit?()
      return true
    }
    return false
  }

  /// 单键命令只在钉图是 key window 且未处于就地标注态时生效，否则会把用户的输入抢走。
  private func handleSuperPinKey(_ event: NSEvent, isGlobal: Bool) -> Bool {
    guard !isGlobal, isKeyWindow else { return false }
    guard let pinState, !pinState.isLocked, !pinState.isCollapsed, !pinState.isQuickAnnotating, !isInFlight else { return false }
    let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    guard let command = QuickAccessPinKeyCommand.resolve(
      characters: event.charactersIgnoringModifiers,
      modifiers: modifiers
    ) else { return false }
    return onSuperPinCommand?(command) ?? false
  }

}

//
//  InlineAreaSelectionResizeOverlay.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit、SwiftUI、InlineAreaResizeHandle 与 InlineAreaLayout.minimumSelectionSize
 * [OUTPUT]: 提供 InlineAreaSelectionHitZone、InlineAreaSelectionHitTester、InlineAreaSelectionCursorResolver 与 InlineAreaSelectionResizeOverlay
 * [POS]: 截图选区标注态的四角、全边框缩放与空框平移 AppKit 命中层；解决 SwiftUI .onHover 在 .nonactivatingPanel 与四边窄带下不切换指针的问题
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

nonisolated enum InlineAreaSelectionHitZone: Equatable {
  case handle(InlineAreaResizeHandle)
  case interiorMove
}

enum InlineAreaSelectionHitTester {
  /// Pure top-left hit-testing for the 4 corners, 4 full borders, and optional interior move.
  nonisolated static func hitZone(
    at point: CGPoint,
    selectionRect: CGRect,
    allowsInteriorMove: Bool,
    cornerHitSize: CGFloat = 24,
    edgeBandThickness: CGFloat = 14
  ) -> InlineAreaSelectionHitZone? {
    let rect = selectionRect.standardized
    guard rect.width > 0, rect.height > 0 else { return nil }

    let shortestSide = min(rect.width, rect.height)
    let resolvedCornerSize = min(cornerHitSize, max(12, shortestSide * 0.45))
    let halfCorner = resolvedCornerSize / 2
    let halfEdge = edgeBandThickness / 2

    let outerBounds = CGRect(
      x: rect.minX - max(halfCorner, halfEdge),
      y: rect.minY - max(halfCorner, halfEdge),
      width: rect.width + max(halfCorner, halfEdge) * 2,
      height: rect.height + max(halfCorner, halfEdge) * 2
    )
    guard outerBounds.contains(point) else { return nil }

    // 1. Corners take highest priority so diagonal resize always wins near vertices.
    let corners: [(InlineAreaResizeHandle, CGPoint)] = [
      (.topLeft, CGPoint(x: rect.minX, y: rect.minY)),
      (.topRight, CGPoint(x: rect.maxX, y: rect.minY)),
      (.bottomLeft, CGPoint(x: rect.minX, y: rect.maxY)),
      (.bottomRight, CGPoint(x: rect.maxX, y: rect.maxY)),
    ]
    for (handle, center) in corners {
      let cornerRect = CGRect(
        x: center.x - halfCorner,
        y: center.y - halfCorner,
        width: resolvedCornerSize,
        height: resolvedCornerSize
      )
      if cornerRect.contains(point) {
        return .handle(handle)
      }
    }

    // 2. Full-length edge bands along all 4 sides (not just midpoints).
    if point.x >= rect.minX - halfEdge, point.x <= rect.maxX + halfEdge {
      if abs(point.y - rect.minY) <= halfEdge {
        return .handle(.top)
      }
      if abs(point.y - rect.maxY) <= halfEdge {
        return .handle(.bottom)
      }
    }
    if point.y >= rect.minY - halfEdge, point.y <= rect.maxY + halfEdge {
      if abs(point.x - rect.minX) <= halfEdge {
        return .handle(.left)
      }
      if abs(point.x - rect.maxX) <= halfEdge {
        return .handle(.right)
      }
    }

    // 3. Optional interior move (Space-drag or empty selection with Selection tool).
    if allowsInteriorMove, rect.contains(point) {
      return .interiorMove
    }

    return nil
  }

  nonisolated static func resizedRect(
    from start: CGRect,
    handle: InlineAreaResizeHandle,
    translation: CGSize,
    containerSize: CGSize,
    minimumSize: CGFloat = 24
  ) -> CGRect {
    let rect = start.standardized
    var minX = rect.minX
    var maxX = rect.maxX
    var minY = rect.minY
    var maxY = rect.maxY

    if handle.adjustsLeft {
      minX = min(max(rect.minX + translation.width, 0), maxX - minimumSize)
    }
    if handle.adjustsRight {
      maxX = min(max(rect.maxX + translation.width, minX + minimumSize), containerSize.width)
    }
    if handle.adjustsTop {
      minY = min(max(rect.minY + translation.height, 0), maxY - minimumSize)
    }
    if handle.adjustsBottom {
      maxY = min(max(rect.maxY + translation.height, minY + minimumSize), containerSize.height)
    }

    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).standardized
  }
}

enum InlineAreaSelectionCursorResolver {
  static func cursor(for zone: InlineAreaSelectionHitZone, isDragging: Bool) -> NSCursor {
    switch zone {
    case .interiorMove:
      return isDragging ? .closedHand : .openHand
    case .handle(let handle):
      return resizeCursor(for: handle)
    }
  }

  static func resizeCursor(for handle: InlineAreaResizeHandle) -> NSCursor {
    if #available(macOS 15.0, *) {
      let position: NSCursor.FrameResizePosition
      switch handle {
      case .topLeft: position = .topLeft
      case .top: position = .top
      case .topRight: position = .topRight
      case .right: position = .right
      case .bottomRight: position = .bottomRight
      case .bottom: position = .bottom
      case .bottomLeft: position = .bottomLeft
      case .left: position = .left
      }
      return NSCursor.frameResize(position: position, directions: .all)
    }
    return handle.cursor
  }
}

struct InlineAreaSelectionResizeOverlay: NSViewRepresentable {
  let viewportRect: CGRect
  let desktopRect: CGRect
  let containerSize: CGSize
  let isEnabled: Bool
  let allowsInteriorMove: Bool
  let clampMoveRect: (CGRect) -> CGRect
  let onMovePreview: (CGRect?, CGPoint?) -> Void
  let onMoveCommit: (CGRect) -> Void
  let onResizePreview: (CGRect?, InlineAreaResizeHandle?) -> Void
  let onResizeCommit: (CGRect, CGRect) -> Void
  let onDoubleClickFinish: () -> Void

  func makeNSView(context _: Context) -> InlineAreaSelectionResizeNSView {
    let view = InlineAreaSelectionResizeNSView(frame: .zero)
    apply(to: view)
    return view
  }

  func updateNSView(_ nsView: InlineAreaSelectionResizeNSView, context _: Context) {
    apply(to: nsView)
  }

  private func apply(to view: InlineAreaSelectionResizeNSView) {
    view.viewportRect = viewportRect
    view.desktopRect = desktopRect
    view.containerSize = containerSize
    view.isInteractionEnabled = isEnabled
    view.allowsInteriorMove = allowsInteriorMove
    view.clampMoveRect = clampMoveRect
    view.onMovePreview = onMovePreview
    view.onMoveCommit = onMoveCommit
    view.onResizePreview = onResizePreview
    view.onResizeCommit = onResizeCommit
    view.onDoubleClickFinish = onDoubleClickFinish
    view.syncHoverCursorIfNeeded()
  }
}

final class InlineAreaSelectionResizeNSView: NSView {
  var viewportRect: CGRect = .zero
  var desktopRect: CGRect = .zero
  var containerSize: CGSize = .zero
  var isInteractionEnabled: Bool = true
  var allowsInteriorMove: Bool = false
  var clampMoveRect: ((CGRect) -> CGRect)?
  var onMovePreview: ((CGRect?, CGPoint?) -> Void)?
  var onMoveCommit: ((CGRect) -> Void)?
  var onResizePreview: ((CGRect?, InlineAreaResizeHandle?) -> Void)?
  var onResizeCommit: ((CGRect, CGRect) -> Void)?
  var onDoubleClickFinish: (() -> Void)?

  private var trackingArea: NSTrackingArea?
  private var ownsCustomCursor = false
  private var activeZone: InlineAreaSelectionHitZone?
  private var dragStartDesktopRect: CGRect = .zero
  private var dragStartScreenPoint: CGPoint = .zero

  override var isFlipped: Bool { true }

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea {
      removeTrackingArea(trackingArea)
    }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited, .cursorUpdate],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard isInteractionEnabled else { return nil }
    let localPoint = convert(point, from: superview)
    guard bounds.contains(localPoint) else { return nil }
    if activeZone != nil {
      return self
    }
    return hitZone(atLocalPoint: localPoint) != nil ? self : nil
  }

  override func cursorUpdate(with event: NSEvent) {
    updateCursor(forWindowPoint: event.locationInWindow, fallbackEvent: event)
  }

  override func mouseMoved(with event: NSEvent) {
    updateCursor(forWindowPoint: event.locationInWindow, fallbackEvent: event)
  }

  override func mouseExited(with _: NSEvent) {
    guard activeZone == nil else { return }
    restoreArrowIfOwned()
  }

  override func mouseDown(with event: NSEvent) {
    guard isInteractionEnabled else {
      super.mouseDown(with: event)
      return
    }
    let localPoint = convert(event.locationInWindow, from: nil)
    guard let zone = hitZone(atLocalPoint: localPoint) else {
      super.mouseDown(with: event)
      return
    }

    if zone == .interiorMove, event.clickCount >= 2 {
      onDoubleClickFinish?()
      return
    }

    activeZone = zone
    dragStartDesktopRect = desktopRect
    dragStartScreenPoint = NSEvent.mouseLocation
    ownsCustomCursor = true
    InlineAreaSelectionCursorResolver.cursor(for: zone, isDragging: true).set()
  }

  override func mouseDragged(with event: NSEvent) {
    guard let zone = activeZone else {
      super.mouseDragged(with: event)
      return
    }

    let currentScreen = NSEvent.mouseLocation
    let translation = CGSize(
      width: currentScreen.x - dragStartScreenPoint.x,
      height: -(currentScreen.y - dragStartScreenPoint.y)
    )
    InlineAreaSelectionCursorResolver.cursor(for: zone, isDragging: true).set()

    switch zone {
    case .handle(let handle):
      let preview = InlineAreaSelectionHitTester.resizedRect(
        from: dragStartDesktopRect,
        handle: handle,
        translation: translation,
        containerSize: containerSize
      )
      onResizePreview?(preview, handle)
    case .interiorMove:
      let candidate = dragStartDesktopRect.offsetBy(dx: translation.width, dy: translation.height)
      let preview = clampMoveRect?(candidate) ?? candidate
      let localPoint = convert(event.locationInWindow, from: nil)
      onMovePreview?(preview, localPoint)
    }
  }

  override func mouseUp(with event: NSEvent) {
    guard let zone = activeZone else {
      super.mouseUp(with: event)
      return
    }

    let currentScreen = NSEvent.mouseLocation
    let translation = CGSize(
      width: currentScreen.x - dragStartScreenPoint.x,
      height: -(currentScreen.y - dragStartScreenPoint.y)
    )
    activeZone = nil

    switch zone {
    case .handle(let handle):
      let finalRect = InlineAreaSelectionHitTester.resizedRect(
        from: dragStartDesktopRect,
        handle: handle,
        translation: translation,
        containerSize: containerSize
      )
      onResizeCommit?(finalRect, dragStartDesktopRect)
    case .interiorMove:
      let candidate = dragStartDesktopRect.offsetBy(dx: translation.width, dy: translation.height)
      let finalRect = clampMoveRect?(candidate) ?? candidate
      if finalRect != dragStartDesktopRect {
        onMoveCommit?(finalRect)
      }
    }

    updateCursor(forWindowPoint: event.locationInWindow, fallbackEvent: event)
  }

  func syncHoverCursorIfNeeded() {
    guard activeZone == nil, let window else { return }
    let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
    updateCursor(forWindowPoint: windowPoint, fallbackEvent: nil)
  }

  private func hitZone(atLocalPoint localPoint: CGPoint) -> InlineAreaSelectionHitZone? {
    InlineAreaSelectionHitTester.hitZone(
      at: localPoint,
      selectionRect: viewportRect,
      allowsInteriorMove: allowsInteriorMove
    )
  }

  private func updateCursor(forWindowPoint windowPoint: CGPoint, fallbackEvent: NSEvent?) {
    if let activeZone {
      InlineAreaSelectionCursorResolver.cursor(for: activeZone, isDragging: true).set()
      ownsCustomCursor = true
      return
    }

    guard isInteractionEnabled, let window, let contentView = window.contentView else {
      restoreArrowIfOwned()
      return
    }

    let topHit = contentView.hitTest(windowPoint)
    if topHit === self {
      let localPoint = convert(windowPoint, from: nil)
      if let zone = hitZone(atLocalPoint: localPoint) {
        InlineAreaSelectionCursorResolver.cursor(for: zone, isDragging: false).set()
        ownsCustomCursor = true
        return
      }
    }

    if ownsCustomCursor {
      ownsCustomCursor = false
      NSCursor.arrow.set()
      if let fallbackEvent, let topHit, topHit !== self {
        topHit.cursorUpdate(with: fallbackEvent)
      }
    }
  }

  private func restoreArrowIfOwned() {
    guard ownsCustomCursor else { return }
    ownsCustomCursor = false
    NSCursor.arrow.set()
  }
}

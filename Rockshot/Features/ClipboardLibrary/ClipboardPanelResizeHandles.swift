//
//  ClipboardPanelResizeHandles.swift
//  Rockshot
//
//  [INPUT]: ClipboardPanel（onFrameChangedByUser）；ClipboardPanelGeometry.minimumSize；
//           ClipPanelPointerTracker；AppKit 光标与 NSTrackingArea
//  [OUTPUT]: ClipboardPanelResizeHandles.container(wrapping:pointerTracker:)、ClipPanelTrackingContainerView
//  [POS]: 剪贴板面板的缩放与窗口级鼠标追踪容器层。无边框窗口的系统热区只有内侧几个像素，透明圆角还会点穿，
//         所以四边各铺 8pt、四角各铺 20pt 的抓手（右下角带常驻可见手柄），自己算新窗口尺寸。只服务 ClipboardPanelController。
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import AppKit

enum ClipboardPanelResizeHandles {
  /// 6pt 热区在 Retina 上只有一两个光标的容错，拖到边却缩不动是主要抱怨；8/20 与系统窗口手感对齐。
  static let edgeThickness: CGFloat = 8
  static let cornerSize: CGFloat = 24

  /// 内容视图 = 单窗口级追踪容器 + SwiftUI 宿主视图铺满 + 八个抓手叠在最上层。
  static func container(wrapping content: NSView, pointerTracker: ClipPanelPointerTracker? = nil) -> NSView {
    let container = ClipPanelTrackingContainerView(frame: content.frame, pointerTracker: pointerTracker)
    content.frame = container.bounds
    content.autoresizingMask = [.width, .height]
    container.addSubview(content)
    for edges in Edge.all {
      let handle = Handle(edges: edges)
      handle.frame = frame(for: edges, in: container.bounds)
      handle.autoresizingMask = autoresizing(for: edges)
      container.addSubview(handle)
    }
    return container
  }

  // ------------------------------------------------------------
  // 抓手几何
  // ------------------------------------------------------------

  struct Edge: OptionSet {
    let rawValue: Int
    static let left = Edge(rawValue: 1)
    static let right = Edge(rawValue: 2)
    static let top = Edge(rawValue: 4)
    static let bottom = Edge(rawValue: 8)
    static let all: [Edge] = [.left, .right, .top, .bottom, [.top, .left], [.top, .right], [.bottom, .left], [.bottom, .right]]
  }

  /// AppKit 坐标原点在左下：top 是 maxY。
  static func frame(for edges: Edge, in bounds: CGRect) -> CGRect {
    let t = edgeThickness, c = cornerSize
    let isCorner = edges.rawValue.nonzeroBitCount == 2
    let w = edges.contains(.left) || edges.contains(.right) ? (isCorner ? c : t) : bounds.width - c * 2
    let h = edges.contains(.top) || edges.contains(.bottom) ? (isCorner ? c : t) : bounds.height - c * 2
    let x = edges.contains(.left) ? 0 : (edges.contains(.right) ? bounds.width - w : c)
    let y = edges.contains(.bottom) ? 0 : (edges.contains(.top) ? bounds.height - h : c)
    return CGRect(x: x, y: y, width: w, height: h)
  }

  private static func autoresizing(for edges: Edge) -> NSView.AutoresizingMask {
    var mask: NSView.AutoresizingMask = []
    if edges.contains(.left) { mask.insert(.maxXMargin) } else if edges.contains(.right) { mask.insert(.minXMargin) } else { mask.insert(.width) }
    if edges.contains(.bottom) { mask.insert(.maxYMargin) } else if edges.contains(.top) { mask.insert(.minYMargin) } else { mask.insert(.height) }
    return mask
  }

  /// 按拖动距离算新窗口。左、下边移动时原点跟着走；尺寸不小于最小值，超出时把对边钉住。
  static func resized(_ start: CGRect, edges: Edge, delta: CGVector, minimum: CGSize) -> CGRect {
    var frame = start
    if edges.contains(.right) { frame.size.width = max(start.width + delta.dx, minimum.width) }
    if edges.contains(.left) {
      frame.size.width = max(start.width - delta.dx, minimum.width)
      frame.origin.x = start.maxX - frame.width
    }
    if edges.contains(.top) { frame.size.height = max(start.height + delta.dy, minimum.height) }
    if edges.contains(.bottom) {
      frame.size.height = max(start.height - delta.dy, minimum.height)
      frame.origin.y = start.maxY - frame.height
    }
    return frame
  }

  // ------------------------------------------------------------
  // 抓手视图
  // ------------------------------------------------------------

  final class Handle: NSView {
    let edges: Edge
    private var startFrame: CGRect = .zero
    private var startMouse: CGPoint = .zero

    init(edges: Edge) {
      self.edges = edges
      super.init(frame: .zero)
      wantsLayer = true
      // 近乎透明而不是全透明：窗口非不透明，alpha 为 0 的像素会让点击穿到后面的 App。
      layer?.backgroundColor = NSColor.black.withAlphaComponent(0.002).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 右下角画一个常驻缩放手柄：无边框窗口没有任何「可以缩放」的视觉提示。
    override func draw(_ dirtyRect: NSRect) {
      super.draw(dirtyRect)
      guard edges == [.bottom, .right] else { return }
      NSColor.labelColor.withAlphaComponent(0.22).setStroke()
      let path = NSBezierPath()
      path.lineWidth = 1
      path.lineCapStyle = .round
      for i in 0..<3 {
        let offset = CGFloat(i) * 5 + 6
        path.move(to: CGPoint(x: bounds.maxX - offset, y: bounds.minY + 4))
        path.line(to: CGPoint(x: bounds.maxX - 4, y: bounds.minY + offset))
      }
      path.stroke()
    }

    override func resetCursorRects() {
      addCursorRect(bounds, cursor: cursor)
    }

    private var cursor: NSCursor {
      if #available(macOS 15.0, *) {
        let position: NSCursor.FrameResizePosition
        switch (edges.contains(.top), edges.contains(.bottom), edges.contains(.left), edges.contains(.right)) {
        case (true, _, true, _): position = .topLeft
        case (true, _, _, true): position = .topRight
        case (_, true, true, _): position = .bottomLeft
        case (_, true, _, true): position = .bottomRight
        case (true, _, _, _): position = .top
        case (_, true, _, _): position = .bottom
        case (_, _, true, _): position = .left
        default: position = .right
        }
        return NSCursor.frameResize(position: position, directions: .all)
      }
      if edges == .left || edges == .right { return .resizeLeftRight }
      if edges == .top || edges == .bottom { return .resizeUpDown }
      return .crosshair
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
      startFrame = window?.frame ?? .zero
      startMouse = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
      guard let window else { return }
      let mouse = NSEvent.mouseLocation
      let delta = CGVector(dx: mouse.x - startMouse.x, dy: mouse.y - startMouse.y)
      let frame = ClipboardPanelResizeHandles.resized(startFrame, edges: edges, delta: delta, minimum: window.minSize)
      window.setFrame(frame, display: true)
    }

    override func mouseUp(with event: NSEvent) {
      guard let panel = window as? ClipboardPanel, panel.frame != startFrame else { return }
      panel.onFrameChangedByUser?(panel.frame)
    }
  }
}

// ============================================================
// MARK: - Single Window-Level Tracking Container
// ============================================================

final class ClipPanelTrackingContainerView: NSView {
  weak var pointerTracker: ClipPanelPointerTracker?
  private var trackingAreaRef: NSTrackingArea?

  init(frame frameRect: NSRect, pointerTracker: ClipPanelPointerTracker?) {
    self.pointerTracker = pointerTracker
    super.init(frame: frameRect)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingAreaRef {
      removeTrackingArea(trackingAreaRef)
    }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingAreaRef = area
  }

  override func mouseEntered(with event: NSEvent) {
    super.mouseEntered(with: event)
    pointerTracker?.updateHover(at: event.locationInWindow, in: window)
  }

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    pointerTracker?.updateHover(at: event.locationInWindow, in: window)
  }

  override func mouseExited(with event: NSEvent) {
    super.mouseExited(with: event)
    pointerTracker?.clearHover()
  }
}

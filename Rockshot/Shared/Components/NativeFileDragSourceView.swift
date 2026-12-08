/**
 * [INPUT]: 依赖 AppKit（NSView / NSDraggingSource / NSDraggingSession / NSPasteboardItem / NSWorkspace）、
 *          SandboxFileAccessManager（安全作用域文件访问令牌）及可选 ClipPanelPointerTracker（剪贴板面板单悬停注册表）。
 * [OUTPUT]: 提供 NativeDragFileItem、NativeDragPayload、NativeFileDragSourceView 与 NativeFileDragSourceNSView。
 * [POS]: Shared/Components 的跨模块原生拖拽源桥。解决 SwiftUI `.onDrag` 在 `.nonactivatingPanel` 失灵、
 *        无法向微信 4.1 等沙盒应用授予实体文件读取令牌及多文件顺序错乱的问题；通过 `isFlipped` 与
 *        `excludedHitRects` 精确避让兄弟 SwiftUI 按钮热区，并在挂载到窗口时向 ClipPanelPointerTracker 零追踪区注册行矩形。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

// ============================================================================
// MARK: - Payload Model
// ============================================================================

struct NativeDragFileItem {
  let url: URL
  let thumbnail: NSImage?
}

enum NativeDragPayload {
  case files([NativeDragFileItem])
  case text(String, previewTitle: String)
}

// ============================================================================
// MARK: - SwiftUI Bridge
// ============================================================================

struct NativeFileDragSourceView: NSViewRepresentable {
  let payloadProvider: () -> NativeDragPayload
  var itemID: UUID? = nil
  weak var pointerTracker: ClipPanelPointerTracker? = nil
  var allowsCommandMove: Bool = false
  var cursor: NSCursor? = nil
  var excludedHitRects: ((CGRect) -> [CGRect])? = nil
  var contextMenuProvider: (() -> NSMenu?)? = nil
  var onTap: ((_ modifiers: NSEvent.ModifierFlags, _ clickCount: Int) -> Void)? = nil
  var onDragWillBegin: (() -> Void)? = nil
  var onDragDidEnd: ((_ succeeded: Bool, _ operation: NSDragOperation) -> Void)? = nil

  func makeNSView(context _: Context) -> NativeFileDragSourceNSView {
    let view = NativeFileDragSourceNSView()
    configure(view)
    return view
  }

  func updateNSView(_ nsView: NativeFileDragSourceNSView, context _: Context) {
    configure(nsView)
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView _: NativeFileDragSourceNSView, context _: Context) -> CGSize? {
    CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
  }

  private func configure(_ view: NativeFileDragSourceNSView) {
    view.itemID = itemID
    view.pointerTracker = pointerTracker
    view.payloadProvider = payloadProvider
    view.allowsCommandMove = allowsCommandMove
    view.excludedHitRects = excludedHitRects
    view.contextMenuProvider = contextMenuProvider
    view.onTap = onTap
    view.onDragWillBegin = onDragWillBegin
    view.onDragDidEnd = onDragDidEnd
    if view.customCursor !== cursor {
      view.customCursor = cursor
      view.window?.invalidateCursorRects(for: view)
    }
  }
}

// ============================================================================
// MARK: - AppKit NSDraggingSource View
// ============================================================================

class NativeFileDragSourceNSView: NSView, NSDraggingSource {
  static let dragThreshold: CGFloat = 4
  private static let filePreviewSize = NSSize(width: 108, height: 76)
  private static let textPreviewSize = NSSize(width: 136, height: 64)
  private static let trackedTapModifiers: NSEvent.ModifierFlags = [.command, .shift, .option, .control]

  var payloadProvider: (() -> NativeDragPayload)?
  var itemID: UUID? {
    didSet {
      guard oldValue != itemID else { return }
      if window != nil {
        pointerTracker?.register(self)
        if let oldValue, pointerTracker?.hoveredID == oldValue {
          pointerTracker?.updateHover(in: window)
        }
      }
    }
  }
  weak var pointerTracker: ClipPanelPointerTracker? {
    didSet {
      guard pointerTracker !== oldValue else { return }
      oldValue?.unregister(self)
      if window != nil {
        pointerTracker?.register(self)
      }
    }
  }
  var allowsCommandMove: Bool = false
  var customCursor: NSCursor?
  var excludedHitRects: ((CGRect) -> [CGRect])?
  var contextMenuProvider: (() -> NSMenu?)?
  var onTap: ((_ modifiers: NSEvent.ModifierFlags, _ clickCount: Int) -> Void)?
  var onDragWillBegin: (() -> Void)?
  var onDragDidEnd: ((_ succeeded: Bool, _ operation: NSDragOperation) -> Void)?

  private var mouseDownEvent: NSEvent?
  private var mouseDownPoint: NSPoint = .zero
  private var didStartDrag = false
  private var scopedAccesses: [SandboxFileAccessManager.ScopedAccess] = []

  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { false }

  override func acceptsFirstMouse(for _: NSEvent?) -> Bool {
    true
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      pointerTracker?.register(self)
    } else {
      pointerTracker?.unregister(self)
    }
  }

  deinit {
    for access in scopedAccesses {
      access.stop()
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    let local = convert(point, from: superview)
    guard bounds.contains(local) else { return nil }
    if let event = NSApp.currentEvent,
       event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
      return self
    }
    if let excluded = excludedHitRects?(bounds),
       excluded.contains(where: { $0.contains(local) }) {
      return nil
    }
    return self
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    if let built = contextMenuProvider?() {
      return built
    }
    if let menu = super.menu(for: event) {
      return menu
    }
    var ancestor = superview
    while let view = ancestor {
      if let menu = view.menu(for: event) {
        return menu
      }
      ancestor = view.superview
    }
    return nil
  }

  override func resetCursorRects() {
    if let customCursor {
      addCursorRect(bounds, cursor: customCursor)
    }
  }

  // ==========================================================================
  // MARK: - Mouse Tracking
  // ==========================================================================

  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.control) {
      super.mouseDown(with: event)
      return
    }
    mouseDownEvent = event
    mouseDownPoint = convert(event.locationInWindow, from: nil)
    didStartDrag = false
  }

  override func mouseDragged(with event: NSEvent) {
    guard !didStartDrag, let startEvent = mouseDownEvent else { return }
    let current = convert(event.locationInWindow, from: nil)
    let distance = hypot(current.x - mouseDownPoint.x, current.y - mouseDownPoint.y)
    guard distance >= Self.dragThreshold else { return }
    didStartDrag = true
    startDragSession(with: startEvent)
  }

  override func mouseUp(with event: NSEvent) {
    let hadMouseDown = mouseDownEvent != nil
    let startedDrag = didStartDrag
    mouseDownEvent = nil
    didStartDrag = false

    guard hadMouseDown, !startedDrag else { return }
    let local = convert(event.locationInWindow, from: nil)
    guard bounds.contains(local) else { return }
    let modifiers = event.modifierFlags.intersection(Self.trackedTapModifiers)
    onTap?(modifiers, event.clickCount)
  }

  // ==========================================================================
  // MARK: - NSDraggingSource
  // ==========================================================================

  func draggingSession(
    _: NSDraggingSession,
    sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    switch context {
    case .outsideApplication:
      if allowsCommandMove && NSEvent.modifierFlags.contains(.command) {
        return [.copy, .move, .generic]
      }
      return [.copy, .generic]
    case .withinApplication:
      return [.copy, .move, .generic]
    @unknown default:
      return [.copy, .generic]
    }
  }

  func draggingSession(
    _: NSDraggingSession,
    endedAt _: NSPoint,
    operation: NSDragOperation
  ) {
    mouseDownEvent = nil
    didStartDrag = false
    releaseScopedAccesses()
    let succeeded = !operation.isEmpty
    onDragDidEnd?(succeeded, operation)
  }

  // ==========================================================================
  // MARK: - Session Initiation
  // ==========================================================================

  private func startDragSession(with startEvent: NSEvent) {
    guard let payload = payloadProvider?() else { return }
    let localPoint = convert(startEvent.locationInWindow, from: nil)

    switch payload {
    case .files(let entries):
      let validEntries = entries.filter { entry in
        entry.url.isFileURL && FileManager.default.fileExists(atPath: entry.url.path)
      }
      guard !validEntries.isEmpty else { return }

      releaseScopedAccesses()
      scopedAccesses = validEntries.map { SandboxFileAccessManager.shared.beginAccessingURL($0.url) }
      onDragWillBegin?()

      var draggingItems: [NSDraggingItem] = []
      draggingItems.reserveCapacity(validEntries.count)
      let size = Self.filePreviewSize

      for (index, entry) in validEntries.enumerated() {
        let dragItem = NSDraggingItem(pasteboardWriter: entry.url as NSURL)
        let previewImage = entry.thumbnail ?? NSWorkspace.shared.icon(forFile: entry.url.path)
        let preview = Self.makeFileDragPreview(
          image: previewImage,
          isIcon: entry.thumbnail == nil,
          size: size,
          badgeCount: (index == 0 && validEntries.count > 1) ? validEntries.count : nil
        )
        let stagger = CGFloat(min(index, 3)) * 5
        dragItem.setDraggingFrame(
          NSRect(
            x: localPoint.x - size.width / 2 + stagger,
            y: localPoint.y - size.height / 2 + stagger,
            width: size.width,
            height: size.height
          ),
          contents: preview
        )
        draggingItems.append(dragItem)
      }

      let session = beginDraggingSession(with: draggingItems, event: startEvent, source: self)
      session.animatesToStartingPositionsOnCancelOrFail = true
      session.draggingFormation = .pile

    case .text(let text, let previewTitle):
      guard !text.isEmpty else { return }
      onDragWillBegin?()

      let pasteboardItem = NSPasteboardItem()
      pasteboardItem.setString(text, forType: .string)
      let dragItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
      let size = Self.textPreviewSize
      let cleanTitle = previewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
      let label = cleanTitle.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : cleanTitle
      let preview = Self.makeTextDragPreview(text: label, size: size)
      dragItem.setDraggingFrame(
        NSRect(
          x: localPoint.x - size.width / 2,
          y: localPoint.y - size.height / 2,
          width: size.width,
          height: size.height
        ),
        contents: preview
      )

      let session = beginDraggingSession(with: [dragItem], event: startEvent, source: self)
      session.animatesToStartingPositionsOnCancelOrFail = true
    }
  }

  private func releaseScopedAccesses() {
    guard !scopedAccesses.isEmpty else { return }
    for access in scopedAccesses {
      access.stop()
    }
    scopedAccesses.removeAll()
  }

  // ==========================================================================
  // MARK: - Preview Rendering
  // ==========================================================================

  private static func makeFileDragPreview(
    image: NSImage,
    isIcon: Bool,
    size: NSSize,
    badgeCount: Int?
  ) -> NSImage {
    NSImage(size: size, flipped: false) { rect in
      let cardRect = rect.insetBy(dx: 2, dy: 2)
      let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 10, yRadius: 10)

      NSGraphicsContext.saveGraphicsState()
      cardPath.addClip()

      NSColor.windowBackgroundColor.withAlphaComponent(0.94).setFill()
      cardRect.fill()

      let imgSize = image.size
      if isIcon || (imgSize.width > 0 && imgSize.width == imgSize.height && imgSize.width <= 128) {
        let iconSide = min(cardRect.height - 16, 44)
        let iconRect = NSRect(
          x: cardRect.midX - iconSide / 2,
          y: cardRect.midY - iconSide / 2,
          width: iconSide,
          height: iconSide
        )
        image.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 0.96)
      } else if imgSize.width > 0, imgSize.height > 0 {
        let scale = max(cardRect.width / imgSize.width, cardRect.height / imgSize.height)
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = NSRect(
          x: cardRect.midX - drawW / 2,
          y: cardRect.midY - drawH / 2,
          width: drawW,
          height: drawH
        )
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 0.96)
      } else {
        image.draw(in: cardRect, from: .zero, operation: .sourceOver, fraction: 0.96)
      }
      NSGraphicsContext.restoreGraphicsState()

      NSColor.white.withAlphaComponent(0.82).setStroke()
      cardPath.lineWidth = 1.5
      cardPath.stroke()

      if let badgeCount {
        drawBadge(count: badgeCount, in: size)
      }
      return true
    }
  }

  private static func makeTextDragPreview(text: String, size: NSSize) -> NSImage {
    NSImage(size: size, flipped: false) { rect in
      let cardRect = rect.insetBy(dx: 2, dy: 2)
      let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 10, yRadius: 10)
      NSColor.windowBackgroundColor.withAlphaComponent(0.95).setFill()
      cardPath.fill()

      NSColor.labelColor.withAlphaComponent(0.18).setStroke()
      cardPath.lineWidth = 1.0
      cardPath.stroke()

      let paragraph = NSMutableParagraphStyle()
      paragraph.lineBreakMode = .byTruncatingTail
      let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
        .foregroundColor: NSColor.labelColor.withAlphaComponent(0.9),
        .paragraphStyle: paragraph,
      ]
      let snippet = String(text.prefix(120)) as NSString
      let textRect = cardRect.insetBy(dx: 10, dy: 10)
      snippet.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs)
      return true
    }
  }

  private static func drawBadge(count: Int, in size: NSSize) {
    let badgeText = "\(count)" as NSString
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 12, weight: .bold),
      .foregroundColor: NSColor.white,
    ]
    let textSize = badgeText.size(withAttributes: attrs)
    let badgeWidth = max(22, textSize.width + 12)
    let badgeRect = NSRect(
      x: size.width - badgeWidth - 4,
      y: size.height - 24,
      width: badgeWidth,
      height: 20
    )
    let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: 10, yRadius: 10)
    NSColor.controlAccentColor.setFill()
    badgePath.fill()
    badgeText.draw(
      at: NSPoint(
        x: badgeRect.midX - textSize.width / 2,
        y: badgeRect.midY - textSize.height / 2
      ),
      withAttributes: attrs
    )
  }
}

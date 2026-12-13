/**
 * [INPUT]: 依赖 SwiftUI、AppKit、OCRImageTextLayout、TranslationIconPillButton 和 L10n
 * [OUTPUT]: OCRImageSelectionView 展示可缩放的截图，支持在原图拖选文字和同步编辑器选区
 * [POS]: OCR 结果窗口左侧画布，选区始终引用未编辑的原文，复制由窗口统一处理
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

struct OCRImageSelectionView: View {
  let image: CGImage
  let lines: [OCRTextLine]
  let text: String
  let selection: NSRange?
  let onSelect: (NSRange?) -> Void

  @Environment(\.displayScale) private var displayScale
  @State private var zoom: OCRImageViewport.Zoom = .automatic
  @State private var scrollerStyle = NSScroller.preferredScrollerStyle
  private static let barHeight: CGFloat = 30

  var body: some View {
    GeometryReader { proxy in
      let viewport = OCRImageViewport(
        pixels: CGSize(width: image.width, height: image.height),
        canvas: CGSize(width: proxy.size.width, height: max(1, proxy.size.height - Self.barHeight)),
        displayScale: displayScale, zoom: zoom,
        scroller: scrollerStyle == .legacy
          ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
      )
      VStack(spacing: 0) {
        OCRImageScrollView(
          image: image, lines: lines, text: text, selection: selection,
          viewport: viewport, onSelect: onSelect, onZoom: { zoom = .manual($0) }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.06))
        zoomBar(viewport)
      }
    }
    .onChange(of: ObjectIdentifier(image)) { _ in zoom = .automatic }
    .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
      scrollerStyle = NSScroller.preferredScrollerStyle
    }
  }

  private func zoomBar(_ viewport: OCRImageViewport) -> some View {
    HStack(spacing: 6) {
      TranslationIconPillButton(systemName: "minus.magnifyingglass", size: 22, tipText: L10n.VideoEditorTimeline.zoomOut) {
        zoom = .manual(viewport.scale / 1.25)
      }
      .disabled(viewport.scale <= viewport.limits.lowerBound)
      Button("\(Int((viewport.scale * 100).rounded()))%") { zoom = .manual(1) }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .frame(width: 42)
        .help(L10n.Automations.canvasActualSize)
      TranslationIconPillButton(systemName: "plus.magnifyingglass", size: 22, tipText: L10n.VideoEditorTimeline.zoomIn) {
        zoom = .manual(viewport.scale * 1.25)
      }
      .disabled(viewport.scale >= viewport.limits.upperBound)
      Divider().frame(height: 12)
      TranslationIconPillButton(
        systemName: "arrow.up.left.and.arrow.down.right", size: 22, tipText: L10n.Automations.canvasZoomToFit
      ) { zoom = .fit }
    }
    .frame(maxWidth: .infinity)
    .frame(height: Self.barHeight)
  }
}

/// At 100% each source pixel occupies one backing pixel on the current screen.
nonisolated struct OCRImageViewport {
  enum Zoom { case automatic, fit, manual(CGFloat) }
  let scale: CGFloat
  let limits: ClosedRange<CGFloat>
  let document: CGSize
  let image: CGRect
  let horizontal: Bool
  let vertical: Bool

  init(pixels: CGSize, canvas: CGSize, displayScale: CGFloat, zoom: Zoom, scroller: CGFloat = 0) {
    let available = CGSize(width: max(1, canvas.width - 16), height: max(1, canvas.height - 16))
    let native = CGSize(width: pixels.width / displayScale, height: pixels.height / displayScale)
    let widthScale = available.width / native.width
    let fit = min(widthScale, available.height / native.height)
    limits = min(0.1, fit)...8
    switch zoom {
    case .automatic:
      // Keep tall scrolling captures legible. The fit control still shows the
      // whole document on demand.
      let scrollWidth = max(1, available.width - scroller) / native.width
      scale = min(2, native.height * widthScale > available.height * 1.5 ? scrollWidth : fit)
    case .fit:
      scale = min(8, fit)
    case .manual(let value):
      scale = min(limits.upperBound, max(limits.lowerBound, value))
    }
    let width = native.width * scale
    let height = native.height * scale
    // With “Show scroll bars: Always”, AppKit reserves space inside the
    // viewport. Let a vertical bar shrink a fitted page, not create an
    // unnecessary second scrollbar that clips its right edge.
    let needsVertical = height > available.height + 0.01
    horizontal = width > available.width - (needsVertical ? scroller : 0) + 0.01
    vertical = height > available.height - (horizontal ? scroller : 0) + 0.01
    document = CGSize(width: horizontal ? width + 16 : max(1, canvas.width - (vertical ? scroller : 0)),
                      height: vertical ? height + 16 : max(1, canvas.height - (horizontal ? scroller : 0)))
    image = CGRect(x: (document.width - width) / 2, y: (document.height - height) / 2, width: width, height: height)
  }
}

private struct OCRImageScrollView: NSViewRepresentable {
  let image: CGImage
  let lines: [OCRTextLine]
  let text: String
  let selection: NSRange?
  let viewport: OCRImageViewport
  let onSelect: (NSRange?) -> Void
  let onZoom: (CGFloat) -> Void

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.borderType = .noBorder
    scroll.drawsBackground = false
    scroll.documentView = OCRImageCanvas()
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let canvas = scroll.documentView as? OCRImageCanvas else { return }
    scroll.hasHorizontalScroller = viewport.horizontal
    scroll.hasVerticalScroller = viewport.vertical
    canvas.update(self)
  }
}

private final class OCRImageCanvas: NSView {
  private var source: OCRImageScrollView?
  private var mapping = OCRImageTextLayout(lines: [], text: "")
  private var selection: NSRange?
  private var marks = [CGRect]()
  private var anchor: OCRImageTextLayout.Hit?
  private var dragEvent: NSEvent?
  private var autoScroll: Task<Void, Never>?
  private var zoomPoint: CGPoint?

  override var isFlipped: Bool { true }
  override var acceptsFirstResponder: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  func update(_ next: OCRImageScrollView) {
    let old = source
    let reset = old?.image !== next.image
    let rebuild = reset || old?.text != next.text ||
      old?.lines.elementsEqual(next.lines, by: { $0.boundingBox == $1.boundingBox && $0.text == $1.text }) != true
    source = next
    if rebuild {
      endDrag()
      mapping = OCRImageTextLayout(lines: next.lines, text: next.text)
    }
    let resize = old?.viewport.image != next.viewport.image
    if reset || resize {
      let visible = visibleRect
      let pivot = zoomPoint ?? CGPoint(x: visible.midX, y: visible.midY)
      zoomPoint = nil
      setFrameSize(next.viewport.document)
      if reset {
        scroll(.zero)
      } else if let previous = old?.viewport.image, !visible.isEmpty {
        let image = next.viewport.image
        let ratio = image.width / previous.width
        scroll(CGPoint(x: image.minX + (pivot.x - previous.minX) * ratio - (pivot.x - visible.minX),
                       y: image.minY + (pivot.y - previous.minY) * ratio - (pivot.y - visible.minY)))
      }
    }
    if rebuild || resize {
      window?.invalidateCursorRects(for: self)
      needsDisplay = true
    }
    if rebuild || resize || selection != next.selection {
      let reveal = anchor == nil && (rebuild || selection != next.selection)
      setSelection(next.selection, reveal: reveal)
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let source, let context = NSGraphicsContext.current?.cgContext else { return }
    let frame = source.viewport.image
    context.saveGState()
    context.translateBy(x: frame.minX, y: frame.maxY)
    context.scaleBy(x: 1, y: -1)
    context.interpolationQuality = source.viewport.scale > 2 ? .none : .high
    context.draw(source.image, in: CGRect(origin: .zero, size: frame.size))
    context.restoreGState()

    NSColor.controlAccentColor.withAlphaComponent(0.34).setFill()
    for rect in marks where rect.intersects(dirtyRect) {
      NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
    }
  }

  override func resetCursorRects() {
    guard let source else { return }
    for rect in mapping.textRects(in: source.viewport.image) where rect.intersects(visibleRect) {
      addCursorRect(rect.insetBy(dx: -3, dy: -1), cursor: .iBeam)
    }
  }

  private func setSelection(_ range: NSRange?, reveal: Bool) {
    guard let source else { return }
    let old = selection
    selection = range
    for rect in marks { setNeedsDisplay(rect) }
    marks = mapping.highlights(for: range, in: source.viewport.image)
    for rect in marks { setNeedsDisplay(rect) }
    if reveal, let rect = old?.location == range?.location ? marks.last : marks.first {
      scrollToVisible(rect.insetBy(dx: -6, dy: -6))
    }
  }

  private func select(_ range: NSRange?) {
    guard selection != range else { return }
    setSelection(range, reveal: false)
    source?.onSelect(range)
  }

  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    endDrag()
    guard let source, let hit = mapping.hit(at: convert(event.locationInWindow, from: nil), in: source.viewport.image) else {
      select(nil)
      return
    }
    switch event.clickCount {
    case 2: select(mapping.word(at: hit))
    case 3...: select(hit.line)
    default:
      anchor = hit
      select(nil)
    }
  }

  override func mouseDragged(with event: NSEvent) {
    guard anchor != nil else { return }
    dragEvent = event
    guard extendDrag(), autoScroll == nil else { return }
    // AppKit does not deliver more drag events while the pointer is parked
    // beyond the edge. Continue scrolling until it returns or the drag ends.
    autoScroll = Task { [weak self] in
      defer { if !Task.isCancelled { self?.autoScroll = nil } }
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 33_000_000)
        guard !Task.isCancelled, self?.extendDrag() == true else { return }
      }
    }
  }

  private func extendDrag() -> Bool {
    guard let source, let anchor, let dragEvent, window != nil else { return false }
    let moved = autoscroll(with: dragEvent)
    let point = convert(dragEvent.locationInWindow, from: nil)
    if let hit = mapping.hit(at: point, in: source.viewport.image, dragging: true) {
      select(anchor.selection(to: hit))
    }
    return moved
  }

  override func mouseUp(with event: NSEvent) { endDrag() }

  private func endDrag() {
    anchor = nil
    dragEvent = nil
    autoScroll?.cancel()
    autoScroll = nil
  }

  override func magnify(with event: NSEvent) {
    guard let source else { return }
    zoomPoint = convert(event.locationInWindow, from: nil)
    source.onZoom(source.viewport.scale * (1 + event.magnification))
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if window?.firstResponder === self, event.type == .keyDown,
       event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
       event.charactersIgnoringModifiers?.lowercased() == "a", let text = source?.text, !text.isEmpty {
      select(NSRange(location: 0, length: text.utf16.count))
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

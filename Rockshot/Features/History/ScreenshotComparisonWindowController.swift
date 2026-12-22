//
//  ScreenshotComparisonWindowController.swift
//  Rockshot
//
//  Two-screenshot comparison window with shared union viewport, hold-Space instant
//  switching, and side-by-side mode. Zero idle timers; releases resources on close.
//

import AppKit
import Combine
import ImageIO
import SwiftUI

struct ComparisonImageItem: Equatable, Sendable {
  let url: URL
  let title: String
}

enum ComparisonDisplayMode: String, CaseIterable, Identifiable {
  case flip
  case sideBySide

  var id: String { rawValue }

  var title: String {
    let zh = AreaSelectionStyleOption.prefersChinese
    switch self {
    case .flip: return zh ? "原地瞬切" : "Flip"
    case .sideBySide: return zh ? "并排对比" : "Side by Side"
    }
  }
}

@MainActor
final class ScreenshotComparisonViewModel: ObservableObject {
  @Published var firstItem: ComparisonImageItem
  @Published var secondItem: ComparisonImageItem
  @Published var firstImage: NSImage?
  @Published var secondImage: NSImage?
  @Published var firstPixelSize: CGSize = .zero
  @Published var secondPixelSize: CGSize = .zero
  @Published var activeIndex: Int = 0
  @Published var isSpacePeeking = false
  @Published var displayMode: ComparisonDisplayMode = .flip
  @Published var zoomPercent: Int = 100
  @Published var viewport: ScreenshotComparisonViewport

  var shownIndex: Int {
    if isSpacePeeking { return activeIndex == 0 ? 1 : 0 }
    return activeIndex
  }

  init(first: ComparisonImageItem, second: ComparisonImageItem) {
    self.firstItem = first
    self.secondItem = second
    self.viewport = ScreenshotComparisonViewport(firstSize: .zero, secondSize: .zero)
    loadImages()
  }

  func loadImages() {
    let firstURL = firstItem.url
    let secondURL = secondItem.url
    Task { @MainActor [weak self] in
      let loaded = await Task.detached(priority: .userInitiated) {
        (
          Self.decodeCGImage(at: firstURL),
          Self.decodeCGImage(at: secondURL)
        )
      }.value
      guard let self else { return }
      if let cg1 = loaded.0 {
        self.firstPixelSize = CGSize(width: cg1.width, height: cg1.height)
        self.firstImage = NSImage(cgImage: cg1, size: self.firstPixelSize)
      }
      if let cg2 = loaded.1 {
        self.secondPixelSize = CGSize(width: cg2.width, height: cg2.height)
        self.secondImage = NSImage(cgImage: cg2, size: self.secondPixelSize)
      }
      self.viewport.setImages(first: self.firstPixelSize, second: self.secondPixelSize)
      self.syncZoomPercent()
    }
  }

  func syncZoomPercent() {
    zoomPercent = max(1, Int((viewport.zoom * 100).rounded()))
  }

  func fit() {
    viewport.fit()
    syncZoomPercent()
  }

  func actualSize() {
    viewport.setActualSize()
    syncZoomPercent()
  }

  func zoom(by factor: CGFloat, around anchor: CGPoint? = nil) {
    viewport.zoom(by: factor, around: anchor)
    syncZoomPercent()
  }

  func releaseImages() {
    firstImage = nil
    secondImage = nil
  }

  nonisolated private static func decodeCGImage(at url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(
      url as CFURL,
      [kCGImageSourceShouldCache: false] as CFDictionary
    ) else { return nil }
    return CGImageSourceCreateImageAtIndex(
      source,
      0,
      [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
    )
  }
}

private final class ComparisonCanvasNSView: NSView {
  let viewModel: ScreenshotComparisonViewModel
  var onClose: (() -> Void)?
  private var cancellables: Set<AnyCancellable> = []
  private var lastDragPoint: CGPoint?

  init(viewModel: ScreenshotComparisonViewModel) {
    self.viewModel = viewModel
    super.init(frame: .zero)
    wantsLayer = true
    layer?.backgroundColor = NSColor(white: 0.10, alpha: 1.0).cgColor

    viewModel.objectWillChange
      .receive(on: DispatchQueue.main)
      .sink { [weak self] _ in
        DispatchQueue.main.async {
          self?.needsDisplay = true
        }
      }
      .store(in: &cancellables)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var acceptsFirstResponder: Bool { true }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    window?.makeFirstResponder(self)
    updateViewportSize()
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    updateViewportSize()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    updateViewportSize()
  }

  private func updateViewportSize() {
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
    viewModel.viewport.resize(to: bounds.size, backingScale: scale)
    viewModel.syncZoomPercent()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.setFillColor(NSColor(white: 0.10, alpha: 1.0).cgColor)
    context.fill(bounds)

    if viewModel.displayMode == .flip {
      let image = viewModel.shownIndex == 0 ? viewModel.firstImage : viewModel.secondImage
      let pixelSize = viewModel.shownIndex == 0 ? viewModel.firstPixelSize : viewModel.secondPixelSize
      guard let image, pixelSize.width > 0, pixelSize.height > 0 else { return }
      let rect = viewModel.viewport.drawRect(for: pixelSize)
      drawCheckerboardIfNeeded(in: rect, context: context)
      context.interpolationQuality = viewModel.viewport.zoom >= 2.0 ? .none : .high
      image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
    } else {
      let gap: CGFloat = 12
      let halfWidth = max(10, (bounds.width - gap * 3) * 0.5)
      let availableHeight = max(10, bounds.height - 24)
      let leftBox = CGRect(x: gap, y: 12, width: halfWidth, height: availableHeight)
      let rightBox = CGRect(x: gap * 2 + halfWidth, y: 12, width: halfWidth, height: availableHeight)
      drawFitted(viewModel.firstImage, pixelSize: viewModel.firstPixelSize, in: leftBox, label: "A", context: context)
      drawFitted(viewModel.secondImage, pixelSize: viewModel.secondPixelSize, in: rightBox, label: "B", context: context)
    }
  }

  private func drawFitted(
    _ image: NSImage?,
    pixelSize: CGSize,
    in box: CGRect,
    label: String,
    context: CGContext
  ) {
    guard let image, pixelSize.width > 0, pixelSize.height > 0 else { return }
    let scale = min(box.width / pixelSize.width, box.height / pixelSize.height, 1.0)
    let w = pixelSize.width * scale
    let h = pixelSize.height * scale
    let rect = CGRect(x: box.midX - w * 0.5, y: box.midY - h * 0.5, width: w, height: h)
    drawCheckerboardIfNeeded(in: rect, context: context)
    context.interpolationQuality = .high
    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
  }

  private func drawCheckerboardIfNeeded(in rect: CGRect, context: CGContext) {
    context.saveGState()
    context.setFillColor(NSColor(white: 0.16, alpha: 1.0).cgColor)
    context.fill(rect)
    context.restoreGState()
  }

  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    guard viewModel.displayMode == .flip else { return }
    lastDragPoint = convert(event.locationInWindow, from: nil)
  }

  override func mouseDragged(with event: NSEvent) {
    guard viewModel.displayMode == .flip, let last = lastDragPoint else { return }
    let current = convert(event.locationInWindow, from: nil)
    viewModel.viewport.pan(by: CGSize(width: current.x - last.x, height: current.y - last.y))
    lastDragPoint = current
    needsDisplay = true
  }

  override func mouseUp(with event: NSEvent) {
    lastDragPoint = nil
  }

  override func scrollWheel(with event: NSEvent) {
    guard viewModel.displayMode == .flip else { return }
    let anchor = convert(event.locationInWindow, from: nil)
    if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option) {
      let factor = event.scrollingDeltaY >= 0 ? 1.08 : (1.0 / 1.08)
      viewModel.zoom(by: factor, around: anchor)
    } else if !viewModel.viewport.isFitted {
      viewModel.viewport.pan(by: CGSize(width: event.scrollingDeltaX, height: -event.scrollingDeltaY))
    } else {
      let factor = event.scrollingDeltaY >= 0 ? 1.08 : (1.0 / 1.08)
      viewModel.zoom(by: factor, around: anchor)
    }
    needsDisplay = true
  }

  override func magnify(with event: NSEvent) {
    guard viewModel.displayMode == .flip else { return }
    let anchor = convert(event.locationInWindow, from: nil)
    let factor = max(0.5, min(2.0, 1.0 + event.magnification))
    viewModel.zoom(by: factor, around: anchor)
    needsDisplay = true
  }

  override func keyDown(with event: NSEvent) {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    switch event.keyCode {
    case 53: // Escape
      onClose?()
    case 49: // Space (hold to peek)
      if !event.isARepeat, viewModel.displayMode == .flip {
        viewModel.isSpacePeeking = true
        needsDisplay = true
      }
    case 18: // 1
      if flags.contains(.command) {
        viewModel.actualSize()
      } else {
        viewModel.activeIndex = 0
      }
      needsDisplay = true
    case 19: // 2
      viewModel.activeIndex = 1
      needsDisplay = true
    case 29: // 0
      if flags.contains(.command) {
        viewModel.fit()
        needsDisplay = true
      }
    case 24: // = / +
      if flags.contains(.command) {
        viewModel.zoom(by: 1.25)
        needsDisplay = true
      }
    case 27: // -
      if flags.contains(.command) {
        viewModel.zoom(by: 0.8)
        needsDisplay = true
      }
    default:
      super.keyDown(with: event)
    }
  }

  override func keyUp(with event: NSEvent) {
    if event.keyCode == 49 { // Space
      viewModel.isSpacePeeking = false
      needsDisplay = true
      return
    }
    super.keyUp(with: event)
  }
}

private struct ComparisonCanvasRepresentable: NSViewRepresentable {
  let viewModel: ScreenshotComparisonViewModel
  let onClose: () -> Void

  func makeNSView(context: Context) -> ComparisonCanvasNSView {
    let view = ComparisonCanvasNSView(viewModel: viewModel)
    view.onClose = onClose
    return view
  }

  func updateNSView(_ nsView: ComparisonCanvasNSView, context: Context) {
    nsView.onClose = onClose
    nsView.needsDisplay = true
  }
}

private struct ScreenshotComparisonView: View {
  @ObservedObject var viewModel: ScreenshotComparisonViewModel
  let onClose: () -> Void

  private var isChinese: Bool { AreaSelectionStyleOption.prefersChinese }

  var body: some View {
    VStack(spacing: 0) {
      topBar
      Divider().opacity(0.18)
      ZStack(alignment: .bottom) {
        ComparisonCanvasRepresentable(viewModel: viewModel, onClose: onClose)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        hintCapsule
          .padding(.bottom, 14)
      }
    }
    .background(Color(nsColor: NSColor(white: 0.12, alpha: 1.0)))
    .preferredColorScheme(.dark)
  }

  private var topBar: some View {
    HStack(spacing: 10) {
      imagePill(index: 0, label: "A", item: viewModel.firstItem, size: viewModel.firstPixelSize)
      imagePill(index: 1, label: "B", item: viewModel.secondItem, size: viewModel.secondPixelSize)

      Spacer(minLength: 8)

      Picker("", selection: $viewModel.displayMode) {
        ForEach(ComparisonDisplayMode.allCases) { mode in
          Text(mode.title).tag(mode)
        }
      }
      .pickerStyle(.segmented)
      .frame(width: 170)

      if viewModel.displayMode == .flip {
        Text("\(viewModel.zoomPercent)%")
          .font(.system(size: 11, weight: .semibold, design: .rounded))
          .monospacedDigit()
          .foregroundStyle(.secondary)
          .frame(width: 44, alignment: .trailing)

        Button(isChinese ? "适应" : "Fit") { viewModel.fit() }
          .buttonStyle(.bordered)
          .controlSize(.small)

        Button("100%") { viewModel.actualSize() }
          .buttonStyle(.bordered)
          .controlSize(.small)
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .background(Color(nsColor: NSColor(white: 0.14, alpha: 1.0)))
  }

  private func imagePill(index: Int, label: String, item: ComparisonImageItem, size: CGSize) -> some View {
    let isActive = viewModel.displayMode == .sideBySide || viewModel.shownIndex == index
    return Button {
      viewModel.activeIndex = index
    } label: {
      HStack(spacing: 6) {
        Text(label)
          .font(.system(size: 11, weight: .bold, design: .rounded))
          .foregroundStyle(isActive ? Color.black : Color.white.opacity(0.75))
          .frame(width: 18, height: 18)
          .background(isActive ? Color.white : Color.white.opacity(0.16), in: Circle())
        Text(item.title)
          .font(.system(size: 12, weight: .medium))
          .lineLimit(1)
          .truncationMode(.middle)
          .frame(maxWidth: 160, alignment: .leading)
        if size.width > 0 && size.height > 0 {
          Text("\(Int(size.width))×\(Int(size.height))")
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(
        isActive ? Color.white.opacity(0.16) : Color.white.opacity(0.06),
        in: Capsule()
      )
      .overlay(
        Capsule().stroke(isActive ? Color.white.opacity(0.35) : Color.white.opacity(0.10), lineWidth: 1)
      )
    }
    .buttonStyle(.plain)
  }

  private var hintCapsule: some View {
    Text(
      isChinese
        ? "按住 Space 瞬切 · 1/2 锁定 · 滚轮/捏合缩放 · 拖拽平移 · ⌘0 适应 · Esc 关闭"
        : "Hold Space to flip · 1/2 switch · Scroll/pinch zoom · Drag to pan · ⌘0 Fit · Esc close"
    )
    .font(.system(size: 11, weight: .medium))
    .foregroundStyle(Color.white.opacity(0.84))
    .padding(.horizontal, 14)
    .padding(.vertical, 6)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.75))
  }
}

@MainActor
final class ScreenshotComparisonWindowController: NSObject, NSWindowDelegate {
  static let shared = ScreenshotComparisonWindowController()

  private var window: NSWindow?
  private var viewModel: ScreenshotComparisonViewModel?

  override private init() {
    super.init()
  }

  func open(first: ComparisonImageItem, second: ComparisonImageItem) {
    let vm = ScreenshotComparisonViewModel(first: first, second: second)
    viewModel = vm

    let window = self.window ?? makeWindow()
    self.window = window
    let titlePrefix = AreaSelectionStyleOption.prefersChinese ? "找茬对比" : "Compare Screenshots"
    window.title = "\(titlePrefix) — \(first.title) ⇄ \(second.title)"
    window.contentView = NSHostingView(
      rootView: ScreenshotComparisonView(viewModel: vm) { [weak self] in
        self?.window?.performClose(nil)
      }
    )

    if let screen = NSScreen.main ?? NSScreen.screens.first {
      let vf = screen.visibleFrame
      let width = min(1180, vf.width * 0.88)
      let height = min(780, vf.height * 0.85)
      window.setFrame(
        NSRect(
          x: round(vf.midX - width * 0.5),
          y: round(vf.midY - height * 0.5),
          width: width,
          height: height
        ),
        display: true
      )
    }

    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  private func makeWindow() -> NSWindow {
    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    win.isReleasedWhenClosed = false
    win.minSize = NSSize(width: 680, height: 460)
    win.delegate = self
    win.appearance = NSAppearance(named: .darkAqua)
    win.backgroundColor = NSColor(white: 0.10, alpha: 1.0)
    return win
  }

  func windowWillClose(_ notification: Notification) {
    guard let closing = notification.object as? NSWindow, closing === window else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.window === closing, !closing.isVisible else { return }
      self.viewModel?.releaseImages()
      self.viewModel = nil
      closing.contentView = nil
      closing.delegate = nil
      self.window = nil
      MemoryPressureCoordinator.shared.reclaimIdleMemory()
    }
  }
}

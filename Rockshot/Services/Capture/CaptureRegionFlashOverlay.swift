//
//  CaptureRegionFlashOverlay.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppKit、QuartzCore 与 CaptureChromeWindowRegistry
 * [OUTPUT]: 提供 CaptureRegionFlashOverlay.flash(screenRect:duration:)（原区刷新时的无暗屏蓝色边框闪动反馈）
 * [POS]: Services/Capture 的轻量化瞬态覆盖层，供 OCR / 翻译原区免暗屏刷新复用，不拦截鼠标事件且自动释放
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import QuartzCore

@MainActor
enum CaptureRegionFlashOverlay {
  private static var activeWindows: [ObjectIdentifier: NSPanel] = [:]

  static func flash(screenRect: CGRect, duration: TimeInterval = 0.28) {
    let normalized = screenRect.standardized
    guard normalized.width >= 4, normalized.height >= 4 else { return }

    let inset: CGFloat = 6
    let windowFrame = normalized.insetBy(dx: -inset, dy: -inset)
    let panel = NSPanel(
      contentRect: windowFrame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.level = .screenSaver
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    panel.isReleasedWhenClosed = false
    panel.sharingType = .none

    let flashView = CaptureRegionFlashView(
      frame: CGRect(origin: .zero, size: windowFrame.size),
      borderInset: inset
    )
    panel.contentView = flashView

    let identifier = ObjectIdentifier(panel)
    activeWindows[identifier] = panel
    CaptureChromeWindowRegistry.shared.register(panel, role: .captureOverlay)

    panel.alphaValue = 1.0
    panel.orderFrontRegardless()

    let resolvedDuration = max(0.16, duration)
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = resolvedDuration
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      panel.animator().alphaValue = 0.0
    }, completionHandler: {
      Task { @MainActor in
        panel.orderOut(nil)
        CaptureChromeWindowRegistry.shared.unregister(panel)
        activeWindows.removeValue(forKey: identifier)
      }
    })
  }
}

private final class CaptureRegionFlashView: NSView {
  private let borderInset: CGFloat

  init(frame frameRect: NSRect, borderInset: CGFloat) {
    self.borderInset = borderInset
    super.init(frame: frameRect)
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func draw(_ dirtyRect: NSRect) {
    let targetRect = bounds.insetBy(dx: borderInset, dy: borderInset)
    guard targetRect.width > 0, targetRect.height > 0 else { return }

    let path = NSBezierPath(roundedRect: targetRect, xRadius: 8, yRadius: 8)
    NSColor(calibratedRed: 0.24, green: 0.62, blue: 1.0, alpha: 0.14).setFill()
    path.fill()

    path.lineWidth = 2.5
    NSColor(calibratedRed: 0.28, green: 0.68, blue: 1.0, alpha: 0.92).setStroke()
    path.stroke()
  }
}

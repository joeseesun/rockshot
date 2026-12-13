//
//  ScrollingCaptureHUDWindow.swift
//  Rockshot
//
//  Floating control HUD for scrolling capture sessions.
//

import AppKit
import Combine
import SwiftUI

final class ScrollingCaptureHUDWindow: NSPanel {
  private var anchorRect: CGRect
  private var modelObservation: AnyCancellable?
  private var layoutScheduled = false

  init(
    anchorRect: CGRect,
    model: ScrollingCaptureSessionModel,
    onStart: @escaping () -> Void,
    onDone: @escaping () -> Void,
    onDoneAndAnnotate: @escaping () -> Void = {},
    onCancel: @escaping () -> Void,
    onToggleAutoScroll: @escaping () -> Void
  ) {
    self.anchorRect = anchorRect

    super.init(
      contentRect: .zero,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )

    isFloatingPanel = true
    level = .popUpMenu
    isOpaque = false
    backgroundColor = .clear
    CaptureChromeWindowRegistry.configure(self, role: .captureOverlay)
    hasShadow = true
    hidesOnDeactivate = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    appearance = ThemeManager.shared.nsAppearance
    contentView = NSHostingView(rootView: ScrollingCaptureHUDView(
      model: model,
      onStart: onStart,
      onDone: onDone,
      onDoneAndAnnotate: onDoneAndAnnotate,
      onCancel: onCancel,
      onToggleAutoScroll: onToggleAutoScroll
    ))

    // Re-fit when phase, auto-scroll state, or displayed height digit count changes.
    modelObservation = model.$phase
      .combineLatest(model.$isAutoScrolling, model.$stitchedPixelHeight)
      .dropFirst()
      .sink { [weak self] _ in
        guard let self, !self.layoutScheduled else { return }
        self.layoutScheduled = true
        DispatchQueue.main.async { [weak self] in
          self?.layoutScheduled = false
          self?.refreshContentSize()
        }
      }

    refreshContentSize()
  }

  func updateAnchorRect(_ rect: CGRect) {
    anchorRect = rect
    position(near: rect, size: frame.size)
  }

  func refreshContentSize() {
    guard let contentView else { return }

    contentView.layoutSubtreeIfNeeded()
    let size = Self.resolvedContentSize(for: contentView.fittingSize)
    position(near: anchorRect, size: size)
  }

  func presentSmoothly() {
    refreshContentSize()
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      alphaValue = 1
      orderFrontRegardless()
      invalidateShadow()
      return
    }
    alphaValue = 0
    orderFrontRegardless()
    invalidateShadow()
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.14
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      animator().alphaValue = 1
    }
  }

  nonisolated static func resolvedContentSize(for fittingSize: CGSize) -> CGSize {
    CGSize(
      width: max(180, fittingSize.width.rounded(.up)),
      height: max(34, fittingSize.height.rounded(.up))
    )
  }

  private func position(near rect: CGRect, size: CGSize) {
    guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main else {
      return
    }

    let visible = screen.visibleFrame
    let x = min(max(visible.minX + 12, rect.midX - size.width / 2), visible.maxX - size.width - 12)
    let y = min(visible.maxY - size.height - 12, rect.maxY + 16)
    let target = CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    if frame != target {
      setFrame(target, display: true)
      invalidateShadow()
    }
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

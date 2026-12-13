//
//  ScrollingCapturePreviewWindow.swift
//  Rockshot
//
//  Floating non-interactive preview window for scrolling capture sessions.
//

import AppKit
import Combine
import SwiftUI

final class ScrollingCapturePreviewWindow: NSPanel {
  private var anchorRect: CGRect
  private var modelObservation: AnyCancellable?
  private var layoutScheduled = false

  init(anchorRect: CGRect, model: ScrollingCaptureSessionModel) {
    self.anchorRect = anchorRect

    super.init(
      contentRect: .zero,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )

    isFloatingPanel = true
    // Keep the preview above the interactive region overlay (.floating)
    // while still leaving the HUD on top at .popUpMenu.
    level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    isOpaque = false
    backgroundColor = .clear
    CaptureChromeWindowRegistry.configure(self, role: .captureOverlay)
    hasShadow = true
    hidesOnDeactivate = false
    ignoresMouseEvents = true
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    appearance = ThemeManager.shared.nsAppearance
    contentView = NSHostingView(rootView: ScrollingCapturePreviewView(model: model))
    // A single commit publishes the image, height, status and caption. Measure
    // after those changes land together, never once per published property.
    modelObservation = model.$previewImage
      .combineLatest(model.$livePreviewImage, model.$previewCaption, model.$phase)
      .dropFirst()
      .sink { [weak self] _ in
        guard let self, !self.layoutScheduled else { return }
        self.layoutScheduled = true
        DispatchQueue.main.async { [weak self] in
          self?.layoutScheduled = false
          self?.updateLayout()
        }
      }

    updateLayout()
  }

  func updateAnchorRect(_ rect: CGRect) {
    anchorRect = rect
    position(near: rect, size: frame.size)
  }

  private func updateLayout() {
    guard let contentView else { return }
    contentView.layoutSubtreeIfNeeded()
    let size = CGSize(
      width: ScrollingCapturePreviewLayout.panelWidth,
      height: contentView.fittingSize.height.rounded(.up)
    )
    position(near: anchorRect, size: size)
  }

  private func position(near rect: CGRect, size: CGSize) {
    guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main else {
      return
    }

    let visible = screen.visibleFrame
    let preferredX = rect.maxX + 20
    let fallbackX = rect.minX - size.width - 20
    let x = preferredX + size.width <= visible.maxX - 12
      ? preferredX
      : max(visible.minX + 12, fallbackX)
    // Reserve room for the fully grown rail and its labels from the start.
    // Growth then moves only the lower edge, even near the bottom of the screen.
    let reservedHeight = max(size.height, ScrollingCapturePreviewLayout.maxPreviewHeight + 96)
    let top = min(visible.maxY - 12, max(visible.minY + 12 + reservedHeight, rect.maxY))
    let target = CGRect(
      x: x.rounded(), y: top.rounded() - size.height, width: size.width, height: size.height
    )
    if frame != target {
      setFrame(target, display: false)
    }
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

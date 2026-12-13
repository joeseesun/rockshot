//
//  ScrollingCapturePreviewRenderer.swift
//  Rockshot
//
//  Layer-backed preview surface for scrolling capture frames.
//

import AppKit
import QuartzCore
import SwiftUI

struct ScrollingCapturePreviewRenderer: NSViewRepresentable {
  let image: CGImage

  func makeNSView(context: Context) -> ScrollingCapturePreviewImageView {
    let view = ScrollingCapturePreviewImageView()
    view.update(image: image)
    return view
  }

  func updateNSView(_ nsView: ScrollingCapturePreviewImageView, context: Context) {
    nsView.update(image: image)
  }
}

final class ScrollingCapturePreviewImageView: NSView {
  private let contentLayer = CALayer()
  private let overviewLayer = CALayer()
  private let visibleRangeLayer = CALayer()
  private var currentImage: CGImage?
  private var followsTail = false

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)

    wantsLayer = true
    layer = CALayer()
    layer?.masksToBounds = true

    for imageLayer in [contentLayer, overviewLayer] {
      imageLayer.contentsGravity = .resize
      imageLayer.minificationFilter = .linear
      imageLayer.magnificationFilter = .linear
      layer?.addSublayer(imageLayer)
    }
    visibleRangeLayer.borderColor = NSColor.controlAccentColor.cgColor
    visibleRangeLayer.borderWidth = 1.5
    layer?.addSublayer(visibleRangeLayer)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layout() {
    super.layout()
    updateContentFrame()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    updateContentFrame()
  }

  func update(image: CGImage) {
    guard currentImage !== image else { return }
    currentImage = image
    // Decide from the source shape, independent of any in-flight window resize.
    // Leave a dead band for rounding differences between successive thumbnails.
    let aspect = CGFloat(image.height) / CGFloat(image.width)
    let threshold = ScrollingCapturePreviewLayout.maxPreviewHeight / Self.detailWidth
    followsTail = aspect > threshold * (followsTail ? 0.94 : 1)
    updateContentFrame()
  }

  private static let detailWidth: CGFloat = 152
  private static let gap: CGFloat = 8

  private func updateContentFrame() {
    guard let image = currentImage, bounds.width > 0, bounds.height > 0 else { return }

    // Atomically swap pixels and geometry. An implicit layer animation would
    // stretch the preceding bitmap to the new height while the page scrolls.
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }

    let scale = window?.backingScaleFactor ?? 1
    let aspect = CGFloat(image.height) / CGFloat(image.width)
    let split = followsTail && bounds.width > Self.detailWidth + Self.gap
    contentLayer.contentsScale = scale
    contentLayer.contents = image
    overviewLayer.isHidden = !split
    visibleRangeLayer.isHidden = !split

    guard split else {
      overviewLayer.contents = nil
      let width = min(bounds.width, bounds.height / aspect)
      let height = width * aspect
      contentLayer.frame = CGRect(
        x: ((bounds.width - width) / 2).rounded(), y: bounds.height - height,
        width: width, height: height
      )
      return
    }

    // NSView's origin is bottom-left. Keep a constant reading width and clip
    // above the rail so appending rows only advances the bottom of the page.
    // The overview reuses the same thumbnail, with no second raster pass.
    let detailHeight = Self.detailWidth * aspect
    contentLayer.frame = CGRect(x: 0, y: 0, width: Self.detailWidth, height: detailHeight)
    let columnWidth = bounds.width - Self.detailWidth - Self.gap
    let width = min(columnWidth, bounds.height / aspect)
    let height = width * aspect
    let x = (bounds.width - (columnWidth + width) / 2).rounded()
    let y = bounds.height - height
    overviewLayer.contentsScale = scale
    overviewLayer.contents = image
    overviewLayer.frame = CGRect(x: x, y: y, width: width, height: height)
    visibleRangeLayer.contentsScale = scale
    visibleRangeLayer.frame = CGRect(
      x: x, y: y, width: width, height: min(height, max(3, height * bounds.height / detailHeight))
    )
  }
}

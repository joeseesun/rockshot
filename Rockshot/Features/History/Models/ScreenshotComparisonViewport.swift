//
//  ScreenshotComparisonViewport.swift
//  Rockshot
//
//  Shared viewport math for two-image pixel comparison. Both pictures share one
//  union extent, origin, and zoom factor so holding Space to flip between them
//  never shifts a single pixel.
//

import CoreGraphics
import Foundation

nonisolated struct ScreenshotComparisonViewport: Equatable, Sendable {
  var firstSize: CGSize
  var secondSize: CGSize
  var viewSize: CGSize
  var backingScale: CGFloat
  var offset: CGPoint
  var explicitZoom: CGFloat?

  static let minZoom: CGFloat = 0.1
  static let maxZoom: CGFloat = 8.0

  init(
    firstSize: CGSize,
    secondSize: CGSize,
    viewSize: CGSize = .zero,
    backingScale: CGFloat = 1.0,
    offset: CGPoint = .zero,
    explicitZoom: CGFloat? = nil
  ) {
    self.firstSize = CGSize(width: max(0, firstSize.width), height: max(0, firstSize.height))
    self.secondSize = CGSize(width: max(0, secondSize.width), height: max(0, secondSize.height))
    self.viewSize = CGSize(width: max(0, viewSize.width), height: max(0, viewSize.height))
    self.backingScale = max(backingScale, 1.0)
    self.offset = offset
    self.explicitZoom = explicitZoom
  }

  var unionExtent: CGSize {
    CGSize(
      width: max(firstSize.width, secondSize.width),
      height: max(firstSize.height, secondSize.height)
    )
  }

  var isFitted: Bool { explicitZoom == nil }

  var fitZoom: CGFloat {
    let extent = unionExtent
    guard extent.width > 0, extent.height > 0, viewSize.width > 0, viewSize.height > 0 else {
      return 1.0
    }
    return min(
      1.0,
      (viewSize.width * backingScale) / extent.width,
      (viewSize.height * backingScale) / extent.height
    )
  }

  var zoom: CGFloat {
    guard let explicitZoom else { return fitZoom }
    return min(max(explicitZoom, Self.minZoom), Self.maxZoom)
  }

  /// View points per source pixel.
  var pointsPerPixel: CGFloat {
    zoom / backingScale
  }

  mutating func setImages(first: CGSize, second: CGSize) {
    firstSize = CGSize(width: max(0, first.width), height: max(0, first.height))
    secondSize = CGSize(width: max(0, second.width), height: max(0, second.height))
    fit()
  }

  mutating func resize(to newSize: CGSize, backingScale: CGFloat? = nil) {
    viewSize = CGSize(width: max(0, newSize.width), height: max(0, newSize.height))
    if let backingScale {
      self.backingScale = max(backingScale, 1.0)
    }
    if isFitted {
      offset = .zero
    } else {
      clampOffset()
    }
  }

  mutating func fit() {
    explicitZoom = nil
    offset = .zero
  }

  mutating func setActualSize() {
    explicitZoom = 1.0
    clampOffset()
  }

  mutating func zoom(by factor: CGFloat, around anchor: CGPoint? = nil) {
    guard factor.isFinite, factor > 0 else { return }
    let oldFactor = pointsPerPixel
    let oldZoom = zoom
    let targetZoom = min(max(oldZoom * factor, Self.minZoom), Self.maxZoom)
    guard abs(targetZoom - oldZoom) > 0.0001 else { return }

    let center = CGPoint(x: viewSize.width * 0.5, y: viewSize.height * 0.5)
    let pivot = anchor ?? center
    let newFactor = targetZoom / backingScale

    if oldFactor > 0 {
      let unionOrigin = CGPoint(
        x: center.x + offset.x - (unionExtent.width * oldFactor) * 0.5,
        y: center.y + offset.y - (unionExtent.height * oldFactor) * 0.5
      )
      let imageX = (pivot.x - unionOrigin.x) / oldFactor
      let imageY = (pivot.y - unionOrigin.y) / oldFactor
      let newUnionOriginX = pivot.x - imageX * newFactor
      let newUnionOriginY = pivot.y - imageY * newFactor
      offset = CGPoint(
        x: newUnionOriginX + (unionExtent.width * newFactor) * 0.5 - center.x,
        y: newUnionOriginY + (unionExtent.height * newFactor) * 0.5 - center.y
      )
    }

    explicitZoom = targetZoom
    clampOffset()
  }

  mutating func pan(by delta: CGSize) {
    guard delta.width.isFinite, delta.height.isFinite else { return }
    offset.x += delta.width
    offset.y += delta.height
    clampOffset()
  }

  /// Centered inside the shared union frame in AppKit coordinates (bottom-left origin),
  /// aligned to physical pixels when possible so switching A <-> B never jitters.
  func unionDrawRect() -> CGRect {
    let scale = pointsPerPixel
    let width = unionExtent.width * scale
    let height = unionExtent.height * scale
    let originX = (viewSize.width - width) * 0.5 + offset.x
    let originY = (viewSize.height - height) * 0.5 + offset.y
    return CGRect(x: originX, y: originY, width: width, height: height)
  }

  /// Returns the draw rectangle for an image of `imageSize`, anchored at the top-left of the
  /// shared union frame so two images of different dimensions stay pixel-aligned at (0, 0).
  func drawRect(for imageSize: CGSize) -> CGRect {
    let unionRect = unionDrawRect()
    let scale = pointsPerPixel
    let width = max(0, imageSize.width) * scale
    let height = max(0, imageSize.height) * scale
    return CGRect(
      x: unionRect.minX,
      y: unionRect.maxY - height,
      width: width,
      height: height
    )
  }

  private mutating func clampOffset() {
    let scale = pointsPerPixel
    let contentWidth = unionExtent.width * scale
    let contentHeight = unionExtent.height * scale
    let maxOffsetX = max(0, (contentWidth - viewSize.width) * 0.5 + 40)
    let maxOffsetY = max(0, (contentHeight - viewSize.height) * 0.5 + 40)
    offset.x = min(max(offset.x, -maxOffsetX), maxOffsetX)
    offset.y = min(max(offset.y, -maxOffsetY), maxOffsetY)
  }
}

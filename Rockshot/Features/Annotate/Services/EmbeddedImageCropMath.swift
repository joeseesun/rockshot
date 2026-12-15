//
//  EmbeddedImageCropMath.swift
//  Rockshot
//
//  [INPUT]: depends on CoreGraphics
//  [OUTPUT]: provides EmbeddedImageCropMath (clamped normalized top-left crop rect, pixel crop rect, and edge-pinned crop/bounds calculation in AppKit bottom-left coordinates)
//  [POS]: Pure nonisolated geometry utility for non-destructive single-image cropping on Annotate canvas
//  [PROTOCOL]: Update this header on change, then check CLAUDE.md
//

import CoreGraphics
import Foundation

nonisolated enum EmbeddedImageCropMath {
  static let minimumFraction: CGFloat = 0.04
  static let fullRect = CGRect(x: 0, y: 0, width: 1, height: 1)

  /// Clamps a normalized crop rect (`0...1`, top-left origin) within `[0, 1]` and guarantees minimum size.
  static func clamped(_ rect: CGRect) -> CGRect {
    let std = rect.standardized
    let x = min(max(std.minX, 0), 1 - minimumFraction)
    let y = min(max(std.minY, 0), 1 - minimumFraction)
    let maxW = 1 - x
    let maxH = 1 - y
    let w = min(max(std.width, minimumFraction), maxW)
    let h = min(max(std.height, minimumFraction), maxH)
    return CGRect(x: x, y: y, width: w, height: h)
  }

  /// Returns nil when `rect` effectively covers the whole image.
  static func normalizedOrNil(_ rect: CGRect?) -> CGRect? {
    guard let rect else { return nil }
    let c = clamped(rect)
    if c.minX <= 0.002 && c.minY <= 0.002 && c.width >= 0.996 && c.height >= 0.996 {
      return nil
    }
    return c
  }

  /// Converts top-left normalized coordinates `(0...1)` to pixel bounds for `CGImage.cropping(to:)`.
  static func pixelCropRect(normalized rect: CGRect, imageWidth: Int, imageHeight: Int) -> CGRect {
    let c = clamped(rect)
    let w = CGFloat(max(imageWidth, 1))
    let h = CGFloat(max(imageHeight, 1))
    return CGRect(
      x: (c.minX * w).rounded(),
      y: (c.minY * h).rounded(),
      width: max((c.width * w).rounded(), 1),
      height: max((c.height * h).rounded(), 1)
    ).intersection(CGRect(x: 0, y: 0, width: w, height: h))
  }

  /// Computes the uncropped full-image rectangle in AppKit bottom-left coordinates given the currently
  /// displayed `croppedBounds` and normalized top-left `cropRect`.
  static func uncroppedBounds(croppedBounds: CGRect, cropRect: CGRect) -> CGRect {
    let crop = clamped(cropRect)
    let b = croppedBounds.standardized
    let fullW = b.width / max(crop.width, minimumFraction)
    let fullH = b.height / max(crop.height, minimumFraction)
    let fullMinX = b.minX - crop.minX * fullW
    let bottomMargin = 1 - crop.maxY
    let fullMinY = b.minY - bottomMargin * fullH
    return CGRect(x: fullMinX, y: fullMinY, width: fullW, height: fullH)
  }

  /// Given new cropped `bounds` inside the `uncroppedBounds` frame, computes updated normalized
  /// top-left `cropRect` and clamped `bounds` so image content stays visually pinned in place.
  static func updatedBoundsAndCrop(
    proposedBounds: CGRect,
    originalBounds: CGRect,
    originalCrop: CGRect?
  ) -> (bounds: CGRect, cropRect: CGRect?) {
    let crop = originalCrop.map(clamped) ?? fullRect
    let full = uncroppedBounds(croppedBounds: originalBounds, cropRect: crop)
    guard full.width > 1, full.height > 1 else {
      return (originalBounds, originalCrop)
    }

    let minW = max(full.width * minimumFraction, 12)
    let minH = max(full.height * minimumFraction, 12)
    let p = proposedBounds.standardized

    let minX = min(max(p.minX, full.minX), full.maxX - minW)
    let maxX = max(min(p.maxX, full.maxX), minX + minW)
    let minY = min(max(p.minY, full.minY), full.maxY - minH)
    let maxY = max(min(p.maxY, full.maxY), minY + minH)

    let clampedBounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)

    // Convert AppKit bottom-left bounds inside `full` to normalized top-left UV coordinates.
    let normMinX = (clampedBounds.minX - full.minX) / full.width
    let normWidth = clampedBounds.width / full.width
    let normTopY = (full.maxY - clampedBounds.maxY) / full.height
    let normHeight = clampedBounds.height / full.height
    let nextCrop = normalizedOrNil(CGRect(x: normMinX, y: normTopY, width: normWidth, height: normHeight))
    return (clampedBounds, nextCrop)
  }
}

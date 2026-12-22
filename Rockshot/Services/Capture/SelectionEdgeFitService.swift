//
//  SelectionEdgeFitService.swift
//  Rockshot
//
//  Pure content-edge fitting helper backed by RockshotMeasureCore's 1D edge scanner.
//  Shrinks a framed selection inward to the outermost sharp UI boundary inside it.
//

import CoreGraphics
import Foundation
import RockshotMeasureCore

nonisolated enum SelectionEdgeFitService {
  static let minimumFittedSidePoints: CGFloat = 16
  static let scanMarginPixels: Int = 16
  static let backgroundThresholdPixels: Int = 250_000
  private static let minimumShrinkDeltaPoints: CGFloat = 1.0

  static func pixelCount(of selectionRect: CGRect, backingScale: CGFloat) -> Int {
    let scale = max(backingScale, 1)
    let w = max(0, Int((selectionRect.width * scale).rounded(.up)))
    let h = max(0, Int((selectionRect.height * scale).rounded(.up)))
    return w * h
  }

  /// Fits `selectionRect` (top-down local coordinates) inward to the sharp edges inside it
  /// within `image`, which spans `imageFrameInLocalCoords` (also top-down local coordinates).
  /// Returns `nil` when no clear boundary shrinks the selection by at least 1 pt or when the
  /// fitted region would fall below `minimumFittedSidePoints` on either side.
  static func fit(
    selectionRect: CGRect,
    in image: CGImage,
    imageFrameInLocalCoords: CGRect,
    tolerance: Int = MeasureEdgeScanner.defaultTolerance
  ) -> CGRect? {
    let selection = selectionRect.standardized
    let frame = imageFrameInLocalCoords.standardized
    guard selection.width >= minimumFittedSidePoints,
          selection.height >= minimumFittedSidePoints,
          frame.width > 0,
          frame.height > 0,
          image.width > 1,
          image.height > 1 else {
      return nil
    }

    let clamped = selection.intersection(frame)
    guard !clamped.isNull,
          clamped.width >= minimumFittedSidePoints,
          clamped.height >= minimumFittedSidePoints else {
      return nil
    }

    let scaleX = CGFloat(image.width) / frame.width
    let scaleY = CGFloat(image.height) / frame.height

    let selMinX = max(0, min(image.width - 1, Int(((clamped.minX - frame.minX) * scaleX).rounded(.down))))
    let selMinY = max(0, min(image.height - 1, Int(((clamped.minY - frame.minY) * scaleY).rounded(.down))))
    let selMaxX = max(selMinX, min(image.width - 1, Int(((clamped.maxX - frame.minX) * scaleX).rounded(.up)) - 1))
    let selMaxY = max(selMinY, min(image.height - 1, Int(((clamped.maxY - frame.minY) * scaleY).rounded(.up)) - 1))

    guard selMaxX > selMinX, selMaxY > selMinY else { return nil }

    let cropMinX = max(0, selMinX - scanMarginPixels)
    let cropMinY = max(0, selMinY - scanMarginPixels)
    let cropMaxX = min(image.width - 1, selMaxX + scanMarginPixels)
    let cropMaxY = min(image.height - 1, selMaxY + scanMarginPixels)
    let cropRect = CGRect(
      x: cropMinX,
      y: cropMinY,
      width: cropMaxX - cropMinX + 1,
      height: cropMaxY - cropMinY + 1
    )

    guard let subImage = image.cropping(to: cropRect),
          let raster = MeasureRaster(image: subImage) else {
      return nil
    }

    let localPixelRect = MeasurePixelRect(
      minX: selMinX - cropMinX,
      minY: selMinY - cropMinY,
      maxX: selMaxX - cropMinX,
      maxY: selMaxY - cropMinY
    )
    let snapped = MeasureEdgeScanner.snap(localPixelRect, in: raster, tolerance: tolerance)

    let globalMinX = cropMinX + snapped.minX
    let globalMinY = cropMinY + snapped.minY
    let globalMaxX = cropMinX + snapped.maxX + 1
    let globalMaxY = cropMinY + snapped.maxY + 1

    let fitted = CGRect(
      x: frame.minX + CGFloat(globalMinX) / scaleX,
      y: frame.minY + CGFloat(globalMinY) / scaleY,
      width: CGFloat(globalMaxX - globalMinX) / scaleX,
      height: CGFloat(globalMaxY - globalMinY) / scaleY
    ).intersection(clamped)

    guard !fitted.isNull,
          fitted.width >= minimumFittedSidePoints,
          fitted.height >= minimumFittedSidePoints else {
      return nil
    }

    let didShrink =
      (fitted.minX - clamped.minX) >= minimumShrinkDeltaPoints ||
      (fitted.minY - clamped.minY) >= minimumShrinkDeltaPoints ||
      (clamped.maxX - fitted.maxX) >= minimumShrinkDeltaPoints ||
      (clamped.maxY - fitted.maxY) >= minimumShrinkDeltaPoints

    return didShrink ? fitted : nil
  }

  /// Convenience helper for toggling `B`-key edge fit: returns either the rect to restore
  /// (`isRestoring == true`) or requests scanning the current selection (`isRestoring == false`).
  static func resolveToggle(
    currentRect: CGRect,
    preFitRect: CGRect?
  ) -> (restoreRect: CGRect?, shouldScan: Bool) {
    if let preFitRect {
      return (preFitRect, false)
    }
    guard currentRect.width >= minimumFittedSidePoints,
          currentRect.height >= minimumFittedSidePoints else {
      return (nil, false)
    }
    return (nil, true)
  }
}

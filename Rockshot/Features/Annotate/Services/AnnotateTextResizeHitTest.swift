//
//  AnnotateTextResizeHitTest.swift
//  Rockshot
//
//  [INPUT]: depends on CoreGraphics and Foundation
//  [OUTPUT]: provides AnnotateTextResizeHitTest (screen-point local hit testing for text box rotation, callout tail, corners, full edge bands, and rotated cursor orientation)
//  [POS]: Pure nonisolated hit-test geometry for text annotations, preventing corner grips from swallowing edge handles on short single-line text boxes
//  [PROTOCOL]: Update this header on change, then check CLAUDE.md
//

import CoreGraphics
import Foundation

nonisolated enum AnnotateTextResizeZone: Equatable {
  case rotation
  case calloutTail
  case topLeft
  case topRight
  case bottomLeft
  case bottomRight
  case top
  case bottom
  case left
  case right
}

nonisolated enum AnnotateTextResizeCursorKind: Equatable {
  case horizontal
  case vertical
  case diagonalNWSE
  case diagonalNESW
}

nonisolated enum AnnotateTextResizeHitTest {
  static let edgeOutwardPadding: CGFloat = 6
  static let cornerDiagonalOutwardBonus: CGFloat = 4
  static let minimumHeightForTopBottomEdges: CGFloat = 8

  /// Computes inward edge band depth `clamp(min(w, h) / 4, 2, 4)` in screen points.
  static func inwardBandDepth(for screenSize: CGSize) -> CGFloat {
    let minSide = min(max(screenSize.width, 0), max(screenSize.height, 0))
    return min(max(minSide / 4, 2), 4)
  }

  /// Hit-tests a text annotation in top-left screen-point coordinates `[0, w] × [0, h]`
  /// inside the annotation's unrotated local frame.
  ///
  /// Priority: rotation grip → callout tail → corners (biased outward) → full edge bands → nil.
  static func hitTest(
    localScreenPoint p: CGPoint,
    screenSize: CGSize,
    hasRotationHandle: Bool,
    rotationHandleOffset: CGFloat = 28,
    rotationHandleRadius: CGFloat = 10,
    calloutTailLocalScreenPoint: CGPoint? = nil,
    calloutTailHitRadius: CGFloat = 8
  ) -> AnnotateTextResizeZone? {
    let w = max(screenSize.width, 0)
    let h = max(screenSize.height, 0)
    guard w > 0, h > 0 else { return nil }

    if hasRotationHandle {
      let rotCenter = CGPoint(x: w / 2, y: -rotationHandleOffset)
      if hypot(p.x - rotCenter.x, p.y - rotCenter.y) <= rotationHandleRadius {
        return .rotation
      }
    }

    if let tail = calloutTailLocalScreenPoint,
       hypot(p.x - tail.x, p.y - tail.y) <= calloutTailHitRadius {
      return .calloutTail
    }

    let o = edgeOutwardPadding
    let i = inwardBandDepth(for: screenSize)
    let dL = p.x
    let dR = w - p.x
    let dT = p.y
    let dB = h - p.y

    if matchesCorner(dHorizontal: dL, dVertical: dT, outward: o, inward: i) {
      return .topLeft
    }
    if matchesCorner(dHorizontal: dR, dVertical: dT, outward: o, inward: i) {
      return .topRight
    }
    if matchesCorner(dHorizontal: dL, dVertical: dB, outward: o, inward: i) {
      return .bottomLeft
    }
    if matchesCorner(dHorizontal: dR, dVertical: dB, outward: o, inward: i) {
      return .bottomRight
    }

    var bestEdge: (zone: AnnotateTextResizeZone, distance: CGFloat)?

    func consider(_ zone: AnnotateTextResizeZone, distance: CGFloat, along: CGFloat, maxAlong: CGFloat) {
      guard distance >= -o, distance <= i, along >= -o, along <= maxAlong + o else { return }
      let absDist = abs(distance)
      if let current = bestEdge, current.distance <= absDist { return }
      bestEdge = (zone, absDist)
    }

    consider(.left, distance: dL, along: p.y, maxAlong: h)
    consider(.right, distance: dR, along: p.y, maxAlong: h)
    if h >= minimumHeightForTopBottomEdges {
      consider(.top, distance: dT, along: p.x, maxAlong: w)
      consider(.bottom, distance: dB, along: p.x, maxAlong: w)
    }

    return bestEdge?.zone
  }

  /// Maps a hit zone and CCW image-space rotation degrees to the closest screen resize cursor.
  static func cursorKind(
    for zone: AnnotateTextResizeZone,
    rotationDegrees: CGFloat
  ) -> AnnotateTextResizeCursorKind? {
    let baseAngle: CGFloat
    switch zone {
    case .left, .right:
      baseAngle = 0
    case .top, .bottom:
      baseAngle = 90
    case .topRight, .bottomLeft:
      baseAngle = 45
    case .topLeft, .bottomRight:
      baseAngle = 135
    case .rotation, .calloutTail:
      return nil
    }

    var angle = (baseAngle + rotationDegrees).truncatingRemainder(dividingBy: 180)
    if angle < 0 { angle += 180 }

    if angle < 22.5 || angle >= 157.5 {
      return .horizontal
    } else if angle < 67.5 {
      return .diagonalNESW
    } else if angle < 112.5 {
      return .vertical
    } else {
      return .diagonalNWSE
    }
  }

  private static func matchesCorner(
    dHorizontal: CGFloat,
    dVertical: CGFloat,
    outward: CGFloat,
    inward: CGFloat
  ) -> Bool {
    let minAllowed = (dHorizontal < 0 && dVertical < 0)
      ? -(outward + cornerDiagonalOutwardBonus)
      : -outward
    return dHorizontal >= minAllowed && dHorizontal <= inward
      && dVertical >= minAllowed && dVertical <= inward
  }
}

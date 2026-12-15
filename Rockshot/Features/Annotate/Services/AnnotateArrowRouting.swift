//
//  AnnotateArrowRouting.swift
//  Rockshot
//
//  [INPUT]: depends on CoreGraphics
//  [OUTPUT]: provides AnnotateArrowRouting pure geometry for 90-degree orthogonal (elbow) arrows, multi-segment polylines, rounded corners, tangent sampling, Shift-snapping, and polyline hit-testing
//  [POS]: Shared nonisolated geometry utility used by ArrowGeometry, AnnotateAnnotationRenderer, and AnnotateCanvasDrawingView
//  [PROTOCOL]: Update this header on change, then check CLAUDE.md
//

import CoreGraphics
import Foundation

nonisolated enum AnnotateArrowRouting {
  /// Computes a 3-segment orthogonal (90°) elbow route between `start` and `end`.
  /// Inspired by Excalidraw / tldraw orthogonal connectors:
  /// - Horizontal-first (H-V-H) when `abs(dx) >= abs(dy)`, or Vertical-first (V-H-V) otherwise.
  /// - When `controlPoint` is provided, the middle segment slides along the primary axis to match it.
  static func elbowPoints(
    start: CGPoint,
    end: CGPoint,
    controlPoint: CGPoint? = nil
  ) -> [CGPoint] {
    let dx = end.x - start.x
    let dy = end.y - start.y
    if hypot(dx, dy) < 1 {
      return [start, end]
    }

    if abs(dx) >= abs(dy) {
      let midX = controlPoint?.x ?? ((start.x + end.x) / 2)
      let c1 = CGPoint(x: midX, y: start.y)
      let c2 = CGPoint(x: midX, y: end.y)
      return deduplicated([start, c1, c2, end])
    } else {
      let midY = controlPoint?.y ?? ((start.y + end.y) / 2)
      let c1 = CGPoint(x: start.x, y: midY)
      let c2 = CGPoint(x: end.x, y: midY)
      return deduplicated([start, c1, c2, end])
    }
  }

  /// Draggable handle position on the middle orthogonal leg of an elbow arrow.
  static func elbowControlHandlePoint(start: CGPoint, end: CGPoint, controlPoint: CGPoint?) -> CGPoint {
    let pts = elbowPoints(start: start, end: end, controlPoint: controlPoint)
    if pts.count == 4 {
      return CGPoint(x: (pts[1].x + pts[2].x) / 2, y: (pts[1].y + pts[2].y) / 2)
    }
    if pts.count == 3 {
      return pts[1]
    }
    return CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
  }

  /// Builds a CGPath tracing `points` with corners rounded by up to `cornerRadius`
  /// (clamped per corner to at most 42% of adjacent segment lengths).
  static func roundedPolylinePath(points rawPoints: [CGPoint], cornerRadius: CGFloat = 8) -> CGPath {
    let points = deduplicated(rawPoints)
    let path = CGMutablePath()
    guard let first = points.first else { return path }
    path.move(to: first)

    guard points.count >= 2 else { return path }
    if points.count == 2 || cornerRadius <= 0.5 {
      for pt in points.dropFirst() {
        path.addLine(to: pt)
      }
      return path
    }

    for i in 1 ..< (points.count - 1) {
      let prev = points[i - 1]
      let curr = points[i]
      let next = points[i + 1]
      let d1 = hypot(curr.x - prev.x, curr.y - prev.y)
      let d2 = hypot(next.x - curr.x, next.y - curr.y)
      let maxR = min(d1, d2) * 0.42
      let r = min(cornerRadius, maxR)
      if r > 0.5 {
        path.addArc(tangent1End: curr, tangent2End: next, radius: r)
      } else {
        path.addLine(to: curr)
      }
    }
    if let last = points.last {
      path.addLine(to: last)
    }
    return path
  }

  /// Dense centerline sampling (preserving rounded corners) used for tapered arrow ribbon construction
  /// and accurate hit-testing.
  static func sampledCenterline(
    points rawPoints: [CGPoint],
    cornerRadius: CGFloat = 8,
    samplesPerSegment: Int = 8
  ) -> (points: [CGPoint], tangents: [CGPoint]) {
    let pts = deduplicated(rawPoints)
    guard pts.count >= 2 else {
      return (pts, pts.isEmpty ? [] : [CGPoint(x: 1, y: 0)])
    }

    var sampled: [CGPoint] = [pts[0]]
    if pts.count == 2 || cornerRadius <= 0.5 {
      for i in 0 ..< (pts.count - 1) {
        let a = pts[i]
        let b = pts[i + 1]
        for step in 1 ... samplesPerSegment {
          let t = CGFloat(step) / CGFloat(samplesPerSegment)
          sampled.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
        }
      }
    } else {
      var lastExit = pts[0]
      for i in 1 ..< (pts.count - 1) {
        let prev = pts[i - 1]
        let curr = pts[i]
        let next = pts[i + 1]
        let v1 = CGPoint(x: curr.x - prev.x, y: curr.y - prev.y)
        let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
        let l1 = hypot(v1.x, v1.y)
        let l2 = hypot(v2.x, v2.y)
        let r = min(cornerRadius, min(l1, l2) * 0.42)
        if r > 0.5, l1 > 0.001, l2 > 0.001 {
          let entry = CGPoint(x: curr.x - (v1.x / l1) * r, y: curr.y - (v1.y / l1) * r)
          let exit = CGPoint(x: curr.x + (v2.x / l2) * r, y: curr.y + (v2.y / l2) * r)
          appendLinearSegment(from: lastExit, to: entry, steps: max(2, samplesPerSegment / 2), into: &sampled)
          for s in 1 ... samplesPerSegment {
            let t = CGFloat(s) / CGFloat(samplesPerSegment)
            let omt = 1 - t
            let pt = CGPoint(
              x: omt * omt * entry.x + 2 * omt * t * curr.x + t * t * exit.x,
              y: omt * omt * entry.y + 2 * omt * t * curr.y + t * t * exit.y
            )
            sampled.append(pt)
          }
          lastExit = exit
        } else {
          appendLinearSegment(from: lastExit, to: curr, steps: max(2, samplesPerSegment / 2), into: &sampled)
          lastExit = curr
        }
      }
      if let last = pts.last {
        appendLinearSegment(from: lastExit, to: last, steps: max(2, samplesPerSegment / 2), into: &sampled)
      }
    }

    let clean = deduplicated(sampled)
    guard clean.count >= 2 else {
      return (clean, clean.isEmpty ? [] : [CGPoint(x: 1, y: 0)])
    }

    var tangents: [CGPoint] = []
    tangents.reserveCapacity(clean.count)
    for i in 0 ..< clean.count {
      let prev = i > 0 ? clean[i - 1] : clean[0]
      let next = i + 1 < clean.count ? clean[i + 1] : clean[clean.count - 1]
      let dx = next.x - prev.x
      let dy = next.y - prev.y
      let len = hypot(dx, dy)
      if len > 0.0001 {
        tangents.append(CGPoint(x: dx / len, y: dy / len))
      } else {
        tangents.append(tangents.last ?? CGPoint(x: 1, y: 0))
      }
    }
    return (clean, tangents)
  }

  /// Outward angle at the end tip (direction of the last segment).
  static func tangentAngleAtEnd(points rawPoints: [CGPoint]) -> CGFloat {
    let pts = deduplicated(rawPoints)
    guard pts.count >= 2 else { return 0 }
    let a = pts[pts.count - 2]
    let b = pts[pts.count - 1]
    return atan2(b.y - a.y, b.x - a.x)
  }

  /// Outward angle at the start tip (pointing away from the body).
  static func tangentAngleAtStart(points rawPoints: [CGPoint]) -> CGFloat {
    let pts = deduplicated(rawPoints)
    guard pts.count >= 2 else { return .pi }
    let a = pts[0]
    let b = pts[1]
    return atan2(a.y - b.y, a.x - b.x)
  }

  /// Minimum Euclidean distance from `point` to a polyline.
  static func distanceToPolyline(point: CGPoint, points rawPoints: [CGPoint]) -> CGFloat {
    let pts = deduplicated(rawPoints)
    guard pts.count >= 2 else {
      guard let first = pts.first else { return .greatestFiniteMagnitude }
      return hypot(point.x - first.x, point.y - first.y)
    }
    var best = CGFloat.greatestFiniteMagnitude
    for i in 0 ..< (pts.count - 1) {
      let d = distanceToSegment(point: point, a: pts[i], b: pts[i + 1])
      if d < best { best = d }
    }
    return best
  }

  /// Snaps `point` to the closest 45° increment around `anchor` when Shift is held.
  static func snapPoint(_ point: CGPoint, from anchor: CGPoint) -> CGPoint {
    let dx = point.x - anchor.x
    let dy = point.y - anchor.y
    let len = hypot(dx, dy)
    guard len > 0.001 else { return point }
    let angle = atan2(dy, dx)
    let step = CGFloat.pi / 4
    let snapped = (angle / step).rounded() * step
    return CGPoint(x: anchor.x + cos(snapped) * len, y: anchor.y + sin(snapped) * len)
  }

  static func totalLength(of rawPoints: [CGPoint]) -> CGFloat {
    let pts = deduplicated(rawPoints)
    guard pts.count >= 2 else { return 0 }
    var sum: CGFloat = 0
    for i in 0 ..< (pts.count - 1) {
      sum += hypot(pts[i + 1].x - pts[i].x, pts[i + 1].y - pts[i].y)
    }
    return sum
  }

  // MARK: - Private

  private static func appendLinearSegment(from a: CGPoint, to b: CGPoint, steps: Int, into output: inout [CGPoint]) {
    let len = hypot(b.x - a.x, b.y - a.y)
    guard len > 0.01 else { return }
    for step in 1 ... max(steps, 1) {
      let t = CGFloat(step) / CGFloat(max(steps, 1))
      output.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
    }
  }

  private static func distanceToSegment(point p: CGPoint, a: CGPoint, b: CGPoint) -> CGFloat {
    let dx = b.x - a.x
    let dy = b.y - a.y
    let lenSq = dx * dx + dy * dy
    guard lenSq > 0.00001 else { return hypot(p.x - a.x, p.y - a.y) }
    let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq, 0), 1)
    let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
    return hypot(p.x - proj.x, p.y - proj.y)
  }

  private static func deduplicated(_ points: [CGPoint]) -> [CGPoint] {
    var result: [CGPoint] = []
    result.reserveCapacity(points.count)
    for pt in points {
      if let prev = result.last, hypot(pt.x - prev.x, pt.y - prev.y) < 0.25 {
        continue
      }
      result.append(pt)
    }
    return result
  }
}

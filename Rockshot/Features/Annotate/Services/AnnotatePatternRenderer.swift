//
//  AnnotatePatternRenderer.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 CoreGraphics、Foundation 与 Models/AnnotateBackdropStudioModels.swift（BackdropPatternSpec）。
 * [OUTPUT]: 提供 AnnotatePatternRenderer.draw(_:in:rect:) 渲染 8 种程序化矢量影棚纹理。
 * [POS]: 纹理背景的唯一 CoreGraphics 绘制器，由 AnnotateBackdropRenderer 调用，预览与导出共享同一份矢量渲染，零位图体积且 4K 无损。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation

nonisolated enum AnnotatePatternRenderer {
  static func draw(_ pattern: BackdropPatternSpec, in context: CGContext, rect: CGRect) {
    guard rect.width > 0, rect.height > 0, pattern.opacity > 0.001 else { return }

    let scale = max(min(pattern.scale, 2.0), 0.5)
    let inkColor = CGColor(
      srgbRed: pattern.ink.red,
      green: pattern.ink.green,
      blue: pattern.ink.blue,
      alpha: pattern.opacity
    )

    context.saveGState()
    defer { context.restoreGState() }
    context.clip(to: rect)

    switch pattern.kind {
    case .dots:
      drawDotGrid(in: context, rect: rect, color: inkColor, scale: scale)
    case .grid:
      drawEngineeringGrid(in: context, rect: rect, color: inkColor, scale: scale)
    case .diagonal:
      drawDiagonalHatch(in: context, rect: rect, color: inkColor, scale: scale)
    case .crosshatch:
      drawCrosshatch(in: context, rect: rect, color: inkColor, scale: scale)
    case .ripples:
      drawConcentricRipples(in: context, rect: rect, color: inkColor, scale: scale)
    case .topo:
      drawTopographicContours(in: context, rect: rect, color: inkColor, scale: scale)
    case .paper:
      drawEditorialPaper(in: context, rect: rect, color: inkColor, scale: scale)
    case .fluted:
      drawFlutedGlass(in: context, rect: rect, color: inkColor, scale: scale)
    }
  }

  // MARK: - Pattern Implementations

  private static func drawDotGrid(in context: CGContext, rect: CGRect, color: CGColor, scale: Double) {
    let step = max(8, 22 * CGFloat(scale))
    let radius = max(0.8, 1.35 * CGFloat(scale))
    context.setFillColor(color)

    let startX = rect.minX + step * 0.5
    let startY = rect.minY + step * 0.5
    var y = startY
    while y <= rect.maxY + radius {
      var x = startX
      while x <= rect.maxX + radius {
        context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        x += step
      }
      y += step
    }
  }

  private static func drawEngineeringGrid(in context: CGContext, rect: CGRect, color: CGColor, scale: Double) {
    let minorStep = max(12, 28 * CGFloat(scale))
    let majorEvery = 4

    context.setLineWidth(max(0.6, 0.8 * CGFloat(scale)))
    context.setStrokeColor(color)

    var col = 0
    var x = rect.minX + minorStep
    while x < rect.maxX {
      let isMajor = (col % majorEvery == majorEvery - 1)
      context.setAlpha(isMajor ? 1.0 : 0.45)
      context.move(to: CGPoint(x: x, y: rect.minY))
      context.addLine(to: CGPoint(x: x, y: rect.maxY))
      context.strokePath()
      x += minorStep
      col += 1
    }

    var row = 0
    var y = rect.minY + minorStep
    while y < rect.maxY {
      let isMajor = (row % majorEvery == majorEvery - 1)
      context.setAlpha(isMajor ? 1.0 : 0.45)
      context.move(to: CGPoint(x: rect.minX, y: y))
      context.addLine(to: CGPoint(x: rect.maxX, y: y))
      context.strokePath()
      y += minorStep
      row += 1
    }
  }

  private static func drawDiagonalHatch(in context: CGContext, rect: CGRect, color: CGColor, scale: Double) {
    let step = max(8, 18 * CGFloat(scale))
    context.setStrokeColor(color)
    context.setLineWidth(max(0.75, 1.0 * CGFloat(scale)))

    let span = rect.width + rect.height
    var offset = -rect.height
    while offset <= span {
      context.move(to: CGPoint(x: rect.minX + offset, y: rect.minY))
      context.addLine(to: CGPoint(x: rect.minX + offset + rect.height, y: rect.maxY))
      offset += step
    }
    context.strokePath()
  }

  private static func drawCrosshatch(in context: CGContext, rect: CGRect, color: CGColor, scale: Double) {
    let step = max(12, 24 * CGFloat(scale))
    context.setStrokeColor(color)
    context.setLineWidth(max(0.65, 0.85 * CGFloat(scale)))

    let span = rect.width + rect.height
    var offset = -rect.height
    while offset <= span {
      context.move(to: CGPoint(x: rect.minX + offset, y: rect.minY))
      context.addLine(to: CGPoint(x: rect.minX + offset + rect.height, y: rect.maxY))
      context.move(to: CGPoint(x: rect.minX + offset, y: rect.maxY))
      context.addLine(to: CGPoint(x: rect.minX + offset + rect.height, y: rect.minY))
      offset += step
    }
    context.strokePath()
  }

  private static func drawConcentricRipples(in context: CGContext, rect: CGRect, color: CGColor, scale: Double) {
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let maxRadius = hypot(rect.width, rect.height) * 0.62
    let step = max(16, 36 * CGFloat(scale))

    context.setStrokeColor(color)
    context.setLineWidth(max(0.8, 1.1 * CGFloat(scale)))

    var r = step
    var index = 0
    while r <= maxRadius {
      let fade = max(0.25, 1.0 - (r / maxRadius) * 0.65)
      context.setAlpha(fade)
      context.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
      r += step * (index % 2 == 0 ? 1.0 : 1.15)
      index += 1
    }
  }

  private static func drawTopographicContours(in context: CGContext, rect: CGRect, color: CGColor, scale: Double) {
    let maxDim = max(rect.width, rect.height)
    let ringStep = max(18, 34 * CGFloat(scale))
    let centers: [(CGPoint, CGFloat, CGFloat)] = [
      (CGPoint(x: rect.minX + rect.width * 0.18, y: rect.minY + rect.height * 0.78), 1.35, 0.25),
      (CGPoint(x: rect.minX + rect.width * 0.84, y: rect.minY + rect.height * 0.22), 1.25, -0.35),
    ]

    context.setStrokeColor(color)
    context.setLineWidth(max(0.8, 1.0 * CGFloat(scale)))

    for (center, aspect, rot) in centers {
      var r = ringStep * 0.7
      var ringIndex = 0
      while r < maxDim * 0.85 {
        let path = CGMutablePath()
        let segments = 64
        for s in 0 ... segments {
          let theta = (CGFloat(s) / CGFloat(segments)) * .pi * 2
          let wobble = 1.0
            + 0.11 * sin(theta * 3 + CGFloat(ringIndex) * 0.35)
            + 0.06 * cos(theta * 5 - CGFloat(ringIndex) * 0.22)
          let localX = cos(theta) * r * aspect * wobble
          let localY = sin(theta) * r * wobble
          let rx = localX * cos(rot) - localY * sin(rot)
          let ry = localX * sin(rot) + localY * cos(rot)
          let pt = CGPoint(x: center.x + rx, y: center.y + ry)
          if s == 0 {
            path.move(to: pt)
          } else {
            path.addLine(to: pt)
          }
        }
        path.closeSubpath()
        context.setAlpha(ringIndex % 3 == 0 ? 0.9 : 0.45)
        context.addPath(path)
        context.strokePath()
        r += ringStep
        ringIndex += 1
      }
    }
  }

  private static func drawEditorialPaper(in context: CGContext, rect: CGRect, color: CGColor, scale: Double) {
    // 细密水纹纤维线 + 柔和交叉编织感，模拟棉质出版纸肌理。
    let step = max(6, 11 * CGFloat(scale))
    context.setStrokeColor(color)
    context.setLineWidth(0.55)

    var y = rect.minY
    var index = 0
    while y <= rect.maxY {
      let jitter = sin(CGFloat(index) * 1.73) * 0.35 + 0.55
      context.setAlpha(jitter * 0.45)
      context.move(to: CGPoint(x: rect.minX, y: y))
      context.addLine(to: CGPoint(x: rect.maxX, y: y + sin(CGFloat(index) * 0.7) * 1.2))
      context.strokePath()
      y += step
      index += 1
    }

    var x = rect.minX
    index = 0
    while x <= rect.maxX {
      let jitter = cos(CGFloat(index) * 1.31) * 0.35 + 0.55
      context.setAlpha(jitter * 0.25)
      context.move(to: CGPoint(x: x, y: rect.minY))
      context.addLine(to: CGPoint(x: x, y: rect.maxY))
      context.strokePath()
      x += step * 2.2
      index += 1
    }
  }

  private static func drawFlutedGlass(in context: CGContext, rect: CGRect, color: CGColor, scale: Double) {
    // 长虹玻璃竖向肋条：每条内部由亮边渐变到暗边，形成建筑玻璃折射质感。
    let ribWidth = max(12, 26 * CGFloat(scale))
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bright = color.copy(alpha: min(color.alpha * 1.15, 0.75)) ?? color
    let mid = color.copy(alpha: color.alpha * 0.12) ?? color
    let clear = color.copy(alpha: 0) ?? color

    guard let gradient = CGGradient(
      colorsSpace: space,
      colors: [bright, mid, clear, mid] as CFArray,
      locations: [0.0, 0.28, 0.72, 1.0]
    ) else { return }

    var x = rect.minX
    while x < rect.maxX {
      let ribRect = CGRect(x: x, y: rect.minY, width: ribWidth, height: rect.height)
      context.saveGState()
      context.clip(to: ribRect)
      context.drawLinearGradient(
        gradient,
        start: CGPoint(x: ribRect.minX, y: ribRect.midY),
        end: CGPoint(x: ribRect.maxX, y: ribRect.midY),
        options: []
      )
      context.restoreGState()
      x += ribWidth
    }
  }
}

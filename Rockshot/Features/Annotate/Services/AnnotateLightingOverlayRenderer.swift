//
//  AnnotateLightingOverlayRenderer.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 CoreGraphics、CoreImage、Foundation 与 Models/AnnotateBackdropStudioModels.swift（BackdropLightingStyle）。
 * [OUTPUT]: 提供 AnnotateLightingOverlayRenderer.draw(_:intensity:in:rect:) 与 previewImage(_:intensity:size:)。
 * [POS]: 程序化自然光影叠层渲染器（窗光/树影/百叶窗/柔光束/棱镜光），LRU 缓存柔和光影位图，预览与导出共用同一绘制管线。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import CoreImage
import Foundation

nonisolated enum AnnotateLightingOverlayRenderer {
  private struct CacheKey: Hashable {
    let style: BackdropLightingStyle
    let aspectBucket: Int
  }

  private static let cacheLock = NSLock()
  private static var cache: [CacheKey: CGImage] = [:]
  private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
  private static let baseLongEdge: Int = 512

  /// 将自然光影叠层画到 `rect`。通过 `intensity`（0...1）柔和控制可见度。
  static func draw(
    _ style: BackdropLightingStyle,
    intensity: CGFloat,
    in context: CGContext,
    rect: CGRect
  ) {
    let clamped = min(max(intensity, 0), 1)
    guard style != .none, clamped > 0.005, rect.width > 0, rect.height > 0 else { return }
    guard let overlay = overlayImage(for: style, aspectRatio: rect.width / rect.height) else { return }

    context.saveGState()
    defer { context.restoreGState() }
    context.clip(to: rect)
    context.interpolationQuality = .high
    context.setAlpha(clamped)
    context.draw(overlay, in: rect)
  }

  /// SwiftUI 预览可直接使用的缓存光影图。
  static func previewImage(
    _ style: BackdropLightingStyle,
    aspectRatio: CGFloat
  ) -> CGImage? {
    guard style != .none else { return nil }
    return overlayImage(for: style, aspectRatio: aspectRatio)
  }

  private static func overlayImage(for style: BackdropLightingStyle, aspectRatio: CGFloat) -> CGImage? {
    let safeAspect = min(max(aspectRatio, 0.35), 3.0)
    let bucket = Int((safeAspect * 8).rounded())
    let key = CacheKey(style: style, aspectBucket: bucket)

    cacheLock.lock()
    if let hit = cache[key] {
      cacheLock.unlock()
      return hit
    }
    cacheLock.unlock()

    let width: Int
    let height: Int
    if safeAspect >= 1 {
      width = baseLongEdge
      height = max(128, Int((CGFloat(baseLongEdge) / safeAspect).rounded()))
    } else {
      height = baseLongEdge
      width = max(128, Int((CGFloat(baseLongEdge) * safeAspect).rounded()))
    }

    guard let raw = renderUnblurred(style: style, width: width, height: height),
          let blurred = gaussianBlur(raw, radius: blurRadius(for: style)) else {
      return nil
    }

    cacheLock.lock()
    if cache.count >= 24 {
      cache.removeAll(keepingCapacity: true)
    }
    cache[key] = blurred
    cacheLock.unlock()
    return blurred
  }

  private static func blurRadius(for style: BackdropLightingStyle) -> CGFloat {
    switch style {
    case .none: 0
    case .windowFrame: 18
    case .foliage: 14
    case .blinds: 12
    case .studioBeam: 26
    case .prism: 24
    }
  }

  private static func renderUnblurred(style: BackdropLightingStyle, width: Int, height: Int) -> CGImage? {
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: space,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let w = CGFloat(width)
    let h = CGFloat(height)
    let full = CGRect(x: 0, y: 0, width: w, height: h)

    switch style {
    case .none:
      break

    case .windowFrame:
      // 斜射阳光窗框：四周柔和阴影 + 中央四格透光区，呈现下午阳光落窗的立体感。
      ctx.setFillColor(CGColor(srgbRed: 0.03, green: 0.04, blue: 0.08, alpha: 0.62))
      ctx.fill(full)

      ctx.saveGState()
      ctx.translateBy(x: w * 0.5, y: h * 0.5)
      ctx.rotate(by: -0.22)
      ctx.translateBy(x: -w * 0.5, y: -h * 0.5)

      let paneW = w * 0.34
      let paneH = h * 0.36
      let gapX = w * 0.055
      let gapY = h * 0.065
      let startX = w * 0.14
      let startY = h * 0.11

      // 先擦除窗格内阴影，再注入柔和暖阳高光
      ctx.setBlendMode(.clear)
      for row in 0 ..< 2 {
        for col in 0 ..< 2 {
          let pane = CGRect(
            x: startX + CGFloat(col) * (paneW + gapX),
            y: startY + CGFloat(row) * (paneH + gapY),
            width: paneW,
            height: paneH
          )
          ctx.fill(pane)
        }
      }
      ctx.setBlendMode(.normal)
      ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.96, blue: 0.88, alpha: 0.36))
      for row in 0 ..< 2 {
        for col in 0 ..< 2 {
          let pane = CGRect(
            x: startX + CGFloat(col) * (paneW + gapX),
            y: startY + CGFloat(row) * (paneH + gapY),
            width: paneW,
            height: paneH
          )
          ctx.fill(pane)
        }
      }
      ctx.restoreGState()

    case .foliage:
      // 树叶斑驳影：从左上与右上自然垂落的有机叶片轮廓阴影 + 缝隙微光。
      let leaves: [(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat, angle: CGFloat, alpha: CGFloat)] = [
        (0.08, 0.92, 0.22, 0.08, -0.55, 0.56),
        (0.18, 0.82, 0.24, 0.075, -0.32, 0.52),
        (0.04, 0.72, 0.20, 0.07, -0.78, 0.48),
        (0.28, 0.94, 0.18, 0.065, -0.18, 0.46),
        (0.14, 0.62, 0.19, 0.06, -0.45, 0.38),
        (0.88, 0.16, 0.24, 0.08, 2.45, 0.52),
        (0.95, 0.32, 0.22, 0.07, 2.75, 0.46),
        (0.76, 0.08, 0.20, 0.065, 2.15, 0.44),
        (0.82, 0.28, 0.17, 0.055, 2.60, 0.36),
        (0.92, 0.88, 0.18, 0.06, -2.35, 0.34),
      ]
      for leaf in leaves {
        ctx.saveGState()
        ctx.translateBy(x: leaf.cx * w, y: leaf.cy * h)
        ctx.rotate(by: leaf.angle)
        let path = CGMutablePath()
        let rx = leaf.rx * w
        let ry = leaf.ry * h
        path.move(to: CGPoint(x: -rx, y: 0))
        path.addQuadCurve(to: CGPoint(x: rx, y: 0), control: CGPoint(x: 0, y: ry * 1.45))
        path.addQuadCurve(to: CGPoint(x: -rx, y: 0), control: CGPoint(x: 0, y: -ry * 1.45))
        path.closeSubpath()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 0.02, green: 0.04, blue: 0.06, alpha: leaf.alpha))
        ctx.fillPath()
        ctx.restoreGState()
      }
      // 中央偏左上一点暖阳柔光，制造光影反差
      if let sun = CGGradient(
        colorsSpace: space,
        colors: [
          CGColor(srgbRed: 1.0, green: 0.97, blue: 0.90, alpha: 0.26),
          CGColor(srgbRed: 1.0, green: 0.97, blue: 0.90, alpha: 0.0),
        ] as CFArray,
        locations: [0, 1]
      ) {
        let sunCenter = CGPoint(x: w * 0.46, y: h * 0.56)
        ctx.drawRadialGradient(sun, startCenter: sunCenter, startRadius: 0, endCenter: sunCenter, endRadius: max(w, h) * 0.48, options: [])
      }

    case .blinds:
      // 百叶窗斜向光栅：柔和平行暗带与暖白光带交替。
      ctx.saveGState()
      ctx.translateBy(x: w * 0.5, y: h * 0.5)
      ctx.rotate(by: -0.34)
      ctx.translateBy(x: -w * 0.5, y: -h * 0.5)

      let slatPitch = h * 0.135
      let darkBand = slatPitch * 0.52
      var y = -h * 0.6
      while y < h * 1.6 {
        ctx.setFillColor(CGColor(srgbRed: 0.02, green: 0.03, blue: 0.06, alpha: 0.56))
        ctx.fill(CGRect(x: -w * 0.5, y: y, width: w * 2.0, height: darkBand))
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.97, blue: 0.92, alpha: 0.20))
        ctx.fill(CGRect(x: -w * 0.5, y: y + darkBand, width: w * 2.0, height: slatPitch - darkBand))
        y += slatPitch
      }
      ctx.restoreGState()

    case .studioBeam:
      // 影棚斜向主光束：左上高光束 + 右下柔和压暗。
      if let beam = CGGradient(
        colorsSpace: space,
        colors: [
          CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0),
          CGColor(srgbRed: 1, green: 0.99, blue: 0.96, alpha: 0.44),
          CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.0),
        ] as CFArray,
        locations: [0.0, 0.46, 1.0]
      ) {
        ctx.drawLinearGradient(
          beam,
          start: CGPoint(x: w * 0.0, y: h * 0.95),
          end: CGPoint(x: w * 0.85, y: h * 0.15),
          options: []
        )
      }
      if let shade = CGGradient(
        colorsSpace: space,
        colors: [
          CGColor(srgbRed: 0, green: 0, blue: 0.05, alpha: 0.0),
          CGColor(srgbRed: 0, green: 0, blue: 0.05, alpha: 0.48),
        ] as CFArray,
        locations: [0.35, 1.0]
      ) {
        ctx.drawLinearGradient(
          shade,
          start: CGPoint(x: w * 0.2, y: h * 0.8),
          end: CGPoint(x: w, y: 0),
          options: [.drawsAfterEndLocation]
        )
      }

    case .prism:
      // 柔和棱镜折射光斑：三色低饱和光带，像玻璃边缘散射的彩虹微光。
      let streaks: [(CGPoint, CGFloat, CGColor)] = [
        (CGPoint(x: w * 0.22, y: h * 0.80), max(w, h) * 0.46, CGColor(srgbRed: 0.45, green: 0.86, blue: 1.0, alpha: 0.34)),
        (CGPoint(x: w * 0.56, y: h * 0.52), max(w, h) * 0.42, CGColor(srgbRed: 0.98, green: 0.65, blue: 0.92, alpha: 0.30)),
        (CGPoint(x: w * 0.82, y: h * 0.24), max(w, h) * 0.44, CGColor(srgbRed: 1.0, green: 0.84, blue: 0.48, alpha: 0.30)),
      ]
      for (center, radius, color) in streaks {
        let clear = color.copy(alpha: 0) ?? CGColor(gray: 1, alpha: 0)
        if let grad = CGGradient(colorsSpace: space, colors: [color, clear] as CFArray, locations: [0, 1]) {
          ctx.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }
      }
    }

    return ctx.makeImage()
  }

  private static func gaussianBlur(_ image: CGImage, radius: CGFloat) -> CGImage? {
    guard radius > 0.1 else { return image }
    let ciImage = CIImage(cgImage: image)
    let extent = ciImage.extent
    let blurred = ciImage
      .clampedToExtent()
      .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
      .cropped(to: extent)
    return ciContext.createCGImage(blurred, from: extent)
  }
}

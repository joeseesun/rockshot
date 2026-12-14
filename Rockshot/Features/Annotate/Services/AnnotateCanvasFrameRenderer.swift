//
//  AnnotateCanvasFrameRenderer.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Models/AnnotateBackgroundStyle.swift 的 CanvasFrameStyle；依赖 AppKit 与 CoreGraphics。
 * [OUTPUT]: 提供 AnnotateCanvasFrameRenderer 的 drawUnderlay / drawOverlay / contentClipPath / renderPreviewImage 与 Metrics。
 * [POS]: 截图边框与干净窗口顶栏（细线 / 玻璃 / macOS Light / macOS Dark / Arc Minimal）的唯一 CoreGraphics 渲染器。
 *        导出器与画布预览共用同一套绘制代码，保证 100% 所见即所得。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import CoreGraphics
import CoreText

nonisolated enum AnnotateCanvasFrameRenderer {
  /// 预览与导出共用的数值。
  enum Metrics {
    static let glassFillAlpha: CGFloat = 0.38
    static let glassEdgeAlpha: CGFloat = 0.7
    static let glassInnerShadeAlpha: CGFloat = 0.10
    static let hairlineAlpha: CGFloat = 0.16
    static let lineWidth: CGFloat = 1
  }

  /// Clip path applied to the screenshot content itself (in CoreGraphics bottom-left coordinates).
  /// - `macosLight` / `macosDark`: flat top edge flush with the titlebar separator, rounded bottom corners.
  /// - `arcMinimal`: concentric inner rounded corners inside the Arc studio bezel.
  /// - Other styles: standard 4-corner rounded rect.
  static func contentClipPath(
    _ style: CanvasFrameStyle,
    imageRect: CGRect,
    cornerRadius: CGFloat
  ) -> CGPath {
    let rect = imageRect.standardized
    guard rect.width > 0, rect.height > 0 else { return CGMutablePath() }

    switch style {
    case .macosLight, .macosDark:
      let bottomRadius = clampedRadius(
        style.resolvedWindowCornerRadius(baseCornerRadius: cornerRadius, imageSize: rect.size),
        in: rect
      )
      return bottomRoundedRectPath(in: rect, bottomRadius: bottomRadius)

    case .arcMinimal:
      let outerRadius = style.resolvedWindowCornerRadius(baseCornerRadius: cornerRadius, imageSize: rect.size)
      let rim = CanvasFrameStyle.arcRimWidth(for: rect.size)
      let innerRadius = clampedRadius(max(4, outerRadius - rim * 0.75), in: rect)
      return CGPath(roundedRect: rect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil)

    case .none, .hairline, .glass:
      let radius = clampedRadius(cornerRadius, in: rect)
      guard radius > 0 else { return CGPath(rect: rect, transform: nil) }
      return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
  }

  /// Underlay drawn behind/above the screenshot before clipping to `contentClipPath`:
  /// draws the glass rim or the full macOS / Arc window shell + traffic lights + sleek URL/title pill.
  static func drawUnderlay(
    _ style: CanvasFrameStyle,
    imageRect: CGRect,
    cornerRadius: CGFloat,
    title: String = "",
    in context: CGContext
  ) {
    switch style {
    case .none, .hairline:
      return

    case .glass:
      let rim = style.outset(for: imageRect.size)
      let outer = imageRect.insetBy(dx: -rim, dy: -rim)
      let radius = clampedRadius(cornerRadius + rim, in: outer)
      let path = CGPath(roundedRect: outer, cornerWidth: radius, cornerHeight: radius, transform: nil)

      context.saveGState()
      context.addPath(path)
      context.setFillColor(CGColor(gray: 1, alpha: Metrics.glassFillAlpha))
      context.fillPath()

      let edgeInset = Metrics.lineWidth / 2
      let edgeRect = outer.insetBy(dx: edgeInset, dy: edgeInset)
      let edgeRadius = clampedRadius(radius - edgeInset, in: edgeRect)
      context.addPath(CGPath(roundedRect: edgeRect, cornerWidth: edgeRadius, cornerHeight: edgeRadius, transform: nil))
      context.setStrokeColor(CGColor(gray: 1, alpha: Metrics.glassEdgeAlpha))
      context.setLineWidth(Metrics.lineWidth)
      context.strokePath()
      context.restoreGState()

    case .macosLight:
      drawMacOSWindowUnderlay(
        isDark: false,
        imageRect: imageRect,
        cornerRadius: cornerRadius,
        style: style,
        title: title,
        in: context
      )

    case .macosDark:
      drawMacOSWindowUnderlay(
        isDark: true,
        imageRect: imageRect,
        cornerRadius: cornerRadius,
        style: style,
        title: title,
        in: context
      )

    case .arcMinimal:
      drawArcMinimalUnderlay(
        imageRect: imageRect,
        cornerRadius: cornerRadius,
        style: style,
        title: title,
        in: context
      )
    }
  }

  /// Overlay drawn on top of the screenshot content: outer window border, titlebar separator, and specular highlight.
  static func drawOverlay(
    _ style: CanvasFrameStyle,
    imageRect: CGRect,
    cornerRadius: CGFloat,
    in context: CGContext
  ) {
    switch style {
    case .none:
      return

    case .hairline, .glass:
      let alpha = style == .glass ? Metrics.glassInnerShadeAlpha : Metrics.hairlineAlpha
      let inset = Metrics.lineWidth / 2
      let rect = imageRect.insetBy(dx: inset, dy: inset)
      let radius = clampedRadius(cornerRadius - inset, in: rect)
      context.saveGState()
      context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
      context.setStrokeColor(CGColor(gray: 0, alpha: alpha))
      context.setLineWidth(Metrics.lineWidth)
      context.strokePath()
      context.restoreGState()

    case .macosLight, .macosDark:
      let isDark = style == .macosDark
      let window = style.windowRect(for: imageRect)
      let outerRadius = clampedRadius(
        style.resolvedWindowCornerRadius(baseCornerRadius: cornerRadius, imageSize: imageRect.size),
        in: window
      )

      context.saveGState()
      // 1. Hairline separator between titlebar and content (`imageRect.maxY`).
      context.setStrokeColor(isDark ? CGColor(gray: 1, alpha: 0.09) : CGColor(gray: 0, alpha: 0.09))
      context.setLineWidth(0.75)
      context.move(to: CGPoint(x: window.minX + 0.5, y: imageRect.maxY))
      context.addLine(to: CGPoint(x: window.maxX - 0.5, y: imageRect.maxY))
      context.strokePath()

      // 2. Outer 1pt window definition rim.
      let outerStrokeRect = window.insetBy(dx: 0.5, dy: 0.5)
      let strokeRadius = clampedRadius(outerRadius - 0.5, in: outerStrokeRect)
      context.addPath(CGPath(roundedRect: outerStrokeRect, cornerWidth: strokeRadius, cornerHeight: strokeRadius, transform: nil))
      context.setStrokeColor(isDark ? CGColor(gray: 0, alpha: 0.46) : CGColor(gray: 0, alpha: 0.14))
      context.setLineWidth(1)
      context.strokePath()

      // 3. Inner 0.5pt top-edge specular highlight.
      let innerRect = window.insetBy(dx: 1.0, dy: 1.0)
      if innerRect.width > 2, innerRect.height > 2 {
        let innerRadius = clampedRadius(outerRadius - 1.0, in: innerRect)
        context.addPath(CGPath(roundedRect: innerRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil))
        context.setStrokeColor(CGColor(gray: 1, alpha: isDark ? 0.14 : 0.72))
        context.setLineWidth(0.5)
        context.strokePath()
      }
      context.restoreGState()

    case .arcMinimal:
      let window = style.windowRect(for: imageRect)
      let outerRadius = clampedRadius(
        style.resolvedWindowCornerRadius(baseCornerRadius: cornerRadius, imageSize: imageRect.size),
        in: window
      )
      context.saveGState()
      // Subtle inner viewport rim around screenshot content.
      let contentPath = contentClipPath(style, imageRect: imageRect.insetBy(dx: 0.25, dy: 0.25), cornerRadius: cornerRadius)
      context.addPath(contentPath)
      context.setStrokeColor(CGColor(gray: 0, alpha: 0.08))
      context.setLineWidth(0.5)
      context.strokePath()

      // Outer Arc bezel rim + specular highlight.
      let outerStrokeRect = window.insetBy(dx: 0.5, dy: 0.5)
      let strokeRadius = clampedRadius(outerRadius - 0.5, in: outerStrokeRect)
      context.addPath(CGPath(roundedRect: outerStrokeRect, cornerWidth: strokeRadius, cornerHeight: strokeRadius, transform: nil))
      context.setStrokeColor(CGColor(gray: 0, alpha: 0.14))
      context.setLineWidth(1)
      context.strokePath()

      let innerRect = window.insetBy(dx: 1.0, dy: 1.0)
      if innerRect.width > 2, innerRect.height > 2 {
        let innerRadius = clampedRadius(outerRadius - 1.0, in: innerRect)
        context.addPath(CGPath(roundedRect: innerRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil))
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.78))
        context.setLineWidth(0.5)
        context.strokePath()
      }
      context.restoreGState()
    }
  }

  /// Renders either the underlay or overlay pass into a crisp `NSImage` for the SwiftUI live canvas,
  /// guaranteeing Live Preview and Export share the exact same CoreGraphics chrome instructions.
  static func renderPreviewLayerImage(
    _ style: CanvasFrameStyle,
    imageSize: CGSize,
    cornerRadius: CGFloat,
    isOverlay: Bool,
    title: String = "",
    backingScale: CGFloat = 2.0
  ) -> NSImage? {
    let outsets = style.outsets(for: imageSize)
    let windowSize = CGSize(
      width: imageSize.width + outsets.horizontal,
      height: imageSize.height + outsets.vertical
    )
    guard windowSize.width >= 2, windowSize.height >= 2 else { return nil }

    let resolvedScale = min(max(backingScale, 1), 3)
    // Cap preview texture dimensions on huge 5K captures while keeping razor-sharp vector chrome.
    let maxTextureSide: CGFloat = 2400
    let budgetScale = min(resolvedScale, maxTextureSide / max(windowSize.width, windowSize.height))
    let pixelW = max(2, Int(ceil(windowSize.width * max(budgetScale, 0.5))))
    let pixelH = max(2, Int(ceil(windowSize.height * max(budgetScale, 0.5))))

    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
      data: nil,
      width: pixelW,
      height: pixelH,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: space,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    ctx.scaleBy(x: CGFloat(pixelW) / windowSize.width, y: CGFloat(pixelH) / windowSize.height)
    let localImageRect = CGRect(
      x: outsets.leading,
      y: outsets.bottom,
      width: imageSize.width,
      height: imageSize.height
    )
    if isOverlay {
      drawOverlay(style, imageRect: localImageRect, cornerRadius: cornerRadius, in: ctx)
    } else {
      drawUnderlay(style, imageRect: localImageRect, cornerRadius: cornerRadius, title: title, in: ctx)
    }

    guard let cgImage = ctx.makeImage() else { return nil }
    return NSImage(cgImage: cgImage, size: windowSize)
  }

  static func clampedRadius(_ radius: CGFloat, in rect: CGRect) -> CGFloat {
    min(max(radius, 0), min(rect.width, rect.height) / 2)
  }

  // MARK: - Private Window Chrome Renderers

  private static func drawMacOSWindowUnderlay(
    isDark: Bool,
    imageRect: CGRect,
    cornerRadius: CGFloat,
    style: CanvasFrameStyle,
    title: String = "",
    in context: CGContext
  ) {
    let window = style.windowRect(for: imageRect)
    let outerRadius = clampedRadius(
      style.resolvedWindowCornerRadius(baseCornerRadius: cornerRadius, imageSize: imageRect.size),
      in: window
    )
    let windowPath = CGPath(roundedRect: window, cornerWidth: outerRadius, cornerHeight: outerRadius, transform: nil)
    let topBarRect = CGRect(
      x: window.minX,
      y: imageRect.maxY,
      width: window.width,
      height: max(0, window.maxY - imageRect.maxY)
    )

    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    context.saveGState()
    defer { context.restoreGState() }
    context.addPath(windowPath)
    context.clip()

    // Base window plate under transparent areas + smooth vertical titlebar gradient.
    let plateColor = isDark
      ? CGColor(srgbRed: 0.135, green: 0.140, blue: 0.160, alpha: 1)
      : CGColor(srgbRed: 0.965, green: 0.966, blue: 0.974, alpha: 1)
    context.setFillColor(plateColor)
    context.fill(window)

    let barColors = (isDark
      ? [
        CGColor(srgbRed: 0.205, green: 0.210, blue: 0.235, alpha: 1),
        CGColor(srgbRed: 0.155, green: 0.160, blue: 0.182, alpha: 1),
      ]
      : [
        CGColor(srgbRed: 0.978, green: 0.979, blue: 0.986, alpha: 1),
        CGColor(srgbRed: 0.928, green: 0.931, blue: 0.944, alpha: 1),
      ]) as CFArray

    if let gradient = CGGradient(colorsSpace: space, colors: barColors, locations: [0, 1]) {
      context.drawLinearGradient(
        gradient,
        start: CGPoint(x: topBarRect.midX, y: topBarRect.maxY),
        end: CGPoint(x: topBarRect.midX, y: topBarRect.minY),
        options: []
      )
    }

    drawTrafficLights(
      in: topBarRect,
      leadingInset: max(14, topBarRect.height * 0.42),
      dotDiameter: min(max(10, topBarRect.height * 0.34), 12),
      muted: false,
      isDark: isDark,
      context: context
    )

    // Sleek centered URL / title capsule when the window has comfortable horizontal room.
    if topBarRect.width >= 220 {
      let pillWidth = min(max(topBarRect.width * 0.38, 110), 320)
      let pillHeight = min(max(topBarRect.height * 0.56, 16), 22)
      let pillRect = CGRect(
        x: topBarRect.midX - pillWidth / 2,
        y: topBarRect.midY - pillHeight / 2,
        width: pillWidth,
        height: pillHeight
      )
      let pillRadius = pillHeight * 0.34
      let pillPath = CGPath(roundedRect: pillRect, cornerWidth: pillRadius, cornerHeight: pillRadius, transform: nil)
      context.addPath(pillPath)
      context.setFillColor(
        isDark
          ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.065)
          : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.78)
      )
      context.fillPath()

      context.addPath(pillPath)
      context.setStrokeColor(
        isDark
          ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.09)
          : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.07)
      )
      context.setLineWidth(0.5)
      context.strokePath()

      let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmedTitle.isEmpty {
        drawCenteredTitleText(
          trimmedTitle,
          in: pillRect.insetBy(dx: 10, dy: 1),
          fontSize: min(max(pillHeight * 0.56, 10), 12),
          color: isDark
            ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.78)
            : CGColor(srgbRed: 0.14, green: 0.15, blue: 0.18, alpha: 0.78),
          context: context
        )
      } else {
        // Minimalist centered skeleton title bar inside the address capsule.
        let barW = min(pillWidth * 0.42, 96)
        let barH: CGFloat = 3.5
        let barRect = CGRect(x: pillRect.midX - barW / 2, y: pillRect.midY - barH / 2, width: barW, height: barH)
        context.addPath(CGPath(roundedRect: barRect, cornerWidth: barH / 2, cornerHeight: barH / 2, transform: nil))
        context.setFillColor(
          isDark
            ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22)
            : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.16)
        )
        context.fillPath()
      }
    }
  }

  private static func drawArcMinimalUnderlay(
    imageRect: CGRect,
    cornerRadius: CGFloat,
    style: CanvasFrameStyle,
    title: String = "",
    in context: CGContext
  ) {
    let window = style.windowRect(for: imageRect)
    let outerRadius = clampedRadius(
      style.resolvedWindowCornerRadius(baseCornerRadius: cornerRadius, imageSize: imageRect.size),
      in: window
    )
    let windowPath = CGPath(roundedRect: window, cornerWidth: outerRadius, cornerHeight: outerRadius, transform: nil)
    let topBarRect = CGRect(
      x: window.minX,
      y: imageRect.maxY,
      width: window.width,
      height: max(0, window.maxY - imageRect.maxY)
    )
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    context.saveGState()
    defer { context.restoreGState() }
    context.addPath(windowPath)
    context.clip()

    // Soft studio frosted-pearl shell around all four edges (Arc signature border + header).
    let shellColors = [
      CGColor(srgbRed: 0.962, green: 0.966, blue: 0.978, alpha: 0.96),
      CGColor(srgbRed: 0.926, green: 0.932, blue: 0.950, alpha: 0.96),
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: space, colors: shellColors, locations: [0, 1]) {
      context.drawLinearGradient(
        gradient,
        start: CGPoint(x: window.midX, y: window.maxY),
        end: CGPoint(x: window.midX, y: window.minY),
        options: []
      )
    } else {
      context.setFillColor(CGColor(srgbRed: 0.945, green: 0.950, blue: 0.965, alpha: 0.96))
      context.fill(window)
    }

    let leading = max(12, topBarRect.height * 0.44)
    let dotSize = min(max(9, topBarRect.height * 0.32), 11)
    drawTrafficLights(
      in: topBarRect,
      leadingInset: leading,
      dotDiameter: dotSize,
      muted: true,
      isDark: false,
      context: context
    )

    // Sleek Arc command pill on the left-center after traffic lights when width permits.
    if topBarRect.width >= 200 {
      let pillX = window.minX + leading + dotSize * 3 + 16 + 14
      let maxPillWidth = max(60, window.maxX - pillX - leading)
      let pillWidth = min(max(topBarRect.width * 0.30, 88), min(220, maxPillWidth))
      let pillHeight = min(max(topBarRect.height * 0.52, 14), 18)
      let pillRect = CGRect(
        x: pillX,
        y: topBarRect.midY - pillHeight / 2,
        width: pillWidth,
        height: pillHeight
      )
      let pillRadius = pillHeight / 2
      context.addPath(CGPath(roundedRect: pillRect, cornerWidth: pillRadius, cornerHeight: pillRadius, transform: nil))
      context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.055))
      context.fillPath()

      let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmedTitle.isEmpty {
        drawCenteredTitleText(
          trimmedTitle,
          in: pillRect.insetBy(dx: 8, dy: 1),
          fontSize: min(max(pillHeight * 0.58, 9.5), 11.5),
          color: CGColor(srgbRed: 0.18, green: 0.20, blue: 0.25, alpha: 0.78),
          context: context
        )
      }
    }
  }

  private static func drawCenteredTitleText(
    _ text: String,
    in rect: CGRect,
    fontSize: CGFloat,
    color: CGColor,
    context: CGContext
  ) {
    guard rect.width > 12, rect.height > 6 else { return }
    let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil) ?? CTFontCreateWithName("HelveticaNeue" as CFString, fontSize, nil)
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: color,
    ]
    let attrString = NSAttributedString(string: text, attributes: attrs)
    let fullLine = CTLineCreateWithAttributedString(attrString)
    let lineBounds = CTLineGetBoundsWithOptions(fullLine, [])
    let drawLine: CTLine
    if lineBounds.width > rect.width {
      let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
      drawLine = CTLineCreateTruncatedLine(fullLine, Double(rect.width), .end, token) ?? fullLine
    } else {
      drawLine = fullLine
    }
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(drawLine, &ascent, &descent, &leading))

    context.saveGState()
    context.clip(to: rect)
    context.textMatrix = .identity
    let x = rect.midX - min(width, rect.width) / 2
    let y = rect.midY - (ascent - descent) / 2
    context.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(drawLine, context)
    context.restoreGState()
  }

  private static func drawTrafficLights(
    in topBar: CGRect,
    leadingInset: CGFloat,
    dotDiameter: CGFloat,
    muted: Bool,
    isDark: Bool,
    context: CGContext
  ) {
    guard topBar.width >= leadingInset + dotDiameter * 3 + 16, topBar.height >= dotDiameter else { return }
    let spacing = max(6.5, dotDiameter * 0.68)
    let centerY = topBar.midY

    let colors: [(fill: CGColor, stroke: CGColor)]
    if muted {
      let base = isDark
        ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22)
        : CGColor(srgbRed: 0.42, green: 0.45, blue: 0.52, alpha: 0.28)
      let rim = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.08)
      colors = [(base, rim), (base, rim), (base, rim)]
    } else {
      colors = [
        (CGColor(srgbRed: 1.00, green: 0.373, blue: 0.341, alpha: 1), CGColor(srgbRed: 0.88, green: 0.24, blue: 0.21, alpha: 0.55)),
        (CGColor(srgbRed: 0.996, green: 0.737, blue: 0.180, alpha: 1), CGColor(srgbRed: 0.85, green: 0.60, blue: 0.10, alpha: 0.55)),
        (CGColor(srgbRed: 0.157, green: 0.784, blue: 0.251, alpha: 1), CGColor(srgbRed: 0.10, green: 0.64, blue: 0.18, alpha: 0.55)),
      ]
    }

    for (index, palette) in colors.enumerated() {
      let x = topBar.minX + leadingInset + CGFloat(index) * (dotDiameter + spacing)
      let dotRect = CGRect(x: x, y: centerY - dotDiameter / 2, width: dotDiameter, height: dotDiameter)
      context.setFillColor(palette.fill)
      context.fillEllipse(in: dotRect)
      context.setStrokeColor(palette.stroke)
      context.setLineWidth(0.5)
      context.strokeEllipse(in: dotRect.insetBy(dx: 0.25, dy: 0.25))
    }
  }

  /// Path with square top corners (at `maxY` in bottom-left CG space) and rounded bottom corners (`minY`).
  private static func bottomRoundedRectPath(in rect: CGRect, bottomRadius: CGFloat) -> CGPath {
    let r = clampedRadius(bottomRadius, in: rect)
    guard r > 0 else { return CGPath(rect: rect, transform: nil) }
    let path = CGMutablePath()
    path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + r))
    path.addArc(
      center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
      radius: r,
      startAngle: 0,
      endAngle: -.pi / 2,
      clockwise: true
    )
    path.addLine(to: CGPoint(x: rect.minX + r, y: rect.minY))
    path.addArc(
      center: CGPoint(x: rect.minX + r, y: rect.minY + r),
      radius: r,
      startAngle: -.pi / 2,
      endAngle: -.pi,
      clockwise: true
    )
    path.closeSubpath()
    return path
  }
}

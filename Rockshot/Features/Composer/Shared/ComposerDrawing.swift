//
//  ComposerDrawing.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 CoreGraphics / CoreText / CoreImage 画图；依赖 Annotate/Models/AnnotateTextFont.swift 的 registerBundledFonts（只读）。
 * [OUTPUT]: 提供 ComposerDrawing：makeContext、flipped、aspectFillRect、drawCard（同心圆角 + 统一阴影）、
 *           drawFrosted（磨砂形状）、drawLabel / measureLabel（思源黑体徽标文字）。
 * [POS]: Composer 的唯一画笔。切片页（SlicePageRenderer）与拼图（BentoComposerEngine）共用，保证两个功能的卡片、阴影、徽标一致。
 *        所有函数 nonisolated；约定上下文 y 轴向上（位图默认），布局层的矩形自顶向下，经 flipped 转换。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import CoreImage
import CoreText
import Foundation

nonisolated enum ComposerDrawing {
  // ============================================================
  // MARK: - 上下文与坐标
  // ============================================================

  static let colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

  static func makeContext(width: Int, height: Int) -> CGContext? {
    guard width > 0, height > 0 else { return nil }
    let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
    context?.interpolationQuality = .high
    context?.setAllowsAntialiasing(true)
    return context
  }

  /// 自顶向下的矩形 → y 轴向上的矩形。
  static func flipped(_ rect: CGRect, canvasHeight: CGFloat) -> CGRect {
    CGRect(x: rect.minX, y: canvasHeight - rect.maxY, width: rect.width, height: rect.height)
  }

  /// 图片铺满 `rect` 且不变形时的绘制矩形（y 轴向上）。`anchorTop` 为真时顶边对齐，截图更自然。
  static func aspectFillRect(imageSize: CGSize, in rect: CGRect, anchorTop: Bool = true) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0 else { return rect }
    let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
    let width = imageSize.width * scale
    let height = imageSize.height * scale
    let x = rect.minX + (rect.width - width) / 2
    let y = anchorTop ? rect.maxY - height : rect.minY + (rect.height - height) / 2
    return CGRect(x: x, y: y, width: width, height: height)
  }

  /// 图片铺满 `rect` 且不变形时的绘制矩形（y 轴向上）。支持智能焦点（左上角原点）、缩放与平移微调。
  static func aspectFillRect(
    imageSize: CGSize,
    in rect: CGRect,
    focalPoint: CGPoint,
    zoom: CGFloat = 1,
    panOffset: CGSize = .zero
  ) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0 else { return rect }
    let baseScale = max(rect.width / imageSize.width, rect.height / imageSize.height)
    let effectiveScale = baseScale * max(1, min(zoom, 3))
    let width = imageSize.width * effectiveScale
    let height = imageSize.height * effectiveScale

    let overflowX = max(0, width - rect.width)
    let overflowY = max(0, height - rect.height)
    let clampedFX = min(max(focalPoint.x, 0), 1)
    let clampedFY = min(max(focalPoint.y, 0), 1)

    // 先按焦点落位，再叠加 [-1, 1] 归一化拖拽偏移，并夹紧到卡片边界防止露底。
    let idealMinX = rect.midX - clampedFX * width + panOffset.width * (overflowX * 0.5)
    let minX = min(max(idealMinX, rect.maxX - width), rect.minX)

    // y 轴向上坐标系中，图片顶部归一化 `clampedFY` 对应 `height * (1 - clampedFY)` 自底向上高度。
    let focalFromBottom = (1 - clampedFY) * height
    let idealMinY = rect.midY - focalFromBottom - panOffset.height * (overflowY * 0.5)
    let minY = min(max(idealMinY, rect.maxY - height), rect.minY)
    return CGRect(x: minX, y: minY, width: width, height: height)
  }

  /// 图片完整放进 `rect`（留边），居中。
  static func aspectFitRect(imageSize: CGSize, in rect: CGRect) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0 else { return rect }
    let scale = min(rect.width / imageSize.width, rect.height / imageSize.height)
    let width = imageSize.width * scale
    let height = imageSize.height * scale
    return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
  }

  static func roundedPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    let limit = min(rect.width, rect.height) / 2
    let r = max(0, min(radius, limit))
    return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
  }

  // ============================================================
  // MARK: - 卡片
  // ============================================================

  /// 画一张圆角卡片：先落统一阴影，再把图片裁进圆角矩形，最后描一圈极细高光边。
  /// - Parameters:
  ///   - drawRect: 图片实际绘制的矩形（可大于 clipRect，用于铺满裁切或前后对比的半幅）。
  ///   - clipRect: 卡片可见区域。
  static func drawCard(
    in context: CGContext,
    image: CGImage,
    drawRect: CGRect,
    clipRect: CGRect,
    radius: CGFloat,
    shadowOpacity: CGFloat,
    shadowBlur: CGFloat,
    backgroundColor: CGColor? = nil
  ) {
    let path = roundedPath(clipRect, radius: radius)
    if shadowOpacity > 0, shadowBlur > 0 {
      context.saveGState()
      context.setShadow(
        offset: CGSize(width: 0, height: -shadowBlur * 0.32),
        blur: shadowBlur,
        color: CGColor(gray: 0, alpha: shadowOpacity)
      )
      context.addPath(path)
      context.setFillColor(CGColor(gray: 1, alpha: 1))
      context.fillPath()
      context.restoreGState()
    }
    context.saveGState()
    context.addPath(path)
    context.clip()
    if let backgroundColor {
      context.setFillColor(backgroundColor)
      context.fill(clipRect)
    }
    context.interpolationQuality = .high
    context.draw(image, in: drawRect)
    context.restoreGState()

    context.saveGState()
    context.addPath(roundedPath(clipRect.insetBy(dx: 0.5, dy: 0.5), radius: max(0, radius - 0.5)))
    context.setStrokeColor(CGColor(gray: 1, alpha: 0.18))
    context.setLineWidth(1)
    context.strokePath()
    context.restoreGState()
  }

  // ============================================================
  // MARK: - 磨砂
  // ============================================================

  private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

  /// 把 `path`（y 轴向上，位于 `rect` 内）画成磨砂玻璃：取下方已绘内容 → 高斯模糊 → 压暗着色 → 高光描边。
  static func drawFrosted(
    in context: CGContext,
    path: CGPath,
    rect: CGRect,
    canvasHeight: CGFloat,
    darkness: CGFloat = 0.30
  ) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    if let blurred = blurredBackdrop(of: context, rect: rect, canvasHeight: canvasHeight) {
      context.draw(blurred, in: rect)
    }
    context.setFillColor(CGColor(gray: 0, alpha: darkness))
    context.fill(rect)
    context.setFillColor(CGColor(gray: 1, alpha: 0.10))
    context.fill(rect)
    context.restoreGState()

    context.saveGState()
    context.addPath(path)
    context.setStrokeColor(CGColor(gray: 1, alpha: 0.38))
    context.setLineWidth(max(1, min(rect.width, rect.height) * 0.03))
    context.strokePath()
    context.restoreGState()
  }

  private static func blurredBackdrop(of context: CGContext, rect: CGRect, canvasHeight: CGFloat) -> CGImage? {
    guard let snapshot = context.makeImage() else { return nil }
    let scale = CGFloat(snapshot.height) / max(canvasHeight, 1)
    let radius = max(4, min(rect.width, rect.height) * 0.35)
    let source = CIImage(cgImage: snapshot).clampedToExtent()
    guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
    filter.setValue(source, forKey: kCIInputImageKey)
    filter.setValue(radius * scale, forKey: kCIInputRadiusKey)
    guard let output = filter.outputImage else { return nil }
    // CIImage 与 CGContext 同为 y 轴向上，矩形直接按像素换算。
    let crop = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
    return ciContext.createCGImage(output.cropped(to: crop), from: crop)
  }

  // ============================================================
  // MARK: - 徽标文字
  // ============================================================

  static let badgeFontName = "NotoSansSC-Bold"

  static func badgeFont(size: CGFloat) -> CTFont {
    AnnotateTextFont.registerBundledFonts()
    let font = CTFontCreateWithName(badgeFontName as CFString, size, nil)
    if (CTFontCopyPostScriptName(font) as String) == badgeFontName { return font }
    return CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)
      ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
  }

  private static func line(for text: String, fontSize: CGFloat, kern: CGFloat) -> CTLine {
    let attributes: [NSAttributedString.Key: Any] = [
      NSAttributedString.Key(kCTFontAttributeName as String): badgeFont(size: fontSize),
      NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
      NSAttributedString.Key(kCTKernAttributeName as String): kern,
    ]
    return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
  }

  static func measureLabel(_ text: String, fontSize: CGFloat, kern: CGFloat = 0) -> CGSize {
    let line = line(for: text, fontSize: fontSize, kern: kern)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
    return CGSize(width: CGFloat(width), height: ascent + descent)
  }

  /// 白色文字居中画进 `rect`（y 轴向上），带一层极淡投影保证可读。
  static func drawLabel(in context: CGContext, text: String, rect: CGRect, fontSize: CGFloat, kern: CGFloat = 0) {
    let line = line(for: text, fontSize: fontSize, kern: kern)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -fontSize * 0.06), blur: fontSize * 0.2, color: CGColor(gray: 0, alpha: 0.35))
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.textPosition = CGPoint(
      x: rect.midX - width / 2,
      y: rect.midY - (ascent - descent) / 2
    )
    CTLineDraw(line, context)
    context.restoreGState()
  }

  /// 磨砂胶囊徽标。`center` 为胶囊中心（y 轴向上）。返回占用的矩形。
  @discardableResult
  static func drawPill(
    in context: CGContext,
    text: String,
    center: CGPoint,
    fontSize: CGFloat,
    canvasHeight: CGFloat,
    kern: CGFloat = 0
  ) -> CGRect {
    let size = measureLabel(text, fontSize: fontSize, kern: kern)
    let height = fontSize * 1.9
    let width = size.width + fontSize * 1.7
    let rect = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    drawFrosted(in: context, path: CGPath(roundedRect: rect, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil), rect: rect, canvasHeight: canvasHeight)
    drawLabel(in: context, text: text, rect: rect, fontSize: fontSize, kern: kern)
    return rect
  }

  /// 卡片底部说明磨砂胶囊（y 轴向上）。
  static func drawCaption(
    in context: CGContext,
    text: String,
    clipRect: CGRect,
    fontSize: CGFloat,
    canvasHeight: CGFloat
  ) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    let inset = fontSize * 0.9
    let maxPillWidth = clipRect.width - inset * 2
    guard maxPillWidth > fontSize * 2 else { return }
    let isAscii = trimmed.allSatisfy(\.isASCII)
    let kern = isAscii ? fontSize * 0.06 : fontSize * 0.03
    let measured = measureLabel(trimmed, fontSize: fontSize, kern: kern)
    let pillHeight = fontSize * 1.95
    let pillWidth = min(measured.width + fontSize * 1.6, maxPillWidth)
    let rect = CGRect(
      x: clipRect.midX - pillWidth / 2,
      y: clipRect.minY + inset,
      width: pillWidth,
      height: pillHeight
    )
    let path = CGPath(roundedRect: rect, cornerWidth: pillHeight / 2, cornerHeight: pillHeight / 2, transform: nil)
    drawFrosted(in: context, path: path, rect: rect, canvasHeight: canvasHeight, darkness: 0.42)
    context.saveGState()
    context.addPath(path)
    context.clip()
    drawLabel(in: context, text: trimmed, rect: rect, fontSize: fontSize, kern: kern)
    context.restoreGState()
  }

  /// 磨砂圆形徽标，用于步骤序号。
  static func drawNumberBead(
    in context: CGContext,
    number: Int,
    center: CGPoint,
    diameter: CGFloat,
    canvasHeight: CGFloat
  ) {
    let rect = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    drawFrosted(in: context, path: CGPath(ellipseIn: rect, transform: nil), rect: rect, canvasHeight: canvasHeight, darkness: 0.36)
    drawLabel(in: context, text: "\(number)", rect: rect, fontSize: diameter * 0.52)
  }
}

//
//  RockshotStatsCardRenderer.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AppIconProgressSnapshot、AppIconStyle、AppKit、CoreGraphics
 * [OUTPUT]: 对外提供 RockshotStatsCardRenderer（生成 1200×630 高清个人战绩卡片 NSImage、
 *           PNG 导出数据、推荐分享文案与 X 发推链接）
 * [POS]: Services/AppIdentity 的视觉海报生成器，供「应用图标 → 生成战绩卡」弹窗实时预览、复制与保存。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import CoreGraphics
import Foundation

enum RockshotStatsCardRenderer {
  static let cardPixelSize = CGSize(width: 1200, height: 630)
  static let websiteURLString = "https://rockshot.qiaomu.ai"

  /// 生成可分享的推荐文案（天然克制、带真实统计）。
  static func recommendationCopy(for snapshot: AppIconProgressSnapshot) -> String {
    let captures = max(snapshot.totalCaptures, 1)
    let days = max(snapshot.activeDayKeys.count, 1)
    if snapshot.totalClipReuses > 0 {
      return "用 Rockshot 陪跑的第 \(days) 天：已经完成 \(captures) 次截图录屏、\(snapshot.totalClipReuses) 次剪贴板复用。截图美化、超级钉图、OCR 翻译、剪贴板全在一个工具里搞定 → \(websiteURLString)"
    }
    return "最近一直在用 Rockshot 做 macOS 截图与剪贴板管理，已经随手截了 \(captures) 次图。美化标注、超级钉图、截图翻译和临时中转架都超顺手 → \(websiteURLString)"
  }

  /// 构造 X (Twitter) 预填发推链接。
  static func xShareURL(for snapshot: AppIconProgressSnapshot) -> URL? {
    var components = URLComponents(string: "https://x.com/intent/tweet")
    components?.queryItems = [
      URLQueryItem(name: "text", value: recommendationCopy(for: snapshot)),
    ]
    return components?.url
  }

  /// 将战绩卡片渲染为高清 1200×630 NSImage。
  static func renderImage(
    snapshot: AppIconProgressSnapshot,
    activeIcon: AppIconStyle,
    iconImageProvider: (AppIconStyle) -> NSImage
  ) -> NSImage {
    let width = Int(cardPixelSize.width)
    let height = Int(cardPixelSize.height)
    let image = NSImage(size: cardPixelSize)

    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: width,
      pixelsHigh: height,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ) else {
      return image
    }

    rep.size = cardPixelSize
    NSGraphicsContext.saveGraphicsState()
    if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
      NSGraphicsContext.current = ctx
      drawCard(
        in: CGRect(origin: .zero, size: cardPixelSize),
        cg: ctx.cgContext,
        snapshot: snapshot,
        activeIcon: activeIcon,
        iconImageProvider: iconImageProvider
      )
    }
    NSGraphicsContext.restoreGraphicsState()

    image.addRepresentation(rep)
    return image
  }

  /// 编码为 PNG 字节流，供保存文件或剪贴板导出。
  static func pngData(for image: NSImage) -> Data? {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff) else {
      return nil
    }
    return rep.representation(using: .png, properties: [:])
  }

  // MARK: - CoreGraphics Drawing

  private static func drawCard(
    in bounds: CGRect,
    cg: CGContext,
    snapshot: AppIconProgressSnapshot,
    activeIcon: AppIconStyle,
    iconImageProvider: (AppIconStyle) -> NSImage
  ) {
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    // 1. 深邃丝绸暗夜蓝黑渐变背景
    let bgColors = [
      NSColor(srgbRed: 0.055, green: 0.067, blue: 0.105, alpha: 1).cgColor,
      NSColor(srgbRed: 0.075, green: 0.102, blue: 0.185, alpha: 1).cgColor,
      NSColor(srgbRed: 0.045, green: 0.052, blue: 0.082, alpha: 1).cgColor,
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
      cg.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 0, y: bounds.height),
        end: CGPoint(x: bounds.width, y: 0),
        options: []
      )
    }

    // 2. 柔和电光蓝光晕（右上 & 左下，营造 Rockshot 标志性磨砂光影）
    drawRadialGlow(
      cg: cg,
      colorSpace: colorSpace,
      center: CGPoint(x: bounds.width * 0.84, y: bounds.height * 0.82),
      radius: 420,
      color: NSColor(srgbRed: 0.16, green: 0.45, blue: 1.0, alpha: 0.28)
    )
    drawRadialGlow(
      cg: cg,
      colorSpace: colorSpace,
      center: CGPoint(x: bounds.width * 0.16, y: bounds.height * 0.16),
      radius: 340,
      color: NSColor(srgbRed: 0.22, green: 0.62, blue: 1.0, alpha: 0.16)
    )

    // 3. 微妙倾斜辅助虚线（致敬新黑色摇滚主图标的取景虚线元素）
    cg.saveGState()
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.06).cgColor)
    cg.setLineWidth(1.5)
    cg.setLineDash(phase: 0, lengths: [8, 10])
    cg.move(to: CGPoint(x: 0, y: 470))
    cg.addLine(to: CGPoint(x: bounds.width, y: 530))
    cg.move(to: CGPoint(x: 0, y: 120))
    cg.addLine(to: CGPoint(x: bounds.width, y: 180))
    cg.strokePath()
    cg.restoreGState()

    // 4. 主玻璃卡片容器
    let outerInset: CGFloat = 44
    let cardRect = bounds.insetBy(dx: outerInset, dy: outerInset)
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 32, cornerHeight: 32, transform: nil)
    cg.saveGState()
    cg.addPath(cardPath)
    cg.setFillColor(NSColor.white.withAlphaComponent(0.06).cgColor)
    cg.fillPath()
    cg.addPath(cardPath)
    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    cg.setLineWidth(1.5)
    cg.strokePath()
    cg.restoreGState()

    // 5. 顶栏：主图标 + 品牌标题 + 个人徽章
    let iconSize: CGFloat = 96
    let iconRect = CGRect(
      x: cardRect.minX + 44,
      y: cardRect.maxY - 44 - iconSize,
      width: iconSize,
      height: iconSize
    )
    let activeIconImage = iconImageProvider(activeIcon)
    activeIconImage.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1.0)

    let titlePoint = CGPoint(x: iconRect.maxX + 24, y: iconRect.maxY - 46)
    drawText(
      "Rockshot",
      at: titlePoint,
      font: .systemFont(ofSize: 38, weight: .bold),
      color: .white
    )
    drawText(
      "截图美化 · 超级钉图 · 截图翻译 · 剪贴板",
      at: CGPoint(x: iconRect.maxX + 24, y: iconRect.minY + 12),
      font: .systemFont(ofSize: 18, weight: .medium),
      color: NSColor.white.withAlphaComponent(0.68)
    )

    // 右上角标签胶囊
    let pillText = "个人战绩卡"
    let pillFont = NSFont.systemFont(ofSize: 16, weight: .semibold)
    let pillWidth: CGFloat = 132
    let pillHeight: CGFloat = 38
    let pillRect = CGRect(
      x: cardRect.maxX - 44 - pillWidth,
      y: iconRect.midY - pillHeight / 2,
      width: pillWidth,
      height: pillHeight
    )
    let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 19, cornerHeight: 19, transform: nil)
    cg.saveGState()
    cg.addPath(pillPath)
    cg.setFillColor(NSColor(srgbRed: 0.22, green: 0.56, blue: 1.0, alpha: 0.22).cgColor)
    cg.fillPath()
    cg.addPath(pillPath)
    cg.setStrokeColor(NSColor(srgbRed: 0.45, green: 0.74, blue: 1.0, alpha: 0.45).cgColor)
    cg.setLineWidth(1)
    cg.strokePath()
    cg.restoreGState()
    drawCenteredText(pillText, in: pillRect, font: pillFont, color: NSColor(srgbRed: 0.76, green: 0.89, blue: 1.0, alpha: 1))

    // 6. 中部三大数据卡片
    let statMetrics: [(value: String, label: String, hint: String)] = [
      ("\(snapshot.totalCaptures)", "累计截图与录屏", "每次瞬间定格"),
      ("\(snapshot.totalClipReuses)", "剪贴板复用", "省下重复敲字"),
      ("\(max(snapshot.activeDayKeys.count, 1))", "相伴活跃天数", "日积月累的顺手"),
    ]
    let gap: CGFloat = 22
    let tileWidth = (cardRect.width - 88 - gap * 2) / 3
    let tileHeight: CGFloat = 176
    let tileY = cardRect.minY + 158

    for (index, metric) in statMetrics.enumerated() {
      let x = cardRect.minX + 44 + CGFloat(index) * (tileWidth + gap)
      let tileRect = CGRect(x: x, y: tileY, width: tileWidth, height: tileHeight)
      let tilePath = CGPath(roundedRect: tileRect, cornerWidth: 20, cornerHeight: 20, transform: nil)

      cg.saveGState()
      cg.addPath(tilePath)
      cg.setFillColor(NSColor.white.withAlphaComponent(0.055).cgColor)
      cg.fillPath()
      cg.addPath(tilePath)
      cg.setStrokeColor(NSColor.white.withAlphaComponent(0.11).cgColor)
      cg.setLineWidth(1)
      cg.strokePath()
      cg.restoreGState()

      drawText(
        metric.value,
        at: CGPoint(x: tileRect.minX + 26, y: tileRect.maxY - 82),
        font: .monospacedDigitSystemFont(ofSize: 52, weight: .bold),
        color: .white
      )
      drawText(
        metric.label,
        at: CGPoint(x: tileRect.minX + 26, y: tileRect.minY + 52),
        font: .systemFont(ofSize: 18, weight: .semibold),
        color: NSColor.white.withAlphaComponent(0.90)
      )
      drawText(
        metric.hint,
        at: CGPoint(x: tileRect.minX + 26, y: tileRect.minY + 24),
        font: .systemFont(ofSize: 14, weight: .regular),
        color: NSColor.white.withAlphaComponent(0.52)
      )
    }

    // 7. 底部：已解锁图标陈列 + 官网极简水印
    let unlockedIcons = AppIconStyle.allCases.filter { snapshot.unlockedIcons.contains($0) }
    let badgeSize: CGFloat = 48
    let footerY = cardRect.minY + 46
    drawText(
      "已解锁图标 \(unlockedIcons.count)/\(AppIconStyle.allCases.count)",
      at: CGPoint(x: cardRect.minX + 44, y: footerY + 58),
      font: .systemFont(ofSize: 14, weight: .medium),
      color: NSColor.white.withAlphaComponent(0.58)
    )

    for (index, style) in unlockedIcons.enumerated() {
      let rect = CGRect(
        x: cardRect.minX + 44 + CGFloat(index) * (badgeSize + 12),
        y: footerY,
        width: badgeSize,
        height: badgeSize
      )
      iconImageProvider(style).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    let urlFont = NSFont.monospacedSystemFont(ofSize: 18, weight: .semibold)
    let urlAttr: [NSAttributedString.Key: Any] = [
      .font: urlFont,
      .foregroundColor: NSColor.white.withAlphaComponent(0.84),
    ]
    let urlString = "rockshot.qiaomu.ai" as NSString
    let urlSize = urlString.size(withAttributes: urlAttr)
    urlString.draw(
      at: CGPoint(x: cardRect.maxX - 44 - urlSize.width, y: footerY + 14),
      withAttributes: urlAttr
    )
  }

  private static func drawRadialGlow(
    cg: CGContext,
    colorSpace: CGColorSpace,
    center: CGPoint,
    radius: CGFloat,
    color: NSColor
  ) {
    let colors = [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray
    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0, 1]) else {
      return
    }
    cg.drawRadialGradient(
      gradient,
      startCenter: center,
      startRadius: 0,
      endCenter: center,
      endRadius: radius,
      options: []
    )
  }

  private static func drawText(_ text: String, at point: CGPoint, font: NSFont, color: NSColor) {
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: color,
    ]
    (text as NSString).draw(at: point, withAttributes: attrs)
  }

  private static func drawCenteredText(_ text: String, in rect: CGRect, font: NSFont, color: NSColor) {
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: color,
    ]
    let nsText = text as NSString
    let size = nsText.size(withAttributes: attrs)
    let point = CGPoint(
      x: rect.midX - size.width / 2,
      y: rect.midY - size.height / 2
    )
    nsText.draw(at: point, withAttributes: attrs)
  }
}

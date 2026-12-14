//
//  AnnotateContentBalancer.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 CoreGraphics；依赖 Models/AnnotateCanvasPreset.swift 的 RGBAColor。
 * [OUTPUT]: 提供 AnnotateBalanceLayout 与 AnnotateContentBalancer 的 analyze（先采样 4 条 1px 边界，仅纯色且需平衡时才光栅化内扫）、layout（按平衡与 Inset 排版）、balancedMargin。
 * [POS]: 「自动平衡」与「Inset」的唯一算法。纯函数，不碰界面状态。
 *        像素分析与排版分开：拖动 Inset 滑杆只重算排版，不重扫像素。
 *        四边不是纯色时仍返回分析：内容框取整个区域，底色取四边最多的颜色。
 *        这时自动平衡不生效，Inset 照常用该底色向外补边（对标 CleanShot X）。
 *        AnnotateState 缓存它的结果并据此扩展画布；导出器按结果用底色填补新增区域。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation

/// 平衡结果。`canvasRect` 是图片坐标（点，y 轴向上），可以越出图片边界；
/// 越出部分用 `fill` 填补，与截图底色无缝衔接。
nonisolated struct AnnotateBalanceLayout: Equatable, Sendable {
  var canvasRect: CGRect
  var fill: RGBAColor
  /// 四边原本为同一纯色时为 true（无缝扩边，内层无需裁圆角）；
  /// 为 false 时说明补边与原图存在色差，内层截图应随外框做同心圆角裁剪。
  var hasSolidEdges: Bool = true
}

nonisolated enum AnnotateContentBalancer {
  /// 两色各通道差都不超过此值即视为同色（0...255）。容忍 JPEG 噪点与抗锯齿。
  static let colorTolerance = 14
  /// 每条边至少这么多像素与底色相同，才认为边缘是纯色。
  static let minimumEdgeAgreement = 0.94
  /// 超过这么多像素时放弃分析，避免在超长滚动截图上卡住。
  static let maximumPixelCount = 40_000_000
  /// 纯色四边需要向内扫内容框时，光栅化长边上限（≤1024px 保持 1:1 精度，超大图控内存 ≤4 MB、耗时 <3ms）。
  private static let inwardScanMaxLongEdge = 1024

  // ============================================================
  // MARK: - 入口
  // ============================================================

  /// 一次像素分析的结果，与留白参数无关，可以缓存后反复排版。
  struct ContentAnalysis: Equatable, Sendable {
    /// 分析区域（图片坐标，点，y 轴向上）。
    var region: CGRect
    /// 内容包围框（同一坐标系）。
    var contentRect: CGRect
    var edgeColor: RGBAColor
    /// 每点的像素数，用于像素对齐。
    var scale: CGFloat
    /// 四边是同一种纯色且中间有内容。为 false 时只能补边，不能平衡。
    var hasSolidEdges: Bool = true
  }

  /// 分析 `region` 内的截图。
  /// 四边是同一种纯色、中间有内容时，返回内容框与底色。
  /// 否则内容框取整个区域，底色取四边最多的颜色，`hasSolidEdges` 为 false。
  /// 区域越出图片、过小或过大时返回 nil。
  static func analyze(
    image: CGImage,
    region: CGRect,
    imagePointSize: CGSize,
    findContentBounds: Bool = true
  ) -> ContentAnalysis? {
    guard imagePointSize.width > 0, imagePointSize.height > 0 else { return nil }
    let imageBounds = CGRect(origin: .zero, size: imagePointSize)
    let region = region.standardized
    // 区域越出图片（例如裁剪框拉到图外）时，边缘不是截图像素，不做分析。
    guard imageBounds.insetBy(dx: -0.5, dy: -0.5).contains(region) else { return nil }

    let scale = CGFloat(image.width) / imagePointSize.width
    let pixelRect = CGRect(
      x: (region.minX * scale).rounded(),
      y: ((imagePointSize.height - region.maxY) * scale).rounded(),
      width: (region.width * scale).rounded(),
      height: (region.height * scale).rounded()
    ).intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
    guard pixelRect.width >= 8, pixelRect.height >= 8,
          Int(pixelRect.width) * Int(pixelRect.height) <= maximumPixelCount else { return nil }

    // 仅先读 4 条 1px 外边（4K 截图约 40 KB，避免无条件分配 24 MB 全图位图）。
    guard let strips = sampleBorderStrips(from: image, pixelRect: pixelRect),
          let edge = dominantEdgeColor(strips),
          edge.a >= 250 else { return nil }

    let hasSolidEdges = edgesAreSolid(strips, matching: edge)
    guard findContentBounds, hasSolidEdges else {
      return ContentAnalysis(
        region: region,
        contentRect: region,
        edgeColor: edge.unpremultiplied,
        scale: scale,
        hasSolidEdges: false
      )
    }

    guard let cropped = image.cropping(to: pixelRect),
          let bitmap = RGBABitmap(image: cropped, maxLongEdge: inwardScanMaxLongEdge) else { return nil }
    guard let bounds = scanContentBounds(in: bitmap, edge: edge) else {
      return ContentAnalysis(
        region: region,
        contentRect: region,
        edgeColor: edge.unpremultiplied,
        scale: scale,
        hasSolidEdges: false
      )
    }

    let pointsPerPixelX = region.width / CGFloat(bitmap.width)
    let pointsPerPixelY = region.height / CGFloat(bitmap.height)
    let contentWidth = CGFloat(bitmap.width - bounds.left - bounds.right) * pointsPerPixelX
    let contentHeight = CGFloat(bitmap.height - bounds.top - bounds.bottom) * pointsPerPixelY
    let contentRect = CGRect(
      x: region.minX + CGFloat(bounds.left) * pointsPerPixelX,
      y: region.maxY - CGFloat(bounds.top) * pointsPerPixelY - contentHeight,
      width: contentWidth,
      height: contentHeight
    )
    return ContentAnalysis(region: region, contentRect: contentRect, edgeColor: edge.unpremultiplied, scale: scale)
  }

  /// 按分析结果排版画布。
  /// - balances: 开启自动平衡且四边是纯色时，四周留白统一为 `balancedMargin`。
  /// - inset: 在此基础上四周再多留的底色宽度（点），对应 CleanShot 的 Inset。
  /// 结果与原区域相同（差距不到 1pt）时返回 nil，导出与关闭时逐像素一致。
  static func layout(for analysis: ContentAnalysis, balances: Bool, inset: CGFloat) -> AnnotateBalanceLayout? {
    let region = analysis.region
    let content = analysis.contentRect
    let extra = max(inset, 0)
    let canvas: CGRect
    if balances, analysis.hasSolidEdges {
      let margins = [
        content.minX - region.minX,
        region.maxX - content.maxX,
        region.maxY - content.maxY,
        content.minY - region.minY,
      ]
      let target = balancedMargin(margins, contentSize: content.size) + extra
      canvas = content.insetBy(dx: -target, dy: -target)
    } else {
      canvas = region.insetBy(dx: -extra, dy: -extra)
    }
    let aligned = pixelAligned(canvas, scale: analysis.scale)
    let differs = abs(aligned.minX - region.minX) >= 1 || abs(aligned.maxX - region.maxX) >= 1
      || abs(aligned.minY - region.minY) >= 1 || abs(aligned.maxY - region.maxY) >= 1
    guard differs else { return nil }
    return AnnotateBalanceLayout(
      canvasRect: aligned,
      fill: analysis.edgeColor,
      hasSolidEdges: analysis.hasSolidEdges
    )
  }

  /// 计算开启 Inset 且四边非纯色时内层原图的同心圆角半径。
  /// 四边纯色时返回 0 保持无缝延伸；非纯色时确保至少保留足以裁掉 macOS 窗口圆角暗角的内圆角。
  static func innerCornerRadius(
    outerCornerRadius: CGFloat,
    inset: CGFloat,
    hasSolidEdges: Bool,
    imageSize: CGSize
  ) -> CGFloat {
    guard !hasSolidEdges, inset > 0, outerCornerRadius > 0 else { return 0 }
    let maxAllowed = min(outerCornerRadius, min(imageSize.width, imageSize.height) / 2)
    guard maxAllowed > 0 else { return 0 }
    let concentric = max(outerCornerRadius - inset * 0.35, min(outerCornerRadius, 10))
    return min(concentric, maxAllowed)
  }

  /// 分析与排版一步完成。自动套用预设的导出路径用它。
  static func layout(
    for image: CGImage,
    region: CGRect,
    imagePointSize: CGSize,
    balances: Bool = true,
    inset: CGFloat = 0
  ) -> AnnotateBalanceLayout? {
    guard balances || inset > 0 else { return nil }
    return analyze(
      image: image,
      region: region,
      imagePointSize: imagePointSize,
      findContentBounds: balances
    ).flatMap { layout(for: $0, balances: balances, inset: inset) }
  }

  /// 目标留白：把最窄的边补宽、把最宽的边收窄，向「舒适留白」靠拢。
  /// 舒适留白取内容长边的 4.5%，限制在 12...56pt。
  /// 收窄只切掉纯色像素，视觉上无损。
  static func balancedMargin(_ margins: [CGFloat], contentSize: CGSize) -> CGFloat {
    guard let smallest = margins.min(), let largest = margins.max() else { return 0 }
    let preferred = min(max(max(contentSize.width, contentSize.height) * 0.045, 12), 56)
    return min(largest, max(smallest, preferred))
  }

  // ============================================================
  // MARK: - 像素分析
  // ============================================================

  struct Analysis {
    var edgeColor: RGBAColor
    var left: Int
    var right: Int
    var top: Int
    var bottom: Int
  }

  private struct BorderStrips {
    let top: RGBABitmap
    let bottom: RGBABitmap
    let left: RGBABitmap
    let right: RGBABitmap
  }

  private struct ContentBounds {
    var left: Int
    var right: Int
    var top: Int
    var bottom: Int
  }

  /// 仅读取 `pixelRect` 的 4 条 1px 外边，供主色判定与纯色边检测。
  /// 标准 sRGB/DeviceRGB 8-bit RGBA/BGRA 位图直接零光栅化读取像素字节（<0.1ms）；
  /// 广色域（如 Display P3）或其它像素格式回退为 4 条 1px `CGImage.cropping` 走 CoreGraphics 色彩转换。
  private static func sampleBorderStrips(from image: CGImage, pixelRect: CGRect) -> BorderStrips? {
    if let direct = sampleBorderStripsDirect(from: image, pixelRect: pixelRect) {
      return direct
    }

    let topRect = CGRect(x: pixelRect.minX, y: pixelRect.minY, width: pixelRect.width, height: 1)
    let bottomRect = CGRect(x: pixelRect.minX, y: pixelRect.maxY - 1, width: pixelRect.width, height: 1)
    let leftRect = CGRect(x: pixelRect.minX, y: pixelRect.minY, width: 1, height: pixelRect.height)
    let rightRect = CGRect(x: pixelRect.maxX - 1, y: pixelRect.minY, width: 1, height: pixelRect.height)

    guard let topImg = image.cropping(to: topRect),
          let bottomImg = image.cropping(to: bottomRect),
          let leftImg = image.cropping(to: leftRect),
          let rightImg = image.cropping(to: rightRect),
          let top = RGBABitmap(image: topImg),
          let bottom = RGBABitmap(image: bottomImg),
          let left = RGBABitmap(image: leftImg),
          let right = RGBABitmap(image: rightImg) else { return nil }
    return BorderStrips(top: top, bottom: bottom, left: left, right: right)
  }

  private static func sampleBorderStripsDirect(from image: CGImage, pixelRect: CGRect) -> BorderStrips? {
    guard image.bitsPerComponent == 8, image.bitsPerPixel == 32 else { return nil }
    if let colorSpace = image.colorSpace,
       colorSpace.name != CGColorSpace.sRGB,
       colorSpace.name != CGColorSpace.genericRGBLinear {
      // Allow DeviceRGB (name == nil, model == .rgb), reject wide-gamut like Display P3
      guard colorSpace.name == nil, colorSpace.model == .rgb else { return nil }
    }

    enum PixelLayout { case rgba, rgbx, bgra, bgrx }
    let byteOrder = image.bitmapInfo.intersection(.byteOrderMask)
    let layout: PixelLayout
    switch (image.alphaInfo, byteOrder) {
    case (.premultipliedLast, .byteOrder32Big), (.premultipliedLast, []):
      layout = .rgba
    case (.noneSkipLast, .byteOrder32Big), (.noneSkipLast, []):
      layout = .rgbx
    case (.premultipliedFirst, .byteOrder32Little):
      layout = .bgra
    case (.noneSkipFirst, .byteOrder32Little):
      layout = .bgrx
    default:
      return nil
    }

    let x0 = Int(pixelRect.minX)
    let y0 = Int(pixelRect.minY)
    let width = Int(pixelRect.width)
    let height = Int(pixelRect.height)
    guard x0 >= 0, y0 >= 0, width > 0, height > 0,
          x0 + width <= image.width, y0 + height <= image.height else { return nil }

    guard let cfData = image.dataProvider?.data,
          let base = CFDataGetBytePtr(cfData) else { return nil }
    let bytesPerRow = image.bytesPerRow
    guard (y0 + height - 1) * bytesPerRow + (x0 + width) * 4 <= CFDataGetLength(cfData) else { return nil }

    @inline(__always)
    func readPixel(x: Int, y: Int) -> RGBAPixel {
      let off = y * bytesPerRow + x * 4
      switch layout {
      case .rgba:
        return RGBAPixel(r: base[off], g: base[off + 1], b: base[off + 2], a: base[off + 3])
      case .rgbx:
        return RGBAPixel(r: base[off], g: base[off + 1], b: base[off + 2], a: 255)
      case .bgra:
        return RGBAPixel(r: base[off + 2], g: base[off + 1], b: base[off], a: base[off + 3])
      case .bgrx:
        return RGBAPixel(r: base[off + 2], g: base[off + 1], b: base[off], a: 255)
      }
    }

    var topPixels = [RGBAPixel]()
    topPixels.reserveCapacity(width)
    var bottomPixels = [RGBAPixel]()
    bottomPixels.reserveCapacity(width)
    let bottomY = y0 + height - 1
    for dx in 0 ..< width {
      topPixels.append(readPixel(x: x0 + dx, y: y0))
      bottomPixels.append(readPixel(x: x0 + dx, y: bottomY))
    }

    var leftPixels = [RGBAPixel]()
    leftPixels.reserveCapacity(height)
    var rightPixels = [RGBAPixel]()
    rightPixels.reserveCapacity(height)
    let rightX = x0 + width - 1
    for dy in 0 ..< height {
      leftPixels.append(readPixel(x: x0, y: y0 + dy))
      rightPixels.append(readPixel(x: rightX, y: y0 + dy))
    }

    return BorderStrips(
      top: RGBABitmap(width: width, height: 1, pixels: topPixels),
      bottom: RGBABitmap(width: width, height: 1, pixels: bottomPixels),
      left: RGBABitmap(width: 1, height: height, pixels: leftPixels),
      right: RGBABitmap(width: 1, height: height, pixels: rightPixels)
    )
  }

  private static func dominantEdgeColor(_ strips: BorderStrips) -> RGBAPixel? {
    var buckets: [UInt32: (count: Int, sum: (Int, Int, Int, Int))] = [:]
    func add(_ pixel: RGBAPixel) {
      let key = UInt32(pixel.r >> 3) << 15 | UInt32(pixel.g >> 3) << 10 | UInt32(pixel.b >> 3) << 5 | UInt32(pixel.a >> 3)
      var entry = buckets[key] ?? (0, (0, 0, 0, 0))
      entry.count += 1
      entry.sum = (entry.sum.0 + Int(pixel.r), entry.sum.1 + Int(pixel.g), entry.sum.2 + Int(pixel.b), entry.sum.3 + Int(pixel.a))
      buckets[key] = entry
    }
    let width = min(strips.top.width, strips.bottom.width)
    let height = min(strips.left.height, strips.right.height)
    for x in 0 ..< width {
      add(strips.top.pixel(x, 0))
      add(strips.bottom.pixel(x, 0))
    }
    for y in 1 ..< max(height - 1, 1) {
      add(strips.left.pixel(0, y))
      add(strips.right.pixel(0, y))
    }
    guard let best = buckets.values.max(by: { $0.count < $1.count }), best.count > 0 else { return nil }
    return RGBAPixel(
      r: UInt8(best.sum.0 / best.count),
      g: UInt8(best.sum.1 / best.count),
      b: UInt8(best.sum.2 / best.count),
      a: UInt8(best.sum.3 / best.count)
    )
  }

  private static func edgesAreSolid(_ strips: BorderStrips, matching edge: RGBAPixel) -> Bool {
    func stripMatchesHorizontal(_ strip: RGBABitmap) -> Bool {
      var agreeing = 0
      for x in 0 ..< strip.width where strip.pixel(x, 0).isClose(to: edge, tolerance: colorTolerance) {
        agreeing += 1
      }
      return Double(agreeing) / Double(strip.width) >= minimumEdgeAgreement
    }
    func stripMatchesVertical(_ strip: RGBABitmap) -> Bool {
      var agreeing = 0
      for y in 0 ..< strip.height where strip.pixel(0, y).isClose(to: edge, tolerance: colorTolerance) {
        agreeing += 1
      }
      return Double(agreeing) / Double(strip.height) >= minimumEdgeAgreement
    }
    return stripMatchesHorizontal(strips.top)
      && stripMatchesHorizontal(strips.bottom)
      && stripMatchesVertical(strips.left)
      && stripMatchesVertical(strips.right)
  }

  /// 第一步找底色，第二步从四边向内扫到第一行（列）非底色像素。
  static func analyze(_ bitmap: RGBABitmap) -> Analysis? {
    let width = bitmap.width
    let height = bitmap.height
    guard let edge = dominantEdgeColor(bitmap), edge.a >= 250 else { return nil }

    func matches(_ x: Int, _ y: Int) -> Bool {
      bitmap.pixel(x, y).isClose(to: edge, tolerance: colorTolerance)
    }

    // 四条边都必须是纯色，否则内容贴边，没有可平衡的留白。
    var topAgree = 0
    var bottomAgree = 0
    for x in 0 ..< width {
      if matches(x, 0) { topAgree += 1 }
      if matches(x, height - 1) { bottomAgree += 1 }
    }
    guard Double(topAgree) / Double(width) >= minimumEdgeAgreement,
          Double(bottomAgree) / Double(width) >= minimumEdgeAgreement else { return nil }

    var leftAgree = 0
    var rightAgree = 0
    for y in 0 ..< height {
      if matches(0, y) { leftAgree += 1 }
      if matches(width - 1, y) { rightAgree += 1 }
    }
    guard Double(leftAgree) / Double(height) >= minimumEdgeAgreement,
          Double(rightAgree) / Double(height) >= minimumEdgeAgreement else { return nil }

    guard let bounds = scanContentBounds(in: bitmap, edge: edge) else { return nil }
    return Analysis(
      edgeColor: edge.unpremultiplied,
      left: bounds.left,
      right: bounds.right,
      top: bounds.top,
      bottom: bounds.bottom
    )
  }

  private static func scanContentBounds(in bitmap: RGBABitmap, edge: RGBAPixel) -> ContentBounds? {
    let width = bitmap.width
    let height = bitmap.height

    @inline(__always)
    func matches(_ x: Int, _ y: Int) -> Bool {
      bitmap.pixel(x, y).isClose(to: edge, tolerance: colorTolerance)
    }

    // 一行（列）里少量杂点不算内容：上限为边长的 0.25%，至少 2 个。
    let rowNoise = max(2, width / 400)
    let columnNoise = max(2, height / 400)

    func rowIsEmpty(_ y: Int) -> Bool {
      var misses = 0
      for x in 0 ..< width where !matches(x, y) {
        misses += 1
        if misses > rowNoise { return false }
      }
      return true
    }

    var top = 0
    while top < height, rowIsEmpty(top) { top += 1 }
    guard top < height else { return nil } // 整张都是底色。
    var bottom = 0
    while bottom < height - top, rowIsEmpty(height - 1 - bottom) { bottom += 1 }

    let contentRows = top ..< (height - bottom)
    func columnIsEmpty(_ x: Int) -> Bool {
      var misses = 0
      for y in contentRows where !matches(x, y) {
        misses += 1
        if misses > columnNoise { return false }
      }
      return true
    }

    var left = 0
    while left < width, columnIsEmpty(left) { left += 1 }
    guard left < width else { return nil }
    var right = 0
    while right < width - left, columnIsEmpty(width - 1 - right) { right += 1 }

    return ContentBounds(left: left, right: right, top: top, bottom: bottom)
  }

  /// 四边像素按 5 位量化分桶，取最多的一桶的平均色。
  private static func dominantEdgeColor(_ bitmap: RGBABitmap) -> RGBAPixel? {
    var buckets: [UInt32: (count: Int, sum: (Int, Int, Int, Int))] = [:]
    func add(_ pixel: RGBAPixel) {
      let key = UInt32(pixel.r >> 3) << 15 | UInt32(pixel.g >> 3) << 10 | UInt32(pixel.b >> 3) << 5 | UInt32(pixel.a >> 3)
      var entry = buckets[key] ?? (0, (0, 0, 0, 0))
      entry.count += 1
      entry.sum = (entry.sum.0 + Int(pixel.r), entry.sum.1 + Int(pixel.g), entry.sum.2 + Int(pixel.b), entry.sum.3 + Int(pixel.a))
      buckets[key] = entry
    }
    for x in 0 ..< bitmap.width {
      add(bitmap.pixel(x, 0))
      add(bitmap.pixel(x, bitmap.height - 1))
    }
    for y in 1 ..< max(bitmap.height - 1, 1) {
      add(bitmap.pixel(0, y))
      add(bitmap.pixel(bitmap.width - 1, y))
    }
    guard let best = buckets.values.max(by: { $0.count < $1.count }), best.count > 0 else { return nil }
    return RGBAPixel(
      r: UInt8(best.sum.0 / best.count),
      g: UInt8(best.sum.1 / best.count),
      b: UInt8(best.sum.2 / best.count),
      a: UInt8(best.sum.3 / best.count)
    )
  }

  private static func pixelAligned(_ rect: CGRect, scale: CGFloat) -> CGRect {
    guard scale > 0 else { return rect }
    let minX = (rect.minX * scale).rounded() / scale
    let minY = (rect.minY * scale).rounded() / scale
    let maxX = (rect.maxX * scale).rounded() / scale
    let maxY = (rect.maxY * scale).rounded() / scale
    return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
  }
}

// ============================================================
// MARK: - 位图
// ============================================================

/// 预乘 alpha 的 sRGB 像素。
nonisolated struct RGBAPixel: Equatable, Sendable {
  var r: UInt8
  var g: UInt8
  var b: UInt8
  var a: UInt8

  func isClose(to other: RGBAPixel, tolerance: Int) -> Bool {
    abs(Int(r) - Int(other.r)) <= tolerance
      && abs(Int(g) - Int(other.g)) <= tolerance
      && abs(Int(b) - Int(other.b)) <= tolerance
      && abs(Int(a) - Int(other.a)) <= tolerance
  }

  var unpremultiplied: RGBAColor {
    let alpha = Double(a) / 255
    guard alpha > 0 else { return RGBAColor(red: 0, green: 0, blue: 0, alpha: 0) }
    return RGBAColor(
      red: Double(r) / 255 / alpha,
      green: Double(g) / 255 / alpha,
      blue: Double(b) / 255 / alpha,
      alpha: alpha
    )
  }
}

/// 把 CGImage 画进 RGBA8 缓冲区。第 0 行是图片顶部。
nonisolated struct RGBABitmap {
  let width: Int
  let height: Int
  private let bytes: [UInt8]

  init?(image: CGImage, maxLongEdge: Int? = nil) {
    let sourceWidth = image.width
    let sourceHeight = image.height
    guard sourceWidth > 0, sourceHeight > 0 else { return nil }
    let width: Int
    let height: Int
    if let maxLongEdge, max(sourceWidth, sourceHeight) > maxLongEdge {
      let scale = CGFloat(maxLongEdge) / CGFloat(max(sourceWidth, sourceHeight))
      width = max(1, Int((CGFloat(sourceWidth) * scale).rounded()))
      height = max(1, Int((CGFloat(sourceHeight) * scale).rounded()))
    } else {
      width = sourceWidth
      height = sourceHeight
    }
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drew: Bool = bytes.withUnsafeMutableBytes { buffer in
      guard let context = CGContext(
        data: buffer.baseAddress,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else { return false }
      if width != sourceWidth || height != sourceHeight {
        context.interpolationQuality = .low
      }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drew else { return nil }
    self.width = width
    self.height = height
    self.bytes = bytes
  }

  /// 测试用：直接给像素。
  init(width: Int, height: Int, pixels: [RGBAPixel]) {
    self.width = width
    self.height = height
    bytes = pixels.flatMap { [$0.r, $0.g, $0.b, $0.a] }
  }

  @inline(__always)
  func pixel(_ x: Int, _ y: Int) -> RGBAPixel {
    let offset = (y * width + x) * 4
    return RGBAPixel(r: bytes[offset], g: bytes[offset + 1], b: bytes[offset + 2], a: bytes[offset + 3])
  }
}

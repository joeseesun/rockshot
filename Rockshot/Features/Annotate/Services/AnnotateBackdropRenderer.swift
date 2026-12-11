//
//  AnnotateBackdropRenderer.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Models/AnnotateBackdrop.swift 的 BackdropSpec；依赖 AnnotateBackdropFlowField 的丝绸色场；依赖 CoreGraphics。
 * [OUTPUT]: 提供 AnnotateBackdropRenderer.draw(_:in:rect:) 与 image(_:pixelSize:)。
 * [POS]: 背景的唯一画家。导出直接调用 draw 画进位图上下文；预览、侧栏色块、
 *        Mockup 与视频合成调用 image 拿缓存位图。两条路径执行同一段代码，像素一致。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation

nonisolated enum AnnotateBackdropRenderer {
  // ============================================================
  // MARK: - 绘制
  // ============================================================

  /// 平滑渐变层（底色 + 丝绸色场 + 光斑 + 暗角）渲染长边上限。
  /// 这些层严格低频平滑，在 1024px 上绘制后双线性放大到 3K/4K 与全分辨率逐像素绘制肉眼无异，
  /// 但导出与自动预设渲染速度提升 4–10×；颗粒层（grain）仍在目标设备像素 1:1 原分辨率叠加。
  private static let smoothBackdropMaxLongEdge: CGFloat = 1024

  /// 把规格画进 `rect`。上下文按 y 轴向上处理（位图上下文的默认方向）。
  static func draw(_ spec: BackdropSpec, in context: CGContext, rect: CGRect) {
    guard rect.width > 0, rect.height > 0 else { return }
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    context.saveGState()
    context.clip(to: rect)

    let deviceScaleX = max(abs(context.userSpaceToDeviceSpaceTransform.a), 0.0001)
    let deviceScaleY = max(abs(context.userSpaceToDeviceSpaceTransform.d), 0.0001)
    let pixelWidth = rect.width * deviceScaleX
    let pixelHeight = rect.height * deviceScaleY
    let longEdge = max(pixelWidth, pixelHeight)

    if longEdge > smoothBackdropMaxLongEdge,
       let smoothImage = renderSmoothLayers(
         spec,
         pixelWidth: pixelWidth,
         pixelHeight: pixelHeight,
         colorSpace: colorSpace
       ) {
      context.saveGState()
      context.interpolationQuality = .high
      context.draw(smoothImage, in: rect)
      context.restoreGState()
    } else {
      drawSmoothLayersDirectly(spec, in: context, rect: rect, colorSpace: colorSpace)
    }

    if spec.grain > 0 {
      drawGrain(strength: spec.grain, in: context, rect: rect)
    }
    context.restoreGState()
  }

  private static func drawSmoothLayersDirectly(
    _ spec: BackdropSpec,
    in context: CGContext,
    rect: CGRect,
    colorSpace: CGColorSpace
  ) {
    drawBase(spec, in: context, rect: rect, colorSpace: colorSpace)
    if let flow = spec.flow {
      drawFlow(flow, in: context, rect: rect)
    }
    for blob in spec.blobs {
      drawBlob(blob, in: context, rect: rect, colorSpace: colorSpace)
    }
    if spec.vignette > 0 {
      drawVignette(strength: spec.vignette, in: context, rect: rect, colorSpace: colorSpace)
    }
  }

  private static func renderSmoothLayers(
    _ spec: BackdropSpec,
    pixelWidth: CGFloat,
    pixelHeight: CGFloat,
    colorSpace: CGColorSpace
  ) -> CGImage? {
    let scale = smoothBackdropMaxLongEdge / max(pixelWidth, pixelHeight)
    let width = max(1, Int((pixelWidth * scale).rounded()))
    let height = max(1, Int((pixelHeight * scale).rounded()))
    guard let offscreen = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    drawSmoothLayersDirectly(
      spec,
      in: offscreen,
      rect: CGRect(x: 0, y: 0, width: width, height: height),
      colorSpace: colorSpace
    )
    return offscreen.makeImage()
  }

  private static func drawBase(
    _ spec: BackdropSpec,
    in context: CGContext,
    rect: CGRect,
    colorSpace: CGColorSpace
  ) {
    let colors = spec.base.map { $0.cgColor() }
    guard colors.count > 1 else {
      context.setFillColor(colors.first ?? CGColor(gray: 0, alpha: 1))
      context.fill(rect)
      return
    }
    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil) else {
      return
    }
    // 0° 从左到右，90° 从上到下。y 轴向上，所以向下是负方向。
    let radians = spec.angle * .pi / 180
    let direction = CGPoint(x: cos(radians), y: -sin(radians))
    let halfLength = (abs(rect.width * direction.x) + abs(rect.height * direction.y)) / 2
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let start = CGPoint(x: center.x - direction.x * halfLength, y: center.y - direction.y * halfLength)
    let end = CGPoint(x: center.x + direction.x * halfLength, y: center.y + direction.y * halfLength)
    context.drawLinearGradient(
      gradient,
      start: start,
      end: end,
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
  }

  /// 丝绸褶皱：低分辨率色场高质量放大铺满。色场本身已模糊过，放大不会出现锯齿。
  private static func drawFlow(_ flow: BackdropFlow, in context: CGContext, rect: CGRect) {
    let maxSide = min(AnnotateBackdropFlowField.longSide, max(32, Int(ceil(max(rect.width, rect.height)))))
    guard let field = AnnotateBackdropFlowField.image(
      flow,
      aspectRatio: rect.width / rect.height,
      maxSide: maxSide
    ) else { return }
    context.saveGState()
    context.interpolationQuality = .high
    context.draw(field, in: rect)
    context.restoreGState()
  }

  /// 透明度按 smoothstep 衰减的径向光斑，多个叠加即得网格渐变的观感。
  private static let blobFalloff: [(location: CGFloat, alpha: CGFloat)] = [
    (0, 1), (0.2, 0.84), (0.4, 0.58), (0.6, 0.31), (0.8, 0.11), (1, 0),
  ]

  private static func drawBlob(
    _ blob: BackdropBlob,
    in context: CGContext,
    rect: CGRect,
    colorSpace: CGColorSpace
  ) {
    let opacity = CGFloat(min(max(blob.opacity, 0), 1))
    guard opacity > 0, blob.radius > 0 else { return }
    let colors = blobFalloff.map { blob.color.cgColor(alpha: $0.alpha * opacity) }
    var locations = blobFalloff.map(\.location)
    guard let gradient = CGGradient(
      colorsSpace: colorSpace,
      colors: colors as CFArray,
      locations: &locations
    ) else { return }

    let center = CGPoint(x: rect.minX + rect.width * blob.x, y: rect.maxY - rect.height * blob.y)
    let radius = max(rect.width, rect.height) * blob.radius
    context.drawRadialGradient(
      gradient,
      startCenter: center,
      startRadius: 0,
      endCenter: center,
      endRadius: radius,
      options: []
    )
  }

  private static func drawVignette(
    strength: Double,
    in context: CGContext,
    rect: CGRect,
    colorSpace: CGColorSpace
  ) {
    let alpha = CGFloat(min(max(strength, 0), 1))
    let colors = [
      CGColor(gray: 0, alpha: 0),
      CGColor(gray: 0, alpha: alpha * 0.35),
      CGColor(gray: 0, alpha: alpha),
    ]
    var locations: [CGFloat] = [0.45, 0.8, 1]
    guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations) else {
      return
    }
    let center = CGPoint(x: rect.midX, y: rect.midY)
    let radius = hypot(rect.width, rect.height) / 2
    context.drawRadialGradient(
      gradient,
      startCenter: center,
      startRadius: 0,
      endCenter: center,
      endRadius: radius,
      options: [.drawsAfterEndLocation]
    )
  }

  // ============================================================
  // MARK: - 颗粒
  // ============================================================

  private static let grainTileSize = 128

  /// 固定种子的灰度噪点平铺块。种子固定，同一背景每次导出都一样。
  private static let grainTile: CGImage? = {
    let size = grainTileSize
    var pixels = [UInt8](repeating: 0, count: size * size)
    var seed: UInt32 = 0x9E37_79B9
    for index in pixels.indices {
      seed = seed &* 1_664_525 &+ 1_013_904_223
      pixels[index] = UInt8(truncatingIfNeeded: seed >> 24)
    }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
    return CGImage(
      width: size,
      height: size,
      bitsPerComponent: 8,
      bitsPerPixel: 8,
      bytesPerRow: size,
      space: CGColorSpaceCreateDeviceGray(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
      provider: provider,
      decode: nil,
      shouldInterpolate: false,
      intent: .defaultIntent
    )
  }()

  /// 以 overlay 混合叠加噪点：中灰不改变颜色，只打散色带。
  /// 平铺块按设备像素铺，Retina 导出也保持一像素一颗粒。
  private static func drawGrain(strength: Double, in context: CGContext, rect: CGRect) {
    guard let tile = grainTile else { return }
    let deviceScale = max(abs(context.userSpaceToDeviceSpaceTransform.a), 0.0001)
    let tileSide = CGFloat(grainTileSize) / deviceScale
    context.saveGState()
    context.setBlendMode(.overlay)
    context.setAlpha(CGFloat(min(max(strength, 0), 1)))
    context.interpolationQuality = .none
    context.draw(tile, in: CGRect(x: rect.minX, y: rect.minY, width: tileSide, height: tileSide), byTiling: true)
    context.restoreGState()
  }

  // ============================================================
  // MARK: - 位图缓存
  // ============================================================

  private struct CacheKey: Hashable {
    var spec: BackdropSpec
    var width: Int
    var height: Int

    var estimatedBytes: Int {
      max(width * height * 4, 1)
    }
  }

  private final class CacheBox: @unchecked Sendable {
    let lock = NSLock()
    var images: [CacheKey: CGImage] = [:]
    var order: [CacheKey] = []
    var totalBytes: Int = 0
  }

  /// 预览位图缓存总字节上限（48 MB）与条数上限（72 条），采用 LRU 淘汰避免高分画布触发系统内存压力。
  static let maxCacheBytes = 48 * 1024 * 1024
  private static let cacheLimit = 72
  private static let cache = CacheBox()

  /// 仅查内存缓存，不触发渲染。供 SwiftUI 首帧零阻塞直出使用。
  static func cachedImage(_ spec: BackdropSpec, pixelSize: CGSize) -> CGImage? {
    let width = max(1, Int(pixelSize.width.rounded()))
    let height = max(1, Int(pixelSize.height.rounded()))
    let key = CacheKey(spec: spec, width: width, height: height)

    cache.lock.lock()
    let cached = cache.images[key]
    if cached != nil, let idx = cache.order.firstIndex(of: key) {
      cache.order.remove(at: idx)
      cache.order.append(key)
    }
    cache.lock.unlock()
    return cached
  }

  /// 渲染到指定像素尺寸的位图，结果按规格与尺寸缓存（受 48 MB 字节预算与 LRU 约束）。
  static func image(_ spec: BackdropSpec, pixelSize: CGSize) -> CGImage? {
    let width = max(1, Int(pixelSize.width.rounded()))
    let height = max(1, Int(pixelSize.height.rounded()))
    let key = CacheKey(spec: spec, width: width, height: height)

    cache.lock.lock()
    if let cached = cache.images[key] {
      if let idx = cache.order.firstIndex(of: key) {
        cache.order.remove(at: idx)
        cache.order.append(key)
      }
      cache.lock.unlock()
      return cached
    }
    cache.lock.unlock()

    guard let context = CGContext(
      data: nil,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    draw(spec, in: context, rect: CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else { return nil }

    let cost = key.estimatedBytes
    // Oversized one-off export bitmaps (> 50% of budget) bypass the preview cache.
    if cost <= maxCacheBytes / 2 {
      cache.lock.lock()
      if cache.images[key] != nil, let idx = cache.order.firstIndex(of: key) {
        cache.order.remove(at: idx)
      } else {
        cache.totalBytes += cost
      }
      cache.images[key] = image
      cache.order.append(key)
      while (cache.totalBytes > maxCacheBytes || cache.order.count > cacheLimit), !cache.order.isEmpty {
        let evicted = cache.order.removeFirst()
        if cache.images.removeValue(forKey: evicted) != nil {
          cache.totalBytes = max(0, cache.totalBytes - evicted.estimatedBytes)
        }
      }
      cache.lock.unlock()
    }
    return image
  }

  /// 当前缓存估算占用字节数（供测试与内存诊断使用）。
  static var currentCacheBytes: Int {
    cache.lock.lock()
    defer { cache.lock.unlock() }
    return cache.totalBytes
  }

  /// 清除所有缓存的渲染位图（内存压力或应用长驻空闲时调用）。
  static func clearCache() {
    cache.lock.lock()
    cache.images.removeAll()
    cache.order.removeAll()
    cache.totalBytes = 0
    cache.lock.unlock()
  }

  /// 预览用尺寸：按 24pt 取整并限制最长边，避免拖动滑杆时逐帧重画。
  /// 背景是柔和渐变，轻微拉伸看不出差别。
  static func previewPixelSize(for pointSize: CGSize, scale: CGFloat, maxPixels: CGFloat = 1600) -> CGSize {
    let step: CGFloat = 24
    let width = max(step, (pointSize.width / step).rounded(.up) * step) * scale
    let height = max(step, (pointSize.height / step).rounded(.up) * step) * scale
    let shrink = min(1, maxPixels / max(width, height))
    return CGSize(width: width * shrink, height: height * shrink)
  }
}

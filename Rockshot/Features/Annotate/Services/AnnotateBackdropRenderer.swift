//
//  AnnotateBackdropRenderer.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Models/AnnotateBackdrop.swift 的 BackdropSpec；依赖 AnnotateBackdropFlowField 的丝绸色场；依赖 CoreGraphics。
 * [OUTPUT]: 提供 AnnotateBackdropRenderer.draw(_:in:rect:opaqueExclusionRect:) 与 image(_:pixelSize:)，以及预览/平滑层双 LRU 缓存管理。
 * [POS]: 背景的唯一画家。导出直接调用 draw 画进位图上下文（支持不透明截图内区 4 条边带裁切与 1024px 平滑层缓存）；
 *        预览、侧栏色块、Mockup 与视频合成调用 image 拿缓存位图。两条路径执行同一段代码，像素一致。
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
  /// 当调用方已知 `opaqueExclusionRect` 区域随后会被完全不透明截图覆盖时，仅绘制其外围 4 条矩形边带，
  /// 保持可见像素与颗粒相位完全一致，同时跳过中心 85%–95% 像素的重采样与 `.overlay` 颗粒混合。
  static func draw(
    _ spec: BackdropSpec,
    in context: CGContext,
    rect: CGRect,
    opaqueExclusionRect: CGRect? = nil
  ) {
    guard rect.width > 0, rect.height > 0 else { return }
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    context.saveGState()
    context.clip(to: rect)

    let deviceScaleX = max(abs(context.userSpaceToDeviceSpaceTransform.a), 0.0001)
    let deviceScaleY = max(abs(context.userSpaceToDeviceSpaceTransform.d), 0.0001)
    let pixelWidth = rect.width * deviceScaleX
    let pixelHeight = rect.height * deviceScaleY
    let longEdge = max(pixelWidth, pixelHeight)

    let smoothImage: CGImage? = (spec.pattern == nil && longEdge > smoothBackdropMaxLongEdge)
      ? renderSmoothLayers(
        spec,
        pixelWidth: pixelWidth,
        pixelHeight: pixelHeight,
        colorSpace: colorSpace
      )
      : nil

    let strips = outerStrips(
      of: rect,
      excluding: opaqueExclusionRect,
      deviceScaleX: deviceScaleX,
      deviceScaleY: deviceScaleY
    )
    if let strips {
      for strip in strips {
        context.saveGState()
        context.clip(to: strip)
        drawSmoothAndGrain(
          spec,
          smoothImage: smoothImage,
          in: context,
          rect: rect,
          colorSpace: colorSpace
        )
        context.restoreGState()
      }
    } else {
      drawSmoothAndGrain(
        spec,
        smoothImage: smoothImage,
        in: context,
        rect: rect,
        colorSpace: colorSpace
      )
    }

    context.restoreGState()
  }

  private static func drawSmoothAndGrain(
    _ spec: BackdropSpec,
    smoothImage: CGImage?,
    in context: CGContext,
    rect: CGRect,
    colorSpace: CGColorSpace
  ) {
    if let smoothImage {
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
  }

  /// 将 `rect` 减去严格位于其内部的 `exclusion`，拆为最多 4 条互不重叠的矩形边带。
  /// 使用 4 条独立矩形 clip（而非 even-odd 路径）让 CoreGraphics 跳过中心区域缩放与噪点合成。
  /// 排除矩形向内对齐到设备整数像素边界，避免相邻边带在半像素接缝处产生 1px 抗锯齿半透明缝。
  private static func outerStrips(
    of rect: CGRect,
    excluding exclusion: CGRect?,
    deviceScaleX: CGFloat = 1,
    deviceScaleY: CGFloat = 1
  ) -> [CGRect]? {
    guard let raw = exclusion else { return nil }
    let rawInner = raw.intersection(rect)
    guard !rawInner.isNull, !rawInner.isEmpty else { return nil }

    let scaleX = max(deviceScaleX, 0.0001)
    let scaleY = max(deviceScaleY, 0.0001)
    let snappedMinX = ceil(rawInner.minX * scaleX) / scaleX
    let snappedMaxX = floor(rawInner.maxX * scaleX) / scaleX
    let snappedMinY = ceil(rawInner.minY * scaleY) / scaleY
    let snappedMaxY = floor(rawInner.maxY * scaleY) / scaleY
    guard snappedMaxX > snappedMinX, snappedMaxY > snappedMinY else { return nil }

    let inner = CGRect(
      x: snappedMinX,
      y: snappedMinY,
      width: snappedMaxX - snappedMinX,
      height: snappedMaxY - snappedMinY
    ).intersection(rect)
    guard !inner.isNull, !inner.isEmpty,
          inner.width >= 32, inner.height >= 32,
          inner.width * inner.height >= rect.width * rect.height * 0.15 else {
      return nil
    }

    var strips: [CGRect] = []
    strips.reserveCapacity(4)
    let bottomHeight = inner.minY - rect.minY
    if bottomHeight > 0 {
      strips.append(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: bottomHeight))
    }
    let topHeight = rect.maxY - inner.maxY
    if topHeight > 0 {
      strips.append(CGRect(x: rect.minX, y: inner.maxY, width: rect.width, height: topHeight))
    }
    let leftWidth = inner.minX - rect.minX
    if leftWidth > 0 {
      strips.append(CGRect(x: rect.minX, y: inner.minY, width: leftWidth, height: inner.height))
    }
    let rightWidth = rect.maxX - inner.maxX
    if rightWidth > 0 {
      strips.append(CGRect(x: inner.maxX, y: inner.minY, width: rightWidth, height: inner.height))
    }
    return strips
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
    if let pattern = spec.pattern {
      AnnotatePatternRenderer.draw(pattern, in: context, rect: rect)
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
    let rawWidth = max(1, Int((pixelWidth * scale).rounded()))
    let rawHeight = max(1, Int((pixelHeight * scale).rounded()))
    // 将短边按 8px 量化以提高不同窗口尺寸间的缓存命中率（低频平滑渐变视觉误差 <0.4%）。
    let width: Int
    let height: Int
    if rawWidth >= rawHeight {
      width = rawWidth
      height = max(8, ((rawHeight + 4) / 8) * 8)
    } else {
      width = max(8, ((rawWidth + 4) / 8) * 8)
      height = rawHeight
    }

    let key = CacheKey(spec: spec, width: width, height: height)
    if let cached = lookupCachedImage(for: key, in: smoothCache) {
      return cached
    }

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
    guard let rendered = offscreen.makeImage() else { return nil }
    storeCachedImage(
      rendered,
      for: key,
      in: smoothCache,
      maxBytes: maxSmoothCacheBytes,
      limit: smoothCacheLimit
    )
    return rendered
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
    switch spec.gradientKind {
    case .radial:
      guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil) else {
        return
      }
      let radians = spec.angle * .pi / 180
      let focalOffset = CGPoint(
        x: cos(radians) * rect.width * 0.16,
        y: -sin(radians) * rect.height * 0.16
      )
      let startCenter = CGPoint(x: rect.midX + focalOffset.x, y: rect.midY + focalOffset.y)
      let endCenter = CGPoint(x: rect.midX, y: rect.midY)
      let endRadius = hypot(rect.width, rect.height) * 0.62
      context.drawRadialGradient(
        gradient,
        startCenter: startCenter,
        startRadius: 0,
        endCenter: endCenter,
        endRadius: endRadius,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
      )

    case .conic:
      drawConicGradient(stops: spec.base, angleDegrees: spec.angle, in: context, rect: rect, colorSpace: colorSpace)

    case .linear, .silk:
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
  }

  /// 圆锥（角向）渐变：在平滑 256px 缓冲中首尾闭合插值，再高质量放大铺满。
  private static func drawConicGradient(
    stops: [BackdropColor],
    angleDegrees: Double,
    in context: CGContext,
    rect: CGRect,
    colorSpace: CGColorSpace
  ) {
    guard stops.count >= 2 else { return }
    let aspect = max(min(rect.width / max(rect.height, 1), 3.0), 0.33)
    let side = 256
    let w = aspect >= 1 ? side : max(64, Int((Double(side) * aspect).rounded()))
    let h = aspect >= 1 ? max(64, Int((Double(side) / aspect).rounded())) : side
    var pixels = [UInt8](repeating: 255, count: w * h * 4)

    // 首尾闭环色表，避免 360° -> 0° 出现硬跳变缝。
    var ring = stops
    ring.append(stops[0])
    let segmentCount = Double(ring.count - 1)
    let angleOffset = angleDegrees * .pi / 180
    let cx = Double(w) * 0.5
    let cy = Double(h) * 0.5

    for y in 0 ..< h {
      let dy = Double(y) - cy
      for x in 0 ..< w {
        let dx = Double(x) - cx
        var theta = atan2(dy, dx) - angleOffset
        if theta < 0 { theta += .pi * 2 }
        var t = (theta / (.pi * 2)).truncatingRemainder(dividingBy: 1.0)
        if t < 0 { t += 1.0 }
        let scaled = t * segmentCount
        let idx = min(Int(scaled), ring.count - 2)
        let frac = scaled - Double(idx)
        let c = ring[idx].mixed(with: ring[idx + 1], frac)
        let off = (y * w + x) * 4
        pixels[off] = UInt8(min(max(c.red * 255, 0), 255))
        pixels[off + 1] = UInt8(min(max(c.green * 255, 0), 255))
        pixels[off + 2] = UInt8(min(max(c.blue * 255, 0), 255))
        pixels[off + 3] = 255
      }
    }

    let madeImage: CGImage? = pixels.withUnsafeMutableBytes { buf in
      guard let offscreen = CGContext(
        data: buf.baseAddress,
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: w * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else { return nil }
      return offscreen.makeImage()
    }
    guard let conicImage = madeImage else { return }
    context.saveGState()
    context.interpolationQuality = .high
    context.draw(conicImage, in: rect)
    context.restoreGState()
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

  /// 1024px 平滑渐变底图缓存总字节上限（24 MB）与条数上限（16 条），重复截图直接命中，随内存压力一并清理。
  static let maxSmoothCacheBytes = 24 * 1024 * 1024
  private static let smoothCacheLimit = 16
  private static let smoothCache = CacheBox()

  private static func lookupCachedImage(for key: CacheKey, in box: CacheBox) -> CGImage? {
    box.lock.lock()
    let cached = box.images[key]
    if cached != nil, let idx = box.order.firstIndex(of: key) {
      box.order.remove(at: idx)
      box.order.append(key)
    }
    box.lock.unlock()
    return cached
  }

  private static func storeCachedImage(
    _ image: CGImage,
    for key: CacheKey,
    in box: CacheBox,
    maxBytes: Int,
    limit: Int
  ) {
    let cost = key.estimatedBytes
    guard cost <= maxBytes / 2 else { return }
    box.lock.lock()
    if box.images[key] != nil, let idx = box.order.firstIndex(of: key) {
      box.order.remove(at: idx)
    } else {
      box.totalBytes += cost
    }
    box.images[key] = image
    box.order.append(key)
    while (box.totalBytes > maxBytes || box.order.count > limit), !box.order.isEmpty {
      let evicted = box.order.removeFirst()
      if box.images.removeValue(forKey: evicted) != nil {
        box.totalBytes = max(0, box.totalBytes - evicted.estimatedBytes)
      }
    }
    box.lock.unlock()
  }

  /// 仅查内存缓存，不触发渲染。供 SwiftUI 首帧零阻塞直出使用。
  static func cachedImage(_ spec: BackdropSpec, pixelSize: CGSize) -> CGImage? {
    let width = max(1, Int(pixelSize.width.rounded()))
    let height = max(1, Int(pixelSize.height.rounded()))
    let key = CacheKey(spec: spec, width: width, height: height)
    return lookupCachedImage(for: key, in: cache)
  }

  /// 渲染到指定像素尺寸的位图，结果按规格与尺寸缓存（受 48 MB 字节预算与 LRU 约束）。
  static func image(_ spec: BackdropSpec, pixelSize: CGSize) -> CGImage? {
    let width = max(1, Int(pixelSize.width.rounded()))
    let height = max(1, Int(pixelSize.height.rounded()))
    let key = CacheKey(spec: spec, width: width, height: height)

    if let cached = lookupCachedImage(for: key, in: cache) {
      return cached
    }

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

    storeCachedImage(image, for: key, in: cache, maxBytes: maxCacheBytes, limit: cacheLimit)
    return image
  }

  /// 当前预览缓存估算占用字节数（供测试与内存诊断使用）。
  static var currentCacheBytes: Int {
    cache.lock.lock()
    defer { cache.lock.unlock() }
    return cache.totalBytes
  }

  /// 当前 1024px 平滑层缓存估算占用字节数（供测试与内存诊断使用）。
  static var currentSmoothCacheBytes: Int {
    smoothCache.lock.lock()
    defer { smoothCache.lock.unlock() }
    return smoothCache.totalBytes
  }

  /// 清除所有缓存的渲染位图（内存压力或应用长驻空闲时调用）。
  static func clearCache() {
    cache.lock.lock()
    cache.images.removeAll()
    cache.order.removeAll()
    cache.totalBytes = 0
    cache.lock.unlock()

    smoothCache.lock.lock()
    smoothCache.images.removeAll()
    smoothCache.order.removeAll()
    smoothCache.totalBytes = 0
    smoothCache.lock.unlock()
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

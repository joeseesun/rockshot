//
//  AnnotateExporter.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Accelerate (vImage)、AppKit、ImageIO、SwiftUI、UniformTypeIdentifiers，以及 AnnotateState、AnnotateBackdropRenderer、AnnotateContentBalancer、AnnotateCanvasFrameRenderer、ClipboardHelper 与 SoundManager。
 * [OUTPUT]: 提供 AnnotateExporter（最终图像渲染、画布背景合成、无 Metal vImage 壁纸模糊缓存、保存、复制到剪贴板与系统分享）。
 * [POS]: Annotate/Services 的唯一导出渲染管线，预览与导出共用同一套 CoreGraphics 绘制顺序。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Accelerate
import AppKit
import CoreText
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Handles exporting annotated images
@MainActor
final class AnnotateExporter {

  static func saveAs(state: AnnotateState, closeWindow: Bool = true) {
    DiagnosticLogger.shared.log(.info, .annotate, "Save As dialog opened")
    guard state.hasImage else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = ImageFormatOption.savePanelContentTypes + [.pdf]
    panel.nameFieldStringValue = generateFileName(from: state.sourceURL, isCombine: state.isCombineMode)
    panel.canCreateDirectories = true

    if panel.runModal() == .OK, let url = panel.url {
      if url.pathExtension.lowercased() == "pdf" {
        exportAsSearchablePDF(state: state, to: url, closeWindow: closeWindow)
        return
      }
      guard confirmTransparencyLossIfNeeded(state: state, targetURL: url) else { return }
      let didSave = save(state: state, to: url)
      if didSave && closeWindow {
        NSApp.keyWindow?.close()
      }
    }
  }

  /// Exports the annotated image as a PDF while stripping any OCR text overlapping `.blur` items.
  private static func exportAsSearchablePDF(state: AnnotateState, to url: URL, closeWindow: Bool) {
    guard let image = renderFinalImage(state: state),
          let cgImage = bestCGImage(from: image),
          let sourceImage = state.sourceImage else {
      return
    }

    let sourceSize = sourceImage.size
    let renderedWidth = CGFloat(cgImage.width)
    let renderedHeight = CGFloat(cgImage.height)
    let scaleX = sourceSize.width > 0 ? renderedWidth / sourceSize.width : 1.0
    let scaleY = sourceSize.height > 0 ? renderedHeight / sourceSize.height : 1.0

    // Convert bottom-left annotation bounds into top-left pixel rects.
    let redactedPixelRects: [CGRect] = state.annotations.compactMap { item in
      guard case .blur = item.type else { return nil }
      let b = item.bounds.standardized
      guard b.width > 0, b.height > 0 else { return nil }
      return CGRect(
        x: b.minX * scaleX,
        y: (sourceSize.height - b.maxY) * scaleY,
        width: b.width * scaleX,
        height: b.height * scaleY
      )
    }

    Task { @MainActor in
      var lines: [SearchablePDFTextLine] = []
      let req = OCRRequest(
        image: cgImage,
        preferredLanguageIdentifier: AppLanguageManager.shared.activeOCRLanguageIdentifier,
        contentType: .denseDocument
      )
      if let result = try? await OCRService.shared.recognizeLayout(req) {
        lines = SearchablePDFExporter.textLines(
          from: result,
          imageWidth: cgImage.width,
          imageHeight: cgImage.height
        )
      }
      let page = SearchablePDFPageInput(
        image: cgImage,
        textLines: lines,
        redactedPixelRects: redactedPixelRects
      )
      do {
        try await Task.detached(priority: .userInitiated) {
          try SearchablePDFExporter.export(
            pages: [page],
            to: url,
            pageSize: .picture,
            searchableText: true
          )
        }.value
        SoundManager.playSave()
        AppToastManager.shared.show(
          message: AreaSelectionStyleOption.prefersChinese ? "已导出安全可搜索 PDF" : "Exported searchable PDF",
          style: .success,
          duration: 1.8,
          variant: .compact
        )
        if closeWindow {
          NSApp.keyWindow?.close()
        }
      } catch {
        SoundManager.play("Basso")
        DiagnosticLogger.shared.logError(.annotate, error, "Searchable PDF export failed")
      }
    }
  }

  /// Save annotated image to original file location (overwrite)
  @discardableResult
  static func saveToOriginal(state: AnnotateState) -> Bool {
    guard let sourceURL = state.sourceURL else { return false }
    guard confirmTransparencyLossIfNeeded(state: state, targetURL: sourceURL) else { return false }
    DiagnosticLogger.shared.log(.info, .annotate, "Save to original", context: ["file": sourceURL.lastPathComponent])
    return save(state: state, to: sourceURL)
  }

  @discardableResult
  static func save(state: AnnotateState, to url: URL) -> Bool {
    DiagnosticLogger.shared.log(.info, .annotate, "Save started", context: [
      "file": url.lastPathComponent,
      "format": url.pathExtension,
      "annotations": "\(state.annotations.count)"
    ])
    guard let image = renderFinalImage(state: state) else {
      DiagnosticLogger.shared.log(.error, .annotate, "Save failed: render returned nil")
      return false
    }

    guard let data = imageData(from: image, for: url.pathExtension) else { return false }

    do {
      try SandboxFileAccessManager.shared.withScopedAccess(to: url.deletingLastPathComponent()) {
        try data.write(to: url, options: .atomic)
      }
      CaptureHistoryStore.shared.markFileChanged(at: url)
      SoundManager.playSave()
      return true
    } catch {
      SoundManager.play("Basso")
      DiagnosticLogger.shared.logError(.annotate, error, "Save failed")
      return false
    }
  }

  /// Write a pre-rendered image to the source URL (for background save after instant close)
  @MainActor
  @discardableResult
  static func saveToFile(image: NSImage?, state: AnnotateState) -> Bool {
    guard let image = image, let sourceURL = state.sourceURL else { return false }
    DiagnosticLogger.shared.log(.info, .annotate, "Background save", context: ["file": sourceURL.lastPathComponent])

    guard let data = imageData(from: image, for: sourceURL.pathExtension) else { return false }

    do {
      try SandboxFileAccessManager.shared.withScopedAccess(to: sourceURL.deletingLastPathComponent()) {
        try data.write(to: sourceURL, options: .atomic)
      }
      CaptureHistoryStore.shared.markFileChanged(at: sourceURL)
      return true
    } catch {
      DiagnosticLogger.shared.logError(.annotate, error, "Background save failed")
      return false
    }
  }

  /// Off-main variant of `saveToFile`: the full-res encode runs on the calling (background)
  /// queue — it is the most expensive step — while only the sandbox-scoped write and
  /// history bookkeeping hop to main (both main-bound APIs, ~ms).
  nonisolated static func saveToFileOffMain(image: NSImage, sourceURL: URL) async -> Bool {
    DiagnosticLogger.shared.log(.info, .annotate, "Background save", context: ["file": sourceURL.lastPathComponent])

    guard let data = imageData(from: image, for: sourceURL.pathExtension) else { return false }

    do {
      try await MainActor.run {
        try SandboxFileAccessManager.shared.withScopedAccess(to: sourceURL.deletingLastPathComponent()) {
          try data.write(to: sourceURL, options: .atomic)
        }
        CaptureHistoryStore.shared.markFileChanged(at: sourceURL)
      }
      return true
    } catch {
      DiagnosticLogger.shared.logError(.annotate, error, "Background save failed")
      return false
    }
  }

  static func copyToClipboard(state: AnnotateState) {
    DiagnosticLogger.shared.log(.info, .annotate, "Copy to clipboard", context: ["annotations": "\(state.annotations.count)"])
    guard let image = renderFinalImage(state: state) else {
      DiagnosticLogger.shared.log(.error, .annotate, "Copy failed: render returned nil")
      return
    }

    ClipboardHelper.copyImage(image)
    SoundManager.playCopy()
  }

  static func share(state: AnnotateState, from view: NSView) {
    DiagnosticLogger.shared.log(.info, .annotate, "Share started")
    guard let image = renderFinalImage(state: state) else {
      DiagnosticLogger.shared.log(.error, .annotate, "Share failed: render returned nil")
      return
    }

    let picker = NSSharingServicePicker(items: [image])
    picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
  }


  // MARK: - Private

  private static func generateFileName(from url: URL?, isCombine: Bool = false) -> String {
    if isCombine {
      let formatter = DateFormatter()
      formatter.dateFormat = "yyyyMMdd-HHmmss"
      return "combined-\(formatter.string(from: Date())).png"
    }
    guard let url = url else { return L10n.AnnotateUI.defaultAnnotatedFileName }
    let baseName = url.deletingPathExtension().lastPathComponent
    return "\(baseName)_annotated"
  }

  /// JPEG does not support alpha. Confirm before flattening a cutout result.
  static func confirmTransparencyLossIfNeeded(state: AnnotateState, targetURL: URL) -> Bool {
    guard state.isCutoutApplied else { return true }

    let ext = targetURL.pathExtension.lowercased()
    guard ext == "jpg" || ext == "jpeg" else { return true }

    let alert = NSAlert()
    alert.messageText = L10n.AnnotateUI.jpegRemovesTransparencyTitle
    alert.informativeText = L10n.AnnotateUI.jpegRemovesTransparencyMessage
    alert.alertStyle = .warning
    alert.addButton(withTitle: L10n.AnnotateUI.saveAsJPEG)
    alert.addButton(withTitle: L10n.Common.cancel)
    return alert.runModal() == .alertFirstButtonReturn
  }

  /// Determine the pixel-to-point scale factor from the source image.
  /// Falls back to 1.0 when bitmap metadata is unavailable.
  nonisolated private static func sourceImageScale(_ sourceImage: NSImage) -> CGFloat {
    let pointWidth = sourceImage.size.width
    let pointHeight = sourceImage.size.height
    guard pointWidth > 0, pointHeight > 0 else { return 1.0 }

    if let rep = bestBitmapRepresentation(in: sourceImage) {
      let pixelWidth = CGFloat(rep.pixelsWide)
      let pixelHeight = CGFloat(rep.pixelsHigh)
      if pixelWidth > 0 && pixelHeight > 0 {
        let widthScale = pixelWidth / pointWidth
        let heightScale = pixelHeight / pointHeight
        return max(widthScale, heightScale, 1.0)
      }
    }

    if let cgImage = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
      let widthScale = CGFloat(cgImage.width) / pointWidth
      let heightScale = CGFloat(cgImage.height) / pointHeight
      return max(widthScale, heightScale, 1.0)
    }

    return 1.0
  }

  nonisolated private static func bestBitmapRepresentation(in image: NSImage) -> NSBitmapImageRep? {
    image.representations
      .compactMap { $0 as? NSBitmapImageRep }
      .max { lhs, rhs in
        lhs.pixelsWide * lhs.pixelsHigh < rhs.pixelsWide * rhs.pixelsHigh
      }
  }

  nonisolated static func bestCGImage(from image: NSImage) -> CGImage? {
    if let cgImage = bestBitmapRepresentation(in: image)?.cgImage {
      return cgImage
    }
    return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
  }

  /// Convert NSImage to Data for any supported format (PNG, JPEG, WebP, HEIC, AVIF).
  /// Unknown extensions fall back to PNG; HEIC/AVIF on a Mac without that encoder return nil.
  nonisolated static func imageData(from image: NSImage, for fileExtension: String) -> Data? {
    guard let cgImage = bestCGImage(from: image) else {
      return nil
    }

    let scale = sourceImageScale(image)
    let ext = fileExtension.lowercased()

    // WebP: use WebPEncoder (cwebp CLI) since ImageIO doesn't support WebP encoding
    if ext == "webp" {
      return WebPEncoderService.encode(cgImage)
    }

    // PNG/JPEG/HEIC/AVIF: use CGImageDestination
    let utType: CFString
    if let type = ImageEncoderSupport.typeIdentifier(forExtension: ext) {
      guard ImageEncoderSupport.canEncode(typeIdentifier: type) else {
        // e.g. saving an opened .avif on a macOS without the AVIF encoder: fail the
        // save rather than write PNG bytes under an .avif name.
        DiagnosticLogger.shared.log(.error, .export, "No image encoder for .\(ext)")
        return nil
      }
      utType = type as CFString
    } else {
      // Legacy behavior for other opened types (TIFF/GIF/BMP): write PNG data.
      utType = ImageEncoderSupport.pngType as CFString
    }

    let properties = imageDestinationProperties(for: ext, scaleFactor: scale)
    if utType as String == ImageEncoderSupport.pngType {
      return ImageEncoderSupport.encodePNG(cgImage, properties: properties)
    }

    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, utType, 1, nil) else {
      return nil
    }
    // JPEG has no alpha: rounded backdrop corners would turn black. Lay them on white.
    let encodedImage = (ext == "jpg" || ext == "jpeg") ? ImageEncoderSupport.flattenedOnWhite(cgImage) : cgImage
    CGImageDestinationAddImage(destination, encodedImage, properties)
    guard CGImageDestinationFinalize(destination) else {
      return nil
    }
    return data as Data
  }

  nonisolated private static func imageDestinationProperties(
    for fileExtension: String,
    scaleFactor: CGFloat
  ) -> CFDictionary? {
    let resolvedScale = max(Double(scaleFactor), 1.0)
    let dpi = resolvedScale * 72.0
    var properties: [CFString: Any] = [
      kCGImagePropertyDPIWidth: dpi,
      kCGImagePropertyDPIHeight: dpi
    ]

    switch fileExtension {
    case "png":
      let pixelsPerMeter = Int((dpi / 0.0254).rounded())
      properties[kCGImagePropertyPNGDictionary] = [
        kCGImagePropertyPNGXPixelsPerMeter: pixelsPerMeter,
        kCGImagePropertyPNGYPixelsPerMeter: pixelsPerMeter
      ] as CFDictionary
    case "jpg", "jpeg", "heic", "heif", "avif":
      properties[kCGImageDestinationLossyCompressionQuality] = ImageEncoderSupport.configuredLossyQuality()
    default:
      break
    }

    return properties as CFDictionary
  }

  /// Generate unique copy URL from original file path
  static func generateCopyURL(from originalURL: URL) -> URL {
    let directory = originalURL.deletingLastPathComponent()
    let baseName = originalURL.deletingPathExtension().lastPathComponent
    let ext = originalURL.pathExtension

    var copyNumber = 1
    var newURL = directory.appendingPathComponent("\(baseName)_copy.\(ext)")

    while FileManager.default.fileExists(atPath: newURL.path) {
      copyNumber += 1
      newURL = directory.appendingPathComponent("\(baseName)_copy\(copyNumber).\(ext)")
    }

    return newURL
  }

  nonisolated static func imageData(
    from cgImage: CGImage,
    scale: CGFloat,
    for fileExtension: String
  ) -> Data? {
    let ext = fileExtension.lowercased()
    let utType: CFString
    if let type = ImageEncoderSupport.typeIdentifier(forExtension: ext) {
      guard ImageEncoderSupport.canEncode(typeIdentifier: type) else {
        DiagnosticLogger.shared.log(.error, .export, "No image encoder for .\(ext)")
        return nil
      }
      utType = type as CFString
    } else {
      utType = ImageEncoderSupport.pngType as CFString
    }

    let properties = imageDestinationProperties(for: ext, scaleFactor: scale)
    if utType as String == ImageEncoderSupport.pngType {
      return ImageEncoderSupport.encodePNG(cgImage, properties: properties)
    }

    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, utType, 1, nil) else {
      return nil
    }
    let encodedImage = (ext == "jpg" || ext == "jpeg") ? ImageEncoderSupport.flattenedOnWhite(cgImage) : cgImage
    CGImageDestinationAddImage(destination, encodedImage, properties)
    guard CGImageDestinationFinalize(destination) else {
      return nil
    }
    return data as Data
  }

  /// Off-main pure-CoreGraphics canvas effects renderer (`nonisolated`) used by background
  /// auto-preset baking to avoid blocking `@MainActor` or touching AppKit `NSGraphicsContext`.
  nonisolated static func renderCanvasEffectsCGImage(
    sourceCGImage: CGImage,
    logicalSize: CGSize,
    scale: CGFloat,
    effects: AnnotationCanvasEffects,
    resolvedWallpaper: CGImage? = nil
  ) -> (image: CGImage, logicalSize: CGSize, scale: CGFloat)? {
    let startedAt = CFAbsoluteTimeGetCurrent()
    var outputSizeDescription = "nil"
    defer {
      let durationMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1_000)
      DiagnosticLogger.shared.log(.debug, .annotate, "Render canvas effects completed", context: [
        "background": "\(effects.backgroundStyle)",
        "outputSize": outputSizeDescription,
        "durationMs": "\(durationMs)"
      ])
    }

    let resolvedScale = max(scale, 1)
    let hasBackdrop = effects.backgroundStyle != .none
    let balance: AnnotateBalanceLayout? = ((effects.autoBalance || effects.inset > 0) && hasBackdrop)
      ? AnnotateContentBalancer.layout(
        for: sourceCGImage,
        region: CGRect(origin: .zero, size: logicalSize),
        imagePointSize: logicalSize,
        balances: effects.autoBalance,
        inset: effects.inset
      )
      : nil
    let effectiveBounds = balance?.canvasRect ?? CGRect(origin: .zero, size: logicalSize)
    let padding = hasBackdrop ? effects.padding : 0
    let alignmentSpace: CGFloat = effects.imageAlignment != .center ? 40 : 0
    let frameStyle: CanvasFrameStyle = (hasBackdrop || effects.frameStyle.hasWindowChrome) ? effects.frameStyle : .none
    let frameOutsets = frameStyle.hasWindowChrome ? frameStyle.outsets(for: effectiveBounds.size) : .zero
    let framedSize = CGSize(
      width: effectiveBounds.width + frameOutsets.horizontal,
      height: effectiveBounds.height + frameOutsets.vertical
    )
    let backdropSpec = resolvedBackdropSpec(
      for: effects.backgroundStyle,
      sourceCGImage: sourceCGImage
    )
    let resolvedFill = effects.insetColor ?? balance?.fill
    let shadowColor = resolvedShadowColor(
      for: effects.backgroundStyle,
      backdropSpec: backdropSpec,
      usesAmbientShadow: effects.usesAmbientShadow
    )

    let totalSize: NSSize = effects.aspectRatio.canvasSize(
      for: framedSize,
      padding: padding,
      alignmentSpace: alignmentSpace,
      orientation: effects.aspectRatioOrientation
    )
    outputSizeDescription = "\(Int(totalSize.width))x\(Int(totalSize.height))"

    let pixelWidth = max(1, Int(ceil(totalSize.width * resolvedScale)))
    let pixelHeight = max(1, Int(ceil(totalSize.height * resolvedScale)))
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    guard let context = CGContext(
      data: nil,
      width: pixelWidth,
      height: pixelHeight,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    context.scaleBy(
      x: CGFloat(pixelWidth) / max(totalSize.width, 1),
      y: CGFloat(pixelHeight) / max(totalSize.height, 1)
    )

    if hasBackdrop {
      AnnotateOuterCorner.clip(
        context,
        size: totalSize,
        radius: AnnotateOuterCorner.resolved(
          manual: effects.outerCornerRadius,
          innerRadius: effects.cornerRadius,
          padding: padding
        )
      )
    }

    let fullRect = CGRect(origin: .zero, size: totalSize)
    let framedOrigin = destinationOrigin(
      imageSize: framedSize,
      totalSize: totalSize,
      alignment: effects.imageAlignment
    )
    let destOrigin = CGPoint(
      x: framedOrigin.x + frameOutsets.leading,
      y: framedOrigin.y + frameOutsets.bottom
    )
    let imageRect = CGRect(origin: destOrigin, size: effectiveBounds.size)

    switch effects.backgroundStyle {
    case .none:
      break
    case .gradient(let preset):
      let exclusion = backdropOpaqueExclusionRect(
        imageRect: imageRect,
        effectiveBounds: effectiveBounds,
        sourceLogicalSize: logicalSize,
        sourceCGImage: sourceCGImage,
        cornerRadius: effects.cornerRadius,
        fill: resolvedFill,
        isCombineMode: false
      )
      AnnotateBackdropRenderer.draw(
        backdropSpec ?? preset.spec,
        in: context,
        rect: fullRect,
        opaqueExclusionRect: exclusion
      )
    case .customGradient(let recipe):
      let exclusion = backdropOpaqueExclusionRect(
        imageRect: imageRect,
        effectiveBounds: effectiveBounds,
        sourceLogicalSize: logicalSize,
        sourceCGImage: sourceCGImage,
        cornerRadius: effects.cornerRadius,
        fill: resolvedFill,
        isCombineMode: false
      )
      AnnotateBackdropRenderer.draw(
        backdropSpec ?? recipe.backdropSpec,
        in: context,
        rect: fullRect,
        opaqueExclusionRect: exclusion
      )
    case .pattern(let pattern):
      let exclusion = backdropOpaqueExclusionRect(
        imageRect: imageRect,
        effectiveBounds: effectiveBounds,
        sourceLogicalSize: logicalSize,
        sourceCGImage: sourceCGImage,
        cornerRadius: effects.cornerRadius,
        fill: resolvedFill,
        isCombineMode: false
      )
      AnnotateBackdropRenderer.draw(
        backdropSpec ?? pattern.backdropSpec,
        in: context,
        rect: fullRect,
        opaqueExclusionRect: exclusion
      )
    case .solidColor(let color):
      context.setFillColor(NSColor(color).cgColor)
      context.fill(fullRect)
      if effects.isBlurredBackgroundEnabled {
        drawBlurredBackgroundTint(effect: effects.blurredBackgroundEffect, in: context, rect: fullRect)
      }
    case .wallpaper(let url):
      if url.scheme == "preset",
         let presetName = url.host,
         let preset = WallpaperPreset(rawValue: presetName) {
        drawLinearGradient(colors: preset.colors, in: context, size: totalSize)
      } else if let resolvedWallpaper {
        drawWallpaperCGImage(
          resolvedWallpaper,
          in: context,
          rect: fullRect,
          contentMode: effects.wallpaperAdjustments.contentMode,
          dimOpacity: effects.wallpaperAdjustments.dimOpacity
        )
        if effects.isBlurredBackgroundEnabled && effects.wallpaperAdjustments.customBlurRadius == nil {
          drawBlurredBackgroundTint(effect: effects.blurredBackgroundEffect, in: context, rect: fullRect)
        }
      }
    case .blurred:
      if let resolvedWallpaper {
        drawWallpaperCGImage(
          resolvedWallpaper,
          in: context,
          rect: fullRect,
          contentMode: effects.wallpaperAdjustments.contentMode,
          dimOpacity: effects.wallpaperAdjustments.dimOpacity
        )
        if effects.wallpaperAdjustments.customBlurRadius == nil {
          drawBlurredBackgroundTint(effect: effects.blurredBackgroundEffect, in: context, rect: fullRect)
        }
      }
    }

    if hasBackdrop, effects.lightingStyle != .none {
      AnnotateLightingOverlayRenderer.draw(
        effects.lightingStyle,
        intensity: effects.lightingIntensity,
        in: context,
        rect: fullRect
      )
    }

    drawScreenshotPlate(
      imageRect: imageRect,
      canvasRect: fullRect,
      cornerRadius: effects.cornerRadius,
      shadowIntensity: hasBackdrop ? effects.shadowIntensity : 0,
      shadowColor: shadowColor,
      fill: resolvedFill,
      frameStyle: frameStyle,
      frameTitle: effects.frameTitle,
      in: context
    ) {
      let sourceImageBounds = CGRect(origin: .zero, size: logicalSize)
      let visibleSourceBounds = effectiveBounds.intersection(sourceImageBounds)
      guard !visibleSourceBounds.isNull, !visibleSourceBounds.isEmpty else { return }
      let drawRect = CGRect(
        x: destOrigin.x + visibleSourceBounds.minX - effectiveBounds.minX,
        y: destOrigin.y + visibleSourceBounds.minY - effectiveBounds.minY,
        width: visibleSourceBounds.width,
        height: visibleSourceBounds.height
      )
      let innerRadius = balance.map {
        AnnotateContentBalancer.innerCornerRadius(
          outerCornerRadius: effects.cornerRadius,
          inset: effects.inset,
          hasSolidEdges: $0.hasSolidEdges,
          imageSize: drawRect.size
        )
      } ?? 0
      context.saveGState()
      if innerRadius > 0 {
        context.addPath(CGPath(roundedRect: drawRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil))
        context.clip()
      }
      if let pixelRect = sourcePixelCropRect(
        for: visibleSourceBounds,
        imageSize: logicalSize,
        pixelSize: CGSize(width: sourceCGImage.width, height: sourceCGImage.height)
      ), let cropped = sourceCGImage.cropping(to: pixelRect) {
        context.draw(cropped, in: drawRect)
      } else {
        context.draw(sourceCGImage, in: drawRect)
      }
      context.restoreGState()
    }

    if hasBackdrop, effects.lightingStyle != .none {
      AnnotateLightingOverlayRenderer.draw(
        effects.lightingStyle,
        intensity: effects.lightingIntensity * 0.24,
        in: context,
        rect: fullRect
      )
    }

    if hasBackdrop, !effects.canvasWatermark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      drawCanvasWatermark(
        effects.canvasWatermark,
        in: context,
        canvasRect: fullRect,
        plateRect: frameStyle.windowRect(for: imageRect),
        isDarkBackdrop: isDarkBackdrop(effects.backgroundStyle, backdropSpec: backdropSpec)
      )
    }

    guard let outputCGImage = context.makeImage() else { return nil }
    return (outputCGImage, totalSize, resolvedScale)
  }

  static func renderCanvasEffects(
    sourceImage: NSImage,
    effects: AnnotationCanvasEffects
  ) -> NSImage? {
    let startedAt = CFAbsoluteTimeGetCurrent()
    var outputSizeDescription = "nil"
    defer {
      let durationMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1_000)
      DiagnosticLogger.shared.log(.debug, .annotate, "Render canvas effects completed", context: [
        "background": "\(effects.backgroundStyle)",
        "outputSize": outputSizeDescription,
        "durationMs": "\(durationMs)"
      ])
    }

    let hasBackdrop = effects.backgroundStyle != .none
    let sourceCGImage = bestCGImage(from: sourceImage)
    // Same balance the editor applies, so an auto-applied preset matches a manual one.
    let balance: AnnotateBalanceLayout? = ((effects.autoBalance || effects.inset > 0) && hasBackdrop)
      ? sourceCGImage.flatMap {
        AnnotateContentBalancer.layout(
          for: $0,
          region: CGRect(origin: .zero, size: sourceImage.size),
          imagePointSize: sourceImage.size,
          balances: effects.autoBalance,
          inset: effects.inset
        )
      }
      : nil
    let effectiveBounds = balance?.canvasRect ?? CGRect(origin: .zero, size: sourceImage.size)
    let padding = hasBackdrop ? effects.padding : 0
    let alignmentSpace: CGFloat = effects.imageAlignment != .center ? 40 : 0
    let frameStyle: CanvasFrameStyle = (hasBackdrop || effects.frameStyle.hasWindowChrome) ? effects.frameStyle : .none
    let frameOutsets = frameStyle.hasWindowChrome ? frameStyle.outsets(for: effectiveBounds.size) : .zero
    let framedSize = CGSize(
      width: effectiveBounds.width + frameOutsets.horizontal,
      height: effectiveBounds.height + frameOutsets.vertical
    )
    let backdropSpec = resolvedBackdropSpec(
      for: effects.backgroundStyle,
      sourceCGImage: sourceCGImage
    )
    let resolvedFill = effects.insetColor ?? balance?.fill
    let shadowColor = resolvedShadowColor(
      for: effects.backgroundStyle,
      backdropSpec: backdropSpec,
      usesAmbientShadow: effects.usesAmbientShadow
    )

    let totalSize: NSSize = effects.aspectRatio.canvasSize(
      for: framedSize,
      padding: padding,
      alignmentSpace: alignmentSpace,
      orientation: effects.aspectRatioOrientation
    )
    outputSizeDescription = "\(Int(totalSize.width))x\(Int(totalSize.height))"

    let scale = sourceImageScale(sourceImage)
    let pixelWidth = max(1, Int(ceil(totalSize.width * scale)))
    let pixelHeight = max(1, Int(ceil(totalSize.height * scale)))

    guard let bitmapRep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: pixelWidth,
      pixelsHigh: pixelHeight,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ) else { return nil }
    bitmapRep.size = totalSize

    guard let graphicsContext = NSGraphicsContext(bitmapImageRep: bitmapRep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = graphicsContext

    let context = graphicsContext.cgContext
    if hasBackdrop {
      AnnotateOuterCorner.clip(
        context,
        size: totalSize,
        radius: AnnotateOuterCorner.resolved(
          manual: effects.outerCornerRadius,
          innerRadius: effects.cornerRadius,
          padding: padding
        )
      )
    }
    let framedOrigin = destinationOrigin(
      imageSize: framedSize,
      totalSize: totalSize,
      alignment: effects.imageAlignment
    )
    let destinationOrigin = CGPoint(
      x: framedOrigin.x + frameOutsets.leading,
      y: framedOrigin.y + frameOutsets.bottom
    )
    let imageRect = CGRect(origin: destinationOrigin, size: effectiveBounds.size)
    let opaqueExclusion: CGRect?
    if effects.backgroundStyle.usesProceduralBackdropRenderer {
      opaqueExclusion = backdropOpaqueExclusionRect(
        imageRect: imageRect,
        effectiveBounds: effectiveBounds,
        sourceLogicalSize: sourceImage.size,
        sourceCGImage: sourceCGImage,
        cornerRadius: effects.cornerRadius,
        fill: resolvedFill,
        isCombineMode: false
      )
    } else {
      opaqueExclusion = nil
    }
    drawBackground(
      effects: effects,
      backdropSpec: backdropSpec,
      in: context,
      size: totalSize,
      opaqueExclusionRect: opaqueExclusion
    )

    let fullCanvasRect = CGRect(origin: .zero, size: totalSize)
    if hasBackdrop, effects.lightingStyle != .none {
      AnnotateLightingOverlayRenderer.draw(
        effects.lightingStyle,
        intensity: effects.lightingIntensity,
        in: context,
        rect: fullCanvasRect
      )
    }

    drawScreenshotPlate(
      imageRect: imageRect,
      canvasRect: fullCanvasRect,
      cornerRadius: effects.cornerRadius,
      shadowIntensity: hasBackdrop ? effects.shadowIntensity : 0,
      shadowColor: shadowColor,
      fill: resolvedFill,
      frameStyle: frameStyle,
      frameTitle: effects.frameTitle,
      in: context
    ) {
      let innerRadius = balance.map {
        AnnotateContentBalancer.innerCornerRadius(
          outerCornerRadius: effects.cornerRadius,
          inset: effects.inset,
          hasSolidEdges: $0.hasSolidEdges,
          imageSize: sourceImage.size
        )
      } ?? 0
      drawSourceImage(
        sourceImage,
        effectiveBounds: effectiveBounds,
        destinationOrigin: destinationOrigin,
        innerCornerRadius: innerRadius,
        in: context
      )
    }

    if hasBackdrop, effects.lightingStyle != .none {
      AnnotateLightingOverlayRenderer.draw(
        effects.lightingStyle,
        intensity: effects.lightingIntensity * 0.24,
        in: context,
        rect: fullCanvasRect
      )
    }

    if hasBackdrop, !effects.canvasWatermark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      drawCanvasWatermark(
        effects.canvasWatermark,
        in: context,
        canvasRect: fullCanvasRect,
        plateRect: frameStyle.windowRect(for: imageRect),
        isDarkBackdrop: isDarkBackdrop(effects.backgroundStyle, backdropSpec: backdropSpec)
      )
    }

    let image = NSImage(size: totalSize)
    image.addRepresentation(bitmapRep)
    return image
  }

  /// Main-actor render entry point (Save As / Copy / Share). Freezes state into a
  /// snapshot first so every render path shares one implementation.
  static func renderFinalImage(state: AnnotateState) -> NSImage? {
    guard let snapshot = state.makeRenderSnapshot() else { return nil }
    if snapshot.editorMode == .mockup {
      DiagnosticLogger.shared.log(.debug, .annotate, "Rendering mockup image")
      guard let flatImage = renderMockupFlatImage(snapshot: snapshot) else { return nil }
      return compositeMockupImage(flatImage: flatImage, snapshot: snapshot)
    }
    return renderFlatFinalImage(snapshot: snapshot)
  }

  /// Off-main render entry point for the save-and-close background path.
  /// Mockup mode renders the flat image off-main, then composites 3D transforms on main
  /// (SwiftUI `ImageRenderer` is a main-only API).
  nonisolated static func renderFinalImage(snapshot: AnnotateRenderSnapshot) async -> NSImage? {
    if snapshot.editorMode == .mockup {
      DiagnosticLogger.shared.log(.debug, .annotate, "Rendering mockup image")
      guard let flatImage = renderMockupFlatImage(snapshot: snapshot) else { return nil }
      return await compositeMockupImage(flatImage: flatImage, snapshot: snapshot)
    }
    return renderFlatFinalImage(snapshot: snapshot)
  }

  /// Flat render pipeline (no mockup transforms). Pure CoreGraphics/AppKit drawing into a
  /// private bitmap context — safe on any queue, reads only the frozen snapshot.
  nonisolated static func renderFlatFinalImage(snapshot: AnnotateRenderSnapshot) -> NSImage? {
    let startedAt = CFAbsoluteTimeGetCurrent()
    let embeddedLayerCount = snapshot.annotations.reduce(into: 0) { count, annotation in
      if case .embeddedImage = annotation.type {
        count += 1
      }
    }
    var outputSizeDescription = "nil"
    defer {
      let durationMs = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1_000)
      DiagnosticLogger.shared.log(.debug, .annotate, "Render final image completed", context: [
        "mode": snapshot.editorMode.rawValue,
        "annotations": "\(snapshot.annotations.count)",
        "embeddedLayers": "\(embeddedLayerCount)",
        "outputSize": outputSizeDescription,
        "durationMs": "\(durationMs)"
      ])
    }

    let sourceImage = snapshot.sourceImage

    DiagnosticLogger.shared.log(.debug, .annotate, "Rendering final image", context: [
      "annotations": "\(snapshot.annotations.count)",
      "hasCrop": "\(snapshot.cropRect != nil)",
      "background": "\(snapshot.backgroundStyle)"
    ])

    // Determine effective bounds (crop or full image)
    let effectiveBounds: CGRect
    if snapshot.isCombineMode {
      effectiveBounds = snapshot.effectiveContentBounds
    } else if let cropRect = snapshot.cropRect {
      effectiveBounds = cropRect
    } else {
      effectiveBounds = CGRect(origin: .zero, size: sourceImage.size)
    }

    let hasBackdrop = snapshot.backgroundStyle != .none
    let activeFrameStyle: CanvasFrameStyle = (hasBackdrop || snapshot.frameStyle.hasWindowChrome) && !snapshot.isCombineMode
      ? snapshot.frameStyle
      : .none
    let frameOutsets = activeFrameStyle.hasWindowChrome ? activeFrameStyle.outsets(for: effectiveBounds.size) : .zero
    let framedSize = CGSize(
      width: effectiveBounds.width + frameOutsets.horizontal,
      height: effectiveBounds.height + frameOutsets.vertical
    )
    let padding = snapshot.isCombineMode ? snapshot.padding : (hasBackdrop ? snapshot.padding : 0)

    // Add alignment space for non-center alignments (matches preview)
    let alignmentSpace: CGFloat = snapshot.imageAlignment != .center ? 40 : 0

    let totalSize: NSSize = snapshot.isCombineMode
      ? NSSize(width: effectiveBounds.width + padding * 2, height: effectiveBounds.height + padding * 2)
      : snapshot.aspectRatio.canvasSize(
        for: framedSize,
        padding: padding,
        alignmentSpace: alignmentSpace,
        orientation: snapshot.aspectRatioOrientation
      )
    outputSizeDescription = "\(Int(totalSize.width))x\(Int(totalSize.height))"

    // Render at pixel resolution using NSBitmapImageRep for Retina quality
    let scale = sourceImageScale(sourceImage)
    let pixelWidth = max(1, Int(ceil(totalSize.width * scale)))
    let pixelHeight = max(1, Int(ceil(totalSize.height * scale)))

    guard let bitmapRep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: pixelWidth,
      pixelsHigh: pixelHeight,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ) else { return nil }
    bitmapRep.size = totalSize  // Point size — CG context will scale drawings to pixel dimensions

    guard let graphicsContext = NSGraphicsContext(bitmapImageRep: bitmapRep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphicsContext

    let context = graphicsContext.cgContext

    // Rounded backdrop frame: everything after this stays inside it.
    AnnotateOuterCorner.clip(context, size: totalSize, radius: snapshot.outerCornerRadius)

    // Calculate framed window position based on alignment, then inset to the screenshot rect.
    let totalExtraWidth = totalSize.width - framedSize.width
    let totalExtraHeight = totalSize.height - framedSize.height

    // Note: CoreGraphics Y=0 is at bottom, so top alignment needs higher Y value
    let windowX: CGFloat
    let windowY: CGFloat

    switch snapshot.isCombineMode ? ImageAlignment.center : snapshot.imageAlignment {
    case .center:
      windowX = totalExtraWidth / 2
      windowY = totalExtraHeight / 2
    case .topLeft:
      windowX = 0
      windowY = totalExtraHeight  // Top in CG = max Y
    case .top:
      windowX = totalExtraWidth / 2
      windowY = totalExtraHeight
    case .topRight:
      windowX = totalExtraWidth
      windowY = totalExtraHeight
    case .left:
      windowX = 0
      windowY = totalExtraHeight / 2
    case .right:
      windowX = totalExtraWidth
      windowY = totalExtraHeight / 2
    case .bottomLeft:
      windowX = 0
      windowY = 0  // Bottom in CG = Y=0
    case .bottom:
      windowX = totalExtraWidth / 2
      windowY = 0
    case .bottomRight:
      windowX = totalExtraWidth
      windowY = 0
    }

    let destX = windowX + frameOutsets.leading
    let destY = windowY + frameOutsets.bottom

    let imageRect = CGRect(
      x: destX,
      y: destY,
      width: effectiveBounds.width,
      height: effectiveBounds.height
    )

    // Draw background (skipping proven-opaque screenshot interior for procedural backdrops)
    let opaqueExclusion: CGRect?
    if snapshot.backgroundStyle.usesProceduralBackdropRenderer {
      opaqueExclusion = backdropOpaqueExclusionRect(
        imageRect: imageRect,
        effectiveBounds: effectiveBounds,
        sourceLogicalSize: sourceImage.size,
        sourceCGImage: bestCGImage(from: sourceImage),
        cornerRadius: snapshot.cornerRadius,
        fill: snapshot.canvasFill,
        isCombineMode: snapshot.isCombineMode
      )
    } else {
      opaqueExclusion = nil
    }
    drawBackground(
      snapshot: snapshot,
      in: context,
      size: totalSize,
      opaqueExclusionRect: opaqueExclusion
    )
    let flatCanvasRect = CGRect(origin: .zero, size: totalSize)
    if hasBackdrop, snapshot.lightingStyle != .none {
      AnnotateLightingOverlayRenderer.draw(
        snapshot.lightingStyle,
        intensity: snapshot.lightingIntensity,
        in: context,
        rect: flatCanvasRect
      )
    }
    let flatShadowColor = resolvedShadowColor(
      for: snapshot.backgroundStyle,
      backdropSpec: snapshot.backdropSpec,
      usesAmbientShadow: snapshot.usesAmbientShadow
    )
    // Combine mode keeps the rounded clip through the annotation pass (stitched layers
    // are annotations), so it clips here and resets after annotations.
    drawScreenshotPlate(
      imageRect: imageRect,
      canvasRect: flatCanvasRect,
      cornerRadius: snapshot.cornerRadius,
      shadowIntensity: hasBackdrop ? snapshot.shadowIntensity : 0,
      shadowColor: flatShadowColor,
      fill: snapshot.canvasFill,
      frameStyle: activeFrameStyle,
      frameTitle: snapshot.frameTitle,
      keepsClip: snapshot.isCombineMode,
      in: context
    ) {
      drawSourceImage(
        sourceImage,
        effectiveBounds: effectiveBounds,
        destinationOrigin: CGPoint(x: destX, y: destY),
        innerCornerRadius: snapshot.innerScreenshotCornerRadius,
        in: context
      )
    }

    // Unified Spotlight overlay pass (drawn below other annotations, above base image).
    // Opacity sourced from per-item properties so exported image matches the on-screen appearance.
    let spotlightRegions: [SpotlightRegion] = snapshot.annotations.compactMap { a in
      guard case .spotlight = a.type else { return nil }
      let offset = offsetAnnotationForExport(
        a,
        cropOrigin: effectiveBounds.origin,
        imageX: destX,
        imageY: destY
      )
      return SpotlightRegion(
        rect: offset.bounds,
        cornerRadius: offset.properties.cornerRadius,
        opacity: offset.properties.spotlightOpacity,
        strokeColor: NSColor(offset.properties.strokeColor).cgColor,
        strokeWidth: offset.properties.strokeWidth,
        lineStyle: offset.properties.lineStyle
      )
    }
    SpotlightCompositor.drawOverlay(
      regions: spotlightRegions,
      previewRegion: nil,
      canvasRect: CGRect(x: destX, y: destY, width: effectiveBounds.width, height: effectiveBounds.height),
      in: context
    )

    let shiftedCalloutItems: [AnnotationItem] = snapshot.annotations.compactMap { item in
      guard case .magnifier(let geometry) = item.type,
            geometry.shape == .calloutCard,
            geometry.dimsCanvas else { return nil }
      let itemBounds = AnnotateMagnifierRenderer.drawnBounds(for: item) ?? item.bounds
      if let cropRect = snapshot.cropRect, !itemBounds.intersects(cropRect) {
        return nil
      }
      return offsetAnnotationForExport(
        item,
        cropOrigin: effectiveBounds.origin,
        imageX: destX,
        imageY: destY
      )
    }
    AnnotateCalloutCardRenderer.drawAmbientDimOverlay(
      items: shiftedCalloutItems,
      previewItem: nil,
      canvasRect: CGRect(x: destX, y: destY, width: effectiveBounds.width, height: effectiveBounds.height),
      cornerRadius: snapshot.cornerRadius,
      in: context
    )

    // Draw annotations (offset by crop origin and image position based on alignment)
    let renderer = AnnotationRenderer(
      context: context,
      sourceImage: sourceImage,
      embeddedImageProvider: { assetId in
        snapshot.embeddedImages[assetId]
      },
      embeddedCGImageProvider: { assetId in
        snapshot.embeddedCGImages[assetId]
      },
      sourceImageOrigin: CGPoint(x: destX - effectiveBounds.minX, y: destY - effectiveBounds.minY),
      magnifierBlurItems: snapshot.annotations.filter { if case .blur = $0.type { true } else { false } }
    )
    for annotation in snapshot.annotations.renderOrdered {
      if case .spotlight = annotation.type { continue }
      // Only include annotations that intersect with crop bounds
      if let cropRect = snapshot.cropRect {
        guard annotation.renderBounds.intersects(cropRect) else { continue }
      }
      let offsetAnnotation = offsetAnnotationForExport(
        annotation,
        cropOrigin: effectiveBounds.origin,
        imageX: destX,
        imageY: destY
      )
      renderer.draw(offsetAnnotation)
    }

    if snapshot.isCombineMode {
      context.restoreGState()
    }

    if hasBackdrop, snapshot.lightingStyle != .none {
      AnnotateLightingOverlayRenderer.draw(
        snapshot.lightingStyle,
        intensity: snapshot.lightingIntensity * 0.24,
        in: context,
        rect: flatCanvasRect
      )
    }

    if hasBackdrop, !snapshot.canvasWatermark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      drawCanvasWatermark(
        snapshot.canvasWatermark,
        in: context,
        canvasRect: flatCanvasRect,
        plateRect: activeFrameStyle.windowRect(for: imageRect),
        isDarkBackdrop: isDarkBackdrop(snapshot.backgroundStyle, backdropSpec: snapshot.backdropSpec)
      )
    }

    NSGraphicsContext.restoreGraphicsState()

    let image = NSImage(size: totalSize)
    image.addRepresentation(bitmapRep)
    return image
  }

  /// Draw the screenshot plate in paint order: shadow, glass rim, balance fill, pixels
  /// (rounded clip), hairline. `keepsClip` leaves the rounded clip active for the caller.
  nonisolated private static func drawScreenshotPlate(
    imageRect: CGRect,
    canvasRect: CGRect,
    cornerRadius: CGFloat,
    shadowIntensity: CGFloat,
    shadowColor: CGColor = CGColor(gray: 0, alpha: 1),
    fill: RGBAColor?,
    frameStyle: CanvasFrameStyle,
    frameTitle: String = "",
    keepsClip: Bool = false,
    in context: CGContext,
    drawPixels: () -> Void
  ) {
    let silhouetteRect = frameStyle.windowRect(for: imageRect)
    let shadowCornerRadius = frameStyle.resolvedWindowCornerRadius(
      baseCornerRadius: cornerRadius,
      imageSize: imageRect.size
    )
    drawCanvasShadow(
      imageRect: silhouetteRect,
      canvasRect: canvasRect,
      cornerRadius: shadowCornerRadius,
      intensity: shadowIntensity,
      shadowColor: shadowColor,
      in: context
    )
    AnnotateCanvasFrameRenderer.drawUnderlay(
      frameStyle,
      imageRect: imageRect,
      cornerRadius: cornerRadius,
      title: frameTitle,
      in: context
    )

    context.saveGState()
    if cornerRadius > 0 || frameStyle.hasWindowChrome {
      context.addPath(AnnotateCanvasFrameRenderer.contentClipPath(frameStyle, imageRect: imageRect, cornerRadius: cornerRadius))
      context.clip()
    }
    if let fill, fill.alpha > 0 {
      context.setFillColor(CGColor(srgbRed: fill.red, green: fill.green, blue: fill.blue, alpha: fill.alpha))
      context.fill(imageRect)
    }
    drawPixels()
    if !keepsClip {
      context.restoreGState()
    }
    AnnotateCanvasFrameRenderer.drawOverlay(frameStyle, imageRect: imageRect, cornerRadius: cornerRadius, in: context)
  }

  /// Draw the flat-canvas screenshot shadow without painting beneath the source image.
  /// The even-odd clip keeps only the blurred pixels outside the rounded silhouette,
  /// so transparent source pixels and native-resolution screenshot pixels stay untouched.
  /// Large canvases render the Gaussian shadow at 1/4 pixel resolution (capped at 1024px)
  /// and composite with high-quality bilinear scaling inside the crisp vector even-odd clip,
  /// cutting CPU shadow blur cost by ~10–16× with visually identical soft falloff.
  nonisolated private static func drawCanvasShadow(
    imageRect: CGRect,
    canvasRect: CGRect,
    cornerRadius: CGFloat,
    intensity: CGFloat,
    shadowColor: CGColor = CGColor(gray: 0, alpha: 1),
    in context: CGContext
  ) {
    let opacity = min(max(intensity, 0), 1)
    guard opacity > 0, imageRect.width > 0, imageRect.height > 0,
          canvasRect.width > 0, canvasRect.height > 0 else { return }

    let radius = min(
      max(cornerRadius, 0),
      min(imageRect.width, imageRect.height) / 2
    )
    let silhouette = CGPath(
      roundedRect: imageRect,
      cornerWidth: radius,
      cornerHeight: radius,
      transform: nil
    )

    context.saveGState()
    let outsideSilhouette = CGMutablePath()
    outsideSilhouette.addRect(canvasRect)
    outsideSilhouette.addPath(silhouette)
    context.addPath(outsideSilhouette)
    context.clip(using: .evenOdd)

    let deviceScaleX = max(abs(context.userSpaceToDeviceSpaceTransform.a), 1)
    let deviceScaleY = max(abs(context.userSpaceToDeviceSpaceTransform.d), 1)
    let pixelArea = canvasRect.width * deviceScaleX * canvasRect.height * deviceScaleY

    if pixelArea >= 64_000,
       let shadowImage = renderDownsampledShadowImage(
         imageRect: imageRect,
         canvasRect: canvasRect,
         cornerRadius: radius,
         opacity: opacity,
         shadowColor: shadowColor,
         deviceScale: max(deviceScaleX, deviceScaleY)
       ) {
      context.interpolationQuality = .high
      context.draw(shadowImage, in: canvasRect)
      context.restoreGState()
      return
    }

    let resolvedShadow = shadowColor.copy(alpha: opacity) ?? CGColor(gray: 0, alpha: opacity)
    context.setShadow(
      offset: CGSize(
        width: AnnotateCanvasDefaults.shadowOffsetX,
        height: -AnnotateCanvasDefaults.shadowOffsetY
      ),
      blur: AnnotateCanvasDefaults.shadowRadius,
      color: resolvedShadow
    )
    context.addPath(silhouette)
    context.setFillColor(shadowColor)
    context.fillPath()
    context.restoreGState()
  }

  nonisolated private static func renderDownsampledShadowImage(
    imageRect: CGRect,
    canvasRect: CGRect,
    cornerRadius: CGFloat,
    opacity: CGFloat,
    shadowColor: CGColor = CGColor(gray: 0, alpha: 1),
    deviceScale: CGFloat
  ) -> CGImage? {
    let quarterScale = max(0.25 * deviceScale, 0.25)
    let maxLongEdge: CGFloat = 1024
    let rawWidth = canvasRect.width * quarterScale
    let rawHeight = canvasRect.height * quarterScale
    let clamp = min(1, maxLongEdge / max(rawWidth, rawHeight, 1))
    let bufWidth = max(32, Int((rawWidth * clamp).rounded()))
    let bufHeight = max(32, Int((rawHeight * clamp).rounded()))

    let sx = CGFloat(bufWidth) / canvasRect.width
    let sy = CGFloat(bufHeight) / canvasRect.height
    let avgScale = (sx + sy) * 0.5

    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let shadowContext = CGContext(
      data: nil,
      width: bufWidth,
      height: bufHeight,
      bitsPerComponent: 8,
      bytesPerRow: 0,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let scaledRect = CGRect(
      x: (imageRect.minX - canvasRect.minX) * sx,
      y: (imageRect.minY - canvasRect.minY) * sy,
      width: imageRect.width * sx,
      height: imageRect.height * sy
    )
    let scaledRadius = min(
      cornerRadius * avgScale,
      min(scaledRect.width, scaledRect.height) / 2
    )
    let scaledSilhouette = CGPath(
      roundedRect: scaledRect,
      cornerWidth: scaledRadius,
      cornerHeight: scaledRadius,
      transform: nil
    )

    let scaledBlur = AnnotateCanvasDefaults.shadowRadius * avgScale
    // Cast the shadow from an off-canvas silhouette so the 1/4-resolution buffer contains
    // ONLY soft shadow pixels (alpha <= opacity) and ZERO solid black (alpha = 1) pixels.
    // Otherwise 4x high-quality upscaling bleeds the solid-black caster 2-4px outside the
    // vector even-odd clip, producing a sharp dark border even at tiny shadowIntensity.
    let offCanvasShift = CGFloat(bufWidth) + ceil(scaledBlur * 4) + 64

    let resolvedShadow = shadowColor.copy(alpha: opacity) ?? CGColor(gray: 0, alpha: opacity)
    shadowContext.saveGState()
    shadowContext.setShadow(
      offset: CGSize(
        width: AnnotateCanvasDefaults.shadowOffsetX * sx + offCanvasShift,
        height: -AnnotateCanvasDefaults.shadowOffsetY * sy
      ),
      blur: scaledBlur,
      color: resolvedShadow
    )
    shadowContext.translateBy(x: -offCanvasShift, y: 0)
    shadowContext.addPath(scaledSilhouette)
    shadowContext.setFillColor(shadowColor)
    shadowContext.fillPath()
    shadowContext.restoreGState()
    return shadowContext.makeImage()
  }

  /// Draw only the source-image portion that intersects the requested canvas bounds.
  /// Expanded crop areas outside the source image intentionally stay transparent/background-filled.
  nonisolated private static func drawSourceImage(
    _ sourceImage: NSImage,
    effectiveBounds: CGRect,
    destinationOrigin: CGPoint,
    innerCornerRadius: CGFloat = 0,
    in context: CGContext
  ) {
    let sourceImageBounds = CGRect(origin: .zero, size: sourceImage.size)
    let visibleSourceBounds = effectiveBounds.intersection(sourceImageBounds)
    guard !visibleSourceBounds.isNull, !visibleSourceBounds.isEmpty else { return }

    let destinationRect = NSRect(
      x: destinationOrigin.x + visibleSourceBounds.minX - effectiveBounds.minX,
      y: destinationOrigin.y + visibleSourceBounds.minY - effectiveBounds.minY,
      width: visibleSourceBounds.width,
      height: visibleSourceBounds.height
    )
    let clampedInnerRadius = min(max(innerCornerRadius, 0), min(destinationRect.width, destinationRect.height) / 2)
    guard
      let sourceCGImage = bestCGImage(from: sourceImage),
      let sourcePixelRect = sourcePixelCropRect(
        for: visibleSourceBounds,
        imageSize: sourceImage.size,
        pixelSize: CGSize(width: sourceCGImage.width, height: sourceCGImage.height)
      ),
      let croppedImage = sourceCGImage.cropping(to: sourcePixelRect)
    else {
      let sourceRect = NSRect(
        x: visibleSourceBounds.minX,
        y: visibleSourceBounds.minY,
        width: visibleSourceBounds.width,
        height: visibleSourceBounds.height
      )
      context.saveGState()
      if clampedInnerRadius > 0 {
        context.addPath(CGPath(roundedRect: destinationRect, cornerWidth: clampedInnerRadius, cornerHeight: clampedInnerRadius, transform: nil))
        context.clip()
      }
      sourceImage.draw(in: destinationRect, from: sourceRect, operation: .sourceOver, fraction: 1.0)
      context.restoreGState()
      return
    }

    let sourceScale = sourceImageScale(sourceImage)
    let destinationPixelSize = CGSize(
      width: destinationRect.width * sourceScale,
      height: destinationRect.height * sourceScale
    )
    let drawsOneToOne = abs(destinationPixelSize.width - CGFloat(croppedImage.width)) < 0.5
      && abs(destinationPixelSize.height - CGFloat(croppedImage.height)) < 0.5

    context.saveGState()
    if clampedInnerRadius > 0 {
      context.addPath(CGPath(roundedRect: destinationRect, cornerWidth: clampedInnerRadius, cornerHeight: clampedInnerRadius, transform: nil))
      context.clip()
    }
    context.interpolationQuality = drawsOneToOne ? .none : .high
    context.draw(croppedImage, in: destinationRect)
    context.restoreGState()
  }

  nonisolated private static func sourcePixelCropRect(
    for bounds: CGRect,
    imageSize: CGSize,
    pixelSize: CGSize
  ) -> CGRect? {
    guard imageSize.width > 0, imageSize.height > 0, pixelSize.width > 0, pixelSize.height > 0 else {
      return nil
    }

    let scaleX = pixelSize.width / imageSize.width
    let scaleY = pixelSize.height / imageSize.height
    let minX = floor(bounds.minX * scaleX)
    let maxX = ceil(bounds.maxX * scaleX)
    let minY = floor((imageSize.height - bounds.maxY) * scaleY)
    let maxY = ceil((imageSize.height - bounds.minY) * scaleY)
    let imagePixelBounds = CGRect(origin: .zero, size: pixelSize)
    let cropRect = CGRect(
      x: minX,
      y: minY,
      width: maxX - minX,
      height: maxY - minY
    )
    .intersection(imagePixelBounds)
    .integral

    guard !cropRect.isNull, !cropRect.isEmpty else { return nil }
    return cropRect
  }

  /// Offset annotation for export, accounting for crop origin and alignment-based image position
  nonisolated private static func offsetAnnotationForExport(
    _ annotation: AnnotationItem,
    cropOrigin: CGPoint,
    imageX: CGFloat,
    imageY: CGFloat
  ) -> AnnotationItem {
    annotation.translatedBy(dx: -cropOrigin.x + imageX, dy: -cropOrigin.y + imageY)
  }

  /// Offset annotation for crop, accounting for crop origin and padding.
  nonisolated private static func offsetAnnotationForCrop(
    _ annotation: AnnotationItem,
    cropOrigin: CGPoint,
    padding: CGFloat
  ) -> AnnotationItem {
    annotation.translatedBy(dx: -cropOrigin.x + padding, dy: -cropOrigin.y + padding)
  }

  /// Offset an annotation and all of its embedded points by padding.
  nonisolated private static func offsetAnnotation(_ annotation: AnnotationItem, by padding: CGFloat) -> AnnotationItem {
    annotation.translatedBy(dx: padding, dy: padding)
  }

  /// Compute an inner rect of `imageRect` guaranteed to be 100% overwritten by opaque
  /// screenshot pixels (or an opaque balance fill), so `AnnotateBackdropRenderer.draw` can
  /// skip resampling & grain blending underneath the screenshot.
  nonisolated private static func backdropOpaqueExclusionRect(
    imageRect: CGRect,
    effectiveBounds: CGRect,
    sourceLogicalSize: CGSize,
    sourceCGImage: CGImage?,
    cornerRadius: CGFloat,
    fill: RGBAColor?,
    isCombineMode: Bool
  ) -> CGRect? {
    guard !isCombineMode else { return nil }
    let baseInset = ceil(max(cornerRadius, 0)) + 2

    if let fill, fill.alpha >= 1.0 {
      let inner = imageRect.insetBy(dx: baseInset, dy: baseInset)
      return (inner.width >= 32 && inner.height >= 32) ? inner : nil
    }

    guard let sourceCGImage else { return nil }
    let sourceBounds = CGRect(origin: .zero, size: sourceLogicalSize)
    guard sourceBounds.insetBy(dx: -0.5, dy: -0.5).contains(effectiveBounds) else { return nil }

    if !ImageEncoderSupport.hasAlphaChannel(sourceCGImage) {
      let inner = imageRect.insetBy(dx: baseInset, dy: baseInset)
      return (inner.width >= 32 && inner.height >= 32) ? inner : nil
    }

    // Source carries an alpha channel (e.g. macOS window capture with rounded corners or a
    // transparent cutout). Inset past typical window corner radii and verify exact opacity.
    let inset = max(baseInset, 24)
    let inner = imageRect.insetBy(dx: inset, dy: inset)
    guard inner.width >= 32, inner.height >= 32 else { return nil }

    let sourceInner = CGRect(
      x: effectiveBounds.minX + (inner.minX - imageRect.minX),
      y: effectiveBounds.minY + (inner.minY - imageRect.minY),
      width: inner.width,
      height: inner.height
    )
    guard let pixelRect = sourcePixelCropRect(
      for: sourceInner,
      imageSize: sourceLogicalSize,
      pixelSize: CGSize(width: sourceCGImage.width, height: sourceCGImage.height)
    ),
    ImageEncoderSupport.isPixelRectOpaque(sourceCGImage, pixelRect: pixelRect) else {
      return nil
    }
    return inner
  }

  /// Snapshot-based background draw. The wallpaper/blurred image arrives pre-resolved
  /// (main-bound sandbox access + CI blur happen when the snapshot is built).
  nonisolated private static func drawBackground(
    snapshot: AnnotateRenderSnapshot,
    in context: CGContext,
    size: NSSize,
    opaqueExclusionRect: CGRect? = nil
  ) {
    let rect = CGRect(origin: .zero, size: size)

    switch snapshot.backgroundStyle {
    case .none:
      break

    case .gradient(let preset):
      AnnotateBackdropRenderer.draw(
        snapshot.backdropSpec ?? preset.spec,
        in: context,
        rect: rect,
        opaqueExclusionRect: opaqueExclusionRect
      )

    case .customGradient(let recipe):
      AnnotateBackdropRenderer.draw(
        snapshot.backdropSpec ?? recipe.backdropSpec,
        in: context,
        rect: rect,
        opaqueExclusionRect: opaqueExclusionRect
      )

    case .pattern(let pattern):
      AnnotateBackdropRenderer.draw(
        snapshot.backdropSpec ?? pattern.backdropSpec,
        in: context,
        rect: rect,
        opaqueExclusionRect: opaqueExclusionRect
      )

    case .solidColor(let color):
      context.setFillColor(NSColor(color).cgColor)
      context.fill(rect)
      if snapshot.isBlurredBackgroundEffectActive {
        drawBlurredBackgroundTint(effect: snapshot.blurredBackgroundEffect, in: context, rect: rect)
      }

    case .wallpaper(let url):
      if url.scheme == "preset",
         let presetName = url.host,
         let preset = WallpaperPreset(rawValue: presetName) {
        drawLinearGradient(colors: preset.colors, in: context, size: size)
        return
      }
      if let wallpaper = snapshot.resolvedBackgroundImage {
        drawWallpaperNSImage(
          wallpaper,
          in: context,
          rect: rect,
          contentMode: snapshot.wallpaperAdjustments.contentMode,
          dimOpacity: snapshot.wallpaperAdjustments.dimOpacity
        )
        if snapshot.isBlurredBackgroundEffectActive && snapshot.wallpaperAdjustments.customBlurRadius == nil {
          drawBlurredBackgroundTint(effect: snapshot.blurredBackgroundEffect, in: context, rect: rect)
        }
      }

    case .blurred:
      if let wallpaper = snapshot.resolvedBackgroundImage {
        drawWallpaperNSImage(
          wallpaper,
          in: context,
          rect: rect,
          contentMode: snapshot.wallpaperAdjustments.contentMode,
          dimOpacity: snapshot.wallpaperAdjustments.dimOpacity
        )
        if snapshot.wallpaperAdjustments.customBlurRadius == nil {
          drawBlurredBackgroundTint(effect: snapshot.blurredBackgroundEffect, in: context, rect: rect)
        }
      }
    }
  }

  private static func drawBackground(
    effects: AnnotationCanvasEffects,
    backdropSpec: BackdropSpec?,
    in context: CGContext,
    size: NSSize,
    opaqueExclusionRect: CGRect? = nil
  ) {
    let rect = CGRect(origin: .zero, size: size)

    switch effects.backgroundStyle {
    case .none:
      break

    case .gradient(let preset):
      AnnotateBackdropRenderer.draw(
        backdropSpec ?? preset.spec,
        in: context,
        rect: rect,
        opaqueExclusionRect: opaqueExclusionRect
      )

    case .customGradient(let recipe):
      AnnotateBackdropRenderer.draw(
        backdropSpec ?? recipe.backdropSpec,
        in: context,
        rect: rect,
        opaqueExclusionRect: opaqueExclusionRect
      )

    case .pattern(let pattern):
      AnnotateBackdropRenderer.draw(
        backdropSpec ?? pattern.backdropSpec,
        in: context,
        rect: rect,
        opaqueExclusionRect: opaqueExclusionRect
      )

    case .solidColor(let color):
      context.setFillColor(NSColor(color).cgColor)
      context.fill(rect)
      if isBlurredBackgroundEffectActive(effects) {
        drawBlurredBackgroundTint(effect: effects.blurredBackgroundEffect, in: context, rect: rect)
      }

    case .wallpaper(let url):
      if url.scheme == "preset",
         let presetName = url.host,
         let preset = WallpaperPreset(rawValue: presetName) {
        drawLinearGradient(colors: preset.colors, in: context, size: size)
        return
      }
      let preferBlurred = isBlurredBackgroundEffectActive(effects)
      if let wallpaper = resolveWallpaperImage(
        for: url,
        blurredEffect: effects.blurredBackgroundEffect,
        preferBlurred: preferBlurred,
        customBlurRadius: effects.wallpaperAdjustments.customBlurRadius
      ) {
        drawWallpaperNSImage(
          wallpaper,
          in: context,
          rect: rect,
          contentMode: effects.wallpaperAdjustments.contentMode,
          dimOpacity: effects.wallpaperAdjustments.dimOpacity
        )
        if preferBlurred && effects.wallpaperAdjustments.customBlurRadius == nil {
          drawBlurredBackgroundTint(effect: effects.blurredBackgroundEffect, in: context, rect: rect)
        }
      }

    case .blurred(let url):
      if let wallpaper = resolveWallpaperImage(
        for: url,
        blurredEffect: effects.blurredBackgroundEffect,
        preferBlurred: true,
        customBlurRadius: effects.wallpaperAdjustments.customBlurRadius
      ) {
        drawWallpaperNSImage(
          wallpaper,
          in: context,
          rect: rect,
          contentMode: effects.wallpaperAdjustments.contentMode,
          dimOpacity: effects.wallpaperAdjustments.dimOpacity
        )
        if effects.wallpaperAdjustments.customBlurRadius == nil {
          drawBlurredBackgroundTint(effect: effects.blurredBackgroundEffect, in: context, rect: rect)
        }
      }
    }
  }

  private static func isBlurredBackgroundEffectActive(_ effects: AnnotationCanvasEffects) -> Bool {
    guard effects.backgroundStyle.supportsBlurredBackgroundEffect else { return false }
    if case .blurred = effects.backgroundStyle {
      return true
    }
    return effects.isBlurredBackgroundEnabled
  }

  nonisolated private static func drawLinearGradient(colors: [Color], in context: CGContext, size: NSSize) {
    let cgColors = colors.map { NSColor($0).cgColor }
    let gradient = CGGradient(
      colorsSpace: CGColorSpaceCreateDeviceRGB(),
      colors: cgColors as CFArray,
      locations: nil
    )
    if let gradient = gradient {
      context.drawLinearGradient(
        gradient,
        start: .zero,
        end: CGPoint(x: size.width, y: size.height),
        options: []
      )
    }
  }

  private static func resolveWallpaperImage(
    for url: URL,
    blurredEffect: BlurredBackgroundEffect,
    preferBlurred: Bool,
    customBlurRadius: CGFloat? = nil
  ) -> NSImage? {
    let resolvedURL = SystemWallpaperManager.shared.resolveDisplayURL(for: url) ?? url
    let image = SandboxFileAccessManager.shared.withScopedAccess(to: resolvedURL) {
      NSImage(contentsOf: resolvedURL)
    }
    if let customBlurRadius, customBlurRadius > 0.1 {
      return makeCustomBlurredBackgroundImage(from: image, blurRadius: customBlurRadius)
    }
    guard preferBlurred else { return image }
    return makeBlurredBackgroundImage(from: image, effect: blurredEffect)
  }

  nonisolated static func resolvedBackdropSpec(
    for style: BackgroundStyle,
    sourceCGImage: CGImage?
  ) -> BackdropSpec? {
    switch style {
    case .gradient(let preset):
      if preset == .auto, let sourceCGImage {
        return AnnotateBackdropPalette.adaptiveSpec(for: sourceCGImage)
      }
      return preset.spec
    case .customGradient(let recipe):
      return recipe.backdropSpec
    case .pattern(let pattern):
      return pattern.backdropSpec
    case .none, .wallpaper, .blurred, .solidColor:
      return nil
    }
  }

  /// 环境色阴影：从背景代表色中抽取低明度、保色相的深色调，使卡片悬浮感更通透自然。
  nonisolated static func resolvedShadowColor(
    for style: BackgroundStyle,
    backdropSpec: BackdropSpec?,
    usesAmbientShadow: Bool
  ) -> CGColor {
    guard usesAmbientShadow else { return CGColor(gray: 0, alpha: 1) }
    let base: BackdropColor?
    if let spec = backdropSpec {
      let reps = spec.representativeColors
      base = reps.first
    } else if case .solidColor(let color) = style, let rgba = RGBAColor(color: color) {
      base = rgba.backdropColor
    } else {
      base = nil
    }
    guard let base else { return CGColor(gray: 0, alpha: 1) }
    // 将背景主色大幅压暗但保留色相倾向，避免浅色阴影发灰发脏。
    let tinted = base.mixed(with: .black, 0.72)
    return CGColor(srgbRed: tinted.red, green: tinted.green, blue: tinted.blue, alpha: 1)
  }

  nonisolated static func isDarkBackdrop(_ style: BackgroundStyle, backdropSpec: BackdropSpec?) -> Bool {
    if let spec = backdropSpec {
      return spec.isDark
    }
    switch style {
    case .solidColor(let color):
      if let rgba = RGBAColor(color: color) {
        return rgba.backdropColor.luminance < 0.45
      }
      return true
    case .pattern(let pattern):
      return pattern.isDark
    default:
      return true
    }
  }

  nonisolated private static func drawWallpaperCGImage(
    _ image: CGImage,
    in context: CGContext,
    rect: CGRect,
    contentMode: WallpaperContentMode,
    dimOpacity: CGFloat
  ) {
    let imgW = CGFloat(image.width)
    let imgH = CGFloat(image.height)
    guard imgW > 0, imgH > 0, rect.width > 0, rect.height > 0 else { return }

    context.saveGState()
    context.clip(to: rect)
    context.interpolationQuality = .high

    switch contentMode {
    case .fill:
      let scale = max(rect.width / imgW, rect.height / imgH)
      let drawW = imgW * scale
      let drawH = imgH * scale
      let drawRect = CGRect(
        x: rect.midX - drawW / 2,
        y: rect.midY - drawH / 2,
        width: drawW,
        height: drawH
      )
      context.draw(image, in: drawRect)

    case .fit:
      context.setFillColor(CGColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1))
      context.fill(rect)
      let scale = min(rect.width / imgW, rect.height / imgH)
      let drawW = imgW * scale
      let drawH = imgH * scale
      let drawRect = CGRect(
        x: rect.midX - drawW / 2,
        y: rect.midY - drawH / 2,
        width: drawW,
        height: drawH
      )
      context.draw(image, in: drawRect)

    case .tile:
      let tileW = min(max(imgW * 0.5, 160), rect.width)
      let tileH = tileW * (imgH / imgW)
      context.draw(image, in: CGRect(x: rect.minX, y: rect.minY, width: tileW, height: tileH), byTiling: true)
    }

    if dimOpacity > 0.001 {
      context.setFillColor(CGColor(gray: 0, alpha: min(max(dimOpacity, 0), 0.65)))
      context.fill(rect)
    }
    context.restoreGState()
  }

  nonisolated private static func drawWallpaperNSImage(
    _ image: NSImage,
    in context: CGContext,
    rect: CGRect,
    contentMode: WallpaperContentMode,
    dimOpacity: CGFloat
  ) {
    if let cg = bestCGImage(from: image) {
      drawWallpaperCGImage(cg, in: context, rect: rect, contentMode: contentMode, dimOpacity: dimOpacity)
      return
    }
    context.saveGState()
    context.clip(to: rect)
    image.draw(in: rect)
    if dimOpacity > 0.001 {
      context.setFillColor(CGColor(gray: 0, alpha: min(max(dimOpacity, 0), 0.65)))
      context.fill(rect)
    }
    context.restoreGState()
  }

  /// 在背景底部留白区居中绘制克制的底部署名/水印，自动随背景明暗反色。
  nonisolated private static func drawCanvasWatermark(
    _ rawText: String,
    in context: CGContext,
    canvasRect: CGRect,
    plateRect: CGRect,
    isDarkBackdrop: Bool
  ) {
    let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    let bottomStripHeight = plateRect.minY - canvasRect.minY
    guard !text.isEmpty, bottomStripHeight >= 14 else { return }

    let fontSize = min(max(bottomStripHeight * 0.42, 9.5), 14)
    let font = CTFontCreateUIFontForLanguage(.system, fontSize, nil)
      ?? CTFontCreateWithName("HelveticaNeue-Medium" as CFString, fontSize, nil)
    let ink = isDarkBackdrop
      ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.72)
      : CGColor(srgbRed: 0.10, green: 0.12, blue: 0.16, alpha: 0.68)

    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: ink,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    let maxWidth = max(40, canvasRect.width - 32)
    let finalLine: CTLine
    if textWidth > maxWidth {
      let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
      finalLine = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, token) ?? line
    } else {
      finalLine = line
    }
    let finalWidth = CGFloat(CTLineGetTypographicBounds(finalLine, &ascent, &descent, &leading))

    context.saveGState()
    context.textMatrix = .identity
    let x = canvasRect.midX - finalWidth / 2
    let y = canvasRect.minY + (bottomStripHeight - (ascent - descent)) / 2
    context.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(finalLine, context)
    context.restoreGState()
  }

  nonisolated enum WallpaperBlurSpec: Equatable {
    case none
    case preset(BlurredBackgroundEffect)
    case custom(CGFloat)

    var cacheKeyComponent: String {
      switch self {
      case .none:
        return "none"
      case .preset(let effect):
        return "preset:\(effect.rawValue)"
      case .custom(let radius):
        let clamped = min(max(radius, 0), 40)
        return "custom:\(Int((clamped * 10).rounded()))"
      }
    }
  }

  private final class CachedWallpaperEntry: NSObject, @unchecked Sendable {
    let cgImage: CGImage
    let pointSize: CGSize

    init(cgImage: CGImage, pointSize: CGSize) {
      self.cgImage = cgImage
      self.pointSize = pointSize
    }
  }

  nonisolated private static let wallpaperCGImageCache: NSCache<NSString, CachedWallpaperEntry> = {
    let cache = NSCache<NSString, CachedWallpaperEntry>()
    cache.countLimit = 6
    return cache
  }()

  nonisolated static func clearWallpaperBlurCache() {
    wallpaperCGImageCache.removeAllObjects()
  }

  nonisolated private static func wallpaperCacheKey(for url: URL, blurSpec: WallpaperBlurSpec) -> NSString {
    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
    let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    return "\(url.standardizedFileURL.path)|\(fileSize)|\(Int64(mtime))|\(blurSpec.cacheKeyComponent)" as NSString
  }

  /// Fast 0ms cache lookup used by `AnnotateState` when opening an editor whose wallpaper was
  /// already blurred by `ScreenshotPresetAutoApplier` or an earlier session.
  nonisolated static func peekCachedWallpaperImage(
    at url: URL,
    blurSpec: WallpaperBlurSpec
  ) -> NSImage? {
    let key = wallpaperCacheKey(for: url, blurSpec: blurSpec)
    guard let entry = wallpaperCGImageCache.object(forKey: key) else { return nil }
    return NSImage(cgImage: entry.cgImage, size: entry.pointSize)
  }

  /// Loads, optionally blurs (using Accelerate vImage on CPU without CoreImage/Metal or TIFF round-trip),
  /// and caches a wallpaper `CGImage`. Safe to call off `@MainActor`.
  nonisolated static func cachedWallpaperCGImage(
    at url: URL,
    blurSpec: WallpaperBlurSpec
  ) -> CGImage? {
    let key = wallpaperCacheKey(for: url, blurSpec: blurSpec)
    if let cached = wallpaperCGImageCache.object(forKey: key) {
      return cached.cgImage
    }

    guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
      return nil
    }

    let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    let fullWidth = (props?[kCGImagePropertyPixelWidth] as? CGFloat) ?? 0
    let fullHeight = (props?[kCGImagePropertyPixelHeight] as? CGFloat) ?? 0

    let isBlurred: Bool
    switch blurSpec {
    case .none:
      isBlurred = false
    case .preset:
      isBlurred = true
    case .custom(let radius):
      isBlurred = radius > 0.1
    }

    // Blurred backgrounds carry no high-frequency detail; downsampling to 768px max edge before
    // CPU vImage tent convolution cuts memory to ~1.5 MB and cold blur time to ~1.5 ms with 0 Metal overhead.
    let loadedCGImage: CGImage?
    if isBlurred {
      let maxThumbDimension = 768
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxThumbDimension,
        kCGImageSourceShouldCacheImmediately: false,
      ]
      loadedCGImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        ?? CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    } else {
      loadedCGImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    guard let baseCGImage = loadedCGImage else { return nil }

    let radiusScale: Double
    if isBlurred, fullWidth > 0, fullHeight > 0 {
      let fullMax = max(fullWidth, fullHeight)
      let loadedMax = max(CGFloat(baseCGImage.width), CGFloat(baseCGImage.height))
      radiusScale = max(0.2, min(1.0, Double(loadedMax / fullMax)))
    } else {
      radiusScale = 1.0
    }

    let finalCGImage: CGImage
    switch blurSpec {
    case .none:
      finalCGImage = baseCGImage
    case .preset(let effect):
      finalCGImage = makeBlurredCGImage(
        from: baseCGImage,
        blurRadius: effect.blurRadius * radiusScale,
        saturation: effect.saturation,
        brightness: effect.brightness
      ) ?? baseCGImage
    case .custom(let radius):
      let clamped = min(max(radius, 0), 40)
      if clamped > 0.1 {
        finalCGImage = makeBlurredCGImage(
          from: baseCGImage,
          blurRadius: Double(clamped) * radiusScale,
          saturation: nil,
          brightness: nil
        ) ?? baseCGImage
      } else {
        finalCGImage = baseCGImage
      }
    }

    let pointSize = CGSize(
      width: fullWidth > 0 ? fullWidth : CGFloat(finalCGImage.width),
      height: fullHeight > 0 ? fullHeight : CGFloat(finalCGImage.height)
    )
    wallpaperCGImageCache.setObject(
      CachedWallpaperEntry(cgImage: finalCGImage, pointSize: pointSize),
      forKey: key
    )
    return finalCGImage
  }

  nonisolated static func makeBlurredBackgroundCGImage(
    from sourceCGImage: CGImage,
    effect: BlurredBackgroundEffect
  ) -> CGImage? {
    makeBlurredCGImage(
      from: sourceCGImage,
      blurRadius: effect.blurRadius,
      saturation: effect.saturation,
      brightness: effect.brightness
    )
  }

  nonisolated private static func makeBlurredCGImage(
    from sourceCGImage: CGImage,
    blurRadius: Double,
    saturation: Double?,
    brightness: Double?
  ) -> CGImage? {
    let width = sourceCGImage.width
    let height = sourceCGImage.height
    guard width > 0, height > 0 else { return nil }

    let bytesPerRow = width * 4
    let byteCount = bytesPerRow * height
    let colorSpace = (sourceCGImage.colorSpace?.model == .rgb ? sourceCGImage.colorSpace : nil)
      ?? CGColorSpace(name: CGColorSpace.sRGB)
      ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

    var bufA = [UInt8](repeating: 0, count: byteCount)
    let drew: Bool = bufA.withUnsafeMutableBytes { raw in
      guard let base = raw.baseAddress,
            let ctx = CGContext(
              data: base,
              width: width,
              height: height,
              bitsPerComponent: 8,
              bytesPerRow: bytesPerRow,
              space: colorSpace,
              bitmapInfo: bitmapInfo
            ) else { return false }
      ctx.draw(sourceCGImage, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drew else { return nil }

    var finalBuffer = [UInt8](repeating: 0, count: byteCount)
    if blurRadius > 0.1 {
      let radiusPx = max(1, Int((blurRadius * 1.41).rounded()))
      let kernelSize = UInt32(radiusPx * 2 + 1)
      let convolvedOK: Bool = bufA.withUnsafeMutableBytes { rawA in
        finalBuffer.withUnsafeMutableBytes { rawB in
          guard let ptrA = rawA.baseAddress, let ptrB = rawB.baseAddress else { return false }
          var vA = vImage_Buffer(
            data: ptrA,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: bytesPerRow
          )
          var vB = vImage_Buffer(
            data: ptrB,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: bytesPerRow
          )
          let flags = vImage_Flags(kvImageEdgeExtend)
          // Three box/tent passes converge closely to a true Gaussian response without CoreImage/Metal heap overhead.
          guard vImageTentConvolve_ARGB8888(&vA, &vB, nil, 0, 0, kernelSize, kernelSize, nil, flags) == kvImageNoError,
                vImageTentConvolve_ARGB8888(&vB, &vA, nil, 0, 0, kernelSize, kernelSize, nil, flags) == kvImageNoError,
                vImageTentConvolve_ARGB8888(&vA, &vB, nil, 0, 0, kernelSize, kernelSize, nil, flags) == kvImageNoError else {
            return false
          }
          return true
        }
      }
      if !convolvedOK {
        finalBuffer = bufA
      }
    } else {
      finalBuffer = bufA
    }

    if let saturation, let brightness,
       (abs(saturation - 1.0) > 0.001 || abs(brightness) > 0.001) {
      let sat = Float(saturation)
      let invSat = 1.0 - sat
      let bri = Float(brightness * 255.0)
      let rw: Float = 0.2126 * invSat
      let gw: Float = 0.7152 * invSat
      let bw: Float = 0.0722 * invSat
      let m00 = rw + sat, m01 = gw,       m02 = bw
      let m10 = rw,       m11 = gw + sat, m12 = bw
      let m20 = rw,       m21 = gw,       m22 = bw + sat
      let pixelCount = width * height
      finalBuffer.withUnsafeMutableBufferPointer { buf in
        guard let p = buf.baseAddress else { return }
        for i in 0..<pixelCount {
          let o = i * 4
          let r = Float(p[o])
          let g = Float(p[o + 1])
          let b = Float(p[o + 2])
          let a = Float(p[o + 3])
          let briScaled = bri * (a * (1.0 / 255.0))
          p[o]     = UInt8(min(max((m00 * r + m01 * g + m02 * b + briScaled).rounded(), 0), 255))
          p[o + 1] = UInt8(min(max((m10 * r + m11 * g + m12 * b + briScaled).rounded(), 0), 255))
          p[o + 2] = UInt8(min(max((m20 * r + m21 * g + m22 * b + briScaled).rounded(), 0), 255))
        }
      }
    }

    let outputData = Data(finalBuffer) as CFData
    guard let provider = CGDataProvider(data: outputData) else { return nil }
    return CGImage(
      width: width,
      height: height,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: bytesPerRow,
      space: colorSpace,
      bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
      provider: provider,
      decode: nil,
      shouldInterpolate: true,
      intent: .defaultIntent
    )
  }

  nonisolated static func makeCustomBlurredBackgroundImage(
    from image: NSImage?,
    blurRadius: CGFloat
  ) -> NSImage? {
    guard let image else { return nil }
    let clamped = min(max(blurRadius, 0), 40)
    guard clamped > 0.1 else { return image }
    guard let sourceCG = bestCGImage(from: image),
          let blurredCG = makeBlurredCGImage(
            from: sourceCG,
            blurRadius: Double(clamped),
            saturation: nil,
            brightness: nil
          ) else { return image }
    let size = image.size.width > 0 && image.size.height > 0
      ? image.size
      : CGSize(width: blurredCG.width, height: blurredCG.height)
    return NSImage(cgImage: blurredCG, size: size)
  }

  nonisolated private static func drawBlurredBackgroundTint(
    effect: BlurredBackgroundEffect,
    in context: CGContext,
    rect: CGRect
  ) {
    guard effect.tintOpacity > 0 else { return }

    context.saveGState()
    context.setFillColor(NSColor(effect.tintColor).withAlphaComponent(CGFloat(effect.tintOpacity)).cgColor)
    context.fill(rect)
    context.restoreGState()
  }

  nonisolated static func makeBlurredBackgroundImage(
    from image: NSImage?,
    effect: BlurredBackgroundEffect
  ) -> NSImage? {
    guard let image,
          let sourceCG = bestCGImage(from: image),
          let blurredCG = makeBlurredCGImage(
            from: sourceCG,
            blurRadius: effect.blurRadius,
            saturation: effect.saturation,
            brightness: effect.brightness
          ) else { return nil }

    let size = image.size.width > 0 && image.size.height > 0
      ? image.size
      : CGSize(width: blurredCG.width, height: blurredCG.height)
    return NSImage(cgImage: blurredCG, size: size)
  }

  nonisolated private static func destinationOrigin(
    imageSize: CGSize,
    totalSize: CGSize,
    alignment: ImageAlignment
  ) -> CGPoint {
    let totalExtraWidth = totalSize.width - imageSize.width
    let totalExtraHeight = totalSize.height - imageSize.height

    switch alignment {
    case .center:
      return CGPoint(x: totalExtraWidth / 2, y: totalExtraHeight / 2)
    case .topLeft:
      return CGPoint(x: 0, y: totalExtraHeight)
    case .top:
      return CGPoint(x: totalExtraWidth / 2, y: totalExtraHeight)
    case .topRight:
      return CGPoint(x: totalExtraWidth, y: totalExtraHeight)
    case .left:
      return CGPoint(x: 0, y: totalExtraHeight / 2)
    case .right:
      return CGPoint(x: totalExtraWidth, y: totalExtraHeight / 2)
    case .bottomLeft:
      return .zero
    case .bottom:
      return CGPoint(x: totalExtraWidth / 2, y: 0)
    case .bottomRight:
      return CGPoint(x: totalExtraWidth, y: 0)
    }
  }



  // MARK: - Mockup Rendering

  /// Render the flattened image + annotations that mockup transforms are applied to.
  /// Pure bitmap drawing from the frozen snapshot — safe on any queue.
  nonisolated static func renderMockupFlatImage(snapshot: AnnotateRenderSnapshot) -> NSImage? {
    let sourceImage = snapshot.sourceImage

    // Determine effective bounds (crop or full image)
    let effectiveBounds: CGRect
    if let cropRect = snapshot.cropRect {
      effectiveBounds = cropRect
    } else {
      effectiveBounds = CGRect(origin: .zero, size: sourceImage.size)
    }

    // Render at pixel resolution using NSBitmapImageRep for Retina quality
    let scale = sourceImageScale(sourceImage)
    let pixelWidth = max(1, Int(ceil(effectiveBounds.width * scale)))
    let pixelHeight = max(1, Int(ceil(effectiveBounds.height * scale)))

    guard let bitmapRep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: pixelWidth,
      pixelsHigh: pixelHeight,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ) else { return nil }
    bitmapRep.size = effectiveBounds.size  // Point size

    guard let graphicsContext = NSGraphicsContext(bitmapImageRep: bitmapRep) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphicsContext

    let context = graphicsContext.cgContext

    drawSourceImage(sourceImage, effectiveBounds: effectiveBounds, destinationOrigin: .zero, in: context)

    // Draw annotations offset by crop origin
    let renderer = AnnotationRenderer(
      context: context,
      sourceImage: sourceImage,
      embeddedImageProvider: { assetId in
        snapshot.embeddedImages[assetId]
      },
      embeddedCGImageProvider: { assetId in
        snapshot.embeddedCGImages[assetId]
      },
      sourceImageOrigin: CGPoint(x: -effectiveBounds.minX, y: -effectiveBounds.minY),
      magnifierBlurItems: snapshot.annotations.filter { if case .blur = $0.type { true } else { false } }
    )
    for annotation in snapshot.annotations.renderOrdered {
      if let cropRect = snapshot.cropRect {
        guard annotation.renderBounds.intersects(cropRect) else { continue }
      }
      let offsetAnnotation = offsetAnnotationForCrop(
        annotation,
        cropOrigin: effectiveBounds.origin,
        padding: 0
      )
      renderer.draw(offsetAnnotation)
    }

    NSGraphicsContext.restoreGraphicsState()

    let image = NSImage(size: effectiveBounds.size)
    image.addRepresentation(bitmapRep)
    return image
  }

  /// Apply mockup 3D transforms to the flattened image via SwiftUI ImageRenderer.
  /// ImageRenderer is main-only — this is the sole main-actor step of mockup export.
  @MainActor static func compositeMockupImage(flatImage: NSImage, snapshot: AnnotateRenderSnapshot) -> NSImage? {
    let mockupView = MockupExportViewForAnnotate(flatImage: flatImage, snapshot: snapshot)
    let renderer = ImageRenderer(content: mockupView)
    renderer.scale = 2.0

    return renderer.nsImage
  }
}

// MARK: - Mockup Export View for Annotate

/// SwiftUI view for exporting mockup with 3D transforms
struct MockupExportViewForAnnotate: View {
  let flatImage: NSImage  // Pre-rendered image with annotations
  let snapshot: AnnotateRenderSnapshot

  var body: some View {
    ZStack {
      backgroundLayer
        .frame(width: canvasSize.width, height: canvasSize.height)

      Image(nsImage: flatImage)
        .resizable()
        .aspectRatio(contentMode: .fit)
        .frame(maxWidth: imageSize.width, maxHeight: imageSize.height)
        .clipShape(RoundedRectangle(cornerRadius: snapshot.cornerRadius, style: .continuous))
        .rotation3DEffect(
          .degrees(snapshot.mockupRotationY),
          axis: (x: 0, y: 1, z: 0),
          anchor: .center,
          anchorZ: 0,
          perspective: snapshot.mockupPerspective
        )
        .rotation3DEffect(
          .degrees(snapshot.mockupRotationX),
          axis: (x: 1, y: 0, z: 0),
          anchor: .center,
          anchorZ: 0,
          perspective: snapshot.mockupPerspective
        )
        .rotation3DEffect(
          .degrees(snapshot.mockupRotationZ),
          axis: (x: 0, y: 0, z: 1),
          anchor: .center
        )
        .shadow(
          color: .black.opacity(snapshot.shadowIntensity),
          radius: snapshot.mockupShadowRadius,
          x: snapshot.mockupShadowOffsetX,
          y: snapshot.mockupShadowOffsetY
        )
    }
  }

  // MARK: - Size Calculations

  private var imageSize: CGSize {
    flatImage.size
  }

  private var canvasSize: CGSize {
    let padding = snapshot.backgroundStyle != .none ? snapshot.padding : 0
    let extraSpace = padding * 2 + 100 // Extra for shadow and rotation
    return CGSize(
      width: imageSize.width + extraSpace,
      height: imageSize.height + extraSpace
    )
  }

  // MARK: - Background

  @ViewBuilder
  private var backgroundLayer: some View {
    switch snapshot.backgroundStyle {
    case .none:
      Color.clear
    case .gradient(let preset):
      AnnotateBackdropView(spec: snapshot.backdropSpec ?? preset.spec)
    case .customGradient(let recipe):
      AnnotateBackdropView(spec: snapshot.backdropSpec ?? recipe.backdropSpec)
    case .pattern(let pattern):
      AnnotateBackdropView(spec: snapshot.backdropSpec ?? pattern.backdropSpec)
    case .solidColor(let color):
      color
        .brightness(snapshot.isBlurredBackgroundEffectActive ? snapshot.blurredBackgroundEffect.brightness : 0)
        .overlay(
          (snapshot.isBlurredBackgroundEffectActive ? snapshot.blurredBackgroundEffect.tintColor : .clear)
            .opacity(snapshot.isBlurredBackgroundEffectActive ? snapshot.blurredBackgroundEffect.tintOpacity : 0)
        )
    case .wallpaper(let url):
      // Check if this is a preset wallpaper
      if url.scheme == "preset", let presetName = url.host,
         let preset = WallpaperPreset(rawValue: presetName) {
        preset.gradient
      } else if let image = snapshot.resolvedBackgroundImage {
        Image(nsImage: image)
          .resizable()
          .aspectRatio(contentMode: .fill)
          .overlay(
            snapshot.isBlurredBackgroundEffectActive
              ? snapshot.blurredBackgroundEffect.tintColor.opacity(snapshot.blurredBackgroundEffect.tintOpacity)
              : .clear
          )
      } else {
        Color.gray.opacity(0.3)
      }
    case .blurred:
      if let image = snapshot.resolvedBackgroundImage {
        Image(nsImage: image)
          .resizable()
          .aspectRatio(contentMode: .fill)
          .overlay(snapshot.blurredBackgroundEffect.tintColor.opacity(snapshot.blurredBackgroundEffect.tintOpacity))
      } else {
        Color.gray.opacity(0.3)
      }
    }
  }
}

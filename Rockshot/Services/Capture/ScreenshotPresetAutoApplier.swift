//
//  ScreenshotPresetAutoApplier.swift
//  Rockshot
//
//  Applies the configured Annotate canvas preset to captured screenshots.
//

import AppKit
import Foundation

@MainActor
final class ScreenshotPresetAutoApplier {
  static let shared = ScreenshotPresetAutoApplier(
    presetStore: AnnotateCanvasPresetStore.shared,
    fileAccess: SandboxFileAccessManager.shared
  )

  private static let emptyCanvasPresetPayload = AnnotateCanvasPresetPayload(
    backgroundStyle: CodableBackgroundStyle(from: .none)!,
    isBlurredBackgroundEnabled: false,
    blurredBackgroundEffect: .soft,
    padding: 0,
    shadowIntensity: 0.3,
    cornerRadius: AnnotateCanvasDefaults.cornerRadius,
    aspectRatio: .auto,
    aspectRatioOrientation: .horizontal
  )

  private let presetStore: AnnotateCanvasPresetStore
  private let fileAccess: SandboxFileAccessManager

  init(presetStore: AnnotateCanvasPresetStore, fileAccess: SandboxFileAccessManager) {
    self.presetStore = presetStore
    self.fileAccess = fileAccess
  }

  convenience init(presetStore: AnnotateCanvasPresetStore) {
    self.init(presetStore: presetStore, fileAccess: SandboxFileAccessManager.shared)
  }

  /// The preset to bake into a new screenshot: the saved default preset, or "Recent backdrop"
  /// (the editor's last backdrop, sized to this capture). Nil when neither is set.
  private func resolvedPreset(
    from savedPreset: AnnotateCanvasPreset?,
    forImageSize size: CGSize
  ) -> AnnotateCanvasPreset? {
    if let savedPreset {
      return savedPreset
    }
    guard presetStore.autoAppliesRecentBackdrop else { return nil }
    return AnnotateCanvasPreset(
      id: Self.recentBackdropPresetID,
      name: "Recent Backdrop",
      payload: AnnotateBeautifyStyle.payload(for: size)
    )
  }

  /// Returns `true` when post-capture auto-apply will add a non-empty canvas backdrop
  /// (gradient, solid color, wallpaper, or blurred). Used by window captures to omit
  /// macOS's native drop shadow so the beautify engine owns padding, corners, and shadow.
  func willAutoApplyBackdropPreset() -> Bool {
    let presets = presetStore.loadPresets()
    if let id = presetStore.loadDefaultPresetId(validating: presets),
       let saved = presets.first(where: { $0.id == id }) {
      return saved.payload.backgroundStyle.toBackgroundStyle() != .none
    }
    if presetStore.autoAppliesRecentBackdrop {
      let recentPayload = AnnotateBeautifyStyle.payload(for: CGSize(width: 800, height: 600))
      return recentPayload.backgroundStyle.toBackgroundStyle() != .none
    }
    return false
  }

  /// Fixed id for the synthetic "Recent backdrop" preset; never stored in the preset list.
  private static let recentBackdropPresetID = UUID(uuidString: "00000000-0000-0000-0000-0000000BEA07")!

  /// Pre-warms the default preset's blurred wallpaper off-main so even the first screenshot
  /// after launch hits the wallpaper cache in <1ms.
  func warmUpDefaultPresetWallpaperIfNeeded() {
    let presets = presetStore.loadPresets()
    let savedPreset = presetStore.loadDefaultPresetId(validating: presets)
      .flatMap { id in presets.first(where: { $0.id == id }) }
    guard let preset = resolvedPreset(from: savedPreset, forImageSize: CGSize(width: 800, height: 600)),
          let target = resolveCustomWallpaperTarget(for: preset.payload.canvasEffects) else {
      return
    }
    let scope = fileAccess.beginAccessingURL(target.url)
    Task.detached(priority: .utility) {
      _ = AnnotateExporter.cachedWallpaperCGImage(at: target.url, blurSpec: target.blurSpec)
      await MainActor.run {
        scope.stop()
      }
    }
  }

  /// Off-main preset auto-apply used by post-capture pipelines and automations.
  /// Reuses in-memory `CGImage` + PNG bytes from `CaptureInMemoryImageStore` (eliminating
  /// redundant disk read + PNG decode), renders canvas effects & encodes off `@MainActor`,
  /// and caches the rendered result back in RAM for instant clipboard copy & Annotate open.
  func applyDefaultPresetIfNeededAsync(to url: URL) async -> AnnotationSessionData? {
    let savedDefaultPreset: AnnotateCanvasPreset? = {
      let presets = presetStore.loadPresets()
      guard let id = presetStore.loadDefaultPresetId(validating: presets) else { return nil }
      return presets.first(where: { $0.id == id })
    }()

    guard savedDefaultPreset != nil || presetStore.autoAppliesRecentBackdrop else {
      return nil
    }

    let cachedEntry = CaptureInMemoryImageStore.shared.entry(for: url)
    let fileExists = cachedEntry != nil || FileManager.default.fileExists(atPath: url.path)
    guard fileExists else {
      DiagnosticLogger.shared.log(
        .warning,
        .annotate,
        "Screenshot preset auto-apply skipped; file missing",
        context: ["fileName": url.lastPathComponent]
      )
      return nil
    }

    // Acquire security scope on MainActor around the off-main read/write so sandboxed export folders stay accessible.
    let readScope = cachedEntry?.encodedData == nil ? fileAccess.beginAccessingURL(url) : nil
    let writeScope = fileAccess.beginAccessingURL(url.deletingLastPathComponent())
    defer {
      readScope?.stop()
      writeScope.stop()
    }

    let resolvedSource: (cgImage: CGImage, logicalSize: CGSize, scale: CGFloat, originalData: Data)?
    if let cachedEntry {
      let originalData: Data
      if let cachedBytes = cachedEntry.encodedData {
        originalData = cachedBytes
      } else if let readBytes = await Task.detached(priority: .userInitiated, operation: {
        try? Data(contentsOf: url)
      }).value {
        originalData = readBytes
      } else {
        return nil
      }
      resolvedSource = (cachedEntry.cgImage, cachedEntry.logicalSize, cachedEntry.scaleFactor, originalData)
    } else {
      let loaded: (CGImage, CGSize, CGFloat, Data)? = await Task.detached(priority: .userInitiated) {
        guard let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
          return nil
        }
        let scale = Self.imageScaleFromProperties(source: source)
        let size = CGSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
        return (cgImage, size, scale, data)
      }.value
      resolvedSource = loaded
    }

    guard let source = resolvedSource else {
      DiagnosticLogger.shared.log(
        .warning,
        .annotate,
        "Screenshot preset auto-apply skipped; image load failed",
        context: ["fileName": url.lastPathComponent]
      )
      return nil
    }

    guard let preset = resolvedPreset(from: savedDefaultPreset, forImageSize: source.logicalSize) else {
      return nil
    }
    let effects = preset.payload.canvasEffects
    guard Self.defaultPresetChangesCanvas(preset.payload) else {
      DiagnosticLogger.shared.log(
        .debug,
        .annotate,
        "Screenshot preset auto-apply skipped; preset leaves image unchanged",
        context: ["fileName": url.lastPathComponent, "preset": preset.name]
      )
      return nil
    }

    let wallpaperTarget = resolveCustomWallpaperTarget(for: effects)
    let wallpaperScope = wallpaperTarget.map { fileAccess.beginAccessingURL($0.url) }
    defer {
      wallpaperScope?.stop()
    }
    let fileExtension = url.pathExtension
    let renderResult: (cgImage: CGImage, scale: CGFloat, encodedData: Data)? = await Task.detached(priority: .userInitiated) {
      let resolvedWallpaperCGImage = wallpaperTarget.flatMap {
        AnnotateExporter.cachedWallpaperCGImage(at: $0.url, blurSpec: $0.blurSpec)
      }
      guard let rendered = AnnotateExporter.renderCanvasEffectsCGImage(
        sourceCGImage: source.cgImage,
        logicalSize: source.logicalSize,
        scale: source.scale,
        effects: effects,
        resolvedWallpaper: resolvedWallpaperCGImage
      ),
      let renderedData = AnnotateExporter.imageData(
        from: rendered.image,
        scale: rendered.scale,
        for: fileExtension
      ) else {
        return nil
      }
      do {
        try renderedData.write(to: url, options: .atomic)
      } catch {
        return nil
      }
      return (rendered.image, rendered.scale, renderedData)
    }.value

    guard let renderResult else {
      DiagnosticLogger.shared.log(
        .error,
        .annotate,
        "Screenshot preset auto-apply failed; off-main render or write failed",
        context: ["fileName": url.lastPathComponent, "preset": preset.name]
      )
      return nil
    }

    CaptureInMemoryImageStore.shared.store(
      url: url,
      cgImage: renderResult.cgImage,
      scaleFactor: renderResult.scale,
      encodedData: renderResult.encodedData
    )

    DiagnosticLogger.shared.log(
      .info,
      .annotate,
      "Screenshot preset auto-applied",
      context: ["fileName": url.lastPathComponent, "preset": preset.name]
    )

    let predecodedSourceImage = NSImage(cgImage: source.cgImage, size: source.logicalSize)
    return AnnotationSessionData(
      originalImageData: source.originalData,
      annotations: [],
      canvasEffects: effects,
      selectedCanvasPresetId: preset.id == Self.recentBackdropPresetID ? nil : preset.id,
      isSelectedCanvasPresetDirty: false,
      cropRect: nil,
      sourceLogicalSize: source.logicalSize,
      predecodedSourceImage: predecodedSourceImage
    )
  }

  private nonisolated static func imageScaleFromProperties(source: CGImageSource) -> CGFloat {
    guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
      return 1.0
    }
    if let dpiWidth = props[kCGImagePropertyDPIWidth] as? Double, dpiWidth > 72.0 {
      return max(1.0, CGFloat((dpiWidth / 72.0).rounded()))
    }
    return 1.0
  }

  private func resolveCustomWallpaperTarget(
    for effects: AnnotationCanvasEffects
  ) -> (url: URL, blurSpec: AnnotateExporter.WallpaperBlurSpec)? {
    let url: URL?
    let preferBlurred: Bool
    switch effects.backgroundStyle {
    case .wallpaper(let wallpaperURL) where wallpaperURL.scheme != "preset":
      url = wallpaperURL
      preferBlurred = effects.isBlurredBackgroundEnabled
    case .blurred(let wallpaperURL):
      url = wallpaperURL
      preferBlurred = true
    default:
      return nil
    }
    guard let url else { return nil }
    let resolvedURL = SystemWallpaperManager.shared.resolveDisplayURL(for: url) ?? url
    let blurSpec: AnnotateExporter.WallpaperBlurSpec
    if let customBlur = effects.wallpaperAdjustments.customBlurRadius, customBlur > 0.1 {
      blurSpec = .custom(customBlur)
    } else if preferBlurred {
      blurSpec = .preset(effects.blurredBackgroundEffect)
    } else {
      blurSpec = .none
    }
    return (resolvedURL, blurSpec)
  }

  private func resolveCustomWallpaperCGImage(for effects: AnnotationCanvasEffects) -> CGImage? {
    guard let target = resolveCustomWallpaperTarget(for: effects) else { return nil }
    return fileAccess.withScopedAccess(to: target.url) {
      AnnotateExporter.cachedWallpaperCGImage(at: target.url, blurSpec: target.blurSpec)
    }
  }

  func applyDefaultPresetIfNeeded(to url: URL) -> AnnotationSessionData? {
    let savedDefaultPreset: AnnotateCanvasPreset? = {
      let presets = presetStore.loadPresets()
      guard let id = presetStore.loadDefaultPresetId(validating: presets) else { return nil }
      return presets.first(where: { $0.id == id })
    }()

    guard savedDefaultPreset != nil || presetStore.autoAppliesRecentBackdrop else {
      return nil
    }

    guard FileManager.default.fileExists(atPath: url.path) else {
      DiagnosticLogger.shared.log(
        .warning,
        .annotate,
        "Screenshot preset auto-apply skipped; file missing",
        context: ["fileName": url.lastPathComponent]
      )
      return nil
    }

    let originalImageData: Data
    do {
      originalImageData = try fileAccess.withScopedAccess(to: url) {
        try Data(contentsOf: url)
      }
    } catch {
      DiagnosticLogger.shared.logError(
        .annotate,
        error,
        "Screenshot preset auto-apply skipped; original read failed",
        context: ["fileName": url.lastPathComponent]
      )
      return nil
    }

    guard let sourceImage = AnnotateState.loadImageWithCorrectScale(from: originalImageData) else {
      DiagnosticLogger.shared.log(
        .warning,
        .annotate,
        "Screenshot preset auto-apply skipped; image load failed",
        context: ["fileName": url.lastPathComponent]
      )
      return nil
    }

    guard let preset = resolvedPreset(from: savedDefaultPreset, forImageSize: sourceImage.size) else { return nil }
    let effects = preset.payload.canvasEffects

    guard Self.defaultPresetChangesCanvas(preset.payload) else {
      DiagnosticLogger.shared.log(
        .debug,
        .annotate,
        "Screenshot preset auto-apply skipped; preset leaves image unchanged",
        context: ["fileName": url.lastPathComponent, "preset": preset.name]
      )
      return nil
    }

    guard let renderedImage = AnnotateExporter.renderCanvasEffects(sourceImage: sourceImage, effects: effects),
          let renderedData = AnnotateExporter.imageData(from: renderedImage, for: url.pathExtension) else {
      DiagnosticLogger.shared.log(
        .error,
        .annotate,
        "Screenshot preset auto-apply failed; render returned no data",
        context: ["fileName": url.lastPathComponent, "preset": preset.name]
      )
      return nil
    }

    do {
      try fileAccess.withScopedAccess(to: url.deletingLastPathComponent()) {
        try renderedData.write(to: url, options: .atomic)
      }
    } catch {
      DiagnosticLogger.shared.logError(
        .annotate,
        error,
        "Screenshot preset auto-apply failed; write failed",
        context: ["fileName": url.lastPathComponent, "preset": preset.name]
      )
      return nil
    }

    DiagnosticLogger.shared.log(
      .info,
      .annotate,
      "Screenshot preset auto-applied",
      context: ["fileName": url.lastPathComponent, "preset": preset.name]
    )

    return AnnotationSessionData(
      originalImageData: originalImageData,
      annotations: [],
      canvasEffects: effects,
      // The synthetic recent-backdrop preset is not in the editor's preset list.
      selectedCanvasPresetId: preset.id == Self.recentBackdropPresetID ? nil : preset.id,
      isSelectedCanvasPresetDirty: false,
      cropRect: nil,
      sourceLogicalSize: sourceImage.size,
      predecodedSourceImage: sourceImage
    )
  }

  // MARK: - Automation steps

  /// The preset with `id`, or the default preset when `id` is nil.
  func preset(id: UUID?) -> AnnotateCanvasPreset? {
    let presets = presetStore.loadPresets()
    let wanted = id ?? presetStore.loadDefaultPresetId(validating: presets)
    guard let wanted else { return nil }
    return presets.first { $0.id == wanted }
  }

  /// Renders `preset` over `source` into `destination` (the source is untouched).
  /// Returns `nil` without writing when the preset leaves the image unchanged.
  func apply(_ preset: AnnotateCanvasPreset, from source: URL, writingTo destination: URL) throws -> AnnotationSessionData? {
    guard Self.defaultPresetChangesCanvas(preset.payload) else { return nil }
    let originalImageData = try fileAccess.withScopedAccess(to: source) {
      try Data(contentsOf: source)
    }
    guard let sourceImage = AnnotateState.loadImageWithCorrectScale(from: originalImageData) else {
      throw AutomationStepError.noFile
    }
    let effects = preset.payload.canvasEffects
    guard let renderedImage = AnnotateExporter.renderCanvasEffects(sourceImage: sourceImage, effects: effects),
          let renderedData = AnnotateExporter.imageData(from: renderedImage, for: destination.pathExtension)
    else {
      throw AutomationStepError.renderFailed
    }
    try renderedData.write(to: destination, options: .atomic)
    DiagnosticLogger.shared.log(
      .info,
      .annotate,
      "Automation canvas preset applied",
      context: ["fileName": source.lastPathComponent, "preset": preset.name]
    )
    return AnnotationSessionData(
      originalImageData: originalImageData,
      annotations: [],
      canvasEffects: effects,
      selectedCanvasPresetId: preset.id,
      isSelectedCanvasPresetDirty: false,
      cropRect: nil,
      sourceLogicalSize: sourceImage.size,
      predecodedSourceImage: sourceImage
    )
  }

  private static func defaultPresetChangesCanvas(_ payload: AnnotateCanvasPresetPayload) -> Bool {
    emptyCanvasPresetPayload.approximatelyEquals(payload) == false
  }
}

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

  /// Fixed id for the synthetic "Recent backdrop" preset; never stored in the preset list.
  private static let recentBackdropPresetID = UUID(uuidString: "00000000-0000-0000-0000-0000000BEA07")!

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

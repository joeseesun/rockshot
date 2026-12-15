//
//  InlineAreaAnnotateSession+Handoffs.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 InlineAreaAnnotateSession 内部状态、ScreenCaptureManager、AnnotationSessionStore、AnnotateManager 与 RecordingOutputMode。
 * [OUTPUT]: 提供选区悬浮会话向「同区录视频 / 录 GIF」以及「桌面美化编辑器（展开背景侧栏）」的接力动作。
 * [POS]: InlineAreaAnnotateSession 的跨能力接力扩展，实现 PixPin 式截图与录屏统一入口，同时保持截图期零视频编码开销。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import CoreGraphics

extension InlineAreaAnnotateSession {
  var hasRecordingHandoff: Bool {
    onStartRecording != nil
  }

  var canStartRecording: Bool {
    phase == .annotating
      && selectionRect != nil
      && !isIntelligenceBusy
      && onStartRecording != nil
  }

  /// Tear down the frozen screenshot overlay and hand the exact selected region
  /// directly into recording (immediately starting by default, or opening the
  /// pre-record setup toolbar when `autoStart` is false).
  func startRecording(outputMode: RecordingOutputMode, autoStart: Bool = true) {
    state.flushPendingWheelTransaction()
    guard canStartRecording,
          let localRect = selectionRect,
          let handoff = onStartRecording else { return }
    let targetScreenRect = screenRect(for: localRect)
    teardownSession(closeWindow: true)
    handoff(targetScreenRect, outputMode, autoStart)
  }

  /// Persist the clean source image + in-progress vector annotations and open
  /// the desktop Annotate window with the backdrop beautify studio expanded.
  func openInStudioEditor() async {
    guard phase == .annotating, !isIntelligenceBusy else { return }
    state.flushPendingWheelTransaction()
    state.commitTextEditing()
    stopIntelligence()

    if let selectionRect, let crop = cropImage(for: selectionRect) {
      self.selectionRect = crop.localRect
      state.replaceSourceImagePreservingAnnotations(crop.image)
    }

    guard let sourceImage = state.sourceImage,
          let cgImage = AnnotateExporter.bestCGImage(from: sourceImage),
          let originalImageData = AnnotateExporter.imageData(from: sourceImage, for: "png") else {
      return
    }

    let sessionData = AnnotationSessionData(
      originalImageData: originalImageData,
      annotations: state.annotations,
      canvasEffects: state.canvasEffectsSnapshot,
      selectedCanvasPresetId: state.selectedCanvasPresetId,
      isSelectedCanvasPresetDirty: state.isSelectedCanvasPresetDirty,
      cropRect: state.cropRect,
      isCutoutApplied: state.isCutoutApplied,
      sourceLogicalSize: sourceImage.size,
      excludesTranslationsFromExport: !state.includesTranslationsInExport,
      cropBaselineFootprints: state.cropBaselineFootprints,
      imageAdjustments: state.imageAdjustments,
      predecodedSourceImage: sourceImage
    )

    cursorHider.showAll()
    NSCursor.arrow.set()
    for window in windows.allObjects {
      window.orderOut(nil)
    }

    let result = await ScreenCaptureManager.shared.saveProcessedImage(
      cgImage,
      to: saveDirectory,
      format: outputFormat,
      scaleFactor: Self.imageScale(sourceImage),
      emitCompletion: false,
      context: context
    )

    complete(result)
    guard case .success(let url) = result else { return }

    _ = await AnnotationSessionStore.shared.persistOffMain(sessionData, for: url)
    AnnotateManager.shared.openAnnotation(
      url: url,
      sessionData: sessionData,
      revealBackdropStudio: true
    )
    NSApp.activate(ignoringOtherApps: true)
  }
}

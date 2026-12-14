//
//  VideoEditorZoomCompositor.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AVFoundation、CoreImage、CoreVideo、SwiftUI，以及 ZoomSegment、VideoEditorAutoFocusEngine、VideoEditorMotionBlurEngine、VideoEditorFrameInsetHelper、AnnotateBackdropRenderer 与 AnnotateOuterCorner。
 * [OUTPUT]: 提供 ZoomCompositor、ZoomVideoCompositionInstruction 与 ZoomVideoCompositorClass（导出逐帧弹簧缩放、动态模糊、内补边 inset、圆角背景、阴影、细线/玻璃边框、外框圆角与 Studio 图层合成）。
 * [POS]: VideoEditor/Services 的导出视频合成器，实现 AVVideoCompositing 协议。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AVFoundation
import CoreImage
import CoreVideo
import SwiftUI

/// Compositor that applies zoom effects during video export
class ZoomCompositor {
  // MARK: - Properties

  private let zooms: [ZoomSegment]
  private let autoFocusPaths: [UUID: [AutoFocusCameraSample]]
  private let renderSize: CGSize
  private let frameDuration: CMTime
  private let transitionDuration: TimeInterval

  // Background properties
  private let backgroundStyle: BackgroundStyle
  private let backgroundPadding: CGFloat
  private let backgroundInset: CGFloat
  private let shadowIntensity: CGFloat
  private let cornerRadius: CGFloat
  private let outerCornerRadius: CGFloat?
  private let frameStyle: CanvasFrameStyle
  private let autoBackdropSpec: BackdropSpec?
  private let studioRecipe: VideoEditorStudioRecipe
  private let motionBlur: VideoEditorMotionBlurSettings
  let paddedRenderSize: CGSize

  // MARK: - Initialization

  init(
    zooms: [ZoomSegment],
    autoFocusPaths: [UUID: [AutoFocusCameraSample]] = [:],
    renderSize: CGSize,
    frameDuration: CMTime = CMTime(value: 1, timescale: 30),
    transitionDuration: TimeInterval = ZoomCalculator.defaultTransitionDuration,
    backgroundStyle: BackgroundStyle = .none,
    backgroundPadding: CGFloat = 0,
    backgroundInset: CGFloat = 0,
    shadowIntensity: CGFloat = 0,
    cornerRadius: CGFloat = 0,
    outerCornerRadius: CGFloat? = nil,
    frameStyle: CanvasFrameStyle = .none,
    autoBackdropSpec: BackdropSpec? = nil,
    studioRecipe: VideoEditorStudioRecipe = .empty,
    motionBlur: VideoEditorMotionBlurSettings = .disabled
  ) {
    self.zooms = zooms.filter(\.isEnabled)
    self.autoFocusPaths = autoFocusPaths
    self.renderSize = renderSize
    self.frameDuration = frameDuration
    self.transitionDuration = ZoomCalculator.clampTransitionDuration(transitionDuration)
    self.backgroundStyle = backgroundStyle
    self.backgroundPadding = backgroundPadding
    self.backgroundInset = VideoEditorFrameInsetHelper.clampInset(backgroundInset)
    self.shadowIntensity = min(max(shadowIntensity, 0), 1)
    self.cornerRadius = cornerRadius
    self.outerCornerRadius = outerCornerRadius
    self.frameStyle = VideoEditorFrameInsetHelper.sanitizedFrameStyle(frameStyle)
    self.autoBackdropSpec = autoBackdropSpec
    self.studioRecipe = studioRecipe
    self.motionBlur = motionBlur

    // Calculate padded render size
    if backgroundStyle != .none, backgroundPadding > 0 {
      paddedRenderSize = CGSize(
        width: renderSize.width + (backgroundPadding * 2),
        height: renderSize.height + (backgroundPadding * 2)
      )
    } else {
      paddedRenderSize = renderSize
    }
  }

  // MARK: - Video Composition Creation

  /// Create a video composition that applies zoom effects.
  /// - Parameters:
  ///   - screenTrackID: The screen-recording track. Required whenever the asset carries
  ///     more than one video track (e.g. a camera sidecar), so the compositor never
  ///     mistakes an auxiliary track for the screen. `nil` keeps the legacy
  ///     single-track behaviour (first video track).
  ///   - auxiliaryTrackIDs: Extra video tracks Studio layers read, keyed by role.
  func createVideoComposition(
    for asset: AVAsset,
    timeRange: CMTimeRange,
    screenTrackID: CMPersistentTrackID? = nil,
    auxiliaryTrackIDs: [VideoEditorStudioAuxiliaryTrack: CMPersistentTrackID] = [:]
  ) async throws -> AVMutableVideoComposition {
    DiagnosticLogger.shared.log(
      .debug,
      .export,
      "Creating zoom video composition",
      context: [
        "renderSize": "\(Int(renderSize.width))x\(Int(renderSize.height))",
        "zoomCount": "\(zooms.count)",
      ]
    )

    let videoComposition = AVMutableVideoComposition()
    videoComposition.renderSize = renderSize
    videoComposition.frameDuration = frameDuration

    let videoTracks = try await asset.loadTracks(withMediaType: .video)
    let resolvedScreenTrackID = try Self.resolveScreenTrackID(
      explicit: screenTrackID,
      available: videoTracks.map(\.trackID),
      auxiliary: Array(auxiliaryTrackIDs.values)
    )

    // Create instruction covering the entire time range
    let frameDurationSeconds = CMTimeGetSeconds(frameDuration)
    let resolvedFrameDuration = frameDurationSeconds.isFinite && frameDurationSeconds > 0
      ? frameDurationSeconds
      : (1.0 / 30.0)
    let instruction = ZoomVideoCompositionInstruction(
      timeRange: timeRange,
      zooms: zooms,
      autoFocusPaths: autoFocusPaths,
      trackID: resolvedScreenTrackID,
      renderSize: renderSize,
      transitionDuration: transitionDuration,
      backgroundStyle: backgroundStyle,
      backgroundPadding: backgroundPadding,
      backgroundInset: backgroundInset,
      shadowIntensity: shadowIntensity,
      cornerRadius: cornerRadius,
      outerCornerRadius: outerCornerRadius,
      frameStyle: frameStyle,
      autoBackdropSpec: autoBackdropSpec,
      paddedRenderSize: paddedRenderSize,
      studioRecipe: studioRecipe,
      auxiliaryTrackIDs: auxiliaryTrackIDs,
      motionBlur: motionBlur,
      frameDurationSeconds: resolvedFrameDuration
    )

    videoComposition.instructions = [instruction]
    videoComposition.customVideoCompositorClass = ZoomVideoCompositorClass.self

    return videoComposition
  }

  /// Picks the screen track. With auxiliary tracks present the caller must name the
  /// screen track explicitly; "first video track" is only safe for single-track assets.
  nonisolated static func resolveScreenTrackID(
    explicit: CMPersistentTrackID?,
    available: [CMPersistentTrackID],
    auxiliary: [CMPersistentTrackID]
  ) throws -> CMPersistentTrackID {
    if let explicit {
      guard available.contains(explicit), !auxiliary.contains(explicit) else {
        DiagnosticLogger.shared.log(.error, .export, "Zoom compositor screen track missing", context: [
          "expectedTrackID": "\(explicit)",
          "availableTrackCount": "\(available.count)",
        ])
        throw ZoomCompositorError.trackMismatch(expected: explicit, available: available)
      }
      return explicit
    }
    guard auxiliary.isEmpty else {
      throw ZoomCompositorError.trackMismatch(expected: kCMPersistentTrackID_Invalid, available: available)
    }
    guard let first = available.first else {
      DiagnosticLogger.shared.log(.error, .export, "Zoom compositor failed; source video track missing")
      throw ZoomCompositorError.noVideoTrack
    }
    return first
  }

  // MARK: - Errors

  enum ZoomCompositorError: Error, LocalizedError {
    case noVideoTrack
    case compositionFailed
    case trackMismatch(expected: CMPersistentTrackID, available: [CMPersistentTrackID])

    var errorDescription: String? {
      switch self {
      case .noVideoTrack:
        L10n.ZoomCompositor.noVideoTrack
      case .compositionFailed:
        L10n.ZoomCompositor.compositionFailed
      case .trackMismatch(let expected, let available):
        L10n.ZoomCompositor.trackMismatch(
          String(expected),
          available.map(String.init(describing:)).joined(separator: ", ")
        )
      }
    }
  }
}

// MARK: - Custom Video Composition Instruction

class ZoomVideoCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol {
  let timeRange: CMTimeRange
  let zooms: [ZoomSegment]
  let autoFocusPaths: [UUID: [AutoFocusCameraSample]]
  let trackID: CMPersistentTrackID
  let renderSize: CGSize
  let transitionDuration: TimeInterval
  let backgroundStyle: BackgroundStyle
  let hasBackground: Bool
  let backgroundPadding: CGFloat
  let backgroundInset: CGFloat
  let shadowIntensity: CGFloat
  let cornerRadius: CGFloat
  let outerCornerRadius: CGFloat?
  let frameStyle: CanvasFrameStyle
  let autoBackdropSpec: BackdropSpec?
  let paddedRenderSize: CGSize
  let studioRecipe: VideoEditorStudioRecipe
  /// Auxiliary video tracks (camera sidecar, ...) Studio layers read. Never used as a
  /// stand-in for the screen track.
  let auxiliaryTrackIDs: [VideoEditorStudioAuxiliaryTrack: CMPersistentTrackID]
  let motionBlur: VideoEditorMotionBlurSettings
  let frameDurationSeconds: TimeInterval

  var hasCardEffects: Bool {
    hasBackground
      || backgroundInset > 0
      || frameStyle != .none
      || (backgroundStyle != .none && (cornerRadius > 0 || shadowIntensity > 0))
  }

  var resolvedOuterCornerRadius: CGFloat {
    guard hasBackground else { return 0 }
    return AnnotateOuterCorner.resolved(
      manual: outerCornerRadius,
      innerRadius: cornerRadius,
      padding: backgroundPadding
    )
  }

  var enablePostProcessing: Bool {
    true
  }

  var containsTweening: Bool {
    true
  }

  var requiredSourceTrackIDs: [NSValue]? {
    // Must return NSNumber (which is a subclass of NSValue) for track IDs
    // AVFoundation calls intValue on these objects. Screen track first.
    let auxiliary = auxiliaryTrackIDs
      .sorted { $0.key.rawValue < $1.key.rawValue }
      .map(\.value)
      .filter { $0 != trackID }
    return ([trackID] + auxiliary).map { NSNumber(value: $0) }
  }

  /// Layers draw something, so the compositor must not pass frames through untouched.
  var hasStudioLayers: Bool { studioRecipe.hasActiveLayers }

  var passthroughTrackID: CMPersistentTrackID {
    kCMPersistentTrackID_Invalid
  }

  init(
    timeRange: CMTimeRange,
    zooms: [ZoomSegment],
    autoFocusPaths: [UUID: [AutoFocusCameraSample]],
    trackID: CMPersistentTrackID,
    renderSize: CGSize,
    transitionDuration: TimeInterval,
    backgroundStyle: BackgroundStyle = .none,
    backgroundPadding: CGFloat = 0,
    backgroundInset: CGFloat = 0,
    shadowIntensity: CGFloat = 0,
    cornerRadius: CGFloat = 0,
    outerCornerRadius: CGFloat? = nil,
    frameStyle: CanvasFrameStyle = .none,
    autoBackdropSpec: BackdropSpec? = nil,
    paddedRenderSize: CGSize? = nil,
    studioRecipe: VideoEditorStudioRecipe = .empty,
    auxiliaryTrackIDs: [VideoEditorStudioAuxiliaryTrack: CMPersistentTrackID] = [:],
    motionBlur: VideoEditorMotionBlurSettings = .disabled,
    frameDurationSeconds: TimeInterval = 1.0 / 30.0
  ) {
    self.timeRange = timeRange
    self.zooms = zooms
    self.autoFocusPaths = autoFocusPaths
    self.trackID = trackID
    self.renderSize = renderSize
    self.transitionDuration = transitionDuration
    self.backgroundStyle = backgroundStyle
    switch backgroundStyle {
    case .none:
      hasBackground = false
    default:
      hasBackground = backgroundPadding > 0
    }
    self.backgroundPadding = backgroundPadding
    self.backgroundInset = VideoEditorFrameInsetHelper.clampInset(backgroundInset)
    self.shadowIntensity = min(max(shadowIntensity, 0), 1)
    self.cornerRadius = cornerRadius
    self.outerCornerRadius = outerCornerRadius
    self.frameStyle = VideoEditorFrameInsetHelper.sanitizedFrameStyle(frameStyle)
    self.autoBackdropSpec = autoBackdropSpec
    self.paddedRenderSize = paddedRenderSize ?? renderSize
    self.studioRecipe = studioRecipe
    self.auxiliaryTrackIDs = auxiliaryTrackIDs
    self.motionBlur = motionBlur
    self.frameDurationSeconds = frameDurationSeconds
    super.init()
  }
}

// MARK: - Custom Video Compositor

class ZoomVideoCompositorClass: NSObject, AVVideoCompositing {
  private let minimumRenderableZoomLevel: CGFloat = 1.0001

  /// Required properties
  var sourcePixelBufferAttributes: [String: any Sendable]? {
    [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferMetalCompatibilityKey as String: true,
    ]
  }

  var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
    [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferMetalCompatibilityKey as String: true,
    ]
  }

  var supportsWideColorSourceFrames: Bool {
    false
  }

  var supportsHDRSourceFrames: Bool {
    false
  }

  private var renderContext: AVVideoCompositionRenderContext?
  private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
  private let queue = DispatchQueue(label: "ai.qiaomu.rockshot.zoomcompositor")

  // Wallpaper cache to avoid loading from disk on every frame
  private var cachedWallpaperURL: URL?
  private var cachedWallpaperSize: CGSize?
  private var cachedScaledWallpaper: CIImage?

  // Blurred wallpaper cache
  private var cachedBlurredURL: URL?
  private var cachedBlurredSize: CGSize?
  private var cachedBlurredWallpaper: CIImage?

  private let frameCache = VideoEditorCompositorFrameCache()

  // MARK: - AVVideoCompositing Protocol

  func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
    queue.sync {
      renderContext = newRenderContext
      // Clear wallpaper cache if size changed to ensure correct scaling
      if cachedWallpaperSize != newRenderContext.size {
        cachedScaledWallpaper = nil
        cachedBlurredWallpaper = nil
      }
    }
  }

  func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
    queue.async { [weak self] in
      self?.processRequest(request)
    }
  }

  func cancelAllPendingVideoCompositionRequests() {
    // No pending requests to cancel
  }

  // MARK: - Frame Processing

  private var frameCount = 0

  private func processRequest(_ request: AVAsynchronousVideoCompositionRequest) {
    frameCount += 1
    let currentTime = CMTimeGetSeconds(request.compositionTime)

    guard let instruction = request.videoCompositionInstruction as? ZoomVideoCompositionInstruction else {
      DiagnosticLogger.shared.log(
        .error,
        .export,
        "Zoom compositor request failed; invalid instruction type",
        context: ["frame": "\(frameCount)"]
      )
      request.finish(with: ZoomCompositor.ZoomCompositorError.compositionFailed)
      return
    }

    guard let sourceBuffer = request.sourceFrame(byTrackID: instruction.trackID) else {
      // Try to find any available source frame as fallback
      let availableTrackIDs = request.sourceTrackIDs.map(\.int32Value)
      DiagnosticLogger.shared.log(
        .error,
        .export,
        "Zoom compositor source frame missing",
        context: [
          "frame": "\(frameCount)",
          "expectedTrackID": "\(instruction.trackID)",
          "availableTrackCount": "\(availableTrackIDs.count)",
        ]
      )

      // Try fallback: use first available track that is not an auxiliary (camera, ...)
      // track — passing a camera frame through as the screen would be worse than failing.
      let auxiliaryIDs = Set(instruction.auxiliaryTrackIDs.values)
      if let firstTrackID = availableTrackIDs.first(where: { !auxiliaryIDs.contains($0) }),
         let fallbackBuffer = request.sourceFrame(byTrackID: firstTrackID) {
        request.finish(withComposedVideoFrame: fallbackBuffer)
        return
      }

      request.finish(with: ZoomCompositor.ZoomCompositorError.trackMismatch(
        expected: instruction.trackID,
        available: availableTrackIDs
      ))
      return
    }

    let cameraState = VideoEditorAutoFocusEngine.resolvedCameraState(
      at: currentTime,
      segments: instruction.zooms,
      autoFocusPaths: instruction.autoFocusPaths,
      transitionDuration: instruction.transitionDuration
    )
    let zoomLevel = cameraState.zoomLevel
    let zoomCenter = cameraState.center
    let sourceSize = CGSize(
      width: CVPixelBufferGetWidth(sourceBuffer),
      height: CVPixelBufferGetHeight(sourceBuffer)
    )
    let shutterPlan = VideoEditorMotionBlurEngine.shutterPlan(
      at: currentTime,
      frameDuration: instruction.frameDurationSeconds,
      frameSize: sourceSize,
      segments: instruction.zooms,
      autoFocusPaths: instruction.autoFocusPaths,
      transitionDuration: instruction.transitionDuration,
      settings: instruction.motionBlur,
      budget: .export
    )
    let needsCanvasFit = abs(sourceSize.width - instruction.renderSize.width) > 0.5
      || abs(sourceSize.height - instruction.renderSize.height) > 0.5

    // If no zoom, no active shutter motion blur, no card effects and no Studio layer, pass through original frame
    if zoomLevel <= minimumRenderableZoomLevel,
       !shutterPlan.isActive,
       !instruction.hasCardEffects,
       !needsCanvasFit,
       !instruction.hasStudioLayers {
      request.finish(withComposedVideoFrame: sourceBuffer)
      return
    }

    // Apply zoom, true shutter-angle motion blur, and/or background effect
    guard let outputBuffer = applyEffects(
      to: sourceBuffer,
      zoomLevel: zoomLevel,
      center: zoomCenter,
      shutterPlan: shutterPlan,
      instruction: instruction,
      outputTime: currentTime,
      auxiliaryFrames: auxiliaryFrames(for: instruction, request: request)
    ) else {
      if frameCount == 1 || frameCount % 30 == 0 {
        DiagnosticLogger.shared.log(
          .warning,
          .export,
          "Zoom compositor effects failed; passed through source frame",
          context: ["frame": "\(frameCount)"]
        )
      }
      request.finish(withComposedVideoFrame: sourceBuffer)
      return
    }

    request.finish(withComposedVideoFrame: outputBuffer)
  }

  private func applyEffects(
    to sourceBuffer: CVPixelBuffer,
    zoomLevel: CGFloat,
    center: CGPoint,
    shutterPlan: VideoEditorMotionBlurEngine.ShutterPlan,
    instruction: ZoomVideoCompositionInstruction,
    outputTime: TimeInterval,
    auxiliaryFrames: [VideoEditorStudioAuxiliaryTrack: CVPixelBuffer]
  ) -> CVPixelBuffer? {
    // Create CIImage from source buffer
    var processedImage = CIImage(cvPixelBuffer: sourceBuffer)
    let sourceExtent = processedImage.extent

    // Studio source-space layers (cursor, clicks) ride along with the screen into zoom.
    processedImage = compositeSourceSpaceLayers(
      processedImage,
      outputTime: outputTime,
      instruction: instruction,
      auxiliaryFrames: auxiliaryFrames
    )

    // True physical shutter-angle motion blur renders zoom + temporal sub-frame accumulation in one GPU pass.
    var sampledCropRect: CGRect?
    if shutterPlan.isActive {
      if zoomLevel > minimumRenderableZoomLevel {
        sampledCropRect = ZoomCalculator.calculateCropRect(
          center: center,
          zoomLevel: zoomLevel,
          frameSize: sourceExtent.size
        )
      }
      processedImage = VideoEditorMotionBlurEngine.renderZoomedWithShutterMotionBlur(
        sourceImage: processedImage,
        shutterPlan: shutterPlan
      )
    } else if zoomLevel > minimumRenderableZoomLevel {
      let cropRect = ZoomCalculator.calculateCropRect(
        center: center,
        zoomLevel: zoomLevel,
        frameSize: sourceExtent.size
      )
      sampledCropRect = cropRect
      let croppedImage = processedImage.cropped(to: cropRect)
      let scaleX = sourceExtent.width / cropRect.width
      let scaleY = sourceExtent.height / cropRect.height
      processedImage = croppedImage
        .transformed(by: CGAffineTransform(translationX: -cropRect.origin.x, y: -cropRect.origin.y))
        .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
    }

    let fittedCardRect = VideoEditorExportLayout.aspectFitRect(
      sourceSize: processedImage.extent.size,
      in: instruction.renderSize
    )
    let insetLayout = VideoEditorFrameInsetHelper.layout(
      cardRect: fittedCardRect,
      sourceSize: processedImage.extent.size,
      inset: instruction.backgroundInset
    )
    let videoContentRect = insetLayout.videoContentRect
    let needsCanvasFit = abs(videoContentRect.origin.x) > 0.5
      || abs(videoContentRect.origin.y) > 0.5
      || abs(videoContentRect.width - processedImage.extent.width) > 0.5
      || abs(videoContentRect.height - processedImage.extent.height) > 0.5

    if needsCanvasFit || instruction.hasCardEffects {
      processedImage = placeImageOnCanvas(
        processedImage,
        canvasSize: instruction.renderSize,
        fittedRect: videoContentRect
      )
    }

    let padding = instruction.hasBackground ? instruction.backgroundPadding : 0
    let paddedVideoRect = videoContentRect.offsetBy(dx: padding, dy: padding)

    if instruction.hasCardEffects {
      processedImage = frameCache.compositeCardAndBackdrop(
        cardContent: processedImage,
        sourceBuffer: sourceBuffer,
        sampledCropRect: sampledCropRect,
        fittedCardRect: fittedCardRect,
        insetLayout: insetLayout,
        renderSize: instruction.renderSize,
        paddedRenderSize: instruction.paddedRenderSize,
        padding: padding,
        hasBackground: instruction.hasBackground,
        hasCardEffects: instruction.hasCardEffects,
        cornerRadius: instruction.cornerRadius,
        outerCornerRadius: instruction.resolvedOuterCornerRadius,
        shadowIntensity: instruction.shadowIntensity,
        frameStyle: instruction.frameStyle,
        backgroundProvider: {
          createBackgroundImage(
            style: instruction.backgroundStyle,
            size: instruction.paddedRenderSize,
            autoSpec: instruction.autoBackdropSpec
          )
        }
      )
    }

    // Studio canvas-space layers (camera, captions) are never zoomed and align to the inner videoContentRect.
    processedImage = compositeCanvasSpaceLayers(
      processedImage,
      outputTime: outputTime,
      instruction: instruction,
      auxiliaryFrames: auxiliaryFrames,
      videoRect: paddedVideoRect
    )

    // Create output buffer
    guard let renderContext else { return nil }
    guard let outputBuffer = renderContext.newPixelBuffer() else { return nil }

    // Render to output buffer
    ciContext.render(processedImage, to: outputBuffer)

    return outputBuffer
  }

  // MARK: - Studio Layer Hooks

  /// Draws `.source` layers on the untouched source frame, before the zoom crop.
  private func compositeSourceSpaceLayers(
    _ image: CIImage,
    outputTime: TimeInterval,
    instruction: ZoomVideoCompositionInstruction,
    auxiliaryFrames: [VideoEditorStudioAuxiliaryTrack: CVPixelBuffer]
  ) -> CIImage {
    guard instruction.hasStudioLayers else { return image }
    return instruction.studioRecipe
      .composite(
        image,
        space: .source,
        outputTime: outputTime,
        auxiliaryFrames: auxiliaryFrames,
        frameDuration: instruction.frameDurationSeconds
      )
      .cropped(to: image.extent)
  }

  /// Draws `.canvas` layers on the final canvas, after background and padding.
  private func compositeCanvasSpaceLayers(
    _ image: CIImage,
    outputTime: TimeInterval,
    instruction: ZoomVideoCompositionInstruction,
    auxiliaryFrames: [VideoEditorStudioAuxiliaryTrack: CVPixelBuffer],
    videoRect: CGRect
  ) -> CIImage {
    guard instruction.hasStudioLayers else { return image }
    let canvasRect = CGRect(origin: .zero, size: instruction.paddedRenderSize)
    let base = image.extent.isInfinite ? image.cropped(to: canvasRect) : image
    return instruction.studioRecipe
      .composite(base, space: .canvas, outputTime: outputTime, auxiliaryFrames: auxiliaryFrames, videoRect: videoRect)
      .cropped(to: canvasRect)
  }

  /// Auxiliary frames only for tracks the active layers actually need.
  private func auxiliaryFrames(
    for instruction: ZoomVideoCompositionInstruction,
    request: AVAsynchronousVideoCompositionRequest
  ) -> [VideoEditorStudioAuxiliaryTrack: CVPixelBuffer] {
    guard instruction.hasStudioLayers else { return [:] }
    var frames: [VideoEditorStudioAuxiliaryTrack: CVPixelBuffer] = [:]
    for role in instruction.studioRecipe.requiredAuxiliaryTracks {
      guard let trackID = instruction.auxiliaryTrackIDs[role],
            let frame = request.sourceFrame(byTrackID: trackID) else { continue }
      frames[role] = frame
    }
    return frames
  }

  private func placeImageOnCanvas(_ image: CIImage, canvasSize: CGSize, fittedRect: CGRect) -> CIImage {
    let normalized = image.transformed(
      by: CGAffineTransform(translationX: -image.extent.origin.x, y: -image.extent.origin.y)
    )
    let scale = min(
      fittedRect.width / max(image.extent.width, 1),
      fittedRect.height / max(image.extent.height, 1)
    )
    let transformed = normalized
      .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      .transformed(by: CGAffineTransform(translationX: fittedRect.origin.x, y: fittedRect.origin.y))

    let canvasRect = CGRect(origin: .zero, size: canvasSize)
    let clearCanvas = CIImage(color: .clear).cropped(to: canvasRect)
    return transformed.composited(over: clearCanvas).cropped(to: canvasRect)
  }

  private func createBackgroundImage(
    style: BackgroundStyle,
    size: CGSize,
    autoSpec: BackdropSpec? = nil
  ) -> CIImage {
    let rect = CGRect(origin: .zero, size: size)

    switch style {
    case .none:
      return CIImage(color: .clear).cropped(to: rect)

    case .gradient(let preset):
      let spec = (preset == .auto ? autoSpec : nil) ?? preset.spec
      // Same renderer as the screenshot editor; the bitmap is cached per size.
      guard let backdrop = AnnotateBackdropRenderer.image(spec, pixelSize: size) else {
        return CIImage(color: .black).cropped(to: rect)
      }
      return CIImage(cgImage: backdrop).cropped(to: rect)

    case .customGradient(let recipe):
      guard let backdrop = AnnotateBackdropRenderer.image(recipe.backdropSpec, pixelSize: size) else {
        return CIImage(color: .black).cropped(to: rect)
      }
      return CIImage(cgImage: backdrop).cropped(to: rect)

    case .pattern(let pattern):
      guard let backdrop = AnnotateBackdropRenderer.image(pattern.backdropSpec, pixelSize: size) else {
        return CIImage(color: .black).cropped(to: rect)
      }
      return CIImage(cgImage: backdrop).cropped(to: rect)

    case .solidColor(let color):
      let ciColor = CIColor(color: NSColor(color)) ?? CIColor.white
      return CIImage(color: ciColor).cropped(to: rect)

    case .wallpaper(let url):
      // Check if we have a cached version for this URL and size
      if let cached = cachedScaledWallpaper,
         cachedWallpaperURL == url,
         cachedWallpaperSize == size {
        return cached
      }

      // Load and cache the wallpaper
      guard let image = loadWallpaperImage(from: url) else {
        return CIImage(color: .black).cropped(to: rect)
      }
      let scaled = scaleToFill(image: image, targetSize: size)

      // Store in cache
      cachedWallpaperURL = url
      cachedWallpaperSize = size
      cachedScaledWallpaper = scaled

      return scaled

    case .blurred(let url):
      // Check if we have a cached version for this URL and size
      if let cached = cachedBlurredWallpaper,
         cachedBlurredURL == url,
         cachedBlurredSize == size {
        return cached
      }

      // Load and cache the blurred wallpaper
      guard let image = loadWallpaperImage(from: url) else {
        return CIImage(color: .black).cropped(to: rect)
      }
      let scaled = scaleToFill(image: image, targetSize: size)
      let lazyBlur = scaled.applyingGaussianBlur(sigma: 20).cropped(to: rect)
      // Materialize once: a cached lazy CIImage re-runs the blur on every exported frame.
      let blurred = ciContext.createCGImage(lazyBlur, from: rect)
        .map { CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY)) }
        ?? lazyBlur

      // Store in cache
      cachedBlurredURL = url
      cachedBlurredSize = size
      cachedBlurredWallpaper = blurred

      return blurred
    }
  }

  private func loadWallpaperImage(from url: URL) -> CIImage? {
    let didStartAccessing = url.startAccessingSecurityScopedResource()
    defer {
      if didStartAccessing {
        url.stopAccessingSecurityScopedResource()
      }
    }
    return CIImage(contentsOf: url)
  }

  private func scaleToFill(image: CIImage, targetSize: CGSize) -> CIImage {
    let scaleX = targetSize.width / image.extent.width
    let scaleY = targetSize.height / image.extent.height
    let scale = max(scaleX, scaleY)
    let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let offsetX = (scaled.extent.width - targetSize.width) / 2
    let offsetY = (scaled.extent.height - targetSize.height) / 2
    return scaled.cropped(to: CGRect(x: offsetX, y: offsetY, width: targetSize.width, height: targetSize.height))
      .transformed(by: CGAffineTransform(translationX: -offsetX, y: -offsetY))
  }
}

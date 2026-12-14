//
//  VideoEditorZoomPreviewOverlay.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AVFoundation、SwiftUI，以及 VideoEditorState、VideoEditorFrameInsetHelper、AnnotateBackdropView、AnnotateCanvasFrameRenderer 与 VideoEditorStudioOverlayHost。
 * [OUTPUT]: 提供 ZoomableVideoPlayerSection，在实时预览中按导出比例渲染背景、外边距、内补边 inset 边缘色垫底、圆角、阴影、细线/玻璃边框、外框圆角与 Studio 图层。
 * [POS]: VideoEditor/Components 的主预览播放器容器，与导出合成器（ZoomCompositor）保持 100% 所见即所得一致性。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AVFoundation
import SwiftUI

/// Wrapper view that applies zoom transforms and background to the video player
struct ZoomableVideoPlayerSection: View {
  @ObservedObject var state: VideoEditorState
  /// Not observed: the body never reads the playhead. `.onReceive` alone drives the zoom
  /// transform, so a playback tick doesn't re-run this whole preview (background,
  /// shadow, overlay hosts) 30 times a second.
  private let playbackState: VideoEditorPlaybackState

  @State private var currentZoomLevel: CGFloat = 1.0
  @State private var currentZoomCenter: CGPoint = .init(x: 0.5, y: 0.5)
  @State private var currentShutterPlan: VideoEditorMotionBlurEngine.ShutterPlan = .inactive
  @State private var currentInsetColor: RGBAColor?

  init(state: VideoEditorState) {
    _state = ObservedObject(wrappedValue: state)
    playbackState = state.playbackState
  }

  var body: some View {
    GeometryReader { geometry in
      let effectivePadding = state.backgroundStyle != .none ? state.backgroundPadding : 0
      let effectiveSize = state.exportSettings.exportSize(from: state.naturalSize)
      let compositeSize = calculateCompositeSize(
        containerSize: geometry.size,
        effectiveSize: effectiveSize,
        effectivePadding: effectivePadding
      )
      let scaleFactor = previewScaleFactor(
        compositeSize: compositeSize,
        effectiveSize: effectiveSize,
        effectivePadding: effectivePadding
      )
      let scaledPadding = effectivePadding * scaleFactor
      let scaledInset = state.backgroundInset * scaleFactor
      let videoCanvasSize = calculateVideoFrameSize(
        compositeSize: compositeSize,
        scaledPadding: scaledPadding
      )
      let displayedCardRect = VideoEditorExportLayout.aspectFitRect(
        sourceSize: state.naturalSize,
        in: videoCanvasSize
      )
      let insetLayout = VideoEditorFrameInsetHelper.layout(
        cardRect: displayedCardRect,
        sourceSize: state.naturalSize,
        inset: scaledInset
      )
      let scaledCornerRadius = VideoEditorFrameInsetHelper.resolvedCardCornerRadius(
        cornerRadius: state.backgroundCornerRadius * scaleFactor,
        cardRect: displayedCardRect,
        canvasSize: videoCanvasSize
      )
      let scaledOuterCornerRadius = state.resolvedOuterCornerRadius * scaleFactor
      let scaledShadowRadius = state.backgroundShadowIntensity * 20 * scaleFactor
      let scaledShadowY = state.backgroundShadowIntensity * 10 * scaleFactor
      let logicalCardSize = CGSize(
        width: displayedCardRect.width / max(scaleFactor, 0.0001),
        height: displayedCardRect.height / max(scaleFactor, 0.0001)
      )

      ZStack {
        // Background layer - fills composite area only, no black gaps
        if state.backgroundStyle != .none || shouldShowNeutralCanvasBackground {
          backgroundView
            .frame(width: compositeSize.width, height: compositeSize.height)
            .clipShape(RoundedRectangle(cornerRadius: scaledOuterCornerRadius, style: .continuous))
        }

        // Video with effects - use scaled values for WYSIWYG with export
        videoPlayerContent(
          in: videoCanvasSize,
          displayedCardRect: displayedCardRect,
          insetLayout: insetLayout,
          logicalCardSize: logicalCardSize,
          scaleFactor: scaleFactor,
          cornerRadius: scaledCornerRadius,
          shadowRadius: scaledShadowRadius,
          shadowY: scaledShadowY
        )
        .frame(width: videoCanvasSize.width, height: videoCanvasSize.height)
        .padding(scaledPadding)

        // Studio canvas-space layers (camera, captions): outside the zoom transform, aligned to inner videoContentRect.
        VideoEditorStudioOverlayHost(
          space: .canvas,
          size: compositeSize,
          state: state,
          videoRect: insetLayout.videoContentRect.offsetBy(dx: scaledPadding, dy: scaledPadding)
        )
      }
      .frame(width: compositeSize.width, height: compositeSize.height)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignmentValue)
    }
    .onAppear {
      updateInsetColor(at: CMTimeGetSeconds(playbackState.currentTime))
    }
    .onReceive(playbackState.$currentTime) { time in
      updateZoomState(at: CMTimeGetSeconds(time))
    }
    .onReceive(playbackState.$isPlaying) { playing in
      if !playing, currentShutterPlan != .inactive {
        currentShutterPlan = .inactive
      }
    }
    .onChange(of: state.backgroundInset) { _ in
      updateInsetColor(at: CMTimeGetSeconds(playbackState.currentTime))
    }
    .onChange(of: state.backgroundInsetEdgeColors) { _ in
      updateInsetColor(at: CMTimeGetSeconds(playbackState.currentTime))
    }
    .onChange(of: state.fallbackInsetEdgeColor) { _ in
      updateInsetColor(at: CMTimeGetSeconds(playbackState.currentTime))
    }
    .onChange(of: state.zoomSegments) { _ in
      updateZoomState(at: CMTimeGetSeconds(playbackState.currentTime))
    }
    .onChange(of: state.autoFocusPathRevision) { _ in
      updateZoomState(at: CMTimeGetSeconds(playbackState.currentTime))
    }
    .onChange(of: state.zoomTransitionDuration) { _ in
      updateZoomState(at: CMTimeGetSeconds(playbackState.currentTime))
    }
    .onChange(of: state.motionBlurSettings) { _ in
      updateZoomState(at: CMTimeGetSeconds(playbackState.currentTime))
    }
  }

  // MARK: - Background View

  private var backgroundView: some View {
    Group {
      switch state.backgroundStyle {
      case .none:
        if shouldShowNeutralCanvasBackground {
          Color.black
        } else {
          Color.clear
        }
      case .gradient(let preset):
        AnnotateBackdropView(
          spec: state.resolvedBackdropSpec(for: preset),
          renderMode: .asynchronous(priority: .userInitiated)
        )
      case .customGradient(let recipe):
        AnnotateBackdropView(
          spec: recipe.backdropSpec,
          renderMode: .asynchronous(priority: .userInitiated)
        )
      case .pattern(let pattern):
        AnnotateBackdropView(
          spec: pattern.backdropSpec,
          renderMode: .asynchronous(priority: .userInitiated)
        )
      case .solidColor(let color):
        color
      case .wallpaper:
        // Use cached image for 60fps performance (no disk I/O during render)
        if let nsImage = state.cachedBackgroundImage {
          Image(nsImage: nsImage)
            .resizable()
            .aspectRatio(contentMode: .fill)
        } else {
          Color.gray // Placeholder while loading
        }
      case .blurred:
        // Use pre-computed blur for 60fps performance (no real-time blur)
        if let nsImage = state.cachedBlurredImage {
          Image(nsImage: nsImage)
            .resizable()
            .aspectRatio(contentMode: .fill)
        } else if let nsImage = state.cachedBackgroundImage {
          // Fallback to non-blurred while computing blur
          Image(nsImage: nsImage)
            .resizable()
            .aspectRatio(contentMode: .fill)
        } else {
          Color.gray
        }
      }
    }
    .drawingGroup() // Metal rasterization for 60fps
  }

  // MARK: - Video Player Content

  private func videoPlayerContent(
    in canvasSize: CGSize,
    displayedCardRect: CGRect,
    insetLayout: VideoEditorFrameInsetHelper.FrameLayout,
    logicalCardSize: CGSize,
    scaleFactor: CGFloat,
    cornerRadius: CGFloat,
    shadowRadius: CGFloat,
    shadowY: CGFloat
  ) -> some View {
    let contentSize = insetLayout.videoContentRect.size
    let activeFrameStyle = VideoEditorFrameInsetHelper.sanitizedFrameStyle(state.backgroundFrameStyle)
    let hasVisibleBackdrop = state.backgroundStyle != .none && state.backgroundPadding > 0
    let glassRim = activeFrameStyle == .glass
      ? CanvasFrameStyle.glassRimWidth(for: logicalCardSize) * scaleFactor
      : 0
    let shadowCornerRadius = activeFrameStyle.resolvedWindowCornerRadius(
      baseCornerRadius: cornerRadius,
      imageSize: displayedCardRect.size
    )
    let matteColor: Color = insetLayout.clampedInset > 0
      ? (currentInsetColor?.color ?? .black)
      : .clear

    return ZStack {
      if insetLayout.clampedInset > 0 {
        matteColor
      }

      ZStack {
        // Base hardware-decoded AVPlayerView: never carries CALayer.filters so it stays 100% Retina-sharp.
        VideoPlayerSection(player: state.player)
          .frame(width: contentSize.width, height: contentSize.height)
          .scaleEffect(currentZoomLevel)
          .offset(zoomOffset(in: contentSize))
          .clipped()

        // Full-Retina Metal shutter-angle overlay: mounted ONLY when camera motion blur is active
        // (so sessions with motion blur off pay zero AVPlayerItemVideoOutput frame-conversion cost).
        // Unmounting automatically triggers `dismantleNSView` to detach the video output.
        if state.motionBlurSettings.effectiveCameraStrength > 0.001 {
          MetalShutterPreviewView(
            player: state.player,
            shutterPlan: currentShutterPlan,
            isPlaying: playbackState.isPlaying
          )
          .frame(width: contentSize.width, height: contentSize.height)
          .allowsHitTesting(false)
        }

        // Studio source-space layers (cursor with curved shutter blur, clicks): zoomed on top.
        VideoEditorStudioOverlayHost(space: .source, size: contentSize, state: state)
          .frame(width: contentSize.width, height: contentSize.height)
          .scaleEffect(currentZoomLevel)
          .offset(zoomOffset(in: contentSize))
          .clipped()
      }
      .frame(width: contentSize.width, height: contentSize.height)
    }
    .frame(width: displayedCardRect.width, height: displayedCardRect.height)
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    .overlay {
      if activeFrameStyle != .none {
        let lineWidth = max(AnnotateCanvasFrameRenderer.Metrics.lineWidth * scaleFactor, 0.5)
        let shadeAlpha = activeFrameStyle == .glass
          ? AnnotateCanvasFrameRenderer.Metrics.glassInnerShadeAlpha
          : AnnotateCanvasFrameRenderer.Metrics.hairlineAlpha
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          .strokeBorder(Color.black.opacity(shadeAlpha), lineWidth: lineWidth)
      }
    }
    // The shadow and glass bezel sit behind the rounded card so alpha stays sharp and fast.
    .background {
      ZStack {
        if hasVisibleBackdrop && state.backgroundShadowIntensity > 0 {
          RoundedRectangle(cornerRadius: shadowCornerRadius, style: .continuous)
            .inset(by: 0.5)
            .fill(Color.black)
            .padding(-glassRim)
            .shadow(
              color: .black.opacity(Double(state.backgroundShadowIntensity) * 0.5),
              radius: shadowRadius,
              x: 0,
              y: shadowY
            )
        }
        if activeFrameStyle == .glass {
          RoundedRectangle(cornerRadius: cornerRadius + glassRim, style: .continuous)
            .fill(Color.white.opacity(AnnotateCanvasFrameRenderer.Metrics.glassFillAlpha))
            .overlay(
              RoundedRectangle(cornerRadius: cornerRadius + glassRim, style: .continuous)
                .strokeBorder(
                  Color.white.opacity(AnnotateCanvasFrameRenderer.Metrics.glassEdgeAlpha),
                  lineWidth: max(AnnotateCanvasFrameRenderer.Metrics.lineWidth * scaleFactor, 0.5)
                )
            )
            .padding(-glassRim)
        }
      }
    }
    .overlay(alignment: .topTrailing) {
      zoomIndicator
        .allowsHitTesting(false)
    }
    .contentShape(Rectangle())
    .frame(width: canvasSize.width, height: canvasSize.height)
  }

  // MARK: - Alignment

  private var alignmentValue: Alignment {
    switch state.backgroundAlignment {
    case .topLeft: .topLeading
    case .top: .top
    case .topRight: .topTrailing
    case .left: .leading
    case .center: .center
    case .right: .trailing
    case .bottomLeft: .bottomLeading
    case .bottom: .bottom
    case .bottomRight: .bottomTrailing
    }
  }

  // MARK: - Zoom Offset Calculation

  private func zoomOffset(in size: CGSize) -> CGSize {
    guard currentZoomLevel > 1.0 else { return .zero }

    let transform = ZoomCalculator.calculateTransform(
      zoomLevel: currentZoomLevel,
      center: currentZoomCenter,
      viewSize: size
    )

    return transform.offset
  }

  // MARK: - Preview Scale Factor

  /// Scale factor between preview composite size and export composite size (100% WYSIWYG).
  private func previewScaleFactor(
    compositeSize: CGSize,
    effectiveSize: CGSize,
    effectivePadding: CGFloat
  ) -> CGFloat {
    let exportCompositeWidth = effectiveSize.width + (effectivePadding * 2)
    guard exportCompositeWidth > 0, compositeSize.width > 0 else { return 1.0 }
    return compositeSize.width / exportCompositeWidth
  }

  // MARK: - Composite Size Calculation

  /// Calculate the size of the composite frame (video + padding) that fits within the container
  /// Uses export dimensions for WYSIWYG preview - shows scaled video matching export result
  private func calculateCompositeSize(
    containerSize: CGSize,
    effectiveSize: CGSize,
    effectivePadding: CGFloat
  ) -> CGSize {
    guard effectiveSize.width > 0, effectiveSize.height > 0,
          containerSize.width > 0, containerSize.height > 0 else {
      return containerSize
    }

    // Use raw padding (absolute pixels) to match export behavior exactly
    // Export adds padding in absolute pixels to the scaled video dimensions
    let compositeWidth = effectiveSize.width + (effectivePadding * 2)
    let compositeHeight = effectiveSize.height + (effectivePadding * 2)
    let compositeAspect = compositeWidth / compositeHeight

    // Fit composite into container maintaining aspect ratio
    let containerAspect = containerSize.width / containerSize.height

    if containerAspect > compositeAspect {
      // Container is wider - composite height fills container
      return CGSize(
        width: containerSize.height * compositeAspect,
        height: containerSize.height
      )
    } else {
      // Container is taller - composite width fills container
      return CGSize(
        width: containerSize.width,
        height: containerSize.width / compositeAspect
      )
    }
  }

  private func calculateVideoFrameSize(compositeSize: CGSize, scaledPadding: CGFloat) -> CGSize {
    CGSize(
      width: max(compositeSize.width - (scaledPadding * 2), 0),
      height: max(compositeSize.height - (scaledPadding * 2), 0)
    )
  }

  private var shouldShowNeutralCanvasBackground: Bool {
    guard state.backgroundStyle == .none else { return false }

    let exportSize = state.exportSettings.exportSize(from: state.naturalSize)
    let fittedRect = VideoEditorExportLayout.aspectFitRect(
      sourceSize: state.naturalSize,
      in: exportSize
    )

    return abs(fittedRect.width - exportSize.width) > 0.5
      || abs(fittedRect.height - exportSize.height) > 0.5
  }

  // MARK: - Zoom Indicator

  @ViewBuilder
  private var zoomIndicator: some View {
    if currentZoomLevel > 1.01 {
      HStack(spacing: 4) {
        Image(systemName: "plus.magnifyingglass")
          .font(.system(size: 10, weight: .semibold))

        Text(String(format: "%.1fx", currentZoomLevel))
          .font(.system(size: 11, weight: .semibold))
          .monospacedDigit()
      }
      // The badge floats over arbitrary video frames, so use the overlay glass treatment rather
      // than an opaque accent fill. The overlay tint keeps the light ink readable on bright video.
      .foregroundStyle(LiquidGlassTokens.inkOverlay)
      .padding(.horizontal, 8)
      .padding(.vertical, 4)
      .liquidGlassChrome(
        shape: Capsule(style: .continuous),
        isVisible: true,
        emphasis: .overlay
      )
      .shadow(color: Color.black.opacity(0.2), radius: 5, x: 0, y: 2)
      .padding(8)
      // Keep the transition transform-only so it does not detach the glass backdrop into an
      // opaque layer during appearance changes.
      .transition(.scale(scale: 0.8))
    }
  }

  // MARK: - State Updates

  private func updateZoomState(at time: TimeInterval) {
    let cameraState = state.cameraState(at: time)
    let isCameraBlurEnabled = state.motionBlurSettings.effectiveCameraStrength > 0.001
    let shutterPlan: VideoEditorMotionBlurEngine.ShutterPlan =
      (playbackState.isPlaying && isCameraBlurEnabled)
      ? state.previewShutterPlan(at: time)
      : .inactive

    // Called every tick; write only real changes so a tick outside a zoom block is free.
    if currentZoomLevel != cameraState.zoomLevel { currentZoomLevel = cameraState.zoomLevel }
    if currentZoomCenter != cameraState.center { currentZoomCenter = cameraState.center }
    if currentShutterPlan != shutterPlan { currentShutterPlan = shutterPlan }
    updateInsetColor(at: time)
  }

  private func updateInsetColor(at time: TimeInterval) {
    let resolved = state.resolvedInsetEdgeColor(at: time)
    if currentInsetColor != resolved {
      currentInsetColor = resolved
    }
  }
}

// MARK: - Preview

#Preview {
  ZoomableVideoPlayerSection(
    state: VideoEditorState(url: URL(fileURLWithPath: "/tmp/test.mov"))
  )
  .frame(width: 640, height: 360)
  .background(Color.black)
}

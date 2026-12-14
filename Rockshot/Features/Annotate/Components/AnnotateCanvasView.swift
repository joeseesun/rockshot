//
//  AnnotateCanvasView.swift
//  Rockshot
//
//  [INPUT]: 依赖 AnnotateState、CanvasDrawingView、TextEditOverlay、AnnotateBackdropView 与缩放视口布局参数
//  [OUTPUT]: 提供 AnnotateCanvasView 与 AnnotateCanvasViewportLayout（前景截图、背景衬垫、圆角裁剪与交互代理组装）
//  [POS]: 标注编辑器的画布容器层，连接 SwiftUI 视口变换与 AppKit 绘制交互代理，保证预览圆角/阴影与导出同比例
//  [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
//

import SwiftUI
import UniformTypeIdentifiers

private struct AnnotateViewportMetrics: Equatable {
  let containerSize: CGSize
  let baseCanvasSize: CGSize
  let fitScale: CGFloat
}

/// Reserves constant clearance on whichever vertical edge hosts the floating quick-properties bar
/// so fit-zoom images sit clearly outside the bar without jumping when tools toggle.
enum AnnotateCanvasViewportLayout {
  struct Insets: Equatable {
    let top: CGFloat
    let bottom: CGFloat
    let horizontal: CGFloat

    var verticalCenterShift: CGFloat {
      (top - bottom) / 2
    }
  }

  static let horizontalMargin: CGFloat = 40
  static let inspectorSideMargin: CGFloat = 70
  static let oppositeSideMargin: CGFloat = 32

  static func insets(for placement: AnnotateInspectorPlacement) -> Insets {
    switch placement {
    case .top:
      Insets(top: inspectorSideMargin, bottom: oppositeSideMargin, horizontal: horizontalMargin)
    case .bottom:
      Insets(top: oppositeSideMargin, bottom: inspectorSideMargin, horizontal: horizontalMargin)
    }
  }
}

struct AnnotateDroppedImage {
  let image: NSImage
  let data: Data?
}

enum AnnotateImageDropLoader {
  @discardableResult
  static func load(
    from provider: NSItemProvider,
    completion: @escaping (AnnotateDroppedImage?) -> Void
  ) -> Bool {
    if provider.canLoadObject(ofClass: NSImage.self) {
      provider.loadObject(ofClass: NSImage.self) { object, _ in
        guard let image = object as? NSImage else {
          completion(nil)
          return
        }
        completion(AnnotateDroppedImage(image: image, data: image.tiffRepresentation))
      }
      return true
    }

    if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
      provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, error in
        guard error == nil, let url else {
          completion(nil)
          return
        }

        defer { try? FileManager.default.removeItem(at: url) }
        guard let data = try? Data(contentsOf: url),
              let image = NSImage(data: data) else {
          completion(nil)
          return
        }
        completion(AnnotateDroppedImage(image: image, data: data))
      }
      return true
    }

    guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
      return false
    }

    provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
      guard error == nil else {
        completion(nil)
        return
      }
      let resolvedURL: URL?
      if let data = item as? Data {
        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
      } else if let url = item as? URL {
        resolvedURL = url
      } else if let nsurl = item as? NSURL {
        resolvedURL = nsurl as URL
      } else {
        resolvedURL = nil
      }

      guard let url = resolvedURL,
            AnnotateCanvasView.isValidImageFile(url: url),
            let data = try? Data(contentsOf: url),
            let image = NSImage(data: data) else {
        completion(nil)
        return
      }
      completion(AnnotateDroppedImage(image: image, data: data))
    }
    return true
  }
}

/// Canvas view for displaying and annotating the image
struct AnnotateCanvasView: View {
  @ObservedObject var state: AnnotateState
  let eventRouter: AnnotateWindowEventRouter
  @Environment(\.colorScheme) private var colorScheme
  @FocusState private var isCanvasFocused: Bool
  @State private var isDragOver = false
  @State private var showDropError = false
  @State private var dropErrorMessage = ""
  @StateObject private var canvasInteractionBridge = CanvasInteractionBridge()
  @AppStorage(PreferencesKeys.annotateInspectorPlacement)
  private var inspectorPlacementRaw = AnnotateInspectorPlacement.top.rawValue

  private var inspectorPlacement: AnnotateInspectorPlacement {
    AnnotateInspectorPlacement(rawValue: inspectorPlacementRaw) ?? .top
  }

  /// Supported image types for drag-drop
  static let supportedImageTypes: [UTType] = [
    .png, .jpeg, .gif, .tiff, .bmp, .heic, .rockshotAVIF
  ]

  /// Check if any mockup transforms have been applied
  private var hasMockupTransforms: Bool {
    state.mockupRotationX != 0 ||
    state.mockupRotationY != 0 ||
    state.mockupRotationZ != 0
  }

  /// Whether to show mockup transforms (only in mockup or preview mode)
  private var shouldShowMockupTransforms: Bool {
    (state.editorMode == .mockup || state.editorMode == .preview) && hasMockupTransforms
  }

  /// Neutral pasteboard tone separating the editable canvas sheet from surrounding workspace,
  /// so light/white screenshots in original mode still have a clear visual boundary.
  private var workspaceBackgroundColor: Color {
    colorScheme == .dark
      ? Color(red: 0.098, green: 0.102, blue: 0.114)
      : Color(red: 0.925, green: 0.933, blue: 0.945)
  }

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        workspaceBackgroundColor

        if state.hasImage {
          // Centered, scaled canvas
          canvasContent(in: geometry.size)
            .frame(width: geometry.size.width, height: geometry.size.height)
        } else {
          // Drop zone when no image loaded
          AnnotateDropZoneView(isDragOver: $isDragOver)
            .onAppear {
              state.updateViewportMetrics(containerSize: geometry.size, baseCanvasSize: .zero, fitScale: 1.0)
            }
            .onChange(of: geometry.size) { newSize in
              state.updateViewportMetrics(containerSize: newSize, baseCanvasSize: .zero, fitScale: 1.0)
            }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .onReceive(eventRouter.publisher(for: .annotateScrollZoom)) { notification in
      guard state.hasImage,
            let delta = notification.userInfo?["delta"] as? CGFloat else { return }
      let step = delta * 0.1
      withAnimation(.easeOut(duration: 0.15)) {
        state.zoomLevel = state.clampedZoom(state.zoomLevel + step)
      }
    }
    .onReceive(eventRouter.publisher(for: .annotateMagnifyZoom)) { notification in
      guard state.hasImage,
            let magnification = notification.userInfo?["magnification"] as? CGFloat else { return }
      withAnimation(.easeOut(duration: 0.1)) {
        state.zoomLevel = state.clampedZoom(state.zoomLevel + magnification)
      }
    }
    .onReceive(eventRouter.publisher(for: .annotateZoomIn)) { _ in
      guard state.hasImage else { return }
      withAnimation(.easeOut(duration: 0.15)) {
        state.zoomLevel = state.clampedZoom(state.zoomLevel + 0.25)
      }
    }
    .onReceive(eventRouter.publisher(for: .annotateZoomOut)) { _ in
      guard state.hasImage else { return }
      withAnimation(.easeOut(duration: 0.15)) {
        state.zoomLevel = state.clampedZoom(state.zoomLevel - 0.25)
      }
    }
    .onReceive(eventRouter.publisher(for: .annotateZoomReset)) { _ in
      guard state.hasImage else { return }
      withAnimation(.easeOut(duration: 0.15)) {
        state.zoomLevel = 1.0
      }
    }
    .onReceive(eventRouter.publisher(for: .annotateSpaceDown)) { _ in
      guard state.hasImage,
            state.canPanInteractively,
            state.editingTextAnnotationId == nil else { return }
      state.isSpacePanning = true
    }
    .onReceive(eventRouter.publisher(for: .annotateSpaceUp)) { _ in
      state.isSpacePanning = false
    }
    .onReceive(eventRouter.publisher(for: .annotatePanDrag)) { notification in
      guard state.isSpacePanning || state.isCanvasPanningMode,
            let dx = notification.userInfo?["deltaX"] as? CGFloat,
            let dy = notification.userInfo?["deltaY"] as? CGFloat else { return }
      state.pan(by: CGSize(width: dx, height: dy))
    }
    .onReceive(eventRouter.publisher(for: .annotatePanScroll)) { notification in
      guard state.hasImage,
            state.canPanInteractively,
            state.editingTextAnnotationId == nil,
            let dx = notification.userInfo?["deltaX"] as? CGFloat,
            let dy = notification.userInfo?["deltaY"] as? CGFloat else { return }
      state.pan(by: CGSize(width: dx, height: dy))
    }
    .onChange(of: state.zoomLevel) { _ in
      state.resetPanIfNeeded()
    }
    .onChange(of: state.importWarningMessage) { message in
      guard let message else { return }
      showError(message)
      state.consumeImportWarningMessage()
    }
    .onDrop(
      of: [.fileURL, .image],
      delegate: AnnotateCanvasDropDelegate(
        state: state,
        bridge: canvasInteractionBridge,
        isDragOver: $isDragOver,
        performDrop: { providers, target in handleDrop(providers: providers, target: target) }
      )
    )
    .focusable()
    .modifier(FocusEffectDisabledModifier())
    .focused($isCanvasFocused)
    .background(
      KeyEventHandlerView { char in
        handleToolShortcutChar(char)
      }
    )
    .onAppear {
      isCanvasFocused = true
    }
    .overlay(alignment: .bottom) {
      if showDropError {
        dropErrorBanner
      }
    }
  }

  /// Error banner for invalid file drops
  private var dropErrorBanner: some View {
    Text(dropErrorMessage)
      .font(.callout)
      .foregroundColor(.white)
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .background(Color.red.opacity(0.9))
      .cornerRadius(Radius.card)
      .padding(.bottom, 20)
      .transition(.move(edge: .bottom).combined(with: .opacity))
      .animation(.easeInOut(duration: 0.3), value: showDropError)
  }

  /// Show error message temporarily
  private func showError(_ message: String) {
    Task { @MainActor in
      dropErrorMessage = message
      withAnimation {
        showDropError = true
      }
      try? await Task.sleep(nanoseconds: 2_500_000_000) // 2.5 seconds
      withAnimation {
        showDropError = false
      }
    }
  }

  private func canvasContent(in containerSize: CGSize) -> some View {
    let viewportInsets = AnnotateCanvasViewportLayout.insets(for: inspectorPlacement)
    let availableWidth = max(containerSize.width - viewportInsets.horizontal * 2, 1)
    let availableHeight = max(containerSize.height - viewportInsets.top - viewportInsets.bottom, 1)

    // Use effective values for smooth preview during slider drag
    let currentPadding = state.effectivePadding

    // Calculate alignment space needed for non-center alignments
    // This expands the background to allow image movement
    let alignmentSpace: CGFloat = state.imageAlignment != .center ? 40 : 0

    let imageBounds = state.sourceImageBounds
    let combineBounds = state.effectiveContentBounds
    let cropBounds = state.cropRect?.standardized

    let fitBounds: CGRect
    if state.isCropActive && !state.isCombineMode {
      fitBounds = imageBounds
    } else {
      // Applied crop and/or auto-expanded canvas. Fixed during a gesture even while
      // the canvas grows (see liveCanvasBounds).
      fitBounds = state.canvasFitBounds
    }

    let activeFrameStyle: CanvasFrameStyle = (state.backgroundStyle != .none || state.frameStyle.hasWindowChrome)
      && !state.isCombineMode && !(state.selectedTool == .crop && state.isCropActive)
      ? state.frameStyle
      : .none
    let fitFrameOutsets = activeFrameStyle.hasWindowChrome ? activeFrameStyle.outsets(for: fitBounds.size) : .zero
    let fitFramedSize = CGSize(
      width: fitBounds.width + fitFrameOutsets.horizontal,
      height: fitBounds.height + fitFrameOutsets.vertical
    )

    // Scale is tied to the currently fitted image/crop, not to the live crop rect.
    // This keeps crop dimensions predictable while users drag handles outward.
    let fitLogicalCanvasSize = state.isCombineMode
      ? CGSize(width: fitBounds.width + currentPadding * 2, height: fitBounds.height + currentPadding * 2)
      : state.aspectRatio.canvasSize(
        for: fitFramedSize,
        padding: currentPadding,
        alignmentSpace: alignmentSpace,
        orientation: state.aspectRatioOrientation
      )
    let scaleX = availableWidth / fitLogicalCanvasSize.width
    let scaleY = availableHeight / fitLogicalCanvasSize.height
    let scale = min(scaleX, scaleY, 1.0)

    let foregroundBounds: CGRect
    if state.isCombineMode {
      foregroundBounds = combineBounds
    } else if cropBounds != nil, state.isCropActive {
      foregroundBounds = cropWorkspaceBounds(
        for: imageBounds,
        availableSize: CGSize(width: availableWidth, height: availableHeight),
        scale: scale
      )
    } else {
      foregroundBounds = state.appliedCanvasRect ?? imageBounds
    }

    let fgFrameOutsets = activeFrameStyle.hasWindowChrome ? activeFrameStyle.outsets(for: foregroundBounds.size) : .zero
    let fgFramedSize = CGSize(
      width: foregroundBounds.width + fgFrameOutsets.horizontal,
      height: foregroundBounds.height + fgFrameOutsets.vertical
    )

    let logicalCanvasSize = state.isCombineMode
      ? CGSize(width: foregroundBounds.width + currentPadding * 2, height: foregroundBounds.height + currentPadding * 2)
      : state.aspectRatio.canvasSize(
        for: fgFramedSize,
        padding: currentPadding,
        alignmentSpace: alignmentSpace,
        orientation: state.aspectRatioOrientation
      )

    // Background = logical canvas * scale (includes padding + alignment space)
    let bgWidth = logicalCanvasSize.width * scale
    let bgHeight = logicalCanvasSize.height * scale
    let viewportMetrics = AnnotateViewportMetrics(
      containerSize: containerSize,
      baseCanvasSize: CGSize(width: bgWidth, height: bgHeight),
      fitScale: scale
    )

    let foregroundWidth = foregroundBounds.width * scale
    let foregroundHeight = foregroundBounds.height * scale
    let framedDisplaySize = CGSize(width: fgFramedSize.width * scale, height: fgFramedSize.height * scale)
    let windowOffset = state.isCombineMode ? .zero : state.imageOffset(
      for: CGSize(width: bgWidth, height: bgHeight),
      imageDisplaySize: framedDisplaySize,
      displayPadding: currentPadding * scale
    )
    let chromeContentShift = CGPoint(
      x: (fgFrameOutsets.leading - fgFrameOutsets.trailing) * 0.5 * scale,
      y: (fgFrameOutsets.top - fgFrameOutsets.bottom) * 0.5 * scale
    )
    let offset = CGPoint(
      x: windowOffset.x + chromeContentShift.x,
      y: windowOffset.y + chromeContentShift.y
    )

    // While a gesture grows the canvas, keep the pre-gesture (fit) area where it was on
    // screen so the canvas extends toward the pointer instead of re-centring.
    let canvasGrowthAnchorOffset: CGPoint
    if state.isCombineMode {
      canvasGrowthAnchorOffset = displayOffset(for: foregroundBounds, in: fitBounds, scale: scale)
    } else if state.liveCanvasBounds != nil, !state.isCropActive {
      let fitBackgroundSize = state.aspectRatio.canvasSize(
        for: fitFramedSize,
        padding: currentPadding,
        alignmentSpace: alignmentSpace,
        orientation: state.aspectRatioOrientation
      )
      let fitWindowOffset = state.imageOffset(
        for: CGSize(width: fitBackgroundSize.width * scale, height: fitBackgroundSize.height * scale),
        imageDisplaySize: CGSize(width: fitFramedSize.width * scale, height: fitFramedSize.height * scale),
        displayPadding: currentPadding * scale
      )
      let fitOffset = CGPoint(
        x: fitWindowOffset.x + (fitFrameOutsets.leading - fitFrameOutsets.trailing) * 0.5 * scale,
        y: fitWindowOffset.y + (fitFrameOutsets.top - fitFrameOutsets.bottom) * 0.5 * scale
      )
      let grownOffset = displayOffset(for: foregroundBounds, in: fitBounds, scale: scale)
      canvasGrowthAnchorOffset = CGPoint(
        x: fitOffset.x - offset.x + grownOffset.x,
        y: fitOffset.y - offset.y + grownOffset.y
      )
    } else {
      canvasGrowthAnchorOffset = .zero
    }

    return ZStack {
      // Scaled content group
      ZStack {
        // Background layer (scaled canvas with padding) - NOT transformed
        backgroundLayer(width: bgWidth, height: bgHeight, scale: scale)

        // GROUP: Image + Annotations (transformed together in mockup mode)
        Group {
          sourceImageLayer(visibleBounds: foregroundBounds, scale: scale)

          CanvasDrawingView(
            state: state,
            displayScale: scale,
            canvasBounds: foregroundBounds,
            interactionBridge: canvasInteractionBridge
          )
          .frame(width: foregroundWidth, height: foregroundHeight)

          // Text editing overlay (when editing a text annotation)
          if state.editingTextAnnotationId != nil {
            TextEditOverlay(
              state: state,
              scale: scale,
              canvasBounds: foregroundBounds,
              interactionBridge: canvasInteractionBridge
            )
            .frame(width: foregroundWidth, height: foregroundHeight)
            .clipped()
          }
        }
        .offset(x: offset.x, y: offset.y)
        .modifier(MockupTransformModifier(state: state, isEnabled: shouldShowMockupTransforms))

        // Subtle foreground pass of natural lighting overlay + bottom watermark (matches exporter 1:1)
        if state.backgroundStyle != .none {
          let outerShape = RoundedRectangle(cornerRadius: state.resolvedOuterCornerRadius * scale, style: .continuous)
          if state.lightingStyle != .none,
             let lightImage = AnnotateLightingOverlayRenderer.previewImage(
               state.lightingStyle,
               aspectRatio: bgWidth / max(bgHeight, 1)
             ) {
            Image(decorative: lightImage, scale: 1)
              .resizable()
              .interpolation(.high)
              .frame(width: bgWidth, height: bgHeight)
              .opacity(Double(state.lightingIntensity * 0.24))
              .clipShape(outerShape)
              .allowsHitTesting(false)
          }

          let trimmedWatermark = state.canvasWatermark.trimmingCharacters(in: .whitespacesAndNewlines)
          let plateBottomY = bgHeight / 2 + windowOffset.y + framedDisplaySize.height / 2
          let bottomStripHeight = bgHeight - plateBottomY
          if !trimmedWatermark.isEmpty, bottomStripHeight >= 14 * scale {
            Text(trimmedWatermark)
              .font(.system(size: min(max(bottomStripHeight * 0.42, 9.5 * scale), 14 * scale), weight: .medium))
              .foregroundColor(
                state.isDarkBackdropForPreview
                  ? Color.white.opacity(0.72)
                  : Color(red: 0.10, green: 0.12, blue: 0.16).opacity(0.68)
              )
              .lineLimit(1)
              .truncationMode(.tail)
              .frame(maxWidth: max(40, bgWidth - 32 * scale))
              .position(x: bgWidth / 2, y: plateBottomY + bottomStripHeight / 2)
              .frame(width: bgWidth, height: bgHeight)
              .clipShape(outerShape)
              .allowsHitTesting(false)
          }
        }

        // Crop overlay - ONLY shown during active crop editing (NOT when crop is just applied)
        // This prevents CropSolidMask from covering the gradient/wallpaper background
        if state.selectedTool == .crop && state.isCropActive {
          CropOverlayView(
            state: state,
            scale: scale,
            canvasBounds: foregroundBounds
          )
          .frame(width: foregroundWidth, height: foregroundHeight)
          .offset(x: offset.x, y: offset.y)
        }

        // Cut out overlay - strip highlight + size badge while the tool is active.
        if state.selectedTool == .cutOut && state.isCutOutActive {
          CutOutOverlayView(
            state: state,
            scale: scale,
            canvasBounds: foregroundBounds
          )
          .frame(width: foregroundWidth, height: foregroundHeight)
          .offset(x: offset.x, y: offset.y)
        }

        // Translate Area marquee while picking the area to translate.
        if state.isTranslateAreaSelecting {
          AnnotateTranslateAreaSelectionView(
            state: state,
            scale: scale,
            canvasBounds: foregroundBounds
          )
          .frame(width: foregroundWidth, height: foregroundHeight)
          .clipped()
          .offset(x: offset.x, y: offset.y)
          .transition(.opacity.animation(.easeOut(duration: 0.15)))
        }

        // In-Place Magic Text Surgery marquee while picking image text.
        if state.isInPlaceTextSelecting {
          AnnotateInPlaceTextSelectionOverlay(
            state: state,
            scale: scale,
            canvasBounds: foregroundBounds
          )
          .frame(width: foregroundWidth, height: foregroundHeight)
          .clipped()
          .offset(x: offset.x, y: offset.y)
          .transition(.opacity.animation(.easeOut(duration: 0.15)))
        }

        // AI prompt: reading veil, target marks and the agent cursor.
        AnnotateAgentOverlayView(
          agent: state.agent,
          scale: scale,
          canvasBounds: foregroundBounds,
          cornerRadius: state.effectiveCornerRadius * scale
        )
        .frame(width: foregroundWidth, height: foregroundHeight)
        .clipped()
        .offset(x: offset.x, y: offset.y)

        // Auto Translate loading overlay (reading → translating → resolving).
        if state.isAutoTranslateRunning {
          AnnotateAutoTranslateOverlayView(
            state: state,
            scale: scale,
            canvasBounds: foregroundBounds,
            cornerRadius: state.effectiveCornerRadius * scale
          )
          .frame(width: foregroundWidth, height: foregroundHeight)
          .clipped()
          .offset(x: offset.x, y: offset.y)
          .transition(.opacity.animation(.easeOut(duration: 0.18)))
        }
      }
      .modifier(CombineCanvasClipModifier(
        isEnabled: state.isCombineMode,
        cornerRadius: state.effectiveCornerRadius * scale
      ))
      // While a drag grows the canvas, keep the pre-gesture area where it was on
      // screen: the canvas extends toward the pointer instead of re-centring.
      .offset(x: canvasGrowthAnchorOffset.x, y: canvasGrowthAnchorOffset.y)
      .scaleEffect(state.zoomLevel)
      .offset(x: state.panOffset.width, y: state.panOffset.height + viewportInsets.verticalCenterShift)
      // AppKit conversion exposes the layout transform, not a Core Animation
      // presentation transform. Apply zoom atomically so a pointer cannot be
      // mapped through a completed transform while pixels are mid-animation.
      .animation(nil, value: state.zoomLevel)

      // Keep AppKit input aligned with the transformed visual footprint. SwiftUI
      // scales the canvas layer but leaves the representable's hit frame at its
      // fit size, which otherwise makes portions of a zoomed tall capture inert.
      // Native text input is registered with the bridge and receives priority
      // within its transformed bounds. Perspective mockups have non-rectangular
      // projected bounds, so the rectangular proxy yields to their existing interaction
      // path rather than accepting clicks in visually empty corners.
      if !shouldShowMockupTransforms {
        CanvasInteractionProxy(bridge: canvasInteractionBridge)
          .frame(width: containerSize.width, height: containerSize.height)
      }
    }
    .contentShape(Rectangle())
    .overlay(alignment: .bottom) {
      // Status pill floats above the AI dock; both stay outside the zoom/pan transform.
      VStack(spacing: 10) {
        AnnotateAgentNoticePill(agent: state.agent, state: state)
        AnnotateAutoTranslatePill(state: state)
        AnnotateAIDockView(state: state, maxWidth: containerSize.width - 32)
      }
      .padding(.bottom, 16)
    }
    .contextMenu {
      Button {
        state.extractText()
      } label: {
        Label(L10n.AnnotateUI.extractText, systemImage: "text.viewfinder")
      }
      .disabled(!state.canExtractText)

      Button {
        state.triggerInPlaceTextFromContextMenu()
      } label: {
        Label(L10n.SuperAnnotate.editImageText, systemImage: "character.cursor.ibeam")
      }
      .disabled(!state.canEditImageTextInPlace)

      Button {
        state.autoRedactSensitiveData(preferredBlurType: .skeleton)
      } label: {
        Label(L10n.SuperAnnotate.privacyShieldSkeleton, systemImage: "shield.lefthalf.filled")
      }
      .disabled(!state.hasImage || state.isAnyAutoRedactionScanning || state.editorMode != .annotate)

      Button {
        state.autoRedactChat()
      } label: {
        Label(L10n.SuperAnnotate.chatRedact, systemImage: "bubble.left.and.bubble.right")
      }
      .disabled(!state.canAutoRedactChat)

      Divider()

      AnnotateImageTransformMenuItems(state: state)
    }
    .onAppear {
      state.updateViewportMetrics(
        containerSize: viewportMetrics.containerSize,
        baseCanvasSize: viewportMetrics.baseCanvasSize,
        fitScale: viewportMetrics.fitScale
      )
    }
    .onChange(of: viewportMetrics) { newMetrics in
      state.updateViewportMetrics(
        containerSize: newMetrics.containerSize,
        baseCanvasSize: newMetrics.baseCanvasSize,
        fitScale: newMetrics.fitScale
      )
    }
  }

  private func cropWorkspaceBounds(for imageBounds: CGRect, availableSize: CGSize, scale: CGFloat) -> CGRect {
    let normalizedScale = max(scale, 0.0001)
    let minimumZoom = max(AnnotateState.minimumZoomLevel, 0.0001)
    let visibleWidthAtMinimumZoom = availableSize.width / (normalizedScale * minimumZoom)
    let visibleHeightAtMinimumZoom = availableSize.height / (normalizedScale * minimumZoom)
    let workspaceWidth = max(imageBounds.width * 3, visibleWidthAtMinimumZoom)
    let workspaceHeight = max(imageBounds.height * 3, visibleHeightAtMinimumZoom)

    return CGRect(
      x: imageBounds.midX - workspaceWidth / 2,
      y: imageBounds.midY - workspaceHeight / 2,
      width: workspaceWidth,
      height: workspaceHeight
    ).standardized
  }

  // MARK: - Background Layer

  @ViewBuilder
  private func backgroundLayer(width: CGFloat, height: CGFloat, scale: CGFloat) -> some View {
    // Same radius the exporter clips to (AnnotateOuterCorner), in display points.
    // Clip outside drawingGroup() with no outer shadow so Metal rasterization never bleeds gray edges at corners.
    let outerShape = RoundedRectangle(cornerRadius: state.resolvedOuterCornerRadius * scale, style: .continuous)

    Group {
      switch state.backgroundStyle {
      case .none:
        EmptyView()

      case .gradient(let preset):
        AnnotateBackdropView(
          spec: state.resolvedBackdropSpec(for: preset),
          renderMode: .asynchronous(priority: .userInitiated)
        )
        .frame(width: width, height: height)

      case .customGradient(let recipe):
        AnnotateBackdropView(
          spec: recipe.backdropSpec,
          renderMode: .asynchronous(priority: .userInitiated)
        )
        .frame(width: width, height: height)

      case .pattern(let pattern):
        AnnotateBackdropView(
          spec: pattern.backdropSpec,
          renderMode: .asynchronous(priority: .userInitiated)
        )
        .frame(width: width, height: height)

      case .wallpaper(let url):
        // Check if this is a preset wallpaper
        if url.scheme == "preset", let presetName = url.host,
           let preset = WallpaperPreset(rawValue: presetName) {
          Rectangle()
            .fill(preset.gradient)
            .frame(width: width, height: height)
        } else {
          wallpaperLayer(url: url, width: width, height: height)
        }

      case .blurred(let url):
        if url.scheme == "preset" {
          EmptyView()
        } else {
          wallpaperLayer(url: url, width: width, height: height, forceBlurred: true)
        }

      case .solidColor(let color):
        solidColorLayer(color, width: width, height: height)
      }
    }
    .overlay {
      if state.backgroundStyle != .none,
         state.lightingStyle != .none,
         let lightImage = AnnotateLightingOverlayRenderer.previewImage(
           state.lightingStyle,
           aspectRatio: width / max(height, 1)
         ) {
        Image(decorative: lightImage, scale: 1)
          .resizable()
          .interpolation(.high)
          .frame(width: width, height: height)
          .opacity(Double(state.lightingIntensity))
          .allowsHitTesting(false)
      }
    }
    .drawingGroup() // Rasterize to Metal texture for performance
    .clipShape(outerShape)
    .overlay {
      if state.backgroundStyle != .none {
        outerShape
          .strokeBorder(
            Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07),
            lineWidth: 0.5
          )
          .allowsHitTesting(false)
      }
    }
  }

  @ViewBuilder
  private func wallpaperLayer(
    url: URL,
    width: CGFloat,
    height: CGFloat,
    forceBlurred: Bool = false
  ) -> some View {
    let adjustments = state.wallpaperAdjustments
    let customBlur = adjustments.customBlurRadius
    let usesPresetBlur = customBlur == nil && (forceBlurred || state.isBlurredBackgroundEffectActive)

    Group {
      if let customBlur, let nsImage = state.cachedBackgroundImage(for: url) {
        wallpaperContentView(nsImage, width: width, height: height, mode: adjustments.contentMode)
          .blur(radius: customBlur)
      } else if usesPresetBlur, let nsImage = state.cachedBlurredBackgroundImage(for: url) {
        blurredImageLayer(nsImage, width: width, height: height, appliesLiveEffect: false, contentMode: adjustments.contentMode)
      } else if usesPresetBlur, let nsImage = state.cachedBackgroundImage(for: url) {
        blurredImageLayer(nsImage, width: width, height: height, appliesLiveEffect: true, contentMode: adjustments.contentMode)
      } else if let nsImage = state.cachedBackgroundImage(for: url) {
        wallpaperContentView(nsImage, width: width, height: height, mode: adjustments.contentMode)
      }
    }
    .overlay(Color.black.opacity(Double(adjustments.dimOpacity)))
    .frame(width: width, height: height)
    .clipped()
  }

  @ViewBuilder
  private func wallpaperContentView(
    _ nsImage: NSImage,
    width: CGFloat,
    height: CGFloat,
    mode: WallpaperContentMode
  ) -> some View {
    switch mode {
    case .fill:
      Image(nsImage: nsImage)
        .resizable()
        .aspectRatio(contentMode: .fill)
        .frame(width: width, height: height)
    case .fit:
      ZStack {
        Color(red: 0.08, green: 0.09, blue: 0.11)
        Image(nsImage: nsImage)
          .resizable()
          .aspectRatio(contentMode: .fit)
      }
      .frame(width: width, height: height)
    case .tile:
      Image(nsImage: nsImage)
        .resizable(resizingMode: .tile)
        .frame(width: width, height: height)
    }
  }

  private func solidColorLayer(
    _ color: Color,
    width: CGFloat,
    height: CGFloat
  ) -> some View {
    let effect = state.isBlurredBackgroundEffectActive ? state.blurredBackgroundEffect : nil
    return Rectangle()
      .fill(color)
      .frame(width: width, height: height)
      .brightness(effect?.brightness ?? 0)
      .overlay((effect?.tintColor ?? .clear).opacity(effect?.tintOpacity ?? 0))
  }

  @ViewBuilder
  private func blurredImageLayer(
    _ nsImage: NSImage,
    width: CGFloat,
    height: CGFloat,
    appliesLiveEffect: Bool,
    contentMode: WallpaperContentMode = .fill
  ) -> some View {
    let effect = state.blurredBackgroundEffect

    if appliesLiveEffect {
      wallpaperContentView(nsImage, width: width, height: height, mode: contentMode)
        .blur(radius: effect.blurRadius)
        .saturation(effect.saturation)
        .brightness(effect.brightness)
        .overlay(effect.tintColor.opacity(effect.tintOpacity))
        .clipped()
    } else {
      wallpaperContentView(nsImage, width: width, height: height, mode: contentMode)
        .overlay(effect.tintColor.opacity(effect.tintOpacity))
        .clipped()
    }
  }

  // MARK: - Image Layer

  @ViewBuilder
  private func sourceImageLayer(visibleBounds: CGRect, scale: CGFloat) -> some View {
    let currentCornerRadius = state.effectiveCornerRadius * scale
    let currentShadowIntensity = state.effectiveShadowIntensity
    let imageBounds = state.sourceImageBounds
    let imageOffset = displayOffset(for: imageBounds, in: visibleBounds, scale: scale)

    let hasBackdrop = state.backgroundStyle != .none
    // Window chrome frames also render cleanly on their own; classic rim frames sit on a backdrop.
    let frameStyle: CanvasFrameStyle = (hasBackdrop || state.frameStyle.hasWindowChrome)
      && !state.isCombineMode && !(state.selectedTool == .crop && state.isCropActive)
      ? state.frameStyle
      : .none
    let showsEditorSheetChrome = !hasBackdrop && !frameStyle.hasWindowChrome && !state.isCropActive
    let frameOutset = frameStyle.outset(for: visibleBounds.size) * scale
    let windowOutsets = frameStyle.outsets(for: visibleBounds.size)

    if let sourceImage = state.effectiveSourceImage {
      let visibleWidth = visibleBounds.width * scale
      let visibleHeight = visibleBounds.height * scale
      let needsCroppedSlice = !state.isCropActive && !visibleBounds.equalTo(imageBounds)

      Group {
        if needsCroppedSlice {
          let intersection = imageBounds.intersection(visibleBounds).standardized
          let fillsWholeVisible =
            !intersection.isNull && !intersection.isEmpty
            && abs(intersection.minX - visibleBounds.minX) < 0.5
            && abs(intersection.minY - visibleBounds.minY) < 0.5
            && abs(intersection.width - visibleBounds.width) < 0.5
            && abs(intersection.height - visibleBounds.height) < 0.5

          if fillsWholeVisible,
             let slicedImage = state.croppedPreviewImage(for: intersection, from: sourceImage) {
            // 常规内裁剪：直接绘制精确 CGImage 切片，1:1 填满 visibleBounds，零 offset 与零超大子视图裁剪。
            Image(nsImage: slicedImage)
              .resizable()
              .interpolation(.high)
              .frame(width: visibleWidth, height: visibleHeight)
          } else {
            // 裁切扩边或自动平衡扩边：只绘制与原图相交的子切片，绝不超出外层 frame。
            let innerRadius = state.innerScreenshotCornerRadius * scale
            ZStack {
              (state.canvasFillColor?.color ?? .clear)
              if !intersection.isNull, !intersection.isEmpty,
                 let slicedImage = state.croppedPreviewImage(for: intersection, from: sourceImage) {
                let sliceOffset = displayOffset(for: intersection, in: visibleBounds, scale: scale)
                Image(nsImage: slicedImage)
                  .resizable()
                  .interpolation(.high)
                  .frame(width: intersection.width * scale, height: intersection.height * scale)
                  .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
                  .offset(x: sliceOffset.x, y: sliceOffset.y)
              }
            }
            .frame(width: visibleWidth, height: visibleHeight)
            .clipped()
          }
        } else {
          Image(nsImage: sourceImage)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: imageBounds.width * scale, height: imageBounds.height * scale)
            .offset(x: imageOffset.x, y: imageOffset.y)
            .frame(width: visibleWidth, height: visibleHeight)
            // Auto-balance: canvas areas past the screenshot continue its edge color.
            .background(state.canvasFillColor?.color ?? .clear)
            .clipped()
        }
      }
      .clipShape(WindowContentClipShape(
        style: frameStyle,
        baseCornerRadius: state.effectiveCornerRadius,
        scale: scale
      ))
        .overlay {
          if frameStyle.hasWindowChrome,
             let overlayImage = AnnotateCanvasFrameRenderer.renderPreviewLayerImage(
               frameStyle,
               imageSize: visibleBounds.size,
               cornerRadius: state.effectiveCornerRadius,
               isOverlay: true
             ) {
            Image(nsImage: overlayImage)
              .resizable()
              .interpolation(.high)
              .frame(
                width: (visibleBounds.width + windowOutsets.horizontal) * scale,
                height: (visibleBounds.height + windowOutsets.vertical) * scale
              )
              .offset(
                x: (windowOutsets.trailing - windowOutsets.leading) * 0.5 * scale,
                y: (windowOutsets.bottom - windowOutsets.top) * 0.5 * scale
              )
              .allowsHitTesting(false)
          } else if frameStyle != .none {
            let lineWidth = AnnotateCanvasFrameRenderer.Metrics.lineWidth * scale
            RoundedRectangle(cornerRadius: currentCornerRadius, style: .continuous)
              .strokeBorder(
                Color.black.opacity(frameStyle == .glass
                  ? AnnotateCanvasFrameRenderer.Metrics.glassInnerShadeAlpha
                  : AnnotateCanvasFrameRenderer.Metrics.hairlineAlpha),
                lineWidth: max(lineWidth, 0.5)
              )
          } else if showsEditorSheetChrome {
            // Editor-only sheet edge (never exported) so light screenshots stay distinct on the pasteboard.
            RoundedRectangle(cornerRadius: currentCornerRadius, style: .continuous)
              .strokeBorder(
                Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10),
                lineWidth: 1
              )
              .allowsHitTesting(false)
          }
        }
        .background {
          if frameStyle.hasWindowChrome,
             let underlayImage = AnnotateCanvasFrameRenderer.renderPreviewLayerImage(
               frameStyle,
               imageSize: visibleBounds.size,
               cornerRadius: state.effectiveCornerRadius,
               isOverlay: false,
               title: state.frameTitle
             ) {
            Image(nsImage: underlayImage)
              .resizable()
              .interpolation(.high)
              .frame(
                width: (visibleBounds.width + windowOutsets.horizontal) * scale,
                height: (visibleBounds.height + windowOutsets.vertical) * scale
              )
              .offset(
                x: (windowOutsets.trailing - windowOutsets.leading) * 0.5 * scale,
                y: (windowOutsets.bottom - windowOutsets.top) * 0.5 * scale
              )
              .allowsHitTesting(false)
          } else if frameStyle == .glass {
            RoundedRectangle(cornerRadius: currentCornerRadius + frameOutset, style: .continuous)
              .fill(Color.white.opacity(AnnotateCanvasFrameRenderer.Metrics.glassFillAlpha))
              .overlay(
                RoundedRectangle(cornerRadius: currentCornerRadius + frameOutset, style: .continuous)
                  .strokeBorder(
                    Color.white.opacity(AnnotateCanvasFrameRenderer.Metrics.glassEdgeAlpha),
                    lineWidth: max(AnnotateCanvasFrameRenderer.Metrics.lineWidth * scale, 0.5)
                  )
              )
              .padding(-frameOutset)
          }
        }
        .shadow(
          color: hasBackdrop
            ? state.resolvedPreviewShadowColor.opacity(currentShadowIntensity)
            : (showsEditorSheetChrome ? .black.opacity(colorScheme == .dark ? 0.38 : 0.10) : .clear),
          radius: hasBackdrop ? AnnotateCanvasDefaults.shadowRadius * scale : 10,
          x: hasBackdrop ? AnnotateCanvasDefaults.shadowOffsetX * scale : 0,
          y: hasBackdrop ? AnnotateCanvasDefaults.shadowOffsetY * scale : 2
        )
    }
  }

  private func displayOffset(for contentBounds: CGRect, in visibleBounds: CGRect, scale: CGFloat) -> CGPoint {
    return CGPoint(
      x: (contentBounds.midX - visibleBounds.midX) * scale,
      y: (visibleBounds.midY - contentBounds.midY) * scale
    )
  }

  // MARK: - Drag and Drop

  // MARK: - Keyboard Shortcuts

  /// Handle tool switching keyboard shortcuts (macOS 13+ compatible)
  private func handleToolShortcutChar(_ char: Character) {
    // Skip if no image loaded
    guard state.hasImage else { return }

    let lowered = Character(String(char).lowercased())

    // Crop mode owns `A` (auto-crop to content) even if the user bound it to a
    // tool — mirrors the keyDown path in AnnotateCanvasDrawingView.
    if state.isCropInteractionActive, lowered == "a" {
      Task { @MainActor in
        await state.autoCropToContent()
      }
      return
    }

    // Look up tool for this key
    guard let tool = AnnotateShortcutManager.shared.tool(for: lowered) else { return }

    if tool == .crop {
      state.beginCropInteraction()
    } else if tool == .cutOut {
      state.beginCutOutInteraction()
    } else {
      // Commit any active text edit before switching
      if state.editingTextAnnotationId != nil {
        state.commitTextEditing()
      }

      // Deselect active annotation when switching tools
      state.selectedAnnotationId = nil
      state.activateTool(tool)
    }
  }

  /// Handle dropped image files. With a combine `target` (Auto Stitch) the first image
  /// goes there and later ones chain after it along the same edge, in drop order.
  private func handleDrop(providers: [NSItemProvider], target: CombineDropTarget?) -> Bool {
    let batch = AnnotateDropBatch()
    var acceptedCount = 0
    for (index, provider) in providers.enumerated() {
      batch.pending += 1
      let didAccept = AnnotateImageDropLoader.load(from: provider) { droppedImage in
        Task { @MainActor in
          batch.finish(index: index, image: droppedImage)
        }
      }
      if didAccept {
        acceptedCount += 1
      } else {
        batch.pending -= 1
      }
    }

    guard acceptedCount > 0 else {
      showError("Unsupported file type")
      return false
    }

    batch.onComplete = { images, didFail in
      let placement = AnnotateDropPlacement(target: target)
      for droppedImage in images {
        let hadImage = state.hasImage
        let layerID = state.importImage(
          droppedImage.image,
          sourceData: droppedImage.data,
          at: hadImage ? placement.next : nil
        )
        if hadImage, layerID == nil {
          showError("Failed to import image")
        }
        placement.advance(after: layerID)
      }
      if didFail {
        showError("Failed to load image data")
      }
    }
    return true
  }

  /// Validate file is a supported image format
  static func isValidImageFile(url: URL) -> Bool {
    guard let type = UTType(filenameExtension: url.pathExtension) else {
      return false
    }
    return supportedImageTypes.contains { type.conforms(to: $0) }
  }
}

/// Collects asynchronously loaded drop images and hands them over in provider order once
/// every load has finished, so a multi-file drop keeps the order the files were dragged in.
@MainActor
private final class AnnotateDropBatch {
  var pending = 0
  var onComplete: (([AnnotateDroppedImage], Bool) -> Void)? {
    didSet { completeIfReady() }
  }
  private var loaded: [Int: AnnotateDroppedImage] = [:]
  private var didFail = false

  func finish(index: Int, image: AnnotateDroppedImage?) {
    if let image {
      loaded[index] = image
    } else {
      didFail = true
    }
    pending -= 1
    completeIfReady()
  }

  private func completeIfReady() {
    guard pending == 0, let onComplete else { return }
    self.onComplete = nil
    onComplete(loaded.keys.sorted().compactMap { loaded[$0] }, didFail)
  }
}

/// Chains a multi-image drop: the first image lands on the drop target, each later one
/// lands on the same side of the previous image, so the batch extends outward.
@MainActor
private final class AnnotateDropPlacement {
  private(set) var next: CombineDropTarget?

  init(target: CombineDropTarget?) {
    next = target
  }

  func advance(after layerID: UUID?) {
    guard let layerID, let current = next else { return }
    switch current {
    case .stitch(_, let edge):
      next = .stitch(anchor: layerID, edge: edge)
    case .overlay(let point):
      next = .overlay(at: CGPoint(x: point.x + 24, y: point.y - 24))
    }
  }
}

/// Drop handling for the editor canvas. While an image hovers it publishes where the drop
/// would land so the canvas can preview it.
private struct AnnotateCanvasDropDelegate: DropDelegate {
  let state: AnnotateState
  let bridge: CanvasInteractionBridge
  @Binding var isDragOver: Bool
  let performDrop: ([NSItemProvider], CombineDropTarget?) -> Bool

  private static let acceptedTypes: [UTType] = [.fileURL, .image]

  func validateDrop(info: DropInfo) -> Bool {
    info.hasItemsConforming(to: Self.acceptedTypes)
  }

  func dropEntered(info _: DropInfo) {
    isDragOver = true
    state.beginExternalCombineDrop(at: currentCanvasPoint())
  }

  func dropUpdated(info _: DropInfo) -> DropProposal? {
    state.updateExternalCombineDrop(at: currentCanvasPoint())
    return DropProposal(operation: .copy)
  }

  func dropExited(info _: DropInfo) {
    isDragOver = false
    state.endExternalCombineDrop()
  }

  func performDrop(info: DropInfo) -> Bool {
    isDragOver = false
    let target = currentCanvasPoint().flatMap { state.resolveCombineDrop(at: $0) }
    state.endExternalCombineDrop()
    return performDrop(info.itemProviders(for: Self.acceptedTypes), target)
  }

  /// DropInfo.location is in SwiftUI space; the canvas maps the live cursor through its
  /// own AppKit transform instead, which already includes zoom, pan and fit scale.
  private func currentCanvasPoint() -> CGPoint? {
    guard state.supportsPositionalCombineDrop else { return nil }
    return bridge.drawingCanvas?.canvasPoint(forScreenLocation: NSEvent.mouseLocation)
  }
}

private struct CombineCanvasClipModifier: ViewModifier {
  let isEnabled: Bool
  let cornerRadius: CGFloat

  @ViewBuilder
  func body(content: Content) -> some View {
    if isEnabled {
      content.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    } else {
      content
    }
  }
}



// MARK: - Focus Effect Disabled Modifier (macOS 13 compat)

/// Wraps `.focusEffectDisabled()` which is only available on macOS 14+
private struct FocusEffectDisabledModifier: ViewModifier {
  func body(content: Content) -> some View {
    if #available(macOS 14.0, *) {
      content.focusEffectDisabled()
    } else {
      content
    }
  }
}

// MARK: - Key Event Handler (macOS 13 compat, replaces .onKeyPress)

/// NSViewRepresentable that intercepts keyboard events via AppKit for macOS 13 compatibility
struct KeyEventHandlerView: NSViewRepresentable {
  let onKey: (Character) -> Void

  func makeNSView(context: Context) -> KeyEventNSView {
    KeyEventNSView(onKey: onKey)
  }

  func updateNSView(_ nsView: KeyEventNSView, context: Context) {
    nsView.onKey = onKey
  }
}

final class KeyEventNSView: NSView {
  var onKey: (Character) -> Void
  private var windowObserver: NSObjectProtocol?

  init(onKey: @escaping (Character) -> Void) {
    self.onKey = onKey
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var acceptsFirstResponder: Bool { true }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    // Remove old observer
    if let obs = windowObserver {
      NotificationCenter.default.removeObserver(obs)
      windowObserver = nil
    }

    guard let window = window else { return }

    // Grab first responder on initial attach
    DispatchQueue.main.async { [weak self] in
      self?.window?.makeFirstResponder(self)
    }

    // Watch for first responder changes — reclaim when focus goes
    // to a generic view (not DrawingCanvasNSView or text editor)
    windowObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didUpdateNotification,
      object: window,
      queue: .main
    ) { [weak self] _ in
      self?.reclaimFirstResponderIfNeeded()
    }
  }

  /// Reclaim first responder if no important view holds it
  private func reclaimFirstResponderIfNeeded() {
    guard let window = window else { return }
    let current = window.firstResponder

    // Already the first responder — nothing to do
    if current === self { return }

    // DrawingCanvasNSView has focus — it handles shortcuts too, leave it
    if current is DrawingCanvasNSView { return }

    // A text view has focus (e.g. TextEditor) — leave it for typing
    if current is NSTextView { return }

    // Generic view has focus (e.g. clicked empty area) — reclaim
    window.makeFirstResponder(self)
  }

  override func keyDown(with event: NSEvent) {
    // Bare keys only — ⌘ combos are handled by AnnotateWindow.performKeyEquivalent.
    guard !event.modifierFlags.contains(.command),
          let chars = event.charactersIgnoringModifiers, let char = chars.first else {
      super.keyDown(with: event)
      return
    }
    onKey(char)
  }

  deinit {
    if let obs = windowObserver {
      NotificationCenter.default.removeObserver(obs)
    }
  }
}

/// Native top-left SwiftUI clip path matching `AnnotateCanvasFrameRenderer.contentClipPath`
/// without negative-Y `CGAffineTransform` inversion (which can produce empty Metal clip masks on macOS 26/27).
private struct WindowContentClipShape: Shape {
  let style: CanvasFrameStyle
  let baseCornerRadius: CGFloat
  let scale: CGFloat

  func path(in rect: CGRect) -> Path {
    let bounds = rect.standardized
    guard bounds.width > 0, bounds.height > 0 else { return Path() }
    let safeScale = max(scale, 0.0001)
    let unscaledSize = CGSize(width: bounds.width / safeScale, height: bounds.height / safeScale)
    let maxCorner = min(bounds.width, bounds.height) * 0.5

    switch style {
    case .macosLight, .macosDark:
      let bottomRadius = min(
        max(0, style.resolvedWindowCornerRadius(baseCornerRadius: baseCornerRadius, imageSize: unscaledSize) * safeScale),
        maxCorner
      )
      guard bottomRadius > 0 else { return Path(bounds) }
      var path = Path()
      path.move(to: CGPoint(x: bounds.minX, y: bounds.minY))
      path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.minY))
      path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.maxY - bottomRadius))
      path.addArc(
        center: CGPoint(x: bounds.maxX - bottomRadius, y: bounds.maxY - bottomRadius),
        radius: bottomRadius,
        startAngle: .degrees(0),
        endAngle: .degrees(90),
        clockwise: false
      )
      path.addLine(to: CGPoint(x: bounds.minX + bottomRadius, y: bounds.maxY))
      path.addArc(
        center: CGPoint(x: bounds.minX + bottomRadius, y: bounds.maxY - bottomRadius),
        radius: bottomRadius,
        startAngle: .degrees(90),
        endAngle: .degrees(180),
        clockwise: false
      )
      path.closeSubpath()
      return path

    case .arcMinimal:
      let outerRadius = style.resolvedWindowCornerRadius(baseCornerRadius: baseCornerRadius, imageSize: unscaledSize)
      let rim = CanvasFrameStyle.arcRimWidth(for: unscaledSize)
      let innerRadius = min(max(4, outerRadius - rim * 0.75) * safeScale, maxCorner)
      return Path(roundedRect: bounds, cornerRadius: innerRadius, style: .continuous)

    case .none, .hairline, .glass:
      let radius = min(max(0, baseCornerRadius * safeScale), maxCorner)
      guard radius > 0 else { return Path(bounds) }
      return Path(roundedRect: bounds, cornerRadius: radius, style: .continuous)
    }
  }
}

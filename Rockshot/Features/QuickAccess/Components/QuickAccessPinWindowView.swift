/**
 * [INPUT]: 依赖 QuickAccessPinWindowState（含超级钉图状态）、QuickAccessPinImageViewport、QuickAccessPinDragHandleView；
 *          依赖 QuickAccessSuperPinChrome 的按钮、工具列、穿透药丸与 HUD 胶囊。
 * [OUTPUT]: 提供 QuickAccessPinWindowView（钉图表面）、PinWindowDragExclusionView 与其 SwiftUI 桥。
 * [POS]: 钉图的界面层，由 QuickAccessPinWindowManager 的控制器挂进 QuickAccessPinWindow。
 *        它只摆放控件与决定显隐；穿透、OCR、折叠通过 onSuperPinCommand 交回控制器。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

struct QuickAccessPinWindowView: View {
  @ObservedObject var state: QuickAccessPinWindowState

  let onClose: () -> Void
  let onLockChanged: () -> Void
  var onSuperPinCommand: (QuickAccessPinKeyCommand) -> Void = { _ in }
  var onCopyImage: () -> Void = {}
  var onSaveImage: () -> Void = {}
  var onOpenInAnnotate: () -> Void = {}

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isZoomPickerPresented = false
  @State private var isZoomHovering = false
  @State private var isLockHovering = false
  @State private var isMoveBarHovering = false
  @State private var isDragHovering = false
  @State private var isDragActive = false

  private let cornerRadius = NSWindow.defaultCornerRadius
  private let dragHandleCornerRadius: CGFloat = 8
  private let controlInset: CGFloat = 12

  /// Hidden chrome shrinks a little instead of only losing its surface, so it settles into place
  /// rather than blinking in. A transform keeps the glass backdrop attached (Rule 2), opacity
  /// would not.
  private static let hiddenChromeScale: CGFloat = 0.86

  var body: some View {
    ZStack {
      if state.isQuickAnnotating, let annotateState = state.annotateState {
        pinAnnotateSurface(annotateState: annotateState)
      } else {
        screenshotImage
      }
      chromeLayer
    }
    .frame(width: state.displaySize.width, height: state.displaySize.height)
    .environment(\.usesNonActivatingHoverTracking, true)
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        .stroke(Color.white.opacity(0.22), lineWidth: 1)
    )
    .background(Color.clear)
    .contextMenu {
      Button(action: onCopyImage) {
        Label(L10n.SuperPin.copyImage, systemImage: "doc.on.doc")
      }

      Button(action: onSaveImage) {
        Label(L10n.Common.saveAs, systemImage: "square.and.arrow.down")
      }

      Button(action: onOpenInAnnotate) {
        Label(L10n.SuperPin.openInAnnotate, systemImage: "pencil.and.outline")
      }

      Divider()

      Menu {
        Button {
          onSuperPinCommand(.toggleBeautify)
        } label: {
          Label(
            state.isBeautifyEnabled ? L10n.SuperPin.beautifyOff : L10n.SuperPin.beautifyOn,
            systemImage: state.isBeautifyEnabled ? "checkmark.circle.fill" : "photo.artframe"
          )
        }

        Divider()

        let currentGradient = QuickAccessPinBeautifyStore.shared.currentGradientPreset
        ForEach(QuickAccessPinBeautifyStore.curatedPresets) { preset in
          Button {
            QuickAccessPinBeautifyStore.shared.applyGradientPreset(preset)
            QuickAccessPinWindowManager.shared.refreshBeautifiedPins(enablingFor: state.id)
          } label: {
            if currentGradient == preset {
              Label(preset.displayName, systemImage: "checkmark")
            } else {
              Text(preset.displayName)
            }
          }
        }

        let savedPresets = AnnotateCanvasPresetStore.shared.loadPresets()
          .filter { $0.payload.backgroundStyle.kind != .none }
        if !savedPresets.isEmpty {
          Divider()
          ForEach(savedPresets) { preset in
            Button(preset.name) {
              QuickAccessPinBeautifyStore.shared.applySavedPreset(preset)
              QuickAccessPinWindowManager.shared.refreshBeautifiedPins(enablingFor: state.id)
            }
          }
        }

        Divider()

        let currentPadding = QuickAccessPinBeautifyStore.shared.currentPaddingLevel
        ForEach(QuickAccessPinBeautifyPadding.allCases) { level in
          Button {
            QuickAccessPinBeautifyStore.shared.applyPadding(level)
            QuickAccessPinWindowManager.shared.refreshBeautifiedPins(enablingFor: state.id)
          } label: {
            if currentPadding == level {
              Label(level.title, systemImage: "checkmark")
            } else {
              Text(level.title)
            }
          }
        }
      } label: {
        Label(L10n.SuperPin.beautifyMenuTitle, systemImage: "photo.artframe")
      }

      Button {
        onSuperPinCommand(.collapse)
      } label: {
        Label(L10n.SuperPin.collapse, systemImage: "square.stack.3d.up")
      }

      if QuickAccessPinWindowManager.shared.activePinCount >= 2 {
        Button {
          QuickAccessPinWindowManager.shared.combineAllPinsToCanvas()
        } label: {
          Label(
            L10n.SuperPin.combineAllPinsToCanvas(QuickAccessPinWindowManager.shared.activePinCount),
            systemImage: "rectangle.on.rectangle"
          )
        }
      }

      Divider()

      Button {
        onSuperPinCommand(.recognizeText)
      } label: {
        Label(L10n.SuperPin.recognizeText, systemImage: "text.viewfinder")
      }

      Button {
        onSuperPinCommand(.translateText)
      } label: {
        Label(L10n.Translate.superPinTranslateHelp, systemImage: "translate")
      }

      Button {
        state.resetZoom()
      } label: {
        Label(L10n.QuickAccess.fitPinnedWindow, systemImage: "arrow.down.right.and.arrow.up.left")
      }

      Divider()

      Button(role: .destructive, action: onClose) {
        Label(L10n.PreferencesQuickAccess.unpinAction, systemImage: "xmark")
      }
    }
    .onChange(of: state.zoomPercent) { _ in
      state.flashZoomHUD()
    }
  }

  private var screenshotImage: some View {
    QuickAccessPinImageViewport(state: state)
      .frame(width: state.displaySize.width, height: state.displaySize.height)
      .clipped()
      .opacity(state.effectiveImageOpacity)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: state.isMouseInside)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: state.isLocked)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: state.opacity)
  }

  private func pinAnnotateSurface(annotateState: AnnotateState) -> some View {
    let imageSize = annotateState.sourceImage?.size ?? state.displaySize
    let displayScale = max(state.displaySize.width / max(imageSize.width, 1), 0.0001)

    return ZStack {
      if let baseImage = annotateState.effectiveSourceImage {
        Image(nsImage: baseImage)
          .resizable()
          .interpolation(.high)
          .frame(width: state.displaySize.width, height: state.displaySize.height)
          .allowsHitTesting(false)
      }

      CanvasDrawingView(
        state: annotateState,
        displayScale: displayScale,
        canvasBounds: CGRect(origin: .zero, size: imageSize),
        acceptsFirstMouse: true
      )
      .frame(width: state.displaySize.width, height: state.displaySize.height)

      if annotateState.editingTextAnnotationId != nil {
        TextEditOverlay(
          state: annotateState,
          scale: displayScale,
          canvasBounds: CGRect(origin: .zero, size: imageSize)
        )
        .frame(width: state.displaySize.width, height: state.displaySize.height)
        .clipped()
      }
    }
    .frame(width: state.displaySize.width, height: state.displaySize.height)
    .overlay(alignment: .top) {
      AnnotateWheelHudView(hud: annotateState.wheelHud)
        .padding(.top, 10)
    }
  }

  private var chromeDensity: QuickAccessPinChromeDensity {
    state.chromeDensity
  }

  private var chromeLayer: some View {
    let density = chromeDensity
    let hudBottomPadding: CGFloat = switch density {
    case .full: controlInset + 44
    case .compact: 10
    case .micro: 4
    }
    let lockDiameter: CGFloat = switch density {
    case .full: 28
    case .compact: 22
    case .micro: 18
    }
    let lockIconSize: CGFloat = switch density {
    case .full: 12
    case .compact: 10
    case .micro: 9
    }
    let lockInset: CGFloat = switch density {
    case .full: controlInset
    case .compact: 6
    case .micro: 4
    }
    let showsStandaloneLock = !state.isQuickAnnotating && (state.isLocked || density == .full)

    return ZStack {
      unlockedControls(density: density)
        .allowsHitTesting(unlockedChromeIsRevealed)

      if showsStandaloneLock {
        interactiveRegion(
          lockButton(
            isRevealed: lockChromeIsRevealed,
            diameter: lockDiameter,
            iconSize: lockIconSize
          ),
          isExcluded: lockChromeIsRevealed
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(lockInset)
      }

      QuickAccessPinHUDCapsule(hud: state.hud)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, hudBottomPadding)
    }
  }

  /// Chrome answers to the pointer being over the pinned image instead of sitting on top of it
  /// permanently — the point of a pin is to look at the capture. Interactions that outlive the
  /// hover itself keep their own control lit, so an open popover is never stranded by the pointer
  /// drifting off the frame.
  private var wantsChrome: Bool {
    state.isMouseInside || isZoomPickerPresented || isDragActive || isDragHovering || isMoveBarHovering
  }

  private var unlockedChromeIsRevealed: Bool {
    guard !state.isLocked, !state.isQuickAnnotating else { return false }
    return wantsChrome
  }

  /// A locked pin is click-through everywhere but the lock rect, so there the button is revealed by
  /// its own hover; the pointer merely crossing the image would light something it cannot click.
  private var lockChromeIsRevealed: Bool {
    state.isLocked ? isLockHovering : wantsChrome
  }

  private var chromeMotion: Animation? {
    reduceMotion ? nil : LiquidGlassTokens.hoverSpring
  }

  @ViewBuilder
  private func unlockedControls(density: QuickAccessPinChromeDensity) -> some View {
    switch density {
    case .full:
      ZStack {
        topMoveControlBar(isCompact: false, isRevealed: unlockedChromeIsRevealed)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          .padding(.top, 10)

        interactiveRegion(
          dragHandle(isRevealed: unlockedChromeIsRevealed),
          isExcluded: unlockedChromeIsRevealed
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, controlInset)

        interactiveRegion(
          QuickAccessPinToolColumn(
            isRevealed: unlockedChromeIsRevealed,
            isBeautifyEnabled: state.isBeautifyEnabled,
            isLiveTextActive: state.isLiveTextActive,
            isQuickAnnotating: state.isQuickAnnotating,
            onCommand: onSuperPinCommand
          ),
          isExcluded: unlockedChromeIsRevealed
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.top, controlInset + 28 + 8)
        .padding(.trailing, controlInset)

        resizeCornerCue(isRevealed: unlockedChromeIsRevealed)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
          .padding(7)
      }

    case .compact:
      ZStack {
        topMoveControlBar(isCompact: true, isRevealed: unlockedChromeIsRevealed)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          .padding(.top, 6)

        resizeCornerCue(isRevealed: unlockedChromeIsRevealed)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
          .padding(5)
      }

    case .micro:
      ZStack {
        interactiveRegion(
          QuickAccessPinChromeButton(
            systemName: "xmark",
            help: L10n.PreferencesQuickAccess.unpinAction,
            isRevealed: unlockedChromeIsRevealed,
            diameter: 18,
            iconSize: 8.5,
            action: onClose
          ),
          isExcluded: unlockedChromeIsRevealed
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(4)

        if state.displaySize.width >= 104 {
          interactiveRegion(
            QuickAccessPinChromeButton(
              systemName: "arrow.up.left.and.arrow.down.right",
              help: L10n.SuperPin.restoreActualSizeHelp,
              isRevealed: unlockedChromeIsRevealed,
              diameter: 18,
              iconSize: 8.5
            ) {
              state.resetZoom()
            },
            isExcluded: unlockedChromeIsRevealed
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
          .padding(4)
        }
      }
    }
  }

  /// 顶部专属移动控制条：中间握把区绕过 Live Text 直接触发原生拖窗，两端承载关闭、缩放与紧凑态更多菜单。
  private func topMoveControlBar(isCompact: Bool, isRevealed: Bool) -> some View {
    let buttonDiameter: CGFloat = isCompact ? 20 : 24
    let iconSize: CGFloat = isCompact ? 9.5 : 10.5
    let barHeight: CGFloat = isCompact ? 26 : 32
    let hSpacing: CGFloat = isCompact ? 4 : 6

    return HStack(spacing: hSpacing) {
      interactiveRegion(
        QuickAccessPinChromeButton(
          systemName: "xmark",
          help: L10n.PreferencesQuickAccess.unpinAction,
          isRevealed: isRevealed,
          diameter: buttonDiameter,
          iconSize: iconSize,
          action: onClose
        ),
        isExcluded: isRevealed
      )

      moveBarGripDots(isRevealed: isRevealed, isCompact: isCompact)

      interactiveRegion(
        zoomMenu(isRevealed: isRevealed, isCompact: isCompact),
        isExcluded: isRevealed
      )

      interactiveRegion(
        QuickAccessPinChromeButton(
          systemName: "translate",
          help: L10n.Translate.superPinTranslateHelp,
          isRevealed: isRevealed,
          diameter: buttonDiameter,
          iconSize: iconSize
        ) {
          onSuperPinCommand(.translateText)
        },
        isExcluded: isRevealed
      )

      if !isCompact {
        moveBarGripDots(isRevealed: isRevealed, isCompact: false)
      }

      if isCompact {
        interactiveRegion(
          compactMoreMenu(isRevealed: isRevealed, diameter: buttonDiameter, iconSize: iconSize),
          isExcluded: isRevealed
        )
      }
    }
    .padding(.horizontal, isCompact ? 3 : 4)
    .frame(height: barHeight)
    .background(PinWindowMoveHandleRepresentable(isActive: isRevealed))
    .liquidGlassChrome(
      shape: Capsule(style: .continuous),
      isVisible: isRevealed,
      isActive: isMoveBarHovering || isZoomPickerPresented,
      emphasis: .overlay
    )
    .shadow(color: Color.black.opacity(isRevealed ? 0.16 : 0), radius: 7, x: 0, y: 2)
    .scaleEffect(isRevealed ? 1 : Self.hiddenChromeScale)
    .alwaysHover { hovering in
      isMoveBarHovering = hovering
    }
    .animation(chromeMotion, value: isRevealed)
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: isMoveBarHovering)
    .tip(L10n.SuperPin.moveBarHelp)
  }

  private func moveBarGripDots(isRevealed: Bool, isCompact: Bool) -> some View {
    let width: CGFloat = isCompact ? 12 : 16
    return VStack(spacing: 2.5) {
      Capsule(style: .continuous)
        .fill(LiquidGlassTokens.inkOverlay.opacity(isRevealed ? (isMoveBarHovering ? 0.72 : 0.42) : 0))
        .frame(width: width, height: 1.5)
      Capsule(style: .continuous)
        .fill(LiquidGlassTokens.inkOverlay.opacity(isRevealed ? (isMoveBarHovering ? 0.72 : 0.42) : 0))
        .frame(width: width, height: 1.5)
    }
    .padding(.horizontal, isCompact ? 2 : 4)
    .frame(maxHeight: .infinity)
    .contentShape(Rectangle())
  }

  private func compactMoreMenu(isRevealed: Bool, diameter: CGFloat, iconSize: CGFloat) -> some View {
    Menu {
      Button {
        state.isLocked.toggle()
        onLockChanged()
      } label: {
        Label(
          state.isLocked ? L10n.QuickAccess.unlockPinnedWindow : L10n.QuickAccess.lockPinnedWindow,
          systemImage: state.isLocked ? "lock.open" : "lock.fill"
        )
      }

      Button {
        onSuperPinCommand(.toggleBeautify)
      } label: {
        Label(
          state.isBeautifyEnabled ? L10n.SuperPin.beautifyOff : L10n.SuperPin.beautifyOn,
          systemImage: state.isBeautifyEnabled ? "checkmark.circle.fill" : "photo.artframe"
        )
      }

      Button {
        onSuperPinCommand(.toggleLiveText)
      } label: {
        Label(L10n.SuperPin.liveTextToggle, systemImage: "text.viewfinder")
      }

      Button {
        onSuperPinCommand(.translateText)
      } label: {
        Label(L10n.Translate.superPinTranslateHelp, systemImage: "translate")
      }

      Button {
        onSuperPinCommand(.toggleQuickAnnotate)
      } label: {
        Label(L10n.SuperPin.quickAnnotateToggle, systemImage: "pencil.line")
      }

      Button {
        onSuperPinCommand(.collapse)
      } label: {
        Label(L10n.SuperPin.collapse, systemImage: "square.stack.3d.up")
      }

      Divider()

      Button(action: onCopyImage) {
        Label(L10n.SuperPin.copyImage, systemImage: "doc.on.doc")
      }

      Button(action: onSaveImage) {
        Label(L10n.Common.saveAs, systemImage: "square.and.arrow.down")
      }

      Button(action: onOpenInAnnotate) {
        Label(L10n.SuperPin.openInAnnotate, systemImage: "pencil.tip.crop.circle")
      }

      Button {
        state.resetZoom()
      } label: {
        Label(L10n.QuickAccess.fitPinnedWindow, systemImage: "arrow.down.right.and.arrow.up.left")
      }
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: iconSize, weight: .bold))
        .foregroundStyle(LiquidGlassTokens.inkOverlay.opacity(isRevealed ? 1 : 0))
        .frame(width: diameter, height: diameter)
        .liquidGlassControl(
          isActive: false,
          in: Circle(),
          emphasis: .overlay,
          showsRestingSurface: isRevealed
        )
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .tip(L10n.SuperPin.moreToolsHelp)
  }

  /// 右下角轻微的圆弧角标，提示用户四边/四角均可直接拖拽缩放；不抢点击，交由窗口原生缩放入手。
  private func resizeCornerCue(isRevealed: Bool) -> some View {
    Path { path in
      path.move(to: CGPoint(x: 11, y: 3))
      path.addLine(to: CGPoint(x: 11, y: 7))
      path.addQuadCurve(to: CGPoint(x: 7, y: 11), control: CGPoint(x: 11, y: 11))
      path.addLine(to: CGPoint(x: 3, y: 11))
    }
    .stroke(
      LiquidGlassTokens.inkOverlay.opacity(isRevealed ? 0.62 : 0),
      style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
    )
    .frame(width: 14, height: 14)
    .shadow(color: Color.black.opacity(isRevealed ? 0.3 : 0), radius: 2, x: 0, y: 1)
    .allowsHitTesting(false)
    .animation(chromeMotion, value: isRevealed)
  }

  /// Wraps interactive chrome so background-window dragging never starts on
  /// a control, keeping both drags and clicks exclusive to the control. Hidden chrome drops out of
  /// the exclusion too — an invisible button must not eat the drag and leave a dead patch.
  private func interactiveRegion(_ content: some View, isExcluded: Bool) -> some View {
    content.background(PinWindowDragExclusionRepresentable(isActive: isExcluded))
  }

  private func lockButton(isRevealed: Bool, diameter: CGFloat = 28, iconSize: CGFloat = 12) -> some View {
    QuickAccessPinChromeButton(
      systemName: state.isLocked ? "lock.fill" : "lock.open",
      help: state.isLocked ? L10n.QuickAccess.unlockPinnedWindow : L10n.QuickAccess.lockPinnedWindow,
      isRevealed: isRevealed,
      diameter: diameter,
      iconSize: iconSize
    ) {
      state.isLocked.toggle()
      onLockChanged()
    }
    .alwaysHover { hovering in
      isLockHovering = hovering
    }
    .animation(chromeMotion, value: isLockHovering)
  }

  private func zoomMenu(isRevealed: Bool, isCompact: Bool = false) -> some View {
    Button {
      isZoomPickerPresented.toggle()
    } label: {
      Text("\(state.zoomPercent)%")
        .font(.system(size: isCompact ? 10.5 : 11.5, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(LiquidGlassTokens.inkOverlay.opacity(isRevealed ? 1 : 0))
        .padding(.horizontal, isCompact ? 6 : 8)
        .frame(height: isCompact ? 20 : 24)
        .background(
          Capsule(style: .continuous)
            .fill(LiquidGlassTokens.inkOverlay.opacity(isRevealed && (isZoomHovering || isZoomPickerPresented) ? 0.16 : 0))
        )
    }
    .buttonStyle(.plain)
    .fixedSize(horizontal: true, vertical: false)
    .alwaysHover { hovering in
      withAnimation(chromeMotion) {
        isZoomHovering = hovering
      }
    }
    .popover(isPresented: $isZoomPickerPresented, arrowEdge: .top) {
      zoomPicker
    }
    .animation(chromeMotion, value: isRevealed)
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: isZoomHovering)
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: isZoomPickerPresented)
    .tip(L10n.QuickAccess.zoomPinnedWindow)
  }

  private var zoomPicker: some View {
    VStack(spacing: 4) {
      ForEach(state.zoomMenuPercents, id: \.self) { percent in
        PinWindowZoomOptionButton(
          title: "\(percent)%",
          isSelected: percent == state.zoomPercent
        ) {
          state.setZoomPercent(percent)
          isZoomPickerPresented = false
        }
      }

      Rectangle()
        .fill(Color.primary.opacity(0.08))
        .frame(height: 1)
        .padding(.vertical, 3)

      PinWindowZoomOptionButton(
        title: L10n.QuickAccess.fitPinnedWindow,
        systemImage: "arrow.down.right.and.arrow.up.left",
        isSelected: state.zoomPercent == 100
      ) {
        state.resetZoom()
        isZoomPickerPresented = false
      }
    }
    .padding(PinWindowZoomPickerMetrics.contentInset)
    .frame(width: PinWindowZoomPickerMetrics.width)
    .background(
      RoundedRectangle(cornerRadius: PinWindowZoomPickerMetrics.containerCornerRadius, style: .continuous)
        .fill(.regularMaterial)
    )
    .overlay(
      RoundedRectangle(cornerRadius: PinWindowZoomPickerMetrics.containerCornerRadius, style: .continuous)
        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
    )
    .clipShape(RoundedRectangle(cornerRadius: PinWindowZoomPickerMetrics.containerCornerRadius, style: .continuous))
    .shadow(color: Color.black.opacity(0.18), radius: 14, x: 0, y: 8)
  }

  private func dragHandle(isRevealed: Bool) -> some View {
    QuickAccessPinDragHandleView(
      fileURL: state.url,
      image: state.image,
      thumbnail: state.thumbnail,
      onDragStateChanged: { isDragActive = $0 }
    )
    .frame(width: 72, height: 32)
    .overlay(
      HStack(spacing: 8) {
        dragGrip(isRevealed: isRevealed)

        Image(systemName: "doc.fill")
          .font(.system(size: 15, weight: .semibold))
          .frame(width: 14)

        dragGrip(isRevealed: isRevealed)
      }
      .foregroundStyle(dragForegroundColor(isRevealed: isRevealed))
      .allowsHitTesting(false)
    )
    .liquidGlassChrome(
      shape: RoundedRectangle(cornerRadius: dragHandleCornerRadius, style: .continuous),
      isVisible: isRevealed,
      isActive: isDragHovering || isDragActive,
      emphasis: .overlay
    )
    // Rule 2: scale, not opacity — a transform never detaches the glass backdrop.
    .scaleEffect(isRevealed ? 1 : Self.hiddenChromeScale)
    .shadow(
      color: Color.black.opacity(isRevealed ? (isDragHovering || isDragActive ? 0.18 : 0.12) : 0),
      radius: 7,
      x: 0,
      y: 2
    )
    .alwaysHover { isDragHovering = $0 }
    .animation(chromeMotion, value: isRevealed)
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: isDragHovering)
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: isDragActive)
    .tip(L10n.AnnotateUI.dragToAppHelp)
  }

  private func dragGrip(isRevealed: Bool) -> some View {
    VStack(spacing: 3) {
      ForEach(0..<3, id: \.self) { _ in
        Capsule(style: .continuous)
          .fill(LiquidGlassTokens.inkOverlay.opacity(isRevealed ? 0.34 : 0))
          .frame(width: 7, height: 1.3)
      }
    }
    .frame(width: 10)
  }

  private func chromeButton(
    systemName: String,
    help: String,
    isRevealed: Bool,
    action: @escaping () -> Void
  ) -> some View {
    // This button floats over the capture with nothing else to mark it as clickable, so while it
    // is shown its surface stays lit and only brightens under the pointer (Rule 2: hidden chrome
    // gives up the resting surface instead of being wrapped in `.opacity()`).
    QuickAccessPinChromeButton(
      systemName: systemName,
      help: help,
      isRevealed: isRevealed,
      action: action
    )
  }

  private func dragForegroundColor(isRevealed: Bool) -> Color {
    let ink = LiquidGlassTokens.inkOverlay
    guard isRevealed else { return ink.opacity(0) }
    return isDragHovering || isDragActive ? ink : ink.opacity(0.62)
  }
}

private enum PinWindowZoomPickerMetrics {
  static let width: CGFloat = 122
  static let contentInset: CGFloat = 6
  static let containerCornerRadius = Radius.panel
}

private struct PinWindowZoomOptionButton: View {
  let title: String
  var systemImage: String?
  let isSelected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 7) {
        if let systemImage {
          Image(systemName: systemImage)
            .font(.system(size: 10, weight: .semibold))
            .frame(width: 12)
        }

        Text(title)
          .font(.system(size: 11, weight: .semibold))
          .lineLimit(1)
          .minimumScaleFactor(0.75)

        Spacer(minLength: 4)

        if isSelected {
          Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .bold))
        }
      }
      .foregroundStyle(isSelected ? LiquidGlassTokens.inkOnAccent : LiquidGlassTokens.inkBody)
      .padding(.horizontal, 8)
      .frame(height: 25)
      .liquidGlassControl(
        isActive: isSelected,
        in: Capsule(style: .continuous)
      )
    }
    .buttonStyle(.plain)
  }
}

/// NSView marker that opts a region of the pin window out of background
/// window dragging. `QuickAccessPinWindow` hit-tests for this class before
/// starting a native-or-manual background drag, so chrome controls keep
/// their clicks and future interactive controls only need to be wrapped in
/// `PinWindowDragExclusionRepresentable`.
///
/// Hidden chrome hides its marker: the window hit-tests marker bounds directly instead of going
/// through SwiftUI, so an inactive control would otherwise keep refusing drags from a spot the
/// user cannot see.
final class PinWindowDragExclusionView: NSView {
  override var mouseDownCanMoveWindow: Bool { false }
}

struct PinWindowDragExclusionRepresentable: NSViewRepresentable {
  let isActive: Bool

  func makeNSView(context _: Context) -> PinWindowDragExclusionView {
    let view = PinWindowDragExclusionView(frame: .zero)
    view.isHidden = !isActive
    return view
  }

  func updateNSView(_ nsView: PinWindowDragExclusionView, context _: Context) {
    nsView.isHidden = !isActive
  }
}

/// NSView marker for the dedicated top move control bar: pressing and dragging inside this
/// region bypasses Live Text selection and immediately moves the pinned window.
final class PinWindowMoveHandleView: NSView {
  override var mouseDownCanMoveWindow: Bool { true }
}

struct PinWindowMoveHandleRepresentable: NSViewRepresentable {
  let isActive: Bool

  func makeNSView(context _: Context) -> PinWindowMoveHandleView {
    let view = PinWindowMoveHandleView(frame: .zero)
    view.isHidden = !isActive
    return view
  }

  func updateNSView(_ nsView: PinWindowMoveHandleView, context _: Context) {
    nsView.isHidden = !isActive
  }
}

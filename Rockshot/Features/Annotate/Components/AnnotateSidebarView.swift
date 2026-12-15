//
//  AnnotateSidebarView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AnnotateState（不观察，靠 AnnotateSidebarSnapshot 判等刷新）；依赖 AnnotateBackdropView、AnnotateImageAdjustmentsSection、MockupControlsSection。
 * [OUTPUT]: 提供 AnnotateSidebarView（风格 / 调整两个标签页）、AnnotateSidebarSnapshot、平铺样式缩略条与侧栏紧凑控件。
 * [POS]: 标注编辑器左侧栏的外壳。顶部平铺样式条（原图 / 最近 / 已保存预设 / 新增）与行内保存/重命名浮层在此；背景与布局两段在 AnnotateSidebarView+Background.swift。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

/// Control heights the Annotate sidebar is laid out at, so its corner radii stay derived rather
/// than guessed. The sidebar's buttons, selects and preset rows all land on one 26–30pt step.
enum AnnotateSidebarMetrics {
  static let control: CGFloat = 28
  static let inlineFieldHeight: CGFloat = 18
  static var controlRadius: CGFloat { Radius.control(forHeight: control) }
}

struct AnnotateSidebarSnapshot: Equatable {
  let editorMode: AnnotateState.EditorMode
  let backgroundStyle: BackgroundStyle
  let isBlurredBackgroundEnabled: Bool
  let blurredBackgroundEffect: BlurredBackgroundEffect
  let padding: CGFloat
  let inset: CGFloat
  let insetColor: RGBAColor?
  let autoBalance: Bool
  let frameStyle: CanvasFrameStyle
  let frameTitle: String
  let canvasWatermark: String
  let lightingStyle: BackdropLightingStyle
  let lightingIntensity: CGFloat
  let usesAmbientShadow: Bool
  let wallpaperAdjustments: WallpaperAdjustments
  let shadowIntensity: CGFloat
  let cornerRadius: CGFloat
  let outerCornerRadius: CGFloat?
  let resolvedOuterCornerRadius: CGFloat
  let imageAlignment: ImageAlignment
  let aspectRatio: AspectRatioOption
  let aspectRatioOrientation: AspectRatioOrientation
  let canvasPresets: [AnnotateCanvasPreset]
  let selectedCanvasPresetId: UUID?
  let isSelectedCanvasPresetDirty: Bool
  let defaultCanvasPresetId: UUID?
  let isNoneCanvasEffectsActive: Bool
  let isRecentBackdropActive: Bool
  let showsSavePresetHint: Bool
  let recentBackdropPayload: AnnotateCanvasPresetPayload?
  let isCombineMode: Bool
  let combineMode: CombineImagesMode
  let combineGap: CGFloat
  let canAdjustImage: Bool
  let imageAdjustments: ImageAdjustments
  let imageFilterPresetThumbnailIDs: [ImageFilterPreset: ObjectIdentifier]

  init(state: AnnotateState) {
    editorMode = state.editorMode
    backgroundStyle = state.backgroundStyle
    isBlurredBackgroundEnabled = state.isBlurredBackgroundEnabled
    blurredBackgroundEffect = state.blurredBackgroundEffect
    padding = state.padding
    inset = state.inset
    insetColor = state.insetColor
    autoBalance = state.autoBalance
    frameStyle = state.frameStyle
    frameTitle = state.frameTitle
    canvasWatermark = state.canvasWatermark
    lightingStyle = state.lightingStyle
    lightingIntensity = state.lightingIntensity
    usesAmbientShadow = state.usesAmbientShadow
    wallpaperAdjustments = state.wallpaperAdjustments
    shadowIntensity = state.shadowIntensity
    cornerRadius = state.cornerRadius
    outerCornerRadius = state.outerCornerRadius
    resolvedOuterCornerRadius = (state.backgroundStyle != .none && !state.isCombineMode)
      ? AnnotateOuterCorner.resolved(
          manual: state.outerCornerRadius,
          innerRadius: state.cornerRadius,
          padding: state.padding
        )
      : 0
    imageAlignment = state.imageAlignment
    aspectRatio = state.aspectRatio
    aspectRatioOrientation = state.aspectRatioOrientation
    canvasPresets = state.canvasPresets
    selectedCanvasPresetId = state.selectedCanvasPresetId
    isSelectedCanvasPresetDirty = state.isSelectedCanvasPresetDirty
    defaultCanvasPresetId = state.defaultCanvasPresetId
    isNoneCanvasEffectsActive = state.isNoneCanvasEffectsActive
    isRecentBackdropActive = state.isRecentBackdropActive
    showsSavePresetHint = state.showsSavePresetHint
    recentBackdropPayload = state.recentBackdropPayload
    isCombineMode = state.isCombineMode
    combineMode = state.combineMode
    combineGap = state.combineGap
    canAdjustImage = state.canAdjustImage
    imageAdjustments = state.imageAdjustments
    imageFilterPresetThumbnailIDs = state.imageFilterPresetThumbnails.mapValues(ObjectIdentifier.init)
  }
}

/// Left sidebar with background customization options
struct AnnotateSidebarView: View, Equatable {
  let state: AnnotateState
  let snapshot: AnnotateSidebarSnapshot
  @State private var isSaveHintPopoverPresented = false
  @State private var isAddPresetPopoverPresented = false
  @State private var newPresetName = ""
  @State private var renameTargetPreset: AnnotateCanvasPreset?
  @State private var renameDraftName = ""
  @State private var selectedTab: AnnotateSidebarTab = .style
  @AppStorage("annotate.backdropGridExpanded") var isBackdropGridExpanded = false
  /// 进阶布局项（补边、边框、对齐、比例）默认折叠；展开状态跨窗口记住。
  @AppStorage("annotate.sidebar.showsMoreLayoutOptions") var showsMoreLayoutOptions = false
  /// 用户在分段控件里点过的背景来源；nil 时跟随当前背景。
  @State var backgroundSourceOverride: AnnotateBackgroundSource?
  @State var isCustomGradientPopoverPresented = false
  @State var isPatternTunePopoverPresented = false
  @State var isInsetColorPopoverPresented = false
  @Environment(\.accessibilityReduceMotion) var reduceMotion

  init(state: AnnotateState) {
    self.state = state
    snapshot = AnnotateSidebarSnapshot(state: state)
  }

  static func == (lhs: AnnotateSidebarView, rhs: AnnotateSidebarView) -> Bool {
    lhs.snapshot == rhs.snapshot
  }

  var body: some View {
    VStack(spacing: 0) {
      if snapshot.canAdjustImage {
        tabBar
          .padding(.horizontal, Spacing.md)
          .padding(.top, Spacing.md)
          .padding(.bottom, Spacing.xs)
      }

      ScrollView(.vertical, showsIndicators: true) {
        VStack(alignment: .leading, spacing: Spacing.md) {
          switch visibleTab {
          case .style:
            styleTabContent
          case .adjust:
            AnnotateImageAdjustmentsSection(
              state: state,
              adjustments: snapshot.imageAdjustments,
              thumbnails: state.imageFilterPresetThumbnails
            )
          }

          Spacer(minLength: Spacing.lg)
        }
        .padding(Spacing.md)
      }
      // Each tab keeps its own scroll position instead of inheriting the other's offset.
      .id(visibleTab)

      if visibleTab == .adjust {
        AnnotateImageAdjustmentsResetBar(state: state, adjustments: snapshot.imageAdjustments)
          .padding(.horizontal, Spacing.md)
          .padding(.vertical, Spacing.sm)
      }
    }
    .frame(maxHeight: .infinity)
  }

  /// Adjust is only offered when the image can be adjusted (not in combine layouts).
  private var visibleTab: AnnotateSidebarTab {
    snapshot.canAdjustImage ? selectedTab : .style
  }

  private var tabBar: some View {
    AnnotateSidebarTabBar(selection: $selectedTab)
  }

  /// 两层结构：背景来源与常用滑杆常驻，进阶项折叠。见 AnnotateSidebarView+Background.swift。
  @ViewBuilder
  private var styleTabContent: some View {
    presetControlsSection

    backgroundSection

    Divider().background(Color(nsColor: .separatorColor))

    layoutSection

    // Mockup section (shown when mockup mode is active)
    if state.editorMode == .mockup {
      Divider().background(Color(nsColor: .separatorColor))
      MockupControlsSection(state: state)
    }

    if state.isCombineMode {
      AnnotateCombineControlsView(state: state)
    }
  }

  // MARK: - Style Strip

  private var presetControlsSection: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      HStack(spacing: Spacing.xs) {
        SidebarSectionHeader(title: L10n.AnnotateUI.styleSection)

        Spacer()

        if snapshot.showsSavePresetHint {
          savePresetHintButton
        }
      }

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(alignment: .top, spacing: Spacing.xs) {
          originalStyleCard

          if let recent = snapshot.recentBackdropPayload {
            recentStyleCard(payload: recent)
          }

          ForEach(snapshot.canvasPresets) { preset in
            savedPresetCard(preset)
          }

          addPresetCard
        }
        .padding(.vertical, 2)
      }
    }
  }

  private var savePresetHintButton: some View {
    Button {
      newPresetName = state.nextSuggestedCanvasPresetName
      isSaveHintPopoverPresented.toggle()
    } label: {
      ZStack(alignment: .topTrailing) {
        Image(systemName: "bookmark")
          .font(.system(size: 11, weight: .semibold))
          .foregroundColor(SidebarColors.labelPrimary)
          .frame(width: 22, height: 22)
          .background(
            Radius.rect(Radius.control(forHeight: 22))
              .fill(SidebarColors.itemDefault)
          )

        Circle()
          .fill(Color.accentColor)
          .frame(width: 5, height: 5)
          .offset(x: -2, y: 2)
      }
    }
    .buttonStyle(.plain)
    .tip(state.canUpdateSelectedCanvasPreset ? L10n.AnnotateUI.updateSelectedPresetHelp : L10n.AnnotateUI.saveAsNewPreset)
    .popover(isPresented: $isSaveHintPopoverPresented, arrowEdge: .bottom) {
      saveOrUpdatePopoverContent(includesUpdateOption: true) {
        isSaveHintPopoverPresented = false
      }
    }
  }

  private var originalStyleCard: some View {
    styleThumbnailCard(
      label: L10n.AnnotateUI.originalCanvas,
      isSelected: snapshot.isNoneCanvasEffectsActive,
      tipText: L10n.AnnotateUI.resetCanvasEffectsHelp
    ) {
      OriginalCanvasThumbnailArtwork()
    } action: {
      state.resetCanvasEffectsToNone()
    }
  }

  private func recentStyleCard(payload: AnnotateCanvasPresetPayload) -> some View {
    styleThumbnailCard(
      label: L10n.AnnotateUI.recentStyle,
      isSelected: snapshot.isRecentBackdropActive,
      tipText: L10n.AnnotateUI.recentStyle
    ) {
      StylePresetThumbnailArtwork(
        payload: payload,
        backdropSpec: state.resolvedBackdropSpec(for: payload)
      )
    } action: {
      state.applyRecentBackdrop()
    }
  }

  private func savedPresetCard(_ preset: AnnotateCanvasPreset) -> some View {
    let isDefault = state.isDefaultCanvasPreset(preset)
    let isSelected = snapshot.selectedCanvasPresetId == preset.id
    let canUpdateThisPreset = isSelected && snapshot.isSelectedCanvasPresetDirty

    return styleThumbnailCard(
      label: preset.name,
      isSelected: isSelected,
      tipText: preset.name
    ) {
      StylePresetThumbnailArtwork(
        payload: preset.payload,
        backdropSpec: state.resolvedBackdropSpec(for: preset.payload)
      )
      .overlay(alignment: .topTrailing) {
        if isDefault {
          Image(systemName: "star.fill")
            .font(.system(size: 8, weight: .bold))
            .foregroundColor(.white)
            .padding(3)
            .background(Circle().fill(Color.accentColor))
            .padding(2)
        }
      }
    } action: {
      state.applyCanvasPreset(preset)
    }
    .contextMenu {
      Button {
        state.toggleDefaultCanvasPreset(id: preset.id)
      } label: {
        Label(
          isDefault ? L10n.AnnotateUI.clearDefaultPresetHelp : L10n.AnnotateUI.setDefaultPresetHelp,
          systemImage: isDefault ? "star.slash" : "star"
        )
      }

      if canUpdateThisPreset {
        Button {
          _ = state.updateSelectedCanvasPreset()
        } label: {
          Label(L10n.AnnotateUI.updateNamedPreset(preset.name), systemImage: "arrow.triangle.2.circlepath")
        }
      }

      Button {
        renameDraftName = preset.name
        renameTargetPreset = preset
      } label: {
        Label(L10n.AnnotateUI.renamePreset, systemImage: "pencil")
      }

      Divider()

      Button(role: .destructive) {
        _ = state.deleteCanvasPreset(id: preset.id)
      } label: {
        Label(L10n.Common.deleteAction, systemImage: "trash")
      }
    }
    .popover(
      isPresented: Binding(
        get: { renameTargetPreset?.id == preset.id },
        set: { isPresented in
          if !isPresented, renameTargetPreset?.id == preset.id {
            renameTargetPreset = nil
          }
        }
      ),
      arrowEdge: .bottom
    ) {
      renamePresetPopoverContent(for: preset)
    }
  }

  private var addPresetCard: some View {
    let isDisabled = state.isCanvasPresetLimitReached
    return Button {
      newPresetName = state.nextSuggestedCanvasPresetName
      isAddPresetPopoverPresented = true
    } label: {
      VStack(spacing: 4) {
        ZStack {
          Radius.rect(Radius.tile)
            .fill(SidebarColors.itemDefault)
          Radius.rect(Radius.tile)
            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .foregroundColor(SidebarColors.labelSecondary.opacity(0.45))

          Image(systemName: "plus")
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(isDisabled ? SidebarColors.labelSecondary.opacity(0.4) : SidebarColors.labelSecondary)
        }
        .frame(width: 50, height: 34)

        Text(L10n.AnnotateUI.addPresetShort)
          .font(.system(size: 10, weight: .medium))
          .foregroundColor(isDisabled ? SidebarColors.labelSecondary.opacity(0.45) : SidebarColors.labelSecondary)
          .lineLimit(1)
          .frame(width: 50)
      }
    }
    .buttonStyle(.plain)
    .disabled(isDisabled)
    .tip(isDisabled ? L10n.AnnotateUI.presetLimitReachedMessage : L10n.AnnotateUI.addNewPreset)
    .popover(isPresented: $isAddPresetPopoverPresented, arrowEdge: .bottom) {
      saveOrUpdatePopoverContent(includesUpdateOption: false) {
        isAddPresetPopoverPresented = false
      }
    }
  }

  private func styleThumbnailCard<Artwork: View>(
    label: String,
    isSelected: Bool,
    tipText: String,
    @ViewBuilder artwork: () -> Artwork,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      VStack(spacing: 4) {
        artwork()
          .frame(width: 50, height: 34)
          .clipShape(Radius.rect(Radius.tile))
          .sidebarItemStyle(isSelected: isSelected, cornerRadius: Radius.tile)

        Text(label)
          .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
          .foregroundColor(isSelected ? .accentColor : SidebarColors.labelSecondary)
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(width: 50)
      }
    }
    .buttonStyle(.plain)
    .tip(tipText)
  }

  private func saveOrUpdatePopoverContent(
    includesUpdateOption: Bool,
    onDismiss: @escaping () -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      if includesUpdateOption,
         state.canUpdateSelectedCanvasPreset,
         let selected = state.selectedCanvasPreset {
        Button {
          _ = state.updateSelectedCanvasPreset()
          onDismiss()
        } label: {
          HStack(spacing: Spacing.xs) {
            Image(systemName: "arrow.triangle.2.circlepath")
              .font(.system(size: 11, weight: .semibold))
            Text(L10n.AnnotateUI.updateNamedPreset(selected.name))
              .font(Typography.labelSmall)
              .lineLimit(1)
            Spacer(minLength: Spacing.xs)
          }
          .padding(.horizontal, Spacing.sm)
          .padding(.vertical, 6)
          .background(
            Radius.rect(Radius.control(forHeight: 26))
              .fill(SidebarColors.itemDefault)
          )
        }
        .buttonStyle(.plain)

        Divider()
      }

      Text(L10n.AnnotateUI.saveAsNewPreset)
        .font(Typography.labelSmall)
        .foregroundColor(SidebarColors.labelSecondary)

      if state.isCanvasPresetLimitReached {
        Text(L10n.AnnotateUI.presetLimitReachedMessage)
          .font(Typography.labelSmall)
          .foregroundColor(SidebarColors.labelSecondary)
          .fixedSize(horizontal: false, vertical: true)
      } else {
        HStack(spacing: Spacing.xs) {
          TextField(L10n.AnnotateUI.presetNamePlaceholder, text: $newPresetName)
            .textFieldStyle(.roundedBorder)
            .font(Typography.labelSmall)
            .onSubmit {
              commitNewPreset(onDismiss: onDismiss)
            }

          Button(L10n.Common.save) {
            commitNewPreset(onDismiss: onDismiss)
          }
          .buttonStyle(.borderedProminent)
          .controlSize(.small)
          .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
    .padding(Spacing.md)
    .frame(width: 232)
  }

  private func renamePresetPopoverContent(for preset: AnnotateCanvasPreset) -> some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      Text(L10n.AnnotateUI.renamePreset)
        .font(Typography.labelSmall)
        .foregroundColor(SidebarColors.labelSecondary)

      HStack(spacing: Spacing.xs) {
        TextField(L10n.AnnotateUI.presetNamePlaceholder, text: $renameDraftName)
          .textFieldStyle(.roundedBorder)
          .font(Typography.labelSmall)
          .onSubmit {
            commitRename(for: preset)
          }

        Button(L10n.Common.save) {
          commitRename(for: preset)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(renameDraftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }
    .padding(Spacing.md)
    .frame(width: 224)
  }

  private func commitNewPreset(onDismiss: () -> Void) {
    if state.saveCurrentCanvasAsPreset(name: newPresetName) == .success {
      onDismiss()
    }
  }

  private func commitRename(for preset: AnnotateCanvasPreset) {
    if state.renameCanvasPreset(id: preset.id, name: renameDraftName) {
      renameTargetPreset = nil
    }
  }

}

private struct OriginalCanvasThumbnailArtwork: View {
  var body: some View {
    ZStack {
      Color(nsColor: .windowBackgroundColor).opacity(0.65)
      RoundedRectangle(cornerRadius: 2, style: .continuous) // radius-lint:allow miniature canvas preview
        .fill(Color(nsColor: .controlBackgroundColor))
        .overlay(
          RoundedRectangle(cornerRadius: 2, style: .continuous) // radius-lint:allow miniature canvas preview
            .stroke(SidebarColors.labelSecondary.opacity(0.45), lineWidth: 1)
        )
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
    }
  }
}

private struct StylePresetThumbnailArtwork: View {
  let payload: AnnotateCanvasPresetPayload
  let backdropSpec: BackdropSpec?

  var body: some View {
    let style = payload.backgroundStyle.toBackgroundStyle()
    let innerCorner = min(max(payload.cornerRadius * 0.12, 1.5), 4)
    let cardInset = payload.padding > 0 ? CGFloat(6) : CGFloat(2)

    ZStack {
      backdropFill(for: style)
      RoundedRectangle(cornerRadius: innerCorner, style: .continuous) // radius-lint:allow miniature canvas preview
        .fill(Color.white.opacity(0.92))
        .shadow(
          color: .black.opacity(payload.shadowIntensity > 0 ? 0.25 : 0),
          radius: 2,
          y: 1
        )
        .padding(cardInset)
    }
  }

  @ViewBuilder
  private func backdropFill(for style: BackgroundStyle) -> some View {
    switch style {
    case .none:
      Color(nsColor: .windowBackgroundColor).opacity(0.65)
    case .gradient, .customGradient, .pattern:
      if let backdropSpec {
        AnnotateBackdropView(spec: backdropSpec, renderMode: .asynchronous(priority: .background))
      } else if case .customGradient(let recipe) = style {
        AnnotateBackdropView(spec: recipe.backdropSpec, renderMode: .asynchronous(priority: .background))
      } else if case .pattern(let pattern) = style {
        AnnotateBackdropView(spec: pattern.backdropSpec, renderMode: .asynchronous(priority: .background))
      } else {
        LinearGradient(
          colors: [.blue.opacity(0.8), .purple.opacity(0.8)],
          startPoint: .topLeading,
          endPoint: .bottomTrailing
        )
      }
    case .wallpaper, .blurred:
      LinearGradient(
        colors: [Color(red: 0.22, green: 0.34, blue: 0.48), Color(red: 0.14, green: 0.22, blue: 0.34)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )
      .overlay(
        Image(systemName: style.isBlurred ? "aqi.medium" : "photo")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(.white.opacity(0.35))
      )
    case .solidColor(let color):
      color
    }
  }
}

private extension BackgroundStyle {
  var isBlurred: Bool {
    if case .blurred = self { return true }
    return false
  }
}

// MARK: - Compact Components

struct AspectRatioOptionButton: View {
  let option: AspectRatioOption
  let isSelected: Bool
  let orientation: AspectRatioOrientation
  let action: () -> Void

  @State private var isHovering = false

  var body: some View {
    Button(action: action) {
      Text(displayName)
        .font(Typography.labelSmall)
        .fontWeight(isSelected ? .semibold : .medium)
        .foregroundColor(isSelected ? .accentColor : SidebarColors.labelPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, minHeight: 30)
        .background(
          Capsule(style: .continuous)
            .fill(backgroundColor)
        )
        .overlay(
          Capsule(style: .continuous)
            .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: Size.strokeSelected)
        )
    }
    .buttonStyle(.plain)
    .onHover { isHovering = $0 }
  }

  private var backgroundColor: Color {
    if isSelected {
      return SidebarColors.itemSelected
    } else if isHovering {
      return SidebarColors.itemHover
    }
    return SidebarColors.itemDefault
  }

  private var displayName: String {
    option.effectiveDisplayName(orientation: orientation)
  }
}

struct CompactColorSwatchGrid: View {
  @Binding var selectedColor: Color?
  @ObservedObject private var paletteStore = AnnotateColorPaletteStore.shared
  @State private var draftCustomColor = AnnotateBeautifyStyle.rememberedSolidColor()
    ?? AnnotateBeautifyStyle.defaultNeutralSolidColor

  private let colors: [Color] = [
    .red, .orange, .yellow, .green, .blue, .purple, .pink, .gray, .white, .black,
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: GridConfig.gap), count: GridConfig.colorColumns), spacing: GridConfig.gap) {
        ForEach(colors, id: \.self) { color in
          Button {
            selectedColor = color
          } label: {
            Circle()
              .fill(color)
              .colorSwatchStyle(isSelected: AnnotateColorPaletteStore.colorsMatch(selectedColor, color))
          }
          .buttonStyle(.plain)
        }

        ForEach(paletteStore.customColors, id: \.self) { color in
          AnnotateColorSwatchButton(
            color: color,
            isSelected: AnnotateColorPaletteStore.colorsMatch(selectedColor, color),
            size: nil,
            onDelete: {
              paletteStore.removeColor(color)
            }
          ) {
            selectedColor = color
          }
        }

        AnnotateCustomColorPickerControl(
          selectedColor: customColorBinding,
          draftColor: $draftCustomColor,
          swatchSize: nil
        )
      }
    }
  }

  private var customColorBinding: Binding<Color> {
    Binding(
      get: { selectedColor ?? draftCustomColor },
      set: { color in
        draftCustomColor = color
        selectedColor = color
      }
    )
  }
}

struct CompactSliderRow: View {
  let label: String
  @Binding var value: CGFloat
  let range: ClosedRange<CGFloat>
  var onDragging: ((Bool, CGFloat) -> Void)? = nil

  /// 0～1 的强度类数值以百分数显示，否则数字框永远是 0 或 1。
  private var displayMultiplier: CGFloat { range.upperBound <= 1 ? 100 : 1 }

  @State private var localValue: CGFloat = 0
  @State private var isDragging: Bool = false
  @State private var textValue: String = ""
  @FocusState private var isTextFieldFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack {
        Text(label)
          .font(Typography.labelSmall)
          .foregroundColor(SidebarColors.labelSecondary)
        Spacer()
        TextField("", text: $textValue)
          .font(Typography.labelSmall)
          .foregroundColor(SidebarColors.labelSecondary.opacity(0.9))
          .multilineTextAlignment(.trailing)
          .textFieldStyle(.plain)
          .frame(width: 36)
          .padding(.horizontal, Spacing.xs)
          .padding(.vertical, 2)
          .background(
            Radius.rect(Radius.control(forHeight: AnnotateSidebarMetrics.inlineFieldHeight))
              .fill(SidebarColors.itemDefault)
          )
          .focused($isTextFieldFocused)
          .onAppear {
            textValue = String(format: "%.0f", value * displayMultiplier)
          }
          .onChange(of: localValue) { newValue in
            if !isTextFieldFocused {
              textValue = String(format: "%.0f", newValue * displayMultiplier)
            }
          }
          .onChange(of: isTextFieldFocused) { focused in
            if !focused {
              applyTextValue()
            }
          }
          .onSubmit {
            applyTextValue()
            isTextFieldFocused = false
          }
      }
      Slider(
        value: $localValue,
        in: range,
        onEditingChanged: { editing in
          isDragging = editing
          if !editing {
            // Sync to binding only when drag ends
            value = localValue
            onDragging?(false, localValue)
          } else {
            // Drag started
            onDragging?(true, localValue)
          }
        }
      )
      .controlSize(.small)
    }
    .onAppear { localValue = value }
    .onChange(of: localValue) { newValue in
      // Update preview in real-time during drag
      if isDragging {
        onDragging?(true, newValue)
      }
    }
    .onChange(of: value) { newValue in
      // External changes sync to local (e.g., preset selection)
      if !isDragging { localValue = newValue }
    }
  }

  private func applyTextValue() {
    if let newValue = Double(textValue) {
      let clampedValue = min(max(CGFloat(newValue) / displayMultiplier, range.lowerBound), range.upperBound)
      localValue = clampedValue
      value = clampedValue
      textValue = String(format: "%.0f", clampedValue * displayMultiplier)
    } else {
      textValue = String(format: "%.0f", localValue * displayMultiplier)
    }
  }
}

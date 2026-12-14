//
//  VideoEditorVideoBackgroundSidebarView.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI、AppKit、UniformTypeIdentifiers，以及 VideoEditorState、AnnotateBackgroundSource、AnnotateSidebarMotion、BackdropSwatchButton、CompactSliderRow、AnnotateOuterCorner、VideoEditorFrameInsetHelper 与 L10n。
 * [OUTPUT]: 提供 VideoBackgroundSidebarView（分段背景源选择器、可折叠丝绸流体渐变网格、壁纸模糊开关、纯色盘、外边距/内边距补边/阴影/圆角滑杆、更多选项外框圆角与细线玻璃边框、以及导出比例网格）。
 * [POS]: VideoEditor/Components 的左侧背景美化侧栏，与截图 AnnotateSidebarView+Background 保持一致的视觉层次与交互质感。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Sidebar content for video background, inner inset matte, frame chrome, and aspect ratio
struct VideoBackgroundSidebarView: View {
  @ObservedObject var state: VideoEditorState
  @StateObject private var wallpaperManager = SystemWallpaperManager.shared
  @State private var aspectRatioOrientation: AspectRatioOrientation = .horizontal
  @State private var backgroundSourceOverride: AnnotateBackgroundSource?
  @State private var isBackdropGridExpanded = false
  @State private var showsMoreLayoutOptions = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ScrollView(.vertical, showsIndicators: true) {
      VStack(alignment: .leading, spacing: Spacing.md) {
        noneButton
        backgroundSection

        Divider()

        layoutSection

        Divider()

        ratioSection

        Spacer(minLength: Spacing.lg)
      }
      .padding(Spacing.md)
    }
    .frame(maxHeight: .infinity)
    .onAppear {
      syncAspectRatioOrientationWithExportPreset()
    }
    .onChange(of: state.exportSettings.dimensionPreset) { _ in
      syncAspectRatioOrientationWithExportPreset()
    }
  }

  // MARK: - None Button

  private var isNoneActive: Bool {
    state.backgroundStyle == .none
      && state.backgroundPadding <= 0
      && state.backgroundInset <= 0
      && state.backgroundFrameStyle == .none
  }

  private var noneButton: some View {
    Button {
      var updated = state.frameSettings
      updated.style = .none
      updated.padding = 0
      updated.inset = 0
      updated.shadowIntensity = 0
      updated.cornerRadius = 0
      updated.outerCornerRadius = nil
      updated.frameStyle = .none
      state.setFrameSettings(updated)
    } label: {
      Text(L10n.Common.none)
        .font(Typography.labelMedium)
        .foregroundColor(SidebarColors.labelPrimary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.sm)
        .background(
          Capsule(style: .continuous)
            .fill(isNoneActive ? Color.accentColor.opacity(0.3) : SidebarColors.itemDefault)
        )
        .overlay(
          Capsule(style: .continuous)
            .stroke(isNoneActive ? Color.accentColor : Color.clear, lineWidth: Size.strokeSelected)
        )
    }
    .buttonStyle(.plain)
  }

  // MARK: - Background Source Picker (Gradient / Wallpaper / Solid)

  private var visibleBackgroundSource: AnnotateBackgroundSource {
    backgroundSourceOverride ?? AnnotateBackgroundSource(state.backgroundStyle)
  }

  private var backgroundSection: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      Picker("", selection: Binding(
        get: { visibleBackgroundSource },
        set: { source in
          animate(AnnotateSidebarMotion.swap) {
            backgroundSourceOverride = source
          }
        }
      )) {
        ForEach(AnnotateBackgroundSource.allCases) { source in
          Text(source.title).tag(source)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .controlSize(.small)
      .frame(maxWidth: .infinity)

      Group {
        switch visibleBackgroundSource {
        case .gradient: gradientGrid
        case .pattern: patternGrid
        case .wallpaper: wallpaperGrid
        case .solid: solidColorGrid
        }
      }
      .id(visibleBackgroundSource)
      .transition(AnnotateSidebarMotion.gridTransition)
    }
  }

  private var patternGrid: some View {
    let activePattern: BackdropPatternSpec? = {
      if case .pattern(let spec) = state.backgroundStyle { return spec }
      return nil
    }()
    return LazyVGrid(
      columns: Array(repeating: GridItem(.flexible(), spacing: GridConfig.gap), count: 4),
      spacing: GridConfig.gap
    ) {
      ForEach(BackdropPatternSpec.presets, id: \.kind) { preset in
        let isSelected = activePattern?.kind == preset.kind
        Button {
          selectBackgroundWithDefaultPadding(.pattern(preset))
        } label: {
          AnnotateBackdropView(
            spec: preset.backdropSpec,
            renderMode: .asynchronous(priority: .background)
          )
          .sidebarItemStyle(isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .tip(preset.kind.displayName)
      }
    }
  }

  private var gradientGrid: some View {
    let presets = GradientPreset.displayOrder
    let visible = isBackdropGridExpanded
      ? presets
      : Array(presets.prefix(AnnotateSidebarView.collapsedBackdropCount))

    return VStack(alignment: .trailing, spacing: Spacing.xs) {
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: GridConfig.gap), count: GridConfig.backgroundColumns),
        spacing: GridConfig.gap
      ) {
        ForEach(visible) { preset in
          BackdropSwatchButton(
            preset: preset,
            spec: state.resolvedBackdropSpec(for: preset),
            isSelected: state.backgroundStyle == .gradient(preset)
          ) {
            selectBackgroundWithDefaultPadding(.gradient(preset))
          }
          .transition(.opacity)
        }
      }

      Button {
        animate(AnnotateSidebarMotion.disclose) { isBackdropGridExpanded.toggle() }
      } label: {
        HStack(spacing: 3) {
          Text(isBackdropGridExpanded ? L10n.AnnotateBackdrop.showLess : L10n.AnnotateBackdrop.showMore)
          Image(systemName: "chevron.down")
            .font(.system(size: 8, weight: .semibold))
            .rotationEffect(.degrees(isBackdropGridExpanded ? 180 : 0))
        }
        .font(Typography.labelSmall)
        .foregroundColor(SidebarColors.labelSecondary)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }

  private var wallpaperGrid: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: GridConfig.gap), count: GridConfig.backgroundColumns),
        spacing: GridConfig.gap
      ) {
        ForEach(wallpaperManager.defaultWallpapers) { item in
          VideoDefaultWallpaperButton(
            item: item,
            isSelected: isWallpaperSelected(url: item.fullImageURL)
          ) {
            selectWallpaperURL(item.fullImageURL)
          }
        }

        ForEach(wallpaperManager.customWallpapers) { item in
          VideoCustomWallpaperButton(
            url: item.fullImageURL,
            isSelected: isWallpaperSelected(url: item.fullImageURL),
            onRemove: {
              removeCustomWallpaper(item)
            }
          ) {
            selectWallpaperURL(item.fullImageURL)
          }
        }

        VideoAddWallpaperButton {
          addCustomWallpaper()
        }
      }

      if let activeWallpaperURL = activeWallpaperURL {
        Toggle(L10n.VideoBeautify.blurWallpaper, isOn: Binding(
          get: {
            if case .blurred = state.backgroundStyle { return true }
            return false
          },
          set: { isBlurred in
            var updated = state.frameSettings
            updated.style = isBlurred ? .blurred(activeWallpaperURL) : .wallpaper(activeWallpaperURL)
            state.setFrameSettings(updated)
          }
        ))
        .toggleStyle(.checkbox)
        .font(Typography.labelSmall)
        .foregroundColor(SidebarColors.labelSecondary)
      }

      if wallpaperManager.isLoading {
        HStack {
          ProgressView()
            .scaleEffect(0.6)
          Text(L10n.AnnotateUI.loadingWallpapers)
            .font(Typography.labelSmall)
            .foregroundColor(SidebarColors.labelSecondary)
        }
      }
    }
    .task {
      await wallpaperManager.loadDefaultWallpapers()
    }
  }

  private var solidColorGrid: some View {
    VideoColorSwatchGrid(selectedColor: colorBinding)
  }

  // MARK: - Wallpaper & Color Helpers

  private var activeWallpaperURL: URL? {
    switch state.backgroundStyle {
    case .wallpaper(let url), .blurred(let url):
      url
    default:
      nil
    }
  }

  private func isWallpaperSelected(url: URL) -> Bool {
    activeWallpaperURL == url
  }

  private func selectWallpaperURL(_ url: URL) {
    let targetStyle: BackgroundStyle = {
      if case .blurred = state.backgroundStyle {
        return .blurred(url)
      }
      return .wallpaper(url)
    }()
    selectBackgroundWithDefaultPadding(targetStyle)
  }

  private func addCustomWallpaper() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    panel.allowsMultipleSelection = false

    if panel.runModal() == .OK, let url = panel.url {
      if let item = wallpaperManager.addCustomWallpaper(url) {
        selectWallpaperURL(item.fullImageURL)
      }
    }
  }

  private func removeCustomWallpaper(_ item: SystemWallpaperManager.WallpaperItem) {
    let url = item.fullImageURL
    wallpaperManager.removeCustomWallpaper(item)

    if activeWallpaperURL == url {
      var updated = state.frameSettings
      updated.style = .none
      updated.padding = 0
      state.setFrameSettings(updated)
    }
  }

  private var colorBinding: Binding<Color?> {
    Binding(
      get: {
        if case .solidColor(let color) = state.backgroundStyle {
          return color
        }
        return nil
      },
      set: { newColor in
        if let color = newColor {
          selectBackgroundWithDefaultPadding(.solidColor(color))
        }
      }
    )
  }

  private func selectBackgroundWithDefaultPadding(_ style: BackgroundStyle) {
    var updated = state.frameSettings
    if updated.padding <= 0 {
      updated.padding = 24
    }
    updated.style = style
    state.setFrameSettings(updated)
  }

  // MARK: - Layout & Sliders Section

  private var layoutSection: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      CompactSliderRow(
        label: L10n.Common.padding,
        value: frameSliderBinding(
          get: { state.backgroundPadding },
          apply: { settings, newValue in
            settings.padding = newValue
            if newValue > 0, settings.style == .none {
              settings.style = .solidColor(.white)
            }
          }
        ),
        range: 0 ... 300,
        onDragging: { isDragging, newValue in
          handleSliderDrag(isDragging: isDragging) { settings in
            settings.padding = newValue
            if newValue > 0, settings.style == .none {
              settings.style = .solidColor(.white)
            }
          }
        }
      )

      CompactSliderRow(
        label: L10n.Common.inset,
        value: frameSliderBinding(
          get: { state.backgroundInset },
          apply: { settings, newValue in
            settings.inset = VideoEditorFrameInsetHelper.clampInset(newValue)
          }
        ),
        range: VideoEditorFrameInsetHelper.insetRange,
        onDragging: { isDragging, newValue in
          handleSliderDrag(isDragging: isDragging) { settings in
            settings.inset = VideoEditorFrameInsetHelper.clampInset(newValue)
          }
        }
      )
      .tip(L10n.VideoBeautify.insetHelp)

      HStack(alignment: .top, spacing: Spacing.md) {
        CompactSliderRow(
          label: L10n.Common.shadow,
          value: frameSliderBinding(
            get: { state.backgroundShadowIntensity },
            apply: { $0.shadowIntensity = $1 }
          ),
          range: 0 ... 1,
          onDragging: { isDragging, newValue in
            handleSliderDrag(isDragging: isDragging) { $0.shadowIntensity = newValue }
          }
        )

        CompactSliderRow(
          label: L10n.Common.corners,
          value: frameSliderBinding(
            get: { state.backgroundCornerRadius },
            apply: { $0.cornerRadius = $1 }
          ),
          range: 0 ... 60,
          onDragging: { isDragging, newValue in
            handleSliderDrag(isDragging: isDragging) { $0.cornerRadius = newValue }
          }
        )
      }

      moreOptionsDisclosure
    }
  }

  private func frameSliderBinding(
    get: @escaping () -> CGFloat,
    apply: @escaping (inout VideoEditorFrameSettings, CGFloat) -> Void
  ) -> Binding<CGFloat> {
    Binding(
      get: get,
      set: { newValue in
        var updated = state.frameSettings
        apply(&updated, newValue)
        if state.isEditingFrame {
          state.applyFrameSettings(updated)
        } else {
          state.setFrameSettings(updated)
        }
      }
    )
  }

  private func handleSliderDrag(
    isDragging: Bool,
    apply: (inout VideoEditorFrameSettings) -> Void
  ) {
    if isDragging {
      state.beginFrameEdit()
      var updated = state.frameSettings
      apply(&updated)
      state.applyFrameSettings(updated)
    } else {
      state.endFrameEdit()
    }
  }

  // MARK: - More Options (Outer Corners + Frame Chrome)

  private var moreOptionsDisclosure: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      Button {
        animate(AnnotateSidebarMotion.disclose) { showsMoreLayoutOptions.toggle() }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .rotationEffect(.degrees(showsMoreLayoutOptions ? 90 : 0))
            .frame(width: 10)
          Text(L10n.AnnotateBackdrop.moreOptions)
            .font(Typography.labelSmall.weight(.medium))
            .foregroundColor(SidebarColors.labelPrimary)
          if !showsMoreLayoutOptions, let summary = activeAdvancedSummary {
            Text(summary)
              .font(Typography.labelSmall)
              .foregroundColor(SidebarColors.labelSecondary)
              .lineLimit(1)
              .truncationMode(.tail)
              .transition(.opacity)
          }
          Spacer(minLength: 0)
        }
        .foregroundColor(SidebarColors.labelSecondary)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(showsMoreLayoutOptions ? L10n.AnnotateBackdrop.showLess : L10n.AnnotateBackdrop.showMore)

      if showsMoreLayoutOptions {
        VStack(alignment: .leading, spacing: Spacing.md) {
          outerCornerSection
          frameSection
        }
        .transition(AnnotateSidebarMotion.revealTransition)
      }
    }
  }

  private var activeAdvancedSummary: String? {
    var parts: [String] = []
    if let outer = state.backgroundOuterCornerRadius {
      parts.append("\(L10n.AnnotateBackdrop.outerCorners) \(Int(outer))")
    }
    if state.backgroundFrameStyle != .none {
      parts.append(state.backgroundFrameStyle.displayName)
    }
    return parts.isEmpty ? nil : "· " + parts.joined(separator: " · ")
  }

  private var outerCornerSection: some View {
    VStack(alignment: .leading, spacing: Spacing.xs) {
      CompactSliderRow(
        label: L10n.AnnotateBackdrop.outerCorners,
        value: frameSliderBinding(
          get: { state.resolvedOuterCornerRadius },
          apply: { settings, newValue in
            settings.outerCornerRadius = newValue
            if newValue > 0, settings.style == .none {
              settings.style = .gradient(.auto)
              if settings.padding <= 0 { settings.padding = 24 }
            }
          }
        ),
        range: 0 ... AnnotateOuterCorner.maximum,
        onDragging: { isDragging, newValue in
          handleSliderDrag(isDragging: isDragging) { settings in
            settings.outerCornerRadius = newValue
            if newValue > 0, settings.style == .none {
              settings.style = .gradient(.auto)
              if settings.padding <= 0 { settings.padding = 24 }
            }
          }
        }
      )

      Toggle(L10n.VideoBeautify.outerCornersMatchVideo, isOn: Binding(
        get: { state.backgroundOuterCornerRadius == nil },
        set: { isAuto in
          var updated = state.frameSettings
          updated.outerCornerRadius = isAuto ? nil : state.resolvedOuterCornerRadius
          state.setFrameSettings(updated)
        }
      ))
      .toggleStyle(.checkbox)
      .font(Typography.labelSmall)
      .foregroundColor(SidebarColors.labelSecondary)
      .tip(L10n.VideoBeautify.outerCornersHelp)
    }
  }

  private var frameSection: some View {
    let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 3)
    return VStack(alignment: .leading, spacing: Spacing.xs) {
      Text(L10n.AnnotateBackdrop.frame)
        .font(Typography.labelSmall)
        .foregroundColor(SidebarColors.labelSecondary)

      LazyVGrid(columns: columns, spacing: 5) {
        ForEach(VideoEditorFrameInsetHelper.supportedFrameStyles) { style in
          let isSelected = state.backgroundFrameStyle == style
          Button {
            var updated = state.frameSettings
            if style != .none {
              if updated.style == .none {
                updated.style = .gradient(.auto)
              }
              if updated.padding <= 0 {
                updated.padding = 24
              }
            }
            updated.frameStyle = style
            state.setFrameSettings(updated)
          } label: {
            Text(style.displayName)
              .font(Typography.labelSmall)
              .foregroundColor(isSelected ? SidebarColors.labelPrimary : SidebarColors.labelSecondary)
              .lineLimit(1)
              .minimumScaleFactor(0.82)
              .frame(maxWidth: .infinity)
              .frame(height: 24)
              .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
              )
              .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                  .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                    lineWidth: 0.75
                  )
              )
          }
          .buttonStyle(.plain)
          .tip(style.displayName)
        }
      }
    }
  }

  // MARK: - Ratio Section

  private var ratioSection: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      HStack(spacing: Spacing.sm) {
        VideoSidebarSectionHeader(title: L10n.AnnotateUI.backgroundRatio)
        Spacer(minLength: 0)
        aspectRatioOrientationPicker
      }
      .frame(maxWidth: .infinity)

      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: GridConfig.gap), count: 3),
        spacing: GridConfig.gap
      ) {
        ForEach(AspectRatioOption.videoCases) { option in
          AspectRatioOptionButton(
            option: option,
            isSelected: selectedAspectRatioOption == option,
            orientation: aspectRatioOrientation
          ) {
            applyBackgroundRatio(option)
          }
        }
      }
    }
  }

  private var aspectRatioOrientationPicker: some View {
    Picker("", selection: Binding(
      get: { aspectRatioOrientation },
      set: { newOrientation in
        aspectRatioOrientation = newOrientation
        reapplySelectedBackgroundRatioForCurrentOrientation()
      }
    )) {
      ForEach(AspectRatioOrientation.allCases) { orientation in
        Image(systemName: orientation.systemImageName)
          .tag(orientation)
      }
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    .controlSize(.mini)
    .fixedSize(horizontal: true, vertical: false)
    .tip(L10n.AnnotateUI.toggleAspectRatioOrientation)
  }

  private var selectedAspectRatioOption: AspectRatioOption? {
    switch state.exportSettings.dimensionPreset {
    case .original:
      .auto
    case .percent90,
         .percent80,
         .percent60,
         .percent50,
         .percent40,
         .percent30,
         .percent20:
      nil
    case .custom:
      .free
    case .ratio1x1:
      .square
    case .ratio4x3,
         .ratio3x4:
      .ratio4x3
    case .ratio3x2,
         .ratio2x3:
      .ratio3x2
    case .ratio16x9,
         .ratio9x16:
      .ratio16x9
    }
  }

  private func applyBackgroundRatio(_ option: AspectRatioOption) {
    var settings = state.exportSettings

    switch option {
    case .auto, .original:
      settings.dimensionPreset = .original
    case .free:
      let resolvedSize = settings.exportSize(from: state.naturalSize)
      let fallbackSize = CGSize(width: settings.customWidth, height: settings.customHeight)
      let currentSize = VideoEditorExportLayout.evenSize(
        resolvedSize == .zero ? fallbackSize : resolvedSize
      )
      settings.dimensionPreset = .custom
      settings.customWidth = Int(currentSize.width)
      settings.customHeight = Int(currentSize.height)
      settings.aspectRatioLocked = false
    case .square:
      settings.dimensionPreset = .ratio1x1
      settings.aspectRatioLocked = true
    case .ratio4x3:
      settings.dimensionPreset = aspectRatioOrientation == .vertical ? .ratio3x4 : .ratio4x3
      settings.aspectRatioLocked = true
    case .ratio3x2:
      settings.dimensionPreset = aspectRatioOrientation == .vertical ? .ratio2x3 : .ratio3x2
      settings.aspectRatioLocked = true
    case .ratio16x9:
      settings.dimensionPreset = aspectRatioOrientation == .vertical ? .ratio9x16 : .ratio16x9
      settings.aspectRatioLocked = true
    case .ratio5x4, .ratio2x1, .ratio191x1, .ratio235x1:
      return
    }

    state.updateExportSettings(settings)
  }

  private func reapplySelectedBackgroundRatioForCurrentOrientation() {
    guard let selectedAspectRatioOption,
          selectedAspectRatioOption.supportsOrientation
    else { return }

    applyBackgroundRatio(selectedAspectRatioOption)
  }

  private func syncAspectRatioOrientationWithExportPreset() {
    switch state.exportSettings.dimensionPreset {
    case .ratio3x4, .ratio2x3, .ratio9x16:
      aspectRatioOrientation = .vertical
    case .ratio4x3, .ratio3x2, .ratio16x9:
      aspectRatioOrientation = .horizontal
    default:
      break
    }
  }

  private func animate(_ animation: Animation, _ change: () -> Void) {
    if reduceMotion {
      change()
    } else {
      withAnimation(animation, change)
    }
  }
}

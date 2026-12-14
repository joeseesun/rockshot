//
//  AnnotateSidebarView+Background.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 AnnotateSidebarView 的 state/snapshot；依赖 AnnotateState.selectBackground(_:)、
 *          BackdropSwatchButton、SidebarWallpaperSection、SidebarBlurredSection、CompactSliderRow、AlignmentGrid。
 * [OUTPUT]: 为 AnnotateSidebarView 提供 backgroundSection 与 layoutSection；定义 AnnotateBackgroundSource。
 * [POS]: 背景面板的两层结构。第一层常驻：背景来源（渐变/壁纸/纯色，一次只展开一种）、边距、补边 | 自动平衡、阴影 | 圆角。
 *        第二层折叠在「更多选项」里：外框圆角、边框、对齐、比例。折叠时用一行摘要提示哪些进阶项正在生效。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import SwiftUI

// MARK: - Background Source

/// 背景来源。四个来源互斥，侧栏一次只展开一个网格，保持版面克制紧凑。
enum AnnotateBackgroundSource: String, CaseIterable, Identifiable {
  case gradient
  case pattern
  case wallpaper
  case solid

  var id: String { rawValue }

  init(_ style: BackgroundStyle) {
    switch style {
    case .pattern: self = .pattern
    case .wallpaper, .blurred: self = .wallpaper
    case .solidColor: self = .solid
    case .none, .gradient, .customGradient: self = .gradient
    }
  }

  var title: String {
    switch self {
    case .gradient: L10n.AnnotateBackdrop.sourceGradient
    case .pattern: L10n.AnnotateBackdrop.sourcePattern
    case .wallpaper: L10n.AnnotateBackdrop.sourceWallpaper
    case .solid: L10n.AnnotateBackdrop.sourceSolid
    }
  }
}

/// 面板里所有过渡用同一组曲线。跟手、短促，不弹跳。
enum AnnotateSidebarMotion {
  static let swap = Animation.easeOut(duration: 0.18)
  static let disclose = Animation.spring(response: 0.3, dampingFraction: 0.9)
  static let gridTransition = AnyTransition.opacity.combined(with: .offset(y: 4))
  static let revealTransition = AnyTransition.opacity.combined(with: .offset(y: -6))
}

// MARK: - Sections

extension AnnotateSidebarView {
  /// 渐变网格折叠时显示两行：「自动」+ 极光家族。
  static let collapsedBackdropCount = 10

  var backgroundSection: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      Picker("", selection: Binding(
        get: { visibleBackgroundSource },
        set: { source in animate(AnnotateSidebarMotion.swap) { backgroundSourceOverride = source } }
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

  /// 用户点过的来源优先；否则跟随当前背景，打开面板就停在正在用的那一类。
  var visibleBackgroundSource: AnnotateBackgroundSource {
    backgroundSourceOverride ?? AnnotateBackgroundSource(snapshot.backgroundStyle)
  }

  private var gradientGrid: some View {
    let presets = GradientPreset.displayOrder
    let visible = isBackdropGridExpanded ? presets : Array(presets.prefix(Self.collapsedBackdropCount))

    return VStack(alignment: .trailing, spacing: Spacing.xs) {
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: GridConfig.gap), count: 5),
        spacing: GridConfig.gap
      ) {
        ForEach(visible) { preset in
          BackdropSwatchButton(
            preset: preset,
            spec: state.resolvedBackdropSpec(for: preset),
            isSelected: snapshot.backgroundStyle == .gradient(preset)
          ) {
            state.selectBackground(.gradient(preset))
          }
          .transition(.opacity)
        }
      }

      HStack(spacing: Spacing.sm) {
        let isCustomActive: Bool = {
          if case .customGradient = snapshot.backgroundStyle { return true }
          return false
        }()

        Button {
          if case .customGradient = state.backgroundStyle {
            // already custom
          } else if case .gradient(let preset) = state.backgroundStyle {
            state.selectBackground(.customGradient(CustomBackdropRecipe.from(preset: preset)))
          } else {
            state.selectBackground(.customGradient(.defaultRecipe))
          }
          isCustomGradientPopoverPresented = true
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "slider.horizontal.3")
              .font(.system(size: 10, weight: .medium))
            Text(L10n.AnnotateBackdrop.customizeGradient)
          }
          .font(Typography.labelSmall)
          .foregroundColor(isCustomActive ? Color.accentColor : SidebarColors.labelSecondary)
          .padding(.horizontal, 6)
          .padding(.vertical, 3)
          .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
              .fill(isCustomActive ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
          )
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isCustomGradientPopoverPresented, arrowEdge: .trailing) {
          CustomGradientStudioPopover(state: state)
        }

        Button {
          let base: CustomBackdropRecipe
          if case .customGradient(let recipe) = state.backgroundStyle {
            base = recipe
          } else if case .gradient(let preset) = state.backgroundStyle {
            base = CustomBackdropRecipe.from(preset: preset)
          } else {
            base = .defaultRecipe
          }
          state.selectBackground(.customGradient(base.randomized()))
        } label: {
          Image(systemName: "die.face.5")
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(SidebarColors.labelSecondary)
            .frame(width: 22, height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plain)
        .tip(L10n.AnnotateBackdrop.randomizeBackdrop)

        Spacer()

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
  }

  private var patternGrid: some View {
    let activePattern: BackdropPatternSpec? = {
      if case .pattern(let spec) = snapshot.backgroundStyle { return spec }
      return nil
    }()

    return VStack(alignment: .leading, spacing: Spacing.xs) {
      LazyVGrid(
        columns: Array(repeating: GridItem(.flexible(), spacing: GridConfig.gap), count: 4),
        spacing: GridConfig.gap
      ) {
        ForEach(BackdropPatternSpec.presets, id: \.kind) { preset in
          let isSelected = activePattern?.kind == preset.kind
          let displaySpec = (isSelected ? activePattern : nil) ?? preset
          Button {
            state.selectBackground(.pattern(preset))
          } label: {
            AnnotateBackdropView(
              spec: displaySpec.backdropSpec,
              renderMode: .asynchronous(priority: .background)
            )
            .sidebarItemStyle(isSelected: isSelected)
          }
          .buttonStyle(.plain)
          .tip(preset.kind.displayName)
          .accessibilityLabel(preset.kind.displayName)
        }
      }

      if let activePattern {
        HStack(spacing: Spacing.sm) {
          Button {
            state.selectBackground(.pattern(activePattern.toggledTone()))
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 10, weight: .medium))
              Text(L10n.AnnotateBackdrop.patternInvertTone)
            }
            .font(Typography.labelSmall)
            .foregroundColor(SidebarColors.labelSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.05)))
          }
          .buttonStyle(.plain)

          Spacer()

          Button {
            isPatternTunePopoverPresented = true
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "slider.horizontal.3")
                .font(.system(size: 10, weight: .medium))
              Text(L10n.AnnotateBackdrop.patternTune)
            }
            .font(Typography.labelSmall)
            .foregroundColor(SidebarColors.labelSecondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.05)))
          }
          .buttonStyle(.plain)
          .popover(isPresented: $isPatternTunePopoverPresented, arrowEdge: .trailing) {
            PatternTunePopover(state: state)
          }
        }
      }
    }
  }

  private var wallpaperGrid: some View {
    VStack(alignment: .leading, spacing: Spacing.md) {
      SidebarWallpaperSection(state: state, showsHeader: false)
      SidebarBlurredSection(state: state)
    }
  }

  private var solidColorGrid: some View {
    CompactColorSwatchGrid(selectedColor: Binding(
      get: {
        if case let .solidColor(color) = snapshot.backgroundStyle { return color }
        return nil
      },
      set: { newColor in
        if let newColor { state.selectBackground(.solidColor(newColor)) }
      }
    ))
  }

  // MARK: Layout

  var layoutSection: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      CompactSliderRow(
        label: L10n.Common.padding,
        value: Binding(
          get: { state.padding },
          set: { newValue in
            state.padding = newValue
            // 边距从 0 拉开时，没有背景的截图先垫一层白底，避免露出透明格。
            if newValue > 0, state.backgroundStyle == .none {
              state.backgroundStyle = .solidColor(.white)
            }
          }
        ),
        range: 0 ... 300,
        onDragging: { isDragging, value in
          state.previewPadding = isDragging ? value : nil
        }
      )

      // Inset 与自动平衡并排（对标 CleanShot X）：两者都用截图边缘色向外补边。
      if !state.isCombineMode {
        HStack(alignment: .center, spacing: Spacing.md) {
          insetSlider
            .frame(maxWidth: .infinity, alignment: .leading)
          Toggle(L10n.AnnotateUI.autoBalance, isOn: Binding(
            get: { snapshot.autoBalance },
            set: { state.autoBalance = $0 }
          ))
          .toggleStyle(.checkbox)
          .font(Typography.labelSmall)
          .foregroundColor(SidebarColors.labelSecondary)
          .tip(L10n.AnnotateBackdrop.autoBalanceHelp)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }

      HStack(alignment: .top, spacing: Spacing.md) {
        CompactSliderRow(
          label: L10n.Common.shadow,
          value: Binding(
            get: { state.shadowIntensity },
            set: { state.shadowIntensity = $0 }
          ),
          range: 0 ... 1,
          onDragging: { isDragging, value in
            state.previewShadowIntensity = isDragging ? value : nil
          }
        )
        CompactSliderRow(
          label: L10n.Common.corners,
          value: Binding(
            get: { state.cornerRadius },
            set: { state.cornerRadius = $0 }
          ),
          range: 0 ... 60,
          onDragging: { isDragging, value in
            state.previewCornerRadius = isDragging ? value : nil
          }
        )
      }

      if !state.isCombineMode {
        moreOptionsDisclosure
      }
    }
  }

  /// Inset：沿截图边缘色向外补边，内容与外框之间留出均匀空白。
  /// 四边不是纯色时取四边最多的颜色补边，所以任何截图都看得到效果。
  private var insetSlider: some View {
    HStack(alignment: .bottom, spacing: 6) {
      CompactSliderRow(
        label: L10n.Common.inset,
        value: Binding(
          get: { state.inset },
          set: { newValue in
            state.inset = newValue
            if newValue > 0, state.backgroundStyle == .none {
              state.selectBackground(.solidColor(.white))
            }
          }
        ),
        range: 0 ... 200,
        onDragging: { isDragging, value in
          state.previewInset = isDragging ? value : nil
        }
      )

      if snapshot.inset > 0 {
        let dotColor = (snapshot.insetColor ?? state.canvasFillColor ?? RGBAColor(hex: 0xFFFFFF)).color
        Button {
          isInsetColorPopoverPresented = true
        } label: {
          Circle()
            .fill(dotColor)
            .frame(width: 15, height: 15)
            .overlay(
              Circle().strokeBorder(
                snapshot.insetColor != nil ? Color.accentColor : Color.primary.opacity(0.25),
                lineWidth: snapshot.insetColor != nil ? 1.5 : 0.75
              )
            )
            .padding(.bottom, 2)
        }
        .buttonStyle(.plain)
        .tip(L10n.AnnotateBackdrop.insetColorHelp)
        .popover(isPresented: $isInsetColorPopoverPresented, arrowEdge: .trailing) {
          InsetColorPopover(state: state)
        }
      }
    }
  }

  // MARK: More Options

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
        advancedLayoutOptions
          .transition(AnnotateSidebarMotion.revealTransition)
      }
    }
  }

  /// 折叠时的提示：列出偏离默认值的进阶项，用户不会忘了「藏起来」的设置还在生效。
  private var activeAdvancedSummary: String? {
    var parts: [String] = []
    if let outer = snapshot.outerCornerRadius { parts.append("\(L10n.AnnotateBackdrop.outerCorners) \(Int(outer))") }
    if snapshot.frameStyle != .none { parts.append(snapshot.frameStyle.displayName) }
    if snapshot.lightingStyle != .none { parts.append(snapshot.lightingStyle.displayName) }
    if snapshot.usesAmbientShadow { parts.append(L10n.AnnotateBackdrop.ambientShadow) }
    if !snapshot.canvasWatermark.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      parts.append(L10n.AnnotateBackdrop.canvasWatermarkLabel)
    }
    if snapshot.imageAlignment != .center { parts.append(L10n.AnnotateUI.alignment) }
    if snapshot.aspectRatio != .auto, snapshot.aspectRatio != .free {
      parts.append(snapshot.aspectRatio.annotateEffectiveDisplayName(orientation: snapshot.aspectRatioOrientation))
    }
    return parts.isEmpty ? nil : "· " + parts.joined(separator: " · ")
  }

  private var advancedLayoutOptions: some View {
    VStack(alignment: .leading, spacing: Spacing.md) {
      outerCornerSection

      frameSection

      if snapshot.frameStyle.hasWindowChrome {
        TextField(
          L10n.AnnotateBackdrop.frameTitlePlaceholder,
          text: Binding(
            get: { state.frameTitle },
            set: { state.frameTitle = $0 }
          )
        )
        .textFieldStyle(.roundedBorder)
        .controlSize(.small)
        .font(Typography.labelSmall)
      }

      lightingSection

      Toggle(L10n.AnnotateBackdrop.ambientShadow, isOn: Binding(
        get: { snapshot.usesAmbientShadow },
        set: { state.usesAmbientShadow = $0 }
      ))
      .toggleStyle(.checkbox)
      .font(Typography.labelSmall)
      .foregroundColor(SidebarColors.labelSecondary)

      VStack(alignment: .leading, spacing: Spacing.xs) {
        Text(L10n.AnnotateBackdrop.canvasWatermarkLabel)
          .font(Typography.labelSmall)
          .foregroundColor(SidebarColors.labelSecondary)
        TextField(
          L10n.AnnotateBackdrop.canvasWatermarkPlaceholder,
          text: Binding(
            get: { state.canvasWatermark },
            set: { newValue in
              if !newValue.isEmpty, state.backgroundStyle == .none {
                state.selectBackground(.gradient(.auto))
              }
              state.canvasWatermark = newValue
            }
          )
        )
        .textFieldStyle(.roundedBorder)
        .controlSize(.small)
        .font(Typography.labelSmall)
      }

      HStack(alignment: .top, spacing: Spacing.md) {
        alignmentSection
          .frame(maxWidth: .infinity, alignment: .leading)
        ratioSection
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private var lightingSection: some View {
    let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 3)
    return VStack(alignment: .leading, spacing: Spacing.xs) {
      Text(L10n.AnnotateBackdrop.lightingSection)
        .font(Typography.labelSmall)
        .foregroundColor(SidebarColors.labelSecondary)
      LazyVGrid(columns: columns, spacing: 5) {
        ForEach(BackdropLightingStyle.allCases) { style in
          let isSelected = snapshot.lightingStyle == style
          Button {
            if style != .none, state.backgroundStyle == .none {
              state.selectBackground(.gradient(.auto))
            }
            state.lightingStyle = style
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

      if snapshot.lightingStyle != .none {
        CompactSliderRow(
          label: L10n.AnnotateBackdrop.lightingIntensity,
          value: Binding(
            get: { state.lightingIntensity },
            set: { state.lightingIntensity = $0 }
          ),
          range: 0.1 ... 1.0
        )
      }
    }
  }

  /// 外框圆角。默认「跟随截图」：截图圆角 + 边距的一半，外框与截图同心。
  /// 拖滑杆即改为手动；重新勾选「跟随截图」回到自动。
  private var outerCornerSection: some View {
    VStack(alignment: .leading, spacing: Spacing.xs) {
      CompactSliderRow(
        label: L10n.AnnotateBackdrop.outerCorners,
        value: Binding(
          get: { snapshot.resolvedOuterCornerRadius },
          set: { state.outerCornerRadius = $0 }
        ),
        range: 0 ... AnnotateOuterCorner.maximum,
        onDragging: { isDragging, value in
          state.previewOuterCornerRadius = isDragging ? value : nil
        }
      )
      Toggle(L10n.AnnotateBackdrop.outerCornersAuto, isOn: Binding(
        get: { snapshot.outerCornerRadius == nil },
        set: { isAuto in
          state.outerCornerRadius = isAuto ? nil : snapshot.resolvedOuterCornerRadius
        }
      ))
      .toggleStyle(.checkbox)
      .font(Typography.labelSmall)
      .foregroundColor(SidebarColors.labelSecondary)
      .tip(L10n.AnnotateBackdrop.outerCornersHelp)
    }
  }

  private var frameSection: some View {
    let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 3)
    return VStack(alignment: .leading, spacing: Spacing.xs) {
      Text(L10n.AnnotateBackdrop.frame)
        .font(Typography.labelSmall)
        .foregroundColor(SidebarColors.labelSecondary)
      LazyVGrid(columns: columns, spacing: 5) {
        ForEach(CanvasFrameStyle.allCases) { style in
          let isSelected = snapshot.frameStyle == style
          Button {
            if style != .none, state.backgroundStyle == .none {
              state.selectBackground(.gradient(.auto))
            }
            state.frameStyle = style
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

  private var alignmentSection: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      SidebarSectionHeader(title: L10n.AnnotateUI.alignment)
      AlignmentGrid(selected: Binding(
        get: { state.imageAlignment },
        set: { state.imageAlignment = $0 }
      ), onAlignmentChange: { newAlignment in
        // 偏离居中才看得出对齐，所以边距太小时先拉开。
        if state.padding < 24, newAlignment != .center {
          state.padding = 24
          if state.backgroundStyle == .none {
            state.selectBackground(.solidColor(.white))
          }
        }
      })
    }
  }

  private var ratioSection: some View {
    VStack(alignment: .leading, spacing: Spacing.sm) {
      SidebarSectionHeader(title: L10n.AnnotateUI.backgroundRatio)

      Picker("", selection: Binding(
        get: { state.aspectRatio == .free ? .auto : state.aspectRatio },
        set: { newValue in
          if newValue != .auto, state.backgroundStyle == .none {
            state.selectBackground(.gradient(.auto))
          }
          state.aspectRatio = newValue
        }
      )) {
        ForEach(AspectRatioOption.annotateCases) { option in
          let label = option.annotateEffectiveDisplayName(orientation: state.aspectRatioOrientation)
          let title = option.socialUsageHint(orientation: state.aspectRatioOrientation).map { "\(label) · \($0)" } ?? label
          Text(title).tag(option)
        }
      }
      .pickerStyle(.menu)
      .labelsHidden()
      .controlSize(.small)
      .frame(maxWidth: .infinity)

      if state.aspectRatio.supportsOrientation {
        Picker("", selection: Binding(
          get: { state.aspectRatioOrientation },
          set: { state.aspectRatioOrientation = $0 }
        )) {
          ForEach(AspectRatioOrientation.allCases) { orientation in
            Image(systemName: orientation.systemImageName).tag(orientation)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.mini)
        .fixedSize(horizontal: true, vertical: false)
        .tip(L10n.AnnotateUI.toggleAspectRatioOrientation)
      }
    }
  }

  // MARK: Motion

  /// 「减弱动态效果」打开时直接切换，不做位移。
  func animate(_ animation: Animation, _ change: () -> Void) {
    if reduceMotion {
      change()
    } else {
      withAnimation(animation, change)
    }
  }
}

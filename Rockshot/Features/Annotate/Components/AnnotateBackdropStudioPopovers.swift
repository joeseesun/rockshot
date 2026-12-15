//
//  AnnotateBackdropStudioPopovers.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI、AppKit、AnnotateState、AnnotateBackdropStudioModels 与 L10n.AnnotateBackdrop。
 * [OUTPUT]: 提供枚举显示名扩展，以及 CustomGradientStudioPopover、PatternTunePopover、WallpaperAdjustPopover、InsetColorPopover 四个紧凑浮层组件。
 * [POS]: 渐进式披露的精调浮层集合。默认侧栏保持克制零臃肿，点开浮层即可释放自定义多色标丝绸/线性/径向/圆锥渐变、纹理调色、壁纸连续模糊/压暗与补边选色能力。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import AppKit
import SwiftUI

// MARK: - Localized Display Names

extension CustomGradientKind {
  var displayName: String {
    switch self {
    case .silk: L10n.AnnotateBackdrop.gradientStyleSilk
    case .linear: L10n.AnnotateBackdrop.gradientStyleLinear
    case .radial: L10n.AnnotateBackdrop.gradientStyleRadial
    case .conic: L10n.AnnotateBackdrop.gradientStyleConic
    }
  }
}

extension BackdropPatternKind {
  var displayName: String {
    switch self {
    case .dots: L10n.AnnotateBackdrop.patternDots
    case .grid: L10n.AnnotateBackdrop.patternGrid
    case .diagonal: L10n.AnnotateBackdrop.patternDiagonal
    case .crosshatch: L10n.AnnotateBackdrop.patternCrosshatch
    case .ripples: L10n.AnnotateBackdrop.patternRipples
    case .topo: L10n.AnnotateBackdrop.patternTopo
    case .paper: L10n.AnnotateBackdrop.patternPaper
    case .fluted: L10n.AnnotateBackdrop.patternFluted
    }
  }
}

extension BackdropLightingStyle {
  var displayName: String {
    switch self {
    case .none: L10n.Common.none
    case .windowFrame: L10n.AnnotateBackdrop.lightingWindow
    case .foliage: L10n.AnnotateBackdrop.lightingFoliage
    case .blinds: L10n.AnnotateBackdrop.lightingBlinds
    case .studioBeam: L10n.AnnotateBackdrop.lightingBeam
    case .prism: L10n.AnnotateBackdrop.lightingPrism
    }
  }
}

extension WallpaperContentMode {
  var displayName: String {
    switch self {
    case .fill: L10n.AnnotateBackdrop.wallpaperFill
    case .fit: L10n.AnnotateBackdrop.wallpaperFit
    case .tile: L10n.AnnotateBackdrop.wallpaperTile
    }
  }
}

// MARK: - Custom Gradient & Silk Studio Popover

struct CustomGradientStudioPopover: View {
  @ObservedObject var state: AnnotateState

  private var recipe: CustomBackdropRecipe {
    switch state.backgroundStyle {
    case .customGradient(let recipe):
      return recipe
    case .gradient(let preset):
      return CustomBackdropRecipe.from(preset: preset)
    default:
      return CustomBackdropRecipe.defaultRecipe
    }
  }

  private func updateRecipe(_ mutate: (inout CustomBackdropRecipe) -> Void) {
    var next = recipe
    mutate(&next)
    state.selectBackground(.customGradient(next))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Picker("", selection: Binding(
          get: { recipe.kind },
          set: { newKind in updateRecipe { $0.kind = newKind } }
        )) {
          ForEach(CustomGradientKind.allCases) { kind in
            Text(kind.displayName).tag(kind)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)

        Button {
          updateRecipe { $0 = $0.randomized() }
        } label: {
          Image(systemName: "die.face.5")
            .font(.system(size: 12, weight: .medium))
            .frame(width: 26, height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
        }
        .buttonStyle(.plain)
        .tip(L10n.AnnotateBackdrop.randomizeBackdrop)
      }

      // Color Stops (2...4)
      VStack(alignment: .leading, spacing: 6) {
        HStack {
          Text(L10n.AnnotateBackdrop.gradientColors)
            .font(Typography.labelSmall)
            .foregroundColor(SidebarColors.labelSecondary)
          Spacer()
          if recipe.colors.count < 4 {
            Button {
              updateRecipe { current in
                let tail = current.colors.last ?? RGBAColor(hex: 0x38BDF8)
                current.colors.append(tail)
              }
            } label: {
              Image(systemName: "plus")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
          }
        }

        HStack(spacing: 8) {
          ForEach(Array(recipe.colors.enumerated()), id: \.offset) { index, rgba in
            HStack(spacing: 3) {
              ColorPicker("", selection: Binding(
                get: { rgba.color },
                set: { newColor in
                  guard let converted = RGBAColor(color: newColor) else { return }
                  updateRecipe { current in
                    guard current.colors.indices.contains(index) else { return }
                    current.colors[index] = converted
                  }
                }
              ), supportsOpacity: false)
              .labelsHidden()

              if recipe.colors.count > 2 {
                Button {
                  updateRecipe { current in
                    guard current.colors.indices.contains(index), current.colors.count > 2 else { return }
                    current.colors.remove(at: index)
                  }
                } label: {
                  Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(SidebarColors.labelSecondary)
                }
                .buttonStyle(.plain)
              }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.05)))
          }
        }
      }

      CompactSliderRow(
        label: L10n.AnnotateBackdrop.gradientAngle,
        value: Binding(
          get: { CGFloat(recipe.angle) },
          set: { newValue in updateRecipe { $0.angle = Double(newValue) } }
        ),
        range: 0 ... 360
      )

      CompactSliderRow(
        label: L10n.AnnotateBackdrop.gradientGrain,
        value: Binding(
          get: { CGFloat(recipe.grain * 1000) },
          set: { newValue in updateRecipe { $0.grain = Double(newValue) / 1000 } }
        ),
        range: 0 ... 80
      )
    }
    .padding(12)
    .frame(width: 256)
  }
}

// MARK: - Pattern Tune Popover

struct PatternTunePopover: View {
  @ObservedObject var state: AnnotateState

  private var pattern: BackdropPatternSpec {
    if case .pattern(let current) = state.backgroundStyle {
      return current
    }
    return BackdropPatternSpec.presets[0]
  }

  private func updatePattern(_ mutate: (inout BackdropPatternSpec) -> Void) {
    var next = pattern
    mutate(&next)
    state.selectBackground(.pattern(next))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        HStack(spacing: 6) {
          Text(L10n.Common.background)
            .font(Typography.labelSmall)
            .foregroundColor(SidebarColors.labelSecondary)
          ColorPicker("", selection: Binding(
            get: { pattern.background.color },
            set: { newColor in
              guard let rgba = RGBAColor(color: newColor) else { return }
              updatePattern { $0.background = rgba }
            }
          ), supportsOpacity: false)
          .labelsHidden()
        }

        Spacer()

        HStack(spacing: 6) {
          Text(L10n.AnnotateBackdrop.sourcePattern)
            .font(Typography.labelSmall)
            .foregroundColor(SidebarColors.labelSecondary)
          ColorPicker("", selection: Binding(
            get: { pattern.ink.color },
            set: { newColor in
              guard let rgba = RGBAColor(color: newColor) else { return }
              updatePattern { $0.ink = rgba }
            }
          ), supportsOpacity: false)
          .labelsHidden()
        }
      }

      CompactSliderRow(
        label: L10n.AnnotateBackdrop.patternDensity,
        value: Binding(
          get: { CGFloat(pattern.scale) },
          set: { newValue in updatePattern { $0.scale = Double(newValue) } }
        ),
        range: 0.5 ... 2.0
      )

      CompactSliderRow(
        label: L10n.AnnotateBackdrop.patternStrength,
        value: Binding(
          get: { CGFloat(pattern.opacity) },
          set: { newValue in updatePattern { $0.opacity = Double(newValue) } }
        ),
        range: 0.05 ... 0.55
      )
    }
    .padding(12)
    .frame(width: 236)
  }
}

// MARK: - Wallpaper Adjust Popover

struct WallpaperAdjustPopover: View {
  @ObservedObject var state: AnnotateState

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Picker("", selection: Binding(
        get: { state.wallpaperAdjustments.contentMode },
        set: { mode in
          var next = state.wallpaperAdjustments
          next.contentMode = mode
          state.wallpaperAdjustments = next
        }
      )) {
        ForEach(WallpaperContentMode.allCases) { mode in
          Text(mode.displayName).tag(mode)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .controlSize(.small)

      CompactSliderRow(
        label: L10n.AnnotateBackdrop.wallpaperCustomBlur,
        value: Binding(
          get: { state.wallpaperAdjustments.customBlurRadius ?? 0 },
          set: { radius in
            var next = state.wallpaperAdjustments
            next.customBlurRadius = radius > 0.1 ? radius : nil
            state.wallpaperAdjustments = next
          }
        ),
        range: 0 ... 40
      )

      CompactSliderRow(
        label: L10n.AnnotateBackdrop.wallpaperDim,
        value: Binding(
          get: { state.wallpaperAdjustments.dimOpacity },
          set: { dim in
            var next = state.wallpaperAdjustments
            next.dimOpacity = dim
            state.wallpaperAdjustments = next
          }
        ),
        range: 0 ... 0.65
      )
    }
    .padding(12)
    .frame(width: 232)
  }
}

// MARK: - Inset Color Popover

struct InsetColorPopover: View {
  @ObservedObject var state: AnnotateState

  private let quickSwatches: [RGBAColor] = [
    RGBAColor(hex: 0xFFFFFF),
    RGBAColor(hex: 0xF5F5F7),
    RGBAColor(hex: 0xE5E7EB),
    RGBAColor(hex: 0x1E1F24),
    RGBAColor(hex: 0x0F1117),
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Button {
          state.insetColor = nil
        } label: {
          Text(L10n.AnnotateBackdrop.insetColorAuto)
            .font(Typography.labelSmall)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
              RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(state.insetColor == nil ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(.plain)

        Spacer()

        ColorPicker("", selection: Binding(
          get: {
            (
              state.insetColor
                ?? state.canvasFillColor
                ?? AnnotateBeautifyStyle.rememberedInsetColor()
                ?? AnnotateBeautifyStyle.defaultNeutralInsetRGBA
            ).color
          },
          set: { newColor in
            state.insetColor = RGBAColor(color: newColor)
          }
        ), supportsOpacity: false)
        .labelsHidden()
      }

      HStack(spacing: 6) {
        ForEach(quickSwatches, id: \.self) { swatch in
          let isSelected = state.insetColor == swatch
          Button {
            state.insetColor = swatch
          } label: {
            Circle()
              .fill(swatch.color)
              .frame(width: 20, height: 20)
              .overlay(
                Circle().strokeBorder(
                  isSelected ? Color.accentColor : Color.primary.opacity(0.18),
                  lineWidth: isSelected ? 2 : 0.75
                )
              )
          }
          .buttonStyle(.plain)
        }
      }
    }
    .padding(10)
    .frame(width: 190)
  }
}

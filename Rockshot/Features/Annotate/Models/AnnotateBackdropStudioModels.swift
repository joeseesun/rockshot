//
//  AnnotateBackdropStudioModels.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Foundation、CoreGraphics、SwiftUI、AnnotateBackdrop.swift 与 AnnotateCanvasPreset.swift（RGBAColor）。
 * [OUTPUT]: 提供 CustomGradientKind、CustomBackdropRecipe、BackdropPatternKind、BackdropPatternSpec、BackdropLightingStyle、WallpaperContentMode、WallpaperAdjustments。
 * [POS]: 美化引擎 2.0 的值类型配方模型：自定义多色标渐变（丝绸/线性/径向/圆锥）、8 套程序化矢量纹理、5 套自然光影叠层与壁纸精调参数。全部可 Codable 持久化并向后兼容旧预设与会话。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Custom Gradient / Silk Studio

nonisolated enum CustomGradientKind: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
  case silk
  case linear
  case radial
  case conic

  var id: String { rawValue }
}

nonisolated struct CustomBackdropRecipe: Codable, Hashable, Sendable {
  var kind: CustomGradientKind
  var colors: [RGBAColor]
  /// 方向角度（0...360°）。
  var angle: Double
  /// 丝绸色场种子；同一种子永远画出同一褶皱。
  var seed: UInt32
  /// 颗粒强度（0...0.10）。
  var grain: Double
  /// 暗角强度（0...0.50）。
  var vignette: Double

  init(
    kind: CustomGradientKind = .silk,
    colors: [RGBAColor] = CustomBackdropRecipe.defaultColors,
    angle: Double = 130,
    seed: UInt32 = 42,
    grain: Double = 0.028,
    vignette: Double = 0.16
  ) {
    self.kind = kind
    self.colors = colors.count >= 2 ? Array(colors.prefix(4)) : Self.defaultColors
    self.angle = angle.truncatingRemainder(dividingBy: 360)
    if self.angle < 0 { self.angle += 360 }
    self.seed = seed
    self.grain = min(max(grain, 0), 0.10)
    self.vignette = min(max(vignette, 0), 0.50)
  }

  static let defaultColors: [RGBAColor] = [
    RGBAColor(red: 0.10, green: 0.13, blue: 0.42, alpha: 1),
    RGBAColor(red: 0.35, green: 0.31, blue: 0.89, alpha: 1),
    RGBAColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1),
  ]

  static let defaultRecipe = CustomBackdropRecipe()

  /// 从现有预设初始化，方便用户在任意预设基础上微调。
  static func from(preset: GradientPreset) -> CustomBackdropRecipe {
    let spec = preset.spec
    let sourcePalette: [BackdropColor]
    if let flow = spec.flow, flow.palette.count >= 2 {
      sourcePalette = Array(flow.palette.prefix(4))
    } else if spec.base.count >= 2 {
      sourcePalette = Array(spec.base.prefix(4))
    } else {
      sourcePalette = [BackdropColor(0x1E1B6B), BackdropColor(0x4F46E5), BackdropColor(0x7DD3FC)]
    }
    let rgba = sourcePalette.map { RGBAColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
    return CustomBackdropRecipe(
      kind: spec.flow != nil ? .silk : spec.gradientKind,
      colors: rgba,
      angle: spec.flow?.angle ?? spec.angle,
      seed: spec.flow?.seed ?? 42,
      grain: spec.grain,
      vignette: spec.vignette
    )
  }

  /// 换一个视觉种子与角度，快速浏览不同构图。
  func randomized() -> CustomBackdropRecipe {
    var next = self
    next.seed = UInt32.random(in: 1 ... 9999)
    next.angle = Double((Int(angle) + Int.random(in: 25 ... 95)) % 360)
    return next
  }

  var backdropSpec: BackdropSpec {
    let stops = colors.map { BackdropColor(red: $0.red, green: $0.green, blue: $0.blue) }
    let resolvedStops = stops.count >= 2 ? stops : [BackdropColor(0x1E1B6B), BackdropColor(0x4F46E5)]
    let avgLuma = resolvedStops.reduce(0.0) { $0 + $1.luminance } / Double(resolvedStops.count)

    switch kind {
    case .silk:
      let depth = avgLuma < 0.45 ? 1.55 : 1.0
      return BackdropSpec(
        base: [resolvedStops.first!, resolvedStops.last!],
        angle: angle,
        gradientKind: .linear,
        flow: BackdropFlow(
          resolvedStops,
          seed: seed,
          angle: angle,
          warp: 0.92,
          folds: 1.0,
          sheen: avgLuma < 0.45 ? 0.58 : 0.45,
          depth: depth
        ),
        blobs: [],
        vignette: vignette,
        grain: grain
      )

    case .linear, .radial, .conic:
      return BackdropSpec(
        base: resolvedStops,
        angle: angle,
        gradientKind: kind,
        flow: nil,
        blobs: [],
        vignette: vignette,
        grain: grain
      )
    }
  }
}

// MARK: - Procedural Studio Patterns

nonisolated enum BackdropPatternKind: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
  case dots
  case grid
  case diagonal
  case crosshatch
  case ripples
  case topo
  case paper
  case fluted

  var id: String { rawValue }
}

nonisolated struct BackdropPatternSpec: Codable, Hashable, Sendable {
  var kind: BackdropPatternKind
  var background: RGBAColor
  var ink: RGBAColor
  /// 纹理疏密缩放（0.5...2.0），1.0 为默认比例。
  var scale: Double
  /// 纹理线条/点阵不透明度（0.05...0.60）。
  var opacity: Double

  init(
    kind: BackdropPatternKind,
    background: RGBAColor,
    ink: RGBAColor,
    scale: Double = 1.0,
    opacity: Double = 0.24
  ) {
    self.kind = kind
    self.background = background
    self.ink = ink
    self.scale = min(max(scale, 0.5), 2.0)
    self.opacity = min(max(opacity, 0.05), 0.60)
  }

  /// 8 套开箱即用的程序化矢量影棚纹理（明暗交错，0 体积、4K 无损）。
  static let presets: [BackdropPatternSpec] = [
    // 1. 极客点阵（深炭黑）
    BackdropPatternSpec(
      kind: .dots,
      background: RGBAColor(hex: 0x111318),
      ink: RGBAColor(hex: 0xCBD5E1),
      scale: 1.0,
      opacity: 0.26
    ),
    // 2. 工程蓝图方格（米白纸感）
    BackdropPatternSpec(
      kind: .grid,
      background: RGBAColor(hex: 0xF5F4F0),
      ink: RGBAColor(hex: 0x334155),
      scale: 1.0,
      opacity: 0.14
    ),
    // 3. 极细斜线（深蓝灰）
    BackdropPatternSpec(
      kind: .diagonal,
      background: RGBAColor(hex: 0x171C28),
      ink: RGBAColor(hex: 0x93C5FD),
      scale: 1.0,
      opacity: 0.18
    ),
    // 4. 建筑交叉网（暖灰白）
    BackdropPatternSpec(
      kind: .crosshatch,
      background: RGBAColor(hex: 0xECECE8),
      ink: RGBAColor(hex: 0x475569),
      scale: 1.0,
      opacity: 0.15
    ),
    // 5. 同心声波（深靛夜）
    BackdropPatternSpec(
      kind: .ripples,
      background: RGBAColor(hex: 0x0F172A),
      ink: RGBAColor(hex: 0x60A5FA),
      scale: 1.0,
      opacity: 0.22
    ),
    // 6. 地形等高线（松石浅底）
    BackdropPatternSpec(
      kind: .topo,
      background: RGBAColor(hex: 0xEEF3F1),
      ink: RGBAColor(hex: 0x0F766E),
      scale: 1.0,
      opacity: 0.18
    ),
    // 7. 出版暖纸纹（温润宣纸）
    BackdropPatternSpec(
      kind: .paper,
      background: RGBAColor(hex: 0xF3ECE1),
      ink: RGBAColor(hex: 0x78716C),
      scale: 1.0,
      opacity: 0.22
    ),
    // 8. 竖向长虹玻璃（冷雾银灰）
    BackdropPatternSpec(
      kind: .fluted,
      background: RGBAColor(hex: 0x1E222D),
      ink: RGBAColor(hex: 0xE2E8F0),
      scale: 1.0,
      opacity: 0.20
    ),
  ]

  var isDark: Bool {
    BackdropColor(red: background.red, green: background.green, blue: background.blue).luminance < 0.45
  }

  /// 一键在浅色纸感与深色影棚之间反色切换。
  func toggledTone() -> BackdropPatternSpec {
    var next = self
    if isDark {
      next.background = RGBAColor(hex: 0xF4F4F1)
      next.ink = RGBAColor(hex: 0x334155)
      next.opacity = min(opacity, 0.18)
    } else {
      next.background = RGBAColor(hex: 0x13161F)
      next.ink = RGBAColor(hex: 0xCBD5E1)
      next.opacity = max(opacity, 0.22)
    }
    return next
  }

  var backdropSpec: BackdropSpec {
    let bg = BackdropColor(red: background.red, green: background.green, blue: background.blue)
    let subtleEnd = isDark ? bg.mixed(with: .black, 0.22) : bg.mixed(with: .white, 0.18)
    return BackdropSpec(
      base: [bg, subtleEnd],
      angle: 135,
      gradientKind: .linear,
      flow: nil,
      blobs: [],
      pattern: self,
      vignette: isDark ? 0.24 : 0.08,
      grain: kind == .paper ? 0.045 : 0.018
    )
  }
}

// MARK: - Natural Lighting / Shadow Overlays (Shots.so-inspired, 100% procedural)

nonisolated enum BackdropLightingStyle: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
  case none
  case windowFrame
  case foliage
  case blinds
  case studioBeam
  case prism

  var id: String { rawValue }
}

// MARK: - Wallpaper Adjustments

nonisolated enum WallpaperContentMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
  case fill
  case fit
  case tile

  var id: String { rawValue }
}

nonisolated struct WallpaperAdjustments: Codable, Hashable, Sendable {
  /// nil 表示遵循预设模糊档位（`isBlurredBackgroundEnabled` + `blurredBackgroundEffect`）；
  /// 非 nil 时表示用户通过连续滑杆精确控制模糊半径（0...40pt）。
  var customBlurRadius: CGFloat?
  /// 背景暗化压底不透明度（0...0.65），帮助杂乱照片稳稳衬托前景截图。
  var dimOpacity: CGFloat
  var contentMode: WallpaperContentMode

  init(
    customBlurRadius: CGFloat? = nil,
    dimOpacity: CGFloat = 0,
    contentMode: WallpaperContentMode = .fill
  ) {
    self.customBlurRadius = customBlurRadius.map { min(max($0, 0), 40) }
    self.dimOpacity = min(max(dimOpacity, 0), 0.65)
    self.contentMode = contentMode
  }

  static let `default` = WallpaperAdjustments()

  var isDefault: Bool {
    customBlurRadius == nil && dimOpacity <= 0.001 && contentMode == .fill
  }

  func approximatelyEquals(_ other: WallpaperAdjustments, tolerance: CGFloat = 0.001) -> Bool {
    let blurMatches: Bool
    switch (customBlurRadius, other.customBlurRadius) {
    case (nil, nil): blurMatches = true
    case let (lhs?, rhs?): blurMatches = abs(lhs - rhs) <= tolerance
    default: blurMatches = false
    }
    return blurMatches
      && abs(dimOpacity - other.dimOpacity) <= tolerance
      && contentMode == other.contentMode
  }
}

// MARK: - RGBAColor Hex Helper

nonisolated extension RGBAColor {
  init(hex: UInt32, alpha: Double = 1.0) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255,
      alpha: alpha
    )
  }

  var backdropColor: BackdropColor {
    BackdropColor(red: red, green: green, blue: blue)
  }
}

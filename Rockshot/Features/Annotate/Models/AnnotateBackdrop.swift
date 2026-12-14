//
//  AnnotateBackdrop.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 SwiftUI 的 Color；依赖 AnnotateBackgroundStyle.swift 的 GradientPreset。
 * [OUTPUT]: 提供 BackdropColor、BackdropFlow、BackdropBlob、BackdropSpec，以及 GradientPreset 的 spec、名称与分组。
 * [POS]: Annotate 背景的唯一外观定义。AnnotateBackdropRenderer 只读它作画；
 *        预览、导出、Mockup 与视频背景都从这里取同一份规格，保证所见即所得。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import CoreGraphics
import SwiftUI

// ============================================================
// MARK: - 颜色
// ============================================================

/// sRGB 颜色。用十六进制书写目录，便于对照设计稿。
nonisolated struct BackdropColor: Hashable, Sendable {
  var red: Double
  var green: Double
  var blue: Double

  init(red: Double, green: Double, blue: Double) {
    self.red = min(max(red, 0), 1)
    self.green = min(max(green, 0), 1)
    self.blue = min(max(blue, 0), 1)
  }

  init(_ hex: UInt32) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255
    )
  }

  static let white = BackdropColor(0xFFFFFF)
  static let black = BackdropColor(0x000000)

  var color: Color {
    Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
  }

  func cgColor(alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
  }

  /// 相对亮度（Rec. 709），用于判断明暗。
  var luminance: Double {
    0.2126 * red + 0.7152 * green + 0.0722 * blue
  }

  /// 线性插值到另一色。t=0 返回自身。
  func mixed(with other: BackdropColor, _ t: Double) -> BackdropColor {
    BackdropColor(
      red: red + (other.red - red) * t,
      green: green + (other.green - green) * t,
      blue: blue + (other.blue - blue) * t
    )
  }
}

// ============================================================
// MARK: - 光斑与规格
// ============================================================

/// 一团柔光。坐标是单位坐标，原点在左上角；半径按画布长边计。
nonisolated struct BackdropBlob: Hashable, Sendable {
  var color: BackdropColor
  var x: Double
  var y: Double
  var radius: Double
  var opacity: Double

  init(_ color: BackdropColor, x: Double, y: Double, radius: Double = 0.6, opacity: Double = 0.75) {
    self.color = color
    self.x = x
    self.y = y
    self.radius = radius
    self.opacity = opacity
  }
}

/// 丝绸褶皱层：二次域扭曲的噪声色场，映射到一条色板上，再重度模糊。
/// 观感接近模糊的照片，是背景「高级感」的来源。算法见 Services/AnnotateBackdropFlowField.swift。
nonisolated struct BackdropFlow: Hashable, Sendable {
  /// 色板，从一端到另一端。暗色在前时 depth > 1 会让暗部占更大面积。
  var palette: [BackdropColor]
  /// 噪声种子。同一种子永远画出同一张图。
  var seed: UInt32
  /// 色带走向，单位为度。
  var angle: Double
  /// 域扭曲强度。越大色带越弯。
  var warp: Double
  /// 褶皱回卷的强度，0...1。
  var folds: Double
  /// 沿褶皱的柔光强度，0...1。
  var sheen: Double
  /// 色板分布的伽马。1 为均匀；大于 1 暗端（色板开头）面积更大。
  var depth: Double

  init(
    _ palette: [BackdropColor],
    seed: UInt32,
    angle: Double = 125,
    warp: Double = 0.9,
    folds: Double = 1,
    sheen: Double = 0.6,
    depth: Double = 1
  ) {
    self.palette = palette
    self.seed = seed
    self.angle = angle
    self.warp = warp
    self.folds = folds
    self.sheen = sheen
    self.depth = depth
  }
}

/// 一张背景的完整外观：底色（线性/径向/圆锥）+ 丝绸褶皱 + 柔光斑 + 矢量纹理 + 暗角 + 颗粒。
/// 颗粒同时用于消除 8-bit 渐变的色带。
nonisolated struct BackdropSpec: Hashable, Sendable {
  /// 底色渐变的色标，至少一个。
  var base: [BackdropColor]
  /// 底色方向，单位为度。0 从左到右，90 从上到下。
  var angle: Double
  /// 底色渐变形态：线性（默认）、径向或圆锥。
  var gradientKind: CustomGradientKind
  /// 丝绸褶皱层，画在底色之上、光斑之下。nil 表示纯渐变风格。
  var flow: BackdropFlow?
  var blobs: [BackdropBlob]
  /// 程序化矢量纹理层，画在底色之上、暗角之下。
  var pattern: BackdropPatternSpec?
  /// 暗角强度，0...1。
  var vignette: Double
  /// 颗粒强度，0...1。
  var grain: Double

  init(
    base: [BackdropColor],
    angle: Double = 135,
    gradientKind: CustomGradientKind = .linear,
    flow: BackdropFlow? = nil,
    blobs: [BackdropBlob] = [],
    pattern: BackdropPatternSpec? = nil,
    vignette: Double = 0,
    grain: Double = 0.028
  ) {
    self.base = base.isEmpty ? [.black] : base
    self.angle = angle
    self.gradientKind = gradientKind
    self.flow = flow
    self.blobs = blobs
    self.pattern = pattern
    self.vignette = vignette
    self.grain = grain
  }

  /// 首尾两色。只会画线性渐变的旧调用方用它兜底。
  var representativeColors: [BackdropColor] {
    if let palette = flow?.palette, palette.count >= 2 {
      return [palette[palette.count / 2], palette[palette.count - 1]]
    }
    let first = blobs.first?.color ?? base[0]
    let last = blobs.dropFirst().first?.color ?? base[base.count - 1]
    return [first, last]
  }

  /// 底色偏暗时为 true，界面据此决定选中描边的颜色。
  var isDark: Bool {
    if let flow, flow.palette.count >= 2 {
      // 按面积加权：depth > 1 时暗端占的面积更大，平均亮度要跟着偏暗。
      let samples = (0 ... 8).map { step -> Double in
        let position = pow(Double(step) / 8, flow.depth) * Double(flow.palette.count - 1)
        let index = min(Int(position), flow.palette.count - 2)
        return flow.palette[index].mixed(with: flow.palette[index + 1], position - Double(index)).luminance
      }
      return samples.reduce(0, +) / Double(samples.count) < 0.45
    }
    let average = base.reduce(0) { $0 + $1.luminance } / Double(base.count)
    return average < 0.45
  }
}

// ============================================================
// MARK: - 预设目录
// ============================================================

/// 侧栏分组。顺序即展示顺序。
nonisolated enum BackdropFamily: CaseIterable, Sendable {
  case aurora
  case pastel
  case classic
  case studio
}

nonisolated extension GradientPreset {
  var family: BackdropFamily {
    switch self {
    case .auto, .aurora, .nebula, .dusk, .ember, .ocean:
      .aurora
    case .lagoon, .bloom, .glacier, .citrus, .meadow, .rosewater:
      .pastel
    case .pinkOrange, .bluePurple, .greenBlue, .orangeRed, .purplePink, .blueGreen, .yellowOrange, .cyanBlue:
      .classic
    case .graphite, .midnight, .paper, .mist, .sand:
      .studio
    }
  }

  /// 侧栏顺序：智能与极光在前，经典居中，影棚中性色收尾。
  static var displayOrder: [GradientPreset] {
    BackdropFamily.allCases.flatMap { family in
      allCases.filter { $0.family == family }
    }
  }

  var displayName: String {
    switch self {
    case .auto: L10n.AnnotateBackdrop.auto
    case .aurora: L10n.AnnotateBackdrop.aurora
    case .nebula: L10n.AnnotateBackdrop.nebula
    case .dusk: L10n.AnnotateBackdrop.dusk
    case .ember: L10n.AnnotateBackdrop.ember
    case .ocean: L10n.AnnotateBackdrop.ocean
    case .lagoon: L10n.AnnotateBackdrop.lagoon
    case .bloom: L10n.AnnotateBackdrop.bloom
    case .glacier: L10n.AnnotateBackdrop.glacier
    case .citrus: L10n.AnnotateBackdrop.citrus
    case .meadow: L10n.AnnotateBackdrop.meadow
    case .rosewater: L10n.AnnotateBackdrop.rosewater
    case .pinkOrange: L10n.AnnotateBackdrop.pinkOrange
    case .bluePurple: L10n.AnnotateBackdrop.bluePurple
    case .greenBlue: L10n.AnnotateBackdrop.greenBlue
    case .orangeRed: L10n.AnnotateBackdrop.orangeRed
    case .purplePink: L10n.AnnotateBackdrop.purplePink
    case .blueGreen: L10n.AnnotateBackdrop.blueGreen
    case .yellowOrange: L10n.AnnotateBackdrop.yellowOrange
    case .cyanBlue: L10n.AnnotateBackdrop.cyanBlue
    case .graphite: L10n.AnnotateBackdrop.graphite
    case .midnight: L10n.AnnotateBackdrop.midnight
    case .paper: L10n.AnnotateBackdrop.paper
    case .mist: L10n.AnnotateBackdrop.mist
    case .sand: L10n.AnnotateBackdrop.sand
    }
  }

  /// 静态外观。`.auto` 在没有截图时退回中性极光；有截图时由
  /// AnnotateBackdropPalette 生成真正的配色。
  var spec: BackdropSpec {
    switch self {
    case .auto:
      return Self.silk([0x1E1B6B, 0x4F46E5, 0x7DD3FC, 0xF5D0FE], seed: 41, angle: 120, depth: 1.5, dark: true)

    // ---------- 极光：深色丝绸，适合浅色截图 ----------
    case .aurora:
      return Self.silk([0x0E1A5C, 0x2563EB, 0x22D3EE, 0xE9D5FF], seed: 3, angle: 115, depth: 1.7, dark: true)
    case .nebula:
      return Self.silk([0x2E0A57, 0x7C3AED, 0xEC4899, 0xFFD6E8], seed: 7, angle: 140, warp: 1.0, depth: 1.7, dark: true)
    case .dusk:
      return Self.silk([0x2A1F7A, 0x8B5CF6, 0xFB7185, 0xFDD38A], seed: 12, angle: 100, warp: 0.85, depth: 1.5, dark: true)
    case .ember:
      return Self.silk([0x4A0A12, 0xDC2626, 0xF97316, 0xFDE68A], seed: 21, angle: 130, warp: 0.95, depth: 1.7, dark: true)
    case .ocean:
      return Self.silk([0x082F6B, 0x0E7490, 0x38BDF8, 0xE0F2FE], seed: 5, angle: 160, depth: 1.7, dark: true)

    // ---------- 柔彩：浅色丝绸，适合深色截图 ----------
    case .lagoon:
      return Self.silk([0x7DD3FC, 0xA5F3FC, 0xA7F3D0, 0xF0FDFA], seed: 9, angle: 120, warp: 0.8)
    case .bloom:
      return Self.silk([0xF9A8D4, 0xFBCFE8, 0xC4B5FD, 0xFED7AA], seed: 14, angle: 135, warp: 0.85)
    case .glacier:
      return Self.silk([0xBAE6FD, 0xE0ECFF, 0xC7D2FE, 0xF5F3FF], seed: 17, angle: 150, warp: 0.8, sheen: 0.5)
    case .citrus:
      return Self.silk([0xFB923C, 0xFDE047, 0xFEF3C7, 0xFFFBEB], seed: 23, angle: 125, warp: 0.85)
    case .meadow:
      return Self.silk([0x6EE7B7, 0xBBF7D0, 0x93C5FD, 0xFEF9C3], seed: 33, angle: 140, warp: 0.85)
    case .rosewater:
      return Self.silk([0xFDA4AF, 0xFFE4E6, 0xF0ABFC, 0xFFF7ED], seed: 29, angle: 110, warp: 0.85)

    // ---------- 经典：双色线性 + 一层高光 ----------
    case .pinkOrange: return Self.classic(0xF472B6, 0xFB923C)
    case .bluePurple: return Self.classic(0x3B82F6, 0x8B5CF6)
    case .greenBlue: return Self.classic(0x34D399, 0x3B82F6)
    case .orangeRed: return Self.classic(0xFB923C, 0xE11D48)
    case .purplePink: return Self.classic(0xA855F7, 0xEC4899)
    case .blueGreen: return Self.classic(0x2563EB, 0x10B981)
    case .yellowOrange: return Self.classic(0xFACC15, 0xF97316)
    case .cyanBlue: return Self.classic(0x22D3EE, 0x2563EB)

    // ---------- 影棚：克制的中性色 ----------
    case .graphite:
      return BackdropSpec(
        base: [BackdropColor(0x2B2D31), BackdropColor(0x18191C)],
        angle: 90,
        blobs: [BackdropBlob(BackdropColor(0x52525B), x: 0.3, y: 0.0, radius: 0.7, opacity: 0.55)],
        vignette: 0.25
      )
    case .midnight:
      return BackdropSpec(
        base: [BackdropColor(0x0A0F1F), BackdropColor(0x05070F)],
        angle: 90,
        blobs: [
          BackdropBlob(BackdropColor(0x1D4ED8), x: 0.5, y: 0.0, radius: 0.65, opacity: 0.55),
          BackdropBlob(BackdropColor(0x7C3AED), x: 0.92, y: 1.0, radius: 0.45, opacity: 0.3),
        ],
        vignette: 0.2
      )
    case .paper:
      return BackdropSpec(
        base: [BackdropColor(0xFAFAF7), BackdropColor(0xEDEAE3)],
        angle: 90,
        blobs: [BackdropBlob(.white, x: 0.3, y: 0.05, radius: 0.75, opacity: 0.8)],
        grain: 0.02
      )
    case .mist:
      return BackdropSpec(
        base: [BackdropColor(0xE5E9F0), BackdropColor(0xCBD5E1)],
        angle: 90,
        blobs: [
          BackdropBlob(BackdropColor(0xF8FAFC), x: 0.25, y: 0.05, radius: 0.7, opacity: 0.75),
          BackdropBlob(BackdropColor(0xA5B4FC), x: 0.92, y: 0.95, radius: 0.45, opacity: 0.3),
        ],
        grain: 0.02
      )
    case .sand:
      return BackdropSpec(
        base: [BackdropColor(0xF5EBDD), BackdropColor(0xE8D5BC)],
        angle: 90,
        blobs: [
          BackdropBlob(BackdropColor(0xFFF7ED), x: 0.2, y: 0.05, radius: 0.7, opacity: 0.75),
          BackdropBlob(BackdropColor(0xD6A77A), x: 0.92, y: 0.95, radius: 0.45, opacity: 0.35),
        ],
        grain: 0.022
      )
    }
  }

  /// 丝绸背景：色场铺满画布，底色取色板中段兜底。深色款加一点暗角收边。
  static func silk(
    _ hexes: [UInt32],
    seed: UInt32,
    angle: Double,
    warp: Double = 0.9,
    sheen: Double? = nil,
    depth: Double = 1,
    dark: Bool = false
  ) -> BackdropSpec {
    let palette = hexes.map(BackdropColor.init)
    return BackdropSpec(
      base: [palette[0], palette[palette.count / 2]],
      angle: angle,
      flow: BackdropFlow(
        palette,
        seed: seed,
        angle: angle,
        warp: warp,
        sheen: sheen ?? (dark ? 1 : 0.6),
        depth: depth
      ),
      vignette: dark ? 0.12 : 0,
      grain: dark ? 0.03 : 0.022
    )
  }

  /// 经典双色：左上到右下线性，左上一层白色高光，右下一层压暗，增加纵深。
  private static func classic(_ start: UInt32, _ end: UInt32) -> BackdropSpec {
    let from = BackdropColor(start)
    let to = BackdropColor(end)
    return BackdropSpec(
      base: [from, to],
      angle: 135,
      blobs: [
        BackdropBlob(from.mixed(with: .white, 0.35), x: 0.12, y: 0.1, radius: 0.55, opacity: 0.45),
        BackdropBlob(to.mixed(with: .black, 0.25), x: 0.95, y: 0.95, radius: 0.5, opacity: 0.4),
      ]
    )
  }
}

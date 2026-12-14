//
//  AnnotateBackgroundStyle.swift
//  Rockshot
//
/**
 * [INPUT]: 依赖 Foundation、SwiftUI、L10n 与 AnnotateBackdrop 的 BackdropSpec。
 * [OUTPUT]: 提供 BackgroundStyle、BlurredBackgroundEffect、GradientPreset、CanvasFrameStyle、WallpaperPreset、AspectRatioOrientation 与 AspectRatioOption。
 * [POS]: Annotate/Models 的画布背景与外框几何定义。默认比例 `.auto` 保证四边等宽留白（上下左右 Padding 一致），显式选择 `.original` 或固定比例时才按目标宽高比扩展外框；与 AnnotateCanvasView、AnnotateExporter、VideoBackgroundSidebarView 共用。
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */

import Foundation
import SwiftUI

/// Background style types
nonisolated enum BackgroundStyle: Equatable, Sendable {
  case none
  case gradient(GradientPreset)
  case customGradient(CustomBackdropRecipe)
  case pattern(BackdropPatternSpec)
  case wallpaper(URL)
  case blurred(URL)
  case solidColor(Color)

  var supportsBlurredBackgroundEffect: Bool {
    switch self {
    case .wallpaper, .blurred, .solidColor:
      true
    case .none, .gradient, .customGradient, .pattern:
      false
    }
  }

  var blurredEffectImageURL: URL? {
    switch self {
    case .wallpaper(let url), .blurred(let url):
      url
    case .none, .gradient, .customGradient, .pattern, .solidColor:
      nil
    }
  }

  /// 是否由 `AnnotateBackdropRenderer` 通过 `BackdropSpec` 统一渲染。
  var usesProceduralBackdropRenderer: Bool {
    switch self {
    case .gradient, .customGradient, .pattern:
      true
    case .none, .wallpaper, .blurred, .solidColor:
      false
    }
  }
}

/// Blur presets for applying a soft effect to the selected background layer.
nonisolated enum BlurredBackgroundEffect: String, CaseIterable, Identifiable, Codable, Equatable, Sendable {
  case soft
  case frosted
  case vivid
  case dim

  var id: String {
    rawValue
  }

  var displayName: String {
    switch self {
    case .soft:
      L10n.AnnotateUI.blurredBackgroundSoft
    case .frosted:
      L10n.AnnotateUI.blurredBackgroundFrosted
    case .vivid:
      L10n.AnnotateUI.blurredBackgroundVivid
    case .dim:
      L10n.AnnotateUI.blurredBackgroundDim
    }
  }

  var blurRadius: CGFloat {
    switch self {
    case .soft:
      18
    case .frosted:
      30
    case .vivid:
      22
    case .dim:
      24
    }
  }

  var saturation: Double {
    switch self {
    case .soft:
      1.0
    case .frosted:
      0.85
    case .vivid:
      1.35
    case .dim:
      0.9
    }
  }

  var brightness: Double {
    switch self {
    case .soft:
      0
    case .frosted:
      0.06
    case .vivid:
      0.02
    case .dim:
      -0.06
    }
  }

  var tintColor: Color {
    switch self {
    case .soft, .frosted:
      .white
    case .vivid:
      .orange
    case .dim:
      .black
    }
  }

  var tintOpacity: Double {
    switch self {
    case .soft:
      0.08
    case .frosted:
      0.28
    case .vivid:
      0.10
    case .dim:
      0.24
    }
  }
}

/// Curated backdrop presets. Raw values persist in canvas presets and sessions,
/// so the eight original cases keep their names. The look lives in `BackdropSpec`
/// (AnnotateBackdrop.swift); `.auto` resolves against the current screenshot.
nonisolated enum GradientPreset: String, CaseIterable, Identifiable, Sendable {
  case auto
  case aurora, nebula, dusk, ember, ocean
  case lagoon, bloom, glacier, citrus, meadow
  case pinkOrange, bluePurple, greenBlue, orangeRed, purplePink
  case blueGreen, yellowOrange, cyanBlue, rosewater, graphite
  case midnight, paper, mist, sand

  var id: String {
    rawValue
  }

  /// Presets whose look does not depend on an image. Video backgrounds use these.
  static var imageIndependentCases: [GradientPreset] {
    allCases.filter { $0 != .auto }
  }

  /// Two representative colors for consumers that can only draw a linear gradient.
  var colors: [Color] {
    spec.representativeColors.map(\.color)
  }
}

/// Edge or window-chrome treatment drawn around the screenshot on top of the backdrop.
nonisolated enum CanvasFrameStyle: String, CaseIterable, Identifiable, Codable, Sendable {
  case none
  /// 1pt dark hairline, like a window edge.
  case hairline
  /// Translucent light rim outside the screenshot, like a glass bezel.
  case glass
  /// Clean macOS light window top-bar chrome (traffic-light dots + frosted address/title bar).
  case macosLight
  /// Clean macOS dark window top-bar chrome (traffic-light dots + dark glass bar).
  case macosDark
  /// Clean Arc minimal browser/studio frame (muted traffic lights + sleek minimal top bar + thin bezel).
  case arcMinimal

  struct FrameOutsets: Equatable, Sendable {
    var top: CGFloat = 0
    var leading: CGFloat = 0
    var bottom: CGFloat = 0
    var trailing: CGFloat = 0

    static let zero = FrameOutsets()

    var horizontal: CGFloat { leading + trailing }
    var vertical: CGFloat { top + bottom }
  }

  var id: String {
    rawValue
  }

  var displayName: String {
    switch self {
    case .none: L10n.Common.none
    case .hairline: L10n.AnnotateBackdrop.frameHairline
    case .glass: L10n.AnnotateBackdrop.frameGlass
    case .macosLight: L10n.SuperAnnotate.frameMacOSLight
    case .macosDark: L10n.SuperAnnotate.frameMacOSDark
    case .arcMinimal: L10n.SuperAnnotate.frameArcMinimal
    }
  }

  var hasWindowChrome: Bool {
    switch self {
    case .macosLight, .macosDark, .arcMinimal:
      return true
    case .none, .hairline, .glass:
      return false
    }
  }

  /// Width of the glass rim, in image points. Scales with the screenshot so presets keep
  /// the same visual weight on small and large captures.
  static func glassRimWidth(for imageSize: CGSize) -> CGFloat {
    min(max(min(imageSize.width, imageSize.height) * 0.014, 4), 16)
  }

  /// Height of the macOS window top bar, scaled proportionally and clamped to crisp bounds.
  static func windowTitleBarHeight(for imageSize: CGSize) -> CGFloat {
    min(max((min(imageSize.width, imageSize.height) * 0.065).rounded(), 28), 38)
  }

  /// Height of the Arc minimal top bar.
  static func arcTopBarHeight(for imageSize: CGSize) -> CGFloat {
    min(max((min(imageSize.width, imageSize.height) * 0.052).rounded(), 26), 32)
  }

  /// Thin outer bezel width for Arc minimal chrome.
  static func arcRimWidth(for imageSize: CGSize) -> CGFloat {
    min(max((min(imageSize.width, imageSize.height) * 0.012).rounded(), 5), 10)
  }

  /// Directional space the frame adds around `imageSize`.
  func outsets(for imageSize: CGSize) -> FrameOutsets {
    switch self {
    case .none, .hairline:
      return .zero
    case .glass:
      let rim = Self.glassRimWidth(for: imageSize)
      return FrameOutsets(top: rim, leading: rim, bottom: rim, trailing: rim)
    case .macosLight, .macosDark:
      return FrameOutsets(top: Self.windowTitleBarHeight(for: imageSize), leading: 0, bottom: 0, trailing: 0)
    case .arcMinimal:
      let rim = Self.arcRimWidth(for: imageSize)
      return FrameOutsets(top: Self.arcTopBarHeight(for: imageSize), leading: rim, bottom: rim, trailing: rim)
    }
  }

  /// Uniform outset for symmetric frames (`.glass`); preserved for existing callers.
  func outset(for imageSize: CGSize) -> CGFloat {
    self == .glass ? Self.glassRimWidth(for: imageSize) : 0
  }

  /// Outer silhouette rect of the framed window given the inner `imageRect` (bottom-left CG coords).
  func windowRect(for imageRect: CGRect) -> CGRect {
    let o = outsets(for: imageRect.size)
    return CGRect(
      x: imageRect.minX - o.leading,
      y: imageRect.minY - o.bottom,
      width: imageRect.width + o.horizontal,
      height: imageRect.height + o.vertical
    )
  }

  /// Window frames enforce a clean minimum outer corner radius even if user corner slider is 0.
  func resolvedWindowCornerRadius(baseCornerRadius: CGFloat, imageSize: CGSize) -> CGFloat {
    switch self {
    case .none, .hairline:
      return baseCornerRadius
    case .glass:
      return baseCornerRadius + outset(for: imageSize)
    case .macosLight, .macosDark:
      return max(baseCornerRadius, 11)
    case .arcMinimal:
      return max(baseCornerRadius + Self.arcRimWidth(for: imageSize) * 0.5, 13)
    }
  }
}

/// Image alignment within background
nonisolated enum ImageAlignment: String, CaseIterable, Sendable {
  case topLeft, top, topRight
  case left, center, right
  case bottomLeft, bottom, bottomRight
}

/// Predefined wallpaper presets (abstract gradient patterns)
nonisolated enum WallpaperPreset: String, CaseIterable, Identifiable {
  case oceanBreeze
  case sunsetGlow
  case forestMist

  var id: String {
    rawValue
  }

  var displayName: String {
    switch self {
    case .oceanBreeze: L10n.AnnotateContext.wallpaperOcean
    case .sunsetGlow: L10n.AnnotateContext.wallpaperSunset
    case .forestMist: L10n.AnnotateContext.wallpaperForest
    }
  }

  var colors: [Color] {
    switch self {
    case .oceanBreeze: [
        Color(red: 0.1, green: 0.4, blue: 0.6),
        Color(red: 0.2, green: 0.6, blue: 0.8),
        Color(red: 0.4, green: 0.8, blue: 0.9),
      ]
    case .sunsetGlow: [
        Color(red: 0.9, green: 0.3, blue: 0.2),
        Color(red: 0.95, green: 0.5, blue: 0.3),
        Color(red: 1.0, green: 0.7, blue: 0.4),
      ]
    case .forestMist: [
        Color(red: 0.1, green: 0.3, blue: 0.2),
        Color(red: 0.2, green: 0.5, blue: 0.3),
        Color(red: 0.4, green: 0.7, blue: 0.5),
      ]
    }
  }

  var gradient: LinearGradient {
    LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
  }
}

/// Orientation for fixed aspect ratio presets.
nonisolated enum AspectRatioOrientation: String, CaseIterable, Identifiable, Sendable {
  case horizontal
  case vertical

  var id: String {
    rawValue
  }

  var systemImageName: String {
    switch self {
    case .horizontal:
      "rectangle"
    case .vertical:
      "rectangle.portrait"
    }
  }
}

/// Aspect ratio options for export.
nonisolated enum AspectRatioOption: String, CaseIterable, Identifiable, Sendable {
  case auto = "Auto"
  case original = "Original"
  case free = "Free"
  case square = "1:1"
  case ratio4x3 = "4:3"
  case ratio3x2 = "3:2"
  case ratio16x9 = "16:9"
  case ratio5x4 = "5:4"
  case ratio2x1 = "2:1"
  case ratio191x1 = "1.91:1"
  case ratio235x1 = "2.35:1"

  var id: String {
    rawValue
  }

  var displayName: String {
    switch self {
    case .auto, .original:
      L10n.Common.original
    case .free:
      L10n.Common.free
    case .square, .ratio4x3, .ratio16x9, .ratio3x2, .ratio5x4, .ratio2x1, .ratio191x1, .ratio235x1:
      rawValue
    }
  }

  /// Ratios the screenshot backdrop inspector offers. `.auto` gives equal 4-side padding;
  /// `.original` explicitly locks the outer backdrop to the screenshot's aspect ratio.
  static var annotateCases: [AspectRatioOption] {
    [.auto, .original, .square, .ratio4x3, .ratio3x2, .ratio16x9, .ratio5x4, .ratio2x1, .ratio191x1, .ratio235x1]
  }

  /// Ratios the video export offers. 5:4, 2:1, 1.91:1 and 2.35:1 have no video dimension preset.
  static var videoCases: [AspectRatioOption] {
    [.auto, .free, .square, .ratio4x3, .ratio3x2, .ratio16x9]
  }

  var supportsOrientation: Bool {
    switch self {
    case .ratio4x3, .ratio16x9, .ratio3x2, .ratio5x4, .ratio2x1, .ratio191x1, .ratio235x1:
      true
    case .auto, .original, .free, .square:
      false
    }
  }

  func effectiveDisplayName(orientation: AspectRatioOrientation) -> String {
    guard orientation == .vertical else {
      return displayName
    }

    switch self {
    case .ratio4x3:
      return "3:4"
    case .ratio3x2:
      return "2:3"
    case .ratio16x9:
      return "9:16"
    case .ratio5x4:
      return "4:5"
    case .ratio2x1:
      return "1:2"
    case .ratio191x1:
      return "1:1.91"
    case .ratio235x1:
      return "1:2.35"
    case .auto, .original, .free, .square:
      return displayName
    }
  }

  func annotateEffectiveDisplayName(orientation: AspectRatioOrientation) -> String {
    switch self {
    case .auto, .free:
      return L10n.AnnotateBackdrop.auto
    case .original:
      return L10n.Common.original
    case .square, .ratio4x3, .ratio3x2, .ratio16x9, .ratio5x4, .ratio2x1, .ratio191x1, .ratio235x1:
      return effectiveDisplayName(orientation: orientation)
    }
  }

  /// 常见社媒 / 出版用途短提示，便于选比例时一眼定位。
  func socialUsageHint(orientation: AspectRatioOrientation) -> String? {
    switch (self, orientation) {
    case (.square, _):
      return "Instagram / 头像"
    case (.ratio4x3, .vertical):
      return "小红书"
    case (.ratio16x9, .horizontal):
      return "X / YouTube"
    case (.ratio16x9, .vertical):
      return "抖音 / Reels"
    case (.ratio191x1, .horizontal):
      return "OG / 博客卡片"
    case (.ratio235x1, .horizontal):
      return "公众号头图"
    default:
      return nil
    }
  }

  func targetRatio(
    for foregroundSize: CGSize,
    orientation: AspectRatioOrientation = .horizontal
  ) -> CGFloat? {
    let baseRatio: CGFloat?
    switch self {
    case .auto, .free:
      baseRatio = nil
    case .original:
      guard foregroundSize.width > 0, foregroundSize.height > 0 else { return nil }
      baseRatio = foregroundSize.width / foregroundSize.height
    case .square:
      baseRatio = 1
    case .ratio4x3:
      baseRatio = 4.0 / 3.0
    case .ratio16x9:
      baseRatio = 16.0 / 9.0
    case .ratio3x2:
      baseRatio = 3.0 / 2.0
    case .ratio5x4:
      baseRatio = 5.0 / 4.0
    case .ratio2x1:
      baseRatio = 2
    case .ratio191x1:
      baseRatio = 1.91
    case .ratio235x1:
      baseRatio = 2.35
    }

    guard let baseRatio else { return nil }
    if supportsOrientation, orientation == .vertical {
      return 1 / baseRatio
    }
    return baseRatio
  }

  func canvasSize(
    for foregroundSize: CGSize,
    padding: CGFloat,
    alignmentSpace: CGFloat,
    orientation: AspectRatioOrientation = .horizontal
  ) -> CGSize {
    let normalizedWidth = max(foregroundSize.width, 1)
    let normalizedHeight = max(foregroundSize.height, 1)
    let minimumWidth = normalizedWidth + max(padding, 0) * 2 + max(alignmentSpace, 0)
    let minimumHeight = normalizedHeight + max(padding, 0) * 2 + max(alignmentSpace, 0)

    guard let targetRatio = targetRatio(
      for: CGSize(width: normalizedWidth, height: normalizedHeight),
      orientation: orientation
    ),
      targetRatio > 0 else {
      return CGSize(width: minimumWidth, height: minimumHeight)
    }

    let minimumRatio = minimumWidth / minimumHeight
    if minimumRatio < targetRatio {
      return CGSize(width: minimumHeight * targetRatio, height: minimumHeight)
    }

    return CGSize(width: minimumWidth, height: minimumWidth / targetRatio)
  }
}
